if vim.bo.buftype ~= '' then
    return
end

local overseer = require('overseer')

-- Options
vim.opt_local.foldmethod = 'expr'
vim.opt_local.foldexpr = vim.treesitter.foldexpr
vim.opt_local.foldtext = ''
vim.opt_local.textwidth = 80
vim.opt_local.linebreak = false
vim.opt_local.spell = true
vim.opt_local.formatexpr = ''
vim.opt_local.conceallevel = 2
vim.opt_local.concealcursor = 'nc'

-- Functions
---- Lists
local function continue_list()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    local indent = line:match('^%s*')
    line = line:sub(#indent + 1)

    local unordered = line:match('^([*-]%s)')
    local task = line:match('^([*-]%s%[[ _x~]%]%s)')
    local blockquote = line:match('^(>%s)')
    local ordered, number = line:match('^((%d+)%.%s)')

    local marker
    if task then
        marker = task:gsub('%[[ _x~]%]', '[ ]')
    elseif unordered then
        marker = unordered
    elseif blockquote then
        marker = blockquote
    elseif ordered then
        marker = tostring(tonumber(number) + 1) .. '. '
    end

    local original = task or unordered or blockquote or ordered
    if not marker or col < #indent + #original then
        return '<CR>'
    end
    if line == original then
        return '<C-U>'
    end
    return '<CR>' .. marker
end

local function toggle_checklist()
    local bufnr = vim.api.nvim_get_current_buf()
    local mode = vim.api.nvim_get_mode().mode
    local start_line, end_line

    if mode == 'v' or mode == 'V' or mode == '\22' then
        start_line = vim.fn.line('v')
        end_line = vim.api.nvim_win_get_cursor(0)[1]
        if start_line > end_line then
            start_line, end_line = end_line, start_line
        end
    else
        start_line = vim.api.nvim_win_get_cursor(0)[1]
        end_line = start_line
    end

    local next_state = { [' '] = '_', ['_'] = 'x', ['x'] = '~', ['~'] = ' ' }
    local checkbox_pat = '(%[([ %_x~])%])' -- Lua pattern for [ ] [x] [_] [~]

    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    for i, line in ipairs(lines) do
        lines[i] = line:gsub(checkbox_pat, function(box, state)
            local new_state = next_state[state]
            return new_state and ('[' .. new_state .. ']') or box
        end, 1)
    end
    vim.api.nvim_buf_set_lines(bufnr, start_line - 1, end_line, false, lines)
end

---- Pandoc
local function output_path(extension)
    return vim.fn.expand('%:p:r') .. '.' .. extension
end

local function convert_pandoc(extension)
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    vim.notify('Converting markdown file with pandoc...', vim.log.levels.INFO)
    vim.system(
        {
            'pandoc',
            '-s',
            '--number-sections',
            '--variable=classoption=leqno',
            '--variable=colorlinks',
            '--variable=linkcolor=NavyBlue',
            '--variable=citecolor=NavyBlue',
            '--variable=urlcolor=NavyBlue',
            vim.api.nvim_buf_get_name(0),
            '-o',
            output_path(extension),
        },
        { text = true },
        vim.schedule_wrap(function(obj)
            if obj.code == 0 then
                vim.print('Converting markdown file with pandoc... done!')
            else
                vim.notify(obj.stderr or 'Pandoc failed!', vim.log.levels.ERROR)
            end
        end)
    )
end

---- Zensical
local function run_docs_build()
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    overseer.run_task({ name = 'run_docs_build' }, function()
        vim.cmd.cclose()
    end)
end

local function clean_docs_build()
    local project_root = vim.fs.root(0, 'zensical.toml')
    if not project_root then
        vim.notify('No zensical.toml found for Zensical cleanup', vim.log.levels.WARN)
        return
    end

    vim.notify('Cleaning documentation build...', vim.log.levels.INFO)
    vim.system(
        { 'just', 'docs-clean' },
        { cwd = project_root, text = true },
        vim.schedule_wrap(function(obj)
            if obj.code == 0 then
                vim.print('Cleaning documentation build... done!')
            else
                vim.notify(obj.stderr or 'Zensical clean failed!', vim.log.levels.ERROR)
            end
        end)
    )
end

local function view_docs()
    local project_root = vim.fs.root(0, 'zensical.toml') or vim.uv.cwd()
    local docs_dir = vim.fs.joinpath(project_root, 'site')
    local html_file = vim.fs.joinpath(docs_dir, 'index.html')
    vim.ui.open(html_file)
end

-- Mappings
---- Links
vim.keymap.set('n', '<Leader>gf', function()
    -- Capture the first link target, without a <...> wrapper or #heading anchor
    local path = vim.api.nvim_get_current_line():match('%b[]%(<?([^)>#]*)')
    if not path or path == '' or path:match('^[%w+.-]+:') then
        return
    end
    local u = require('utils')
    path = path:sub(1, 1) == '/' and path or vim.fs.joinpath(u.buffer_dir(), path)
    u.split_open(vim.fn.fnameescape(path))
end, { buf = 0, desc = '[G]o to first [f]ile link on current line' })

---- Compiling
vim.keymap.set('n', '<F8>', function()
    convert_pandoc('pdf')
end, { buf = 0, desc = 'Convert markdown to PDF (pandoc)' })

vim.keymap.set('n', '<F9>', function()
    convert_pandoc('html')
end, { buf = 0, desc = 'Convert markdown to HTML (pandoc)' })

vim.keymap.set('n', '<Leader>vp', function()
    vim.system({ 'zathura', '--fork', output_path('pdf') })
end, { buf = 0, desc = '[V]iew PDF [p]review in Zathura' })

---- Lists
vim.keymap.set(
    'i',
    '<CR>',
    continue_list,
    { expr = true, buf = 0, desc = 'Continue markdown list' }
)

vim.keymap.set(
    { 'n', 'x' },
    '<Leader>cl',
    toggle_checklist,
    { buf = 0, desc = '[C]heck[l]ist state: toggle' }
)

--- Zensical (html)
vim.keymap.set('n', '<F7>', run_docs_build, { buf = 0, desc = 'Build Zensical docs' })

vim.keymap.set(
    'n',
    '<Leader>da',
    clean_docs_build,
    { buf = 0, desc = '[D]elete Zensical [a]uxiliary files' }
)

vim.keymap.set(
    'n',
    '<Leader>vd',
    view_docs,
    { buf = 0, desc = '[V]iew Zensical [d]ocs (HTML)' }
)

--- Misc
vim.keymap.set('n', '<Leader>tc', 'gO', {
    buf = 0,
    remap = true,
    desc = '[T]able of [c]ontents: show',
})
