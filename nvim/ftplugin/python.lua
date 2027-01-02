local builtin = require('telescope.builtin')
local overseer = require('overseer')
local run = require('run_file')
local toggleterm = require('toggleterm')
local u = require('utils')

-- Options and variable
vim.opt_local.textwidth = 88
vim.opt_local.commentstring = '#%s'
vim.opt_local.foldmethod = 'expr'
vim.opt_local.foldexpr = vim.treesitter.foldexpr
vim.opt_local.foldtext = ''
_G.OverseerConfig.python_errorformat = ''
    -- luacheck:ignore 631
    -- See https://github.com/python-mode/python-mode/blob/149ccf7c5be0753f5e9872c023ab2eeec3442105/autoload/pymode/run.vim#L4
    .. [[%E%*[ |]File "%f"\, line %l\,%m%\C,]]
    .. [[%E%*[ |]File "%f"\, line %l%\C,]]
    -- Exception groups prefix frames and messages with an indented vertical bar
    .. [[%+G%*[ ]| Traceback%.%#,]]
    .. [[%+G%*[ |+]Exception Group Traceback%.%#,]]
    .. [[%-G%*[ ]+%.%#,]]
    .. [[%-C%*[ ]|     %.%#,]]
    .. [[%Z%*[ ]| %m,]]
    .. [[%C%p^,]]
    .. [[%-C  %.%#,]]
    .. [[%-C    %.%#,]]
    .. [[%Z%\@=%m,]]
    .. [[%+GTraceback%.%#,]]
    .. [[%+GDuring handling%.%#,]]
    .. [[%+GThe above exception%.%#,]]
    .. [[%-G[Process exited%.%#,]]
    .. [[%f:%l: %.%#%tarning:%m,]]

-- Helpers
local function _project_root()
    local root = vim.fs.root(0, 'pyproject.toml')
    if not root or root == '' then
        return vim.uv.cwd()
    end
    return root
end

-- Running
local function show_python_output(items, title, action)
    vim.fn.setqflist({}, action or 'r', { items = items, title = title })
    if
        not vim.iter(items):any(function(item)
            return item.text:find('bdb.BdbQuit', 1, true)
        end)
    then
        vim.cmd.copen()
    end
end

local function terminal_command(name)
    local path = vim.fn.exepath(name)
    return path ~= '' and vim.fn.shellescape(path) or name
end

local function run_toggleterm(post_mortem_mode)
    post_mortem_mode = post_mortem_mode or false
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })

    local cmd = terminal_command('python')
    if post_mortem_mode then
        cmd = cmd .. ' -m pdb -cc'
    end
    -- If we have an ipython terminal open, use %run instead
    local term_info = require('toggleterm.terminal').get(1)
    if term_info and term_info.is_ipython then
        cmd = '%run'
    end

    toggleterm.exec(cmd .. ' ' .. vim.fn.shellescape(vim.api.nvim_buf_get_name(0)), 1)
end

local function run_ipython(mode)
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    local fname = vim.api.nvim_buf_get_name(0)
    -- ToggleTerm sends lines and visual selections to terminal 1 by default
    local terminals = require('toggleterm.terminal')
    local term = terminals.get(1)
    if not term then
        term = terminals.Terminal:new({ id = 1, cmd = terminal_command('ipython') })
        term.is_ipython = true
    end
    if not term:is_open() then
        local source = vim.api.nvim_get_current_win()
        term:open()
        vim.api.nvim_set_current_win(source)
        vim.cmd.stopinsert()
    end
    if not term.is_ipython then
        term:send(terminal_command('ipython'), true)
        term.is_ipython = true
    end

    if mode == 'open' then
        return
    elseif mode == 'module' then
        term:send('%run ' .. vim.fn.shellescape(fname), true)
    elseif mode == 'line' then
        vim.cmd.ToggleTermSendCurrentLine()
    elseif mode == 'selection' then
        vim.cmd.normal({ '\27', bang = true }) -- leave visual mode to set <,> marks
        vim.cmd.ToggleTermSendVisualLines()
    elseif mode == 'reset' then
        term:send('%reset -f', true)
    elseif mode == 'carriage' then
        term:send('', true)
    end
end

local function tmux2qf(cmd_opt)
    local tmux_win_nr = cmd_opt.args
    local result = vim.system(
        { 'tmux', 'capture-pane', '-p', '-t', tmux_win_nr },
        { text = true }
    )
        :wait()
    if result.code ~= 0 then
        return vim.notify(vim.trim(result.stderr), vim.log.levels.WARN)
    end
    local parsed = vim.fn.getqflist({
        lines = vim.split(result.stdout, '\n', { plain = true, trimempty = true }),
        efm = _G.OverseerConfig.python_errorformat,
    })
    local items = run.quickfix_items(parsed.items)
    if #items == 0 then
        return
    end
    local win = vim.api.nvim_get_current_win()
    show_python_output(items, 'Tmux Window: ' .. tmux_win_nr, ' ')
    vim.api.nvim_set_current_win(win)
end
vim.api.nvim_buf_create_user_command(0, 'Tmux2Qf', tmux2qf, {
    nargs = 1,
    desc = 'Load tmux pane output into quickfix',
})

-- Debugging
local function add_breakpoint()
    local save_cursor = vim.api.nvim_win_get_cursor(0)
    local current_line = save_cursor[1]
    local breakpoint_line = current_line - 1
    local line = vim.api.nvim_buf_get_lines(0, breakpoint_line, current_line, false)[1]
        or ''
    local bp_statement = line:match('^%s*') .. 'breakpoint()'
    vim.api.nvim_buf_set_lines(
        0,
        breakpoint_line,
        breakpoint_line,
        false,
        { bp_statement }
    )
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    vim.api.nvim_win_set_cursor(0, save_cursor)
end

local function remove_breakpoints()
    local save_cursor = vim.api.nvim_win_get_cursor(0)
    vim.cmd.global([[/\C^\s*breakpoint()\s*\(#.*\)\?$/d]])
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    save_cursor[1] = math.min(save_cursor[1], vim.api.nvim_buf_line_count(0))
    vim.api.nvim_win_set_cursor(0, save_cursor)
end

local function list_breakpoints(local_buffer)
    local opts = {
        use_regex = true,
        search = 'breakpoint()',
    }
    if local_buffer == true then
        local buf_name = vim.api.nvim_buf_get_name(0)
        opts = vim.tbl_extend('keep', opts, {
            results_title = buf_name,
            search_dirs = { buf_name },
        })
    else
        local buffer_dir = vim.fs.dirname(vim.api.nvim_buf_get_name(0))
        if _G.PyVenv.active_venv and _G.PyVenv.active_venv.project_root then
            buffer_dir = _G.PyVenv.active_venv.project_root
        end
        opts = vim.tbl_extend('keep', opts, {
            cwd = buffer_dir,
            results_title = buffer_dir,
        })
    end
    builtin.grep_string(opts)
end

-- Virtual Envs
-- These control commands run from Neovim; ty selects its environment per project
function _G.PyVenv.activate()
    _G.PyVenv.deactivate()
    local project_root = require('python').root()
    local venv_path = project_root and vim.fs.joinpath(project_root, '.venv')
    local stat = venv_path and vim.uv.fs_stat(venv_path)
    if not stat or stat.type ~= 'directory' then
        vim.b.pyvenv = 'none'
        return
    end

    -- Read the existing environment without running uv or syncing dependencies
    local config = '\n' .. (u.read_file(vim.fs.joinpath(venv_path, 'pyvenv.cfg')) or '')
    -- uv writes version_info; Python's venv writes version
    local version = config:match('\nversion_info%s*=%s*(%d+%.%d+%.%d+)')
        or config:match('\nversion%s*=%s*(%d+%.%d+%.%d+)')
    _G.PyVenv.active_venv = {
        bufnr = vim.api.nvim_get_current_buf(),
        previous_venv = vim.env.VIRTUAL_ENV,
        package_manager = 'uv',
        path = venv_path,
        project_root = project_root,
        python_version = version or '?',
    }
    vim.b.pyvenv = venv_path
    vim.env.PATH = string.format('%s/bin:%s', venv_path, vim.env.PATH)
    vim.env.VIRTUAL_ENV = venv_path
end

function _G.PyVenv.deactivate()
    local active = _G.PyVenv.active_venv
    if not active.path then
        return
    end
    -- Remove only our prefix, even if the shell already activated this venv
    vim.env.PATH = vim.env.PATH:gsub('^' .. vim.pesc(active.path .. '/bin:'), '')
    vim.env.VIRTUAL_ENV = active.previous_venv
    if vim.api.nvim_buf_is_valid(active.bufnr) then
        vim.b[active.bufnr].pyvenv = nil
    end
    _G.PyVenv.active_venv = {}
end

-- Zensical(docs)
local function run_docs_build()
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    overseer.run_task({ name = 'run_docs_build' }, function()
        vim.cmd.cclose()
    end)
end

local function clean_docs_build()
    local on_exit = vim.schedule_wrap(function(obj)
        if obj.code == 0 then
            vim.print('Cleaning documentation build... done!')
        else
            vim.notify(obj.stderr, vim.log.levels.ERROR)
        end
    end)

    vim.notify('Cleaning documentation build...')
    vim.system({ 'just', 'docs-clean' }, { cwd = _project_root(), text = true }, on_exit)
end

local function view_docs(opts)
    local project_root = _project_root()
    local html_file

    opts = opts or {}
    if opts.index then
        html_file = vim.fs.joinpath(project_root, 'site', 'index.html')
    else
        local docs_dir = vim.fs.joinpath(project_root, 'site', 'api-reference')
        local root_escaped = string.gsub(project_root, '([^%w])', '%%%1')
        local current_file =
            vim.fs.normalize(vim.api.nvim_buf_get_name(0)):match('(.+)%.[^/]+$')
        local rel_path = current_file
            :gsub(root_escaped, '', 1)
            :gsub('^/', '')
            :gsub('^src/', '') -- remove leading src/
            :gsub('/__init__$', '/index')
        html_file = vim.fs.joinpath(docs_dir, rel_path .. '.html')
    end
    vim.notify('Opening Zensical docs: ' .. html_file, vim.log.levels.INFO)
    vim.ui.open(html_file)
end

-- Fast editing
local function edit_test_file()
    local tests_dir = vim.fs.joinpath(_project_root(), 'tests')
    local test_file = vim.fs.find(
        { 'test_' .. vim.fs.basename(vim.api.nvim_buf_get_name(0)) },
        { limit = math.huge, type = 'file', path = tests_dir }
    )
    if next(test_file) then
        u.split_open(test_file[1])
    else
        builtin.find_files({ cwd = tests_dir })
    end
end

local function edit_project_todo()
    local notes_dir = vim.fs.joinpath(vim.env.HOME, 'git-repos', 'private', 'notes')
    local todo_file = vim.fs.find(
        { 'todos_' .. vim.fs.basename(_project_root()) .. '.md' },
        { limit = math.huge, type = 'file', path = notes_dir }
    )
    if next(todo_file) then
        u.split_open(todo_file[1])
    else
        builtin.find_files({ cwd = notes_dir })
    end
end

-- Mappings
---- Background running
vim.keymap.set(
    { 'n', 'i' },
    '<F7>',
    run.overseer('run_python', show_python_output),
    { buf = 0, desc = 'Run Python with Overseer' }
)

vim.keymap.set(
    { 'n', 'i' },
    '<F5>',
    run.tmux('python', 'read -r'),
    { buf = 0, desc = 'Run Python in tmux pane' }
)

vim.keymap.set(
    { 'n', 'i' },
    '<F6>',
    run.tmux('python -m pdb -cc', 'read -r'),
    { buf = 0, desc = 'Run Python in tmux pane (debug)' }
)

---- Interactive running
vim.keymap.set(
    'n',
    '<Leader>rf',
    run_toggleterm,
    { buf = 0, desc = '[R]un Python [f]ile in ToggleTerm' }
)

vim.keymap.set('n', '<Leader>rp', function()
    run_toggleterm(true)
end, { buf = 0, desc = '[R]un [p]ost-mortem in ToggleTerm' })

vim.keymap.set('n', '<Leader>oi', function()
    run_ipython('open')
end, { buf = 0, desc = '[O]pen [i]nterpreter terminal (IPython)' })

vim.keymap.set('n', '<Leader>ri', function()
    run_ipython('module')
end, { buf = 0, desc = '[R]un current file in [i]nterpreter (IPython)' })

vim.keymap.set('n', '<Leader>rl', function()
    run_ipython('line')
end, { buf = 0, desc = '[R]un current [l]ine in IPython' })

vim.keymap.set('x', '<Leader>ri', function()
    run_ipython('selection')
end, { buf = 0, desc = '[R]un selection in [i]nterpreter (IPython)' })

vim.keymap.set('n', '<Leader>tr', function()
    run_ipython('reset')
end, { buf = 0, desc = '[T]erminal [r]eset (IPython)' })

vim.keymap.set('n', '<Leader>tx', function()
    run_ipython('carriage')
end, { buf = 0, desc = '[T]erminal e[x]ecute: send return to IPython' })

---- Debugging
vim.keymap.set('n', '<Leader>bp', add_breakpoint, {
    buf = 0,
    desc = '[B]reak[p]oint: add breakpoint()',
})
vim.keymap.set(
    'n',
    '<Leader>rb',
    remove_breakpoints,
    { buf = 0, desc = '[R]emove all [b]reakpoints()' }
)
vim.keymap.set('n', '<Leader>lb', function()
    list_breakpoints(true)
end, { buf = 0, desc = '[L]ist [b]reakpoints in buffer' })

vim.keymap.set('n', '<Leader>lB', function()
    list_breakpoints(false)
end, { buf = 0, desc = '[L]ist [B]reakpoints in project' })

vim.keymap.set(
    'n',
    '<Leader>lt',
    ':Tmux2Qf ',
    { buf = 0, silent = false, desc = '[L]oad [t]mux output to quickfix' }
)

---- prek
vim.keymap.set(
    'n',
    '<Leader>rh',
    run.overseer('run_prek', show_python_output),
    { buf = 0, desc = '[R]un prek [h]ooks with Overseer' }
)

---- Virtual Envs
vim.keymap.set('n', '<Leader>va', function()
    _G.PyVenv.activate()
end, { buf = 0, desc = '[V]irtualenv [a]ctivate (Python)' })

vim.keymap.set('n', '<Leader>vd', function()
    _G.PyVenv.deactivate()
end, { buf = 0, desc = '[V]irtualenv [d]eactivate (Python)' })

vim.keymap.set('n', '<Leader>ve', function()
    vim.print(_G.PyVenv.active_venv)
end, { buf = 0, desc = '[V]irtualenv [e]cho active info' })

---- Zensical (docs)
vim.keymap.set(
    'n',
    '<Leader>bh',
    run_docs_build,
    { buf = 0, desc = '[B]uild Zensical [h]tml docs' }
)
vim.keymap.set(
    'n',
    '<Leader>da',
    clean_docs_build,
    { buf = 0, desc = '[D]elete Zensical [a]uxiliary files' }
)
vim.keymap.set(
    'n',
    '<Leader>od',
    view_docs,
    { buf = 0, desc = '[O]pen [d]ocs (Zensical)' }
)
vim.keymap.set('n', '<Leader>vi', function()
    view_docs({ index = true })
end, { buf = 0, desc = '[V]iew Zensical [i]ndex.html' })

---- Editing
vim.keymap.set('n', '<Leader>etf', edit_test_file, {
    buf = 0,
    desc = '[E]dit [t]est [f]ile',
})
vim.keymap.set(
    'n',
    '<Leader>etp',
    edit_project_todo,
    { buf = 0, desc = '[E]dit [t]odos [p]roject' }
)

-- Autocommand mappings
vim.api.nvim_create_autocmd({ 'FileType' }, {
    desc = 'Mapping to remove all breakpoints from quickfix',
    group = vim.api.nvim_create_augroup('qf_bp', { clear = true }),
    pattern = { 'qf' },
    callback = function(e)
        vim.keymap.set('n', '<Leader>rB', function()
            vim.cmd.cdo([[g/\C^\s*breakpoint()\s*\(#.*\)\?$/d|silent noautocmd update]])
            vim.cmd.cclose()
        end, { buf = e.buf, desc = '[R]emove all [B]reakpoints from quickfix' })
    end,
})
