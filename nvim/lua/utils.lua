local M = {}

M.icons = {
    -- Running
    error = '',
    hint = '',
    info = '',
    running = '󰜎',
    warning = '',
    -- Folding
    fold_close = '',
    fold_open = '',
}

-- Files
function M.buffer_dir()
    local name = vim.api.nvim_buf_get_name(0)
    if name:match('^fugitive://') then
        local tree = vim.fn.FugitiveWorkTree()
        return tree ~= '' and tree or vim.fn.FugitiveGitDir()
    end
    if name == '' or name:match('^[%w+.-]+://') then
        return vim.uv.cwd()
    end
    return vim.fs.dirname(name)
end

function M.should_vsplit(win)
    win = win or 0

    -- A near-full-height float would obscure the pane created by a vertical split
    for _, float in ipairs(vim.api.nvim_list_wins()) do
        local config = vim.api.nvim_win_get_config(float)
        if
            config.relative ~= ''
            and not config.hide
            and vim.api.nvim_win_get_width(float) >= vim.o.columns * 0.4
            and vim.api.nvim_win_get_height(float) >= vim.o.lines * 0.9
        then
            return false
        end
    end

    local textwidth = vim.bo[vim.api.nvim_win_get_buf(win)].textwidth
    return vim.api.nvim_win_get_width(win) > 2 * (textwidth > 0 and textwidth or 80)
end

function M.split_open(file)
    local split = M.should_vsplit() and 'vsplit' or 'split'
    if file then
        vim.cmd[split](vim.fn.fnameescape(file))
    else
        vim.cmd[split]()
    end
end

function M.mk_non_dir(directory)
    local bufname = vim.api.nvim_buf_get_name(0)
    if not directory and (bufname == '' or bufname:match('^[%w+.-]+://')) then
        return
    end
    local dir = directory or vim.fs.dirname(bufname)
    local stat = vim.uv.fs_stat(dir)
    if stat == nil or stat.type ~= 'directory' then
        vim.fs.mkdir(dir, { parents = true })
    end
end

function M.read_file(path)
    local fd = io.open(path, 'r')
    if not fd then
        return nil
    end
    local text = fd:read('*a')
    fd:close()
    return text
end

function M.git_root(path)
    local target = path or vim.api.nvim_buf_get_name(0)
    if target == '' then
        target = vim.uv.cwd()
    end

    -- Ask git for the toplevel rather than scanning for a `.git` marker, which
    -- can match a stray or nested `.git` that is not the real repo root
    local stat = vim.uv.fs_stat(target)
    local dir = (stat and stat.type == 'directory') and target or vim.fs.dirname(target)
    local result = vim.system(
        { 'git', '-C', dir, 'rev-parse', '--show-toplevel' },
        { text = true }
    )
        :wait()
    if result.code ~= 0 then
        return nil
    end
    local root = vim.trim(result.stdout or '')
    return root ~= '' and root or nil
end

-- Vim UI
function M.vim_session_file()
    local session_dir = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'session')
    M.mk_non_dir(session_dir)
    local session_file = 'vim_session'

    if vim.env.TMUX and vim.env.TMUX ~= '' then
        local result = vim.system(
            { 'tmux', 'display-message', '-p', '#S' },
            { text = true }
        )
            :wait()
        if result.code == 0 then
            local tmux_session = vim.trim(result.stdout or '')
            if tmux_session ~= '' then
                session_file = string.format('%s_%s', session_file, tmux_session)
            end
        end
    end
    return vim.fs.joinpath(session_dir, string.format('%s.vim', session_file))
end

function M.get_selection()
    local mode = vim.fn.mode()
    if mode:match('^[vV\22]') then
        local start_pos = vim.fn.getpos('v')
        local end_pos = vim.fn.getpos('.')
        local region = vim.fn.getregion(start_pos, end_pos, { type = mode })
        return table.concat(region, '\n')
    end
    return vim.fn.expand('<cword>')
end

function M.quit_return()
    vim.cmd.wincmd('p')
    local win_id = vim.api.nvim_get_current_win()
    vim.cmd.wincmd('p')
    vim.cmd.bdelete()
    if vim.api.nvim_win_is_valid(win_id) then
        vim.api.nvim_set_current_win(win_id)
    end
end

-- Pass
local pass_cache = {}
function M.resolve_pass(path, cached_only)
    vim.validate('path', path, 'string')

    local normalized_path = vim.trim(path)
    if normalized_path == '' then
        return nil, 'pass path must not be empty'
    end

    if cached_only or pass_cache[normalized_path] then
        return pass_cache[normalized_path]
    end

    local result = vim.system({ 'pass', 'show', '-o', normalized_path }, { text = true })
        :wait()
    if result.code ~= 0 then
        return nil,
            vim.trim(result.stderr or '') ~= '' and vim.trim(result.stderr)
                or ('Could not read pass entry: %s'):format(normalized_path)
    end

    local value = vim.trim(result.stdout or '')
    if value == '' then
        return nil, ('Pass entry is empty: %s'):format(normalized_path)
    end

    pass_cache[normalized_path] = value
    return value
end

return M
