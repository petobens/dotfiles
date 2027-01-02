-- luacheck:ignore 631
local u = require('utils')

-- Save and quit
vim.keymap.set('n', '<Leader>w', function()
    vim.cmd.write({ bang = true })
end, { nowait = false, desc = '[W]rite (save) current buffer' })
vim.keymap.set('n', '<Leader>nw', function()
    vim.cmd.write({ bang = true, mods = { noautocmd = true } })
end, { desc = '[N]o autocommands: [w]rite current buffer' })
vim.keymap.set('n', '<Leader>wc', function()
    vim.cmd.write({ bang = true })
    vim.cmd.close({ mods = { silent = true } })
end, { desc = '[W]rite and [c]lose window' })
vim.keymap.set('n', '<Leader>wq', function()
    vim.cmd.write({ bang = true })
    vim.cmd.quit({ bang = true })
end, { desc = '[W]rite and [q]uit' })
vim.keymap.set(
    'n',
    '<Leader>ws',
    vim.cmd.SudaWrite,
    { desc = '[W]rite with [s]udo (SudaWrite)' }
)
vim.keymap.set('n', '<Leader>rS', function()
    vim.api.nvim_input(':SudaRead ')
end, { desc = '[R]ead file with [S]udo (SudaRead)' })
vim.keymap.set(
    'n',
    '<Leader>rr',
    vim.cmd.checktime,
    { desc = '[R]e-[r]ead file if changed on disk' }
)
vim.keymap.set('n', '<Leader>so', function()
    vim.cmd.update()
    vim.cmd.luafile('%')
end, { silent = false, desc = '[So]urce current file' })

-- Sessions
vim.api.nvim_create_user_command('RestoreSession', function()
    vim.cmd.source({ args = { u.vim_session_file() }, mods = { silent = true } })
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[bufnr].buflisted and vim.bo[bufnr].buftype ~= 'quickfix' then
            if vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr)) == nil then
                vim.cmd.bwipeout(tostring(bufnr))
            end
        end
    end
end)
vim.keymap.set(
    'n',
    '<Leader>ps',
    vim.cmd.RestoreSession,
    { desc = '[P]revious [s]ession: restore' }
)
vim.keymap.set('n', '<Leader>rv', function()
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    vim.cmd.restart({ bang = true, args = { 'RestoreSession' } })
end, { desc = '[R]estart N[v]im and restore session' })
vim.keymap.set('n', '<Leader>kv', vim.cmd.qall, { desc = '[K]ill N[v]im: quit all' })

-- Buffer manipulation
vim.keymap.set('n', '<C-n>', vim.cmd.bnext, { desc = 'Next buffer' })
vim.keymap.set('n', '<C-p>', vim.cmd.bprevious, { desc = 'Previous buffer' })
vim.keymap.set('n', '<Leader>wd', vim.cmd.bdelete, { desc = '[W]indow [d]elete' })
vim.keymap.set('n', '<Leader>bd', function()
    local bufnr = vim.api.nvim_get_current_buf()
    vim.cmd.bprevious()
    vim.cmd.bdelete(bufnr)
end, { desc = '[B]uffer [d]elete and go to previous' })
vim.keymap.set('n', '<Leader>cd', function()
    vim.cmd.bcd(vim.fn.fnameescape(u.buffer_dir()))
end, { desc = '[C]urrent buffer [d]irectory: set as CWD' })

-- Window manipulation
vim.keymap.set('n', '<C-A-h>', function()
    vim.cmd.wincmd('2<')
end, { desc = 'Resize window left' })
vim.keymap.set('n', '<C-A-l>', function()
    vim.cmd.wincmd('2>')
end, { desc = 'Resize window right' })
vim.keymap.set('n', '<C-A-j>', function()
    vim.cmd.wincmd('2+')
end, { desc = 'Resize window down' })
vim.keymap.set('n', '<C-A-k>', function()
    vim.cmd.wincmd('2-')
end, { desc = 'Resize window up' })
vim.keymap.set('n', '<C-c>', vim.cmd.close, { desc = 'Close window' })
vim.keymap.set('n', 'q', function()
    if vim.api.nvim_win_get_config(0).relative ~= '' then
        vim.cmd.close()
    end
end, { desc = 'Close floating window' })
vim.keymap.set('n', '<A-o>', function()
    vim.cmd.only()
    vim.cmd.normal('zv')
end, { desc = 'Close all other windows (make current only window)' })
vim.keymap.set('n', '<Leader>wp', function()
    vim.wo.winpinned = not vim.wo.winpinned
end, { desc = '[W]indow [p]in: toggle' })
vim.keymap.set('n', '<Leader>sp', vim.cmd.split, { desc = '[Sp]lit horizontally' })
vim.keymap.set('n', '<Leader>vs', vim.cmd.vsplit, { desc = '[V]ertical [s]plit' })
vim.keymap.set('n', '<C-x>', function()
    vim.cmd.wincmd('x')
    vim.cmd.normal('zz')
end, { desc = 'Swap window and center' })
vim.keymap.set('n', '<Leader>hv', function()
    vim.cmd.wincmd('H')
    vim.cmd.wincmd('x')
end, { desc = '[H]orizontal to [v]ertical split: move window left' })
vim.keymap.set('n', '<Leader>vh', function()
    vim.cmd.wincmd('K')
end, { desc = '[V]ertical to [h]orizontal split: move window top' })

-- Line navigation and editing
vim.keymap.set({ 'n', 'i', 'x' }, '<down>', '<nop>', { desc = 'Disable <down>' })
vim.keymap.set({ 'n', 'i', 'x' }, '<left>', '<nop>', { desc = 'Disable <left>' })
vim.keymap.set({ 'n', 'i', 'x' }, '<right>', '<nop>', { desc = 'Disable <right>' })
vim.keymap.set({ 'n', 'i', 'x' }, '<up>', '<nop>', { desc = 'Disable <up>' })
vim.keymap.set('n', '<A-0>', 'H', { desc = 'Go to first line on screen' })
vim.keymap.set('n', '<A-b>', 'L', { desc = 'Go to last line on screen' })
vim.keymap.set('n', '<A-m>', 'M', { desc = 'Go to middle line on screen' })
vim.keymap.set({ 'n', 'x' }, 'H', '^', { desc = 'Go to first non-blank' })
vim.keymap.set('n', 'L', '$', { desc = 'Go to end of line' })
vim.keymap.set('n', 'M', 'gM', { desc = 'Go to middle of line' })
vim.keymap.set('n', 'j', function()
    return vim.v.count == 0 and 'gj' or 'j'
end, { expr = true, desc = 'Down (display line unless counted)' })
vim.keymap.set('n', 'k', function()
    return vim.v.count == 0 and 'gk' or 'k'
end, { expr = true, desc = 'Up (display line unless counted)' })
vim.keymap.set(
    'n',
    '<Leader>oj',
    ']<Space>j',
    { remap = true, desc = '[O]pen line below and move with [j]' }
)
vim.keymap.set(
    'n',
    '<Leader>ok',
    '[<Space>k',
    { remap = true, desc = '[O]pen line above and move with [k]' }
)
vim.keymap.set('n', '<A-j>', function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local target = math.min(vim.api.nvim_buf_line_count(0), line + vim.v.count1)
    if target == line then
        return
    end
    vim.cmd.move(tostring(target))
    pcall(function()
        vim.cmd.normal({ args = { 'zO' }, bang = true, mods = { silent = true } })
    end)
end, { desc = 'Move line down' })
vim.keymap.set('n', '<A-k>', function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    if line == 1 then
        return
    end
    vim.cmd.move(tostring(math.max(0, line - vim.v.count1 - 1)))
    pcall(function()
        vim.cmd.normal({ args = { 'zO' }, bang = true, mods = { silent = true } })
    end)
end, { desc = 'Move line up' })
vim.keymap.set(
    'n',
    '<A-s>',
    'i<CR><ESC>^mwgk:silent! keeppatterns s/\\v +$//<CR>:noh<CR>`w',
    { desc = 'Split line' }
)
vim.keymap.set('n', 'J', function()
    return 'mz' .. vim.v.count1 .. 'J`z'
end, { expr = true, desc = 'Join lines (keep cursor)' })
vim.keymap.set('n', 'Q', 'gwap', { desc = 'Format paragraph' })
vim.keymap.set('n', '<A-u>', 'mzg~iw`z', { desc = 'Toggle case of word' })
vim.keymap.set({ 'n', 'x' }, '+', '<C-a>', { desc = 'Increment number' })
vim.keymap.set({ 'n', 'x' }, '-', '<C-x>', { desc = 'Decrement number' })

-- Yank and paste
vim.keymap.set('n', 'Y', 'y$', { desc = 'Yank to end of line' })
vim.keymap.set('n', 'yy', function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local remaining = vim.api.nvim_buf_line_count(0) - line + 1
    return 'mz0"' .. vim.v.register .. math.min(vim.v.count1, remaining) .. 'y$`z'
end, { expr = true, desc = 'Yank whole lines characterwise (keep cursor)' })
vim.keymap.set('n', '<Leader>yf', function()
    local path = vim.api.nvim_buf_get_name(0)
    vim.fn.setreg('+', path)
    vim.fn.setreg('*', path)
    vim.notify(('Yanked file: %s'):format(path), vim.log.levels.INFO)
end, { desc = '[Y]ank [f]ile path to clipboard' })
vim.keymap.set('n', '<Leader>yd', function()
    local dir = u.buffer_dir()
    vim.fn.setreg('+', dir)
    vim.fn.setreg('*', dir)
    vim.notify(('Yanked directory: %s'):format(dir), vim.log.levels.INFO)
end, { desc = '[Y]ank [d]irectory path to clipboard' })
vim.keymap.set(
    'n',
    '<Leader>pp',
    vim.cmd.put,
    { desc = '[P]ut ([p]aste) from default register below' }
)
vim.keymap.set('n', '<Leader>P', function()
    vim.cmd.put({ bang = true })
end, { desc = '[P]ut (paste) from default register above' })
vim.keymap.set('n', 'gp', '`[v`]', { desc = 'Visually select just-pasted text' })

-- Search, jumps and marks
vim.keymap.set(
    { 'n', 'x' },
    '/',
    '/\\v',
    { silent = false, remap = true, desc = 'Search (very magic)' }
)
vim.keymap.set(
    { 'n', 'x' },
    '?',
    '?\\v',
    { silent = false, remap = true, desc = 'Backward search (very magic)' }
)
vim.keymap.set('n', '<Leader><Space>', function()
    vim.cmd.nohlsearch()
    vim.fn.clearmatches()
end, { desc = '[Space]: clear search highlights and matches' })
vim.keymap.set('n', 'n', 'nzzzv', { desc = 'Next search match and center' })
vim.keymap.set('n', 'N', 'Nzzzv', { desc = 'Previous search match and center' })
vim.keymap.set('n', '*', function()
    -- Don't jump to first match with *
    local word = vim.fn.expand('<cword>')
    vim.fn.setreg('/', '\\V\\<' .. vim.fn.escape(word, '\\') .. '\\>')
    vim.o.hlsearch = true
end, { desc = 'Search word under cursor (keep position)' })
vim.keymap.set(
    'n',
    '#',
    '#``',
    { desc = 'Search backward for word under cursor (keep position)' }
)
vim.keymap.set(
    'n',
    '<Leader>sw',
    '/<><Left>',
    { silent = false, remap = true, desc = '[S]earch bounded [w]ord' }
)
vim.keymap.set('n', '<Leader>sr', function()
    vim.api.nvim_input(':%s/')
end, { desc = '[S]earch and [r]eplace' })
vim.keymap.set('n', '<C-o>', '<C-o>zvzz', { desc = 'Jump back and center' })
vim.keymap.set('n', '<C-y>', '<C-i>zvzz', { desc = 'Jump forward and center' })
vim.keymap.set('n', "'", '`', { desc = 'Jump to mark (backtick instead of quote)' })
vim.keymap.set('n', '<Leader>dm', function()
    vim.cmd.delmarks({ bang = true })
    vim.cmd.delmarks('A-Z0-9')
end, { desc = '[D]elete all [m]arks' })
vim.keymap.set('n', '[m', '[mzz', { desc = 'Previous mark and center' })
vim.keymap.set('n', ']m', ']mzz', { desc = 'Next mark and center' })
for i = 1, 6 do
    vim.keymap.set('n', '<Leader>h' .. i, function()
        vim.cmd.normal({ args = { 'mz"zyiw' }, bang = true })
        local mid = 86750 + i
        pcall(vim.fn.matchdelete, mid)
        local word = vim.fn.getreg('z')
        local pat = ([[\V\<%s\>]]):format(vim.fn.escape(word, '\\'))
        vim.fn.matchadd(('HlWord%s'):format(i), pat, 1, mid)
        vim.cmd.normal({ args = { '`z' }, bang = true })
    end, { desc = ('[H]ighlight word under cursor (slot [%d])'):format(i) })
end

-- Folds
vim.keymap.set('n', 'zm', 'zM', { desc = 'Close all folds' })
vim.keymap.set('n', 'zr', 'zR', { desc = 'Open all folds' })
vim.keymap.set('n', '<Leader>mf', function()
    vim.opt_local.foldmethod = 'marker'
    vim.cmd.normal('zv')
end, { desc = '[M]arker [f]olds: set method and open' })
vim.keymap.set(
    'n',
    '<Leader>zf',
    'zMzvzz',
    { desc = '[Z]oom [f]old: close all except current' }
)
vim.keymap.set('n', '<Leader>rz', function()
    if vim.wo.foldexpr ~= vim.treesitter.foldexpr then
        return
    end
    vim.opt_local.foldmethod = 'expr'
    vim.cmd.normal({ args = { 'zx' }, bang = true })
end, { desc = '[R]eset [z]-folds (Tree-sitter)' })
vim.keymap.set('n', 'l', function()
    -- Open fold from start
    local foldstart_linenr = vim.fn.foldclosed('.')
    if foldstart_linenr == -1 then
        vim.cmd.normal({ args = { vim.v.count1 .. 'l' }, bang = true })
        return
    end
    vim.cmd.normal({ args = { vim.v.count1 .. 'zo' }, bang = true })
    vim.api.nvim_win_set_cursor(0, { foldstart_linenr, 0 })
end, { desc = 'Open fold from start or move right' })

-- Diffs
vim.keymap.set('n', '<Leader>ds', function()
    local directory = u.buffer_dir()
    local win_id = vim.api.nvim_get_current_win()
    vim.ui.input({
        prompt = 'Input file for diffing: ',
        default = directory .. '/',
        completion = 'file',
    }, function(other_file)
        if not other_file or other_file == '' then
            return
        end
        other_file = vim.fs.abspath(other_file, { cwd = directory })
        local stat = vim.uv.fs_stat(other_file)
        if not stat or stat.type ~= 'file' then
            vim.notify(('File not found: %s'):format(other_file), vim.log.levels.ERROR)
            return
        end

        vim.api.nvim_set_current_win(win_id)
        local mods = u.should_vsplit() and { vertical = true } or nil
        vim.cmd.diffsplit({ args = { other_file }, mods = mods })
        vim.api.nvim_set_current_win(win_id)
        vim.cmd.normal('gg]h') -- move to first hunk
    end)
end, { desc = '[D]iff [s]tart with another file' })
vim.keymap.set('n', '<Leader>du', vim.cmd.diffupdate, { desc = '[D]iff [u]pdate' })
vim.keymap.set('n', '<Leader>de', function()
    vim.cmd.bdelete('#')
    vim.cmd.normal('zz')
end, { desc = '[D]iff [e]nd and recenter' })

-- Multicursor
vim.keymap.set({ 'n', 'x' }, '<Leader>ma', 'Q', {
    desc = '[M]ulticursor: [a]dd/remove cursor',
})
vim.keymap.set('n', '<Leader>mw', 'zq*', {
    desc = '[M]ulticursor: add at each [w]ord match',
})
vim.keymap.set('n', '<Leader>mt', 'q=', {
    desc = '[M]ulticursor: [t]oggle follow mode',
})
vim.keymap.set('n', '<Leader>mx', function()
    local ns = vim.api.nvim_create_namespace('nvim.multicursor')
    if #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { limit = 1 }) > 0 then
        vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)
    else
        vim.cmd.normal({ 'gQ', bang = true })
    end
end, { desc = '[M]ulticursor: e[x]it or restore' })

-- Misc
vim.keymap.set('n', '<Leader>mr', 'q', { desc = '[M]acro [r]ecording: start/stop' })
vim.keymap.set('n', '<Leader>mg', vim.cmd.messages, { desc = '[M]essa[g]e history' })
vim.keymap.set(
    'n',
    '<Leader>mm',
    'g<',
    { remap = true, desc = '[M]ore [m]essages: show last' }
)
vim.keymap.set('n', '<Leader>mc', function()
    vim.api.nvim_echo({ { '' } }, false)
end, { desc = '[M]essage [c]lear' })
vim.keymap.set('n', '<Leader>C', function()
    local enable = vim.wo.scrolloff ~= 999
    vim.wo.scrolloff = enable and 999 or -1
    vim.wo.scrolloffpad = enable and 1 or -1
end, { desc = '[C]entered scrolling: toggle' })
vim.keymap.set('n', '<Leader>ic', function()
    vim.opt_local.list = not vim.opt_local.list:get()
end, { desc = '[I]nvisible [c]haracters: toggle listchars' })
vim.keymap.set('n', '<Leader>sa', function()
    vim.cmd.sort('i')
end, { desc = '[S]ort [a]lphabetically (case-insensitive)' })
vim.keymap.set('n', '<Leader>sc', function()
    vim.opt_local.spell = not vim.opt_local.spell:get()
end, { desc = '[S]pell [c]hecking: toggle' })
vim.keymap.set('n', '<Leader>lp', function()
    vim.api.nvim_input(':lua vim.print(')
end, { desc = '[L]ua [p]rint: insert `:lua vim.print(`' })
vim.keymap.set(
    'n',
    '<Leader>lr',
    ':=',
    { silent = false, desc = '[L]ua [r]un: open expression command-line' }
)
vim.keymap.set(
    'n',
    '<Leader>ci',
    vim.cmd.Inspect,
    { desc = '[C]olor [i]nspect: syntax and extmarks at cursor' }
)
vim.keymap.set('x', '<Leader>ci', ':Inspect<CR>', {
    desc = '[C]olor [i]nspect: syntax and extmarks in selected lines',
})
vim.keymap.set('n', '<Leader>cw', function()
    vim.print(('Words: %d'):format(vim.fn.wordcount().words))
end, { desc = '[C]ount [w]ords' })

-- Commenting
vim.keymap.set(
    'n',
    '<Leader>cc',
    'gcc',
    { remap = true, desc = '[C]omment [c]urrent line' }
)
vim.keymap.set(
    'n',
    '<Leader>cu',
    'gcc',
    { remap = true, desc = '[C]omment: [u]ncomment line' }
)
vim.keymap.set(
    'x',
    '<Leader>cc',
    'gc',
    { remap = true, desc = '[C]omment [c]urrent selection' }
)
vim.keymap.set(
    'x',
    '<Leader>cu',
    'gc',
    { remap = true, desc = '[C]omment: [u]ncomment selection' }
)

-- Bookmarks
local git_repos = vim.fs.joinpath(vim.env.HOME, 'git-repos')
local private_notes = vim.fs.joinpath(git_repos, 'private', 'notes')
vim.keymap.set('n', '<Leader>ev', function()
    vim.cmd.edit(vim.env.MYVIMRC)
end, { desc = '[E]dit N[v]im init.lua (MYVIMRC)' })
vim.keymap.set('n', '<Leader>em', function()
    vim.cmd.edit(vim.fs.joinpath(vim.env.DOTVIM, 'minimal.lua'))
end, { desc = '[E]dit [m]inimal.lua' })
vim.keymap.set('n', '<Leader>ew', function()
    vim.cmd.edit(vim.fs.joinpath(vim.env.DOTVIM, 'spell', 'custom-dictionary.utf-8.add'))
end, { desc = '[E]dit custom [w]ords dictionary' })
vim.keymap.set('n', '<Leader>etm', function()
    vim.cmd.edit(vim.fs.joinpath(private_notes, 'mutt', 'todos_mutt.md'))
end, { desc = '[E]dit [t]odos: [m]utt' })
vim.keymap.set('n', '<Leader>ets', function()
    vim.cmd.edit(vim.fs.joinpath(private_notes, 'programming', 'todos_coding_setup.md'))
end, { desc = '[E]dit [t]odos: [s]etup' })
vim.keymap.set('n', '<Leader>eb', function()
    vim.cmd.edit(vim.fs.joinpath(vim.env.HOME, '.config', 'fish', 'config.fish'))
end, { desc = '[E]dit [b]ashrc replacement (Fish)' })
vim.keymap.set('n', '<Leader>eh', function()
    vim.cmd.edit(
        vim.fs.joinpath(git_repos, 'private', 'dotfiles', 'hypr', 'hyprland.lua')
    )
end, { desc = '[E]dit [h]yprland config' })

-- Quick edit
vim.keymap.set('n', '<Leader>dd', function()
    local dir = vim.fs.joinpath(vim.env.HOME, 'Desktop')
    vim.api.nvim_input((':e %s/'):format(dir))
end, { desc = '[D]esktop [d]irectory: edit file' })
vim.keymap.set('n', '<Leader>bs', function()
    local dir = u.buffer_dir()
    vim.api.nvim_input((':e %s/scratch/'):format(vim.fn.fnameescape(dir)))
end, { desc = '[B]uffer [s]cratch directory: edit file' })

-- Links & files
vim.keymap.set(
    { 'n', 'x' },
    '<Leader>ol',
    'gx',
    { remap = true, desc = '[O]pen [l]ink under cursor' }
)
vim.keymap.set('n', 'gf', function()
    local mods = u.should_vsplit() and { vertical = true } or nil
    vim.cmd.wincmd({ args = { 'f' }, mods = mods })
end, { desc = 'Go to file under cursor (vertical if wide)' })
vim.keymap.set('n', '<Leader>fm', function()
    vim.system({
        'tmux',
        'split-window',
        '-l',
        '20',
        '-c',
        vim.uv.cwd(),
        'fish',
        '-ic',
        'yazi',
    })
end, { desc = '[F]ile [m]anager: open Yazi in tmux split' })

-- Quickfix and Location
vim.keymap.set('n', '<Leader>qf', vim.cmd.copen, { desc = '[Q]uick[f]ix list: open' })
vim.keymap.set('n', '<Leader>qc', vim.cmd.cclose, { desc = '[Q]uickfix list: [c]lose' })
vim.keymap.set('n', ']q', function()
    pcall(vim.cmd.cnext)
end, { desc = 'Next quickfix entry' })
vim.keymap.set('n', '[q', function()
    pcall(vim.cmd.cprevious)
end, { desc = 'Previous quickfix entry' })
vim.keymap.set('n', ']Q', vim.cmd.clast, { desc = 'Last quickfix entry' })
vim.keymap.set('n', '[Q', vim.cmd.cfirst, { desc = 'First quickfix entry' })
vim.keymap.set('n', '<Leader>qr', function()
    vim.api.nvim_input(':cdo %s/')
end, { desc = '[Q]uickfix [r]eplace (via :cdo)' })
vim.keymap.set('n', '<Leader>ll', vim.cmd.lopen, { desc = '[L]ocation [l]ist: open' })
vim.keymap.set('n', '<Leader>lc', vim.cmd.lclose, { desc = '[L]ocation list: [c]lose' })
vim.keymap.set('n', '<Leader>lC', function()
    local current_win = vim.api.nvim_get_current_win()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local bufnr = vim.api.nvim_win_get_buf(win)
        local buftype = vim.api.nvim_get_option_value('buftype', { buf = bufnr })
        if buftype == 'quickfix' then
            vim.api.nvim_win_call(win, function()
                vim.cmd.lclose({ mods = { noautocmd = true } })
            end)
        end
    end
    if vim.api.nvim_win_is_valid(current_win) then
        vim.api.nvim_set_current_win(current_win)
    end
end, { desc = '[L]ocation lists: [C]lose all' })
vim.keymap.set('n', ']l', function()
    pcall(vim.cmd.lnext)
end, { desc = 'Next location list entry' })
vim.keymap.set('n', '[l', function()
    pcall(vim.cmd.lprevious)
end, { desc = 'Previous location list entry' })
vim.keymap.set('n', ']L', vim.cmd.llast, { desc = 'Last location list entry' })
vim.keymap.set('n', '[L', vim.cmd.lfirst, { desc = 'First location list entry' })

-- Insert mode
vim.keymap.set('i', 'jj', '<Esc>', { desc = 'Exit insert mode (jj)' })
vim.keymap.set('i', '<A-b>', '<C-o>b', { desc = 'Move back a word' })
vim.keymap.set('i', '<A-f>', '<C-o>w', { desc = 'Move forward a word' })
vim.keymap.set('i', '<C-a>', '<C-o>^', { desc = 'Move to first non-blank' })
vim.keymap.set('i', '<C-e>', function()
    return vim.fn.pumvisible() == 1 and '<C-e>' or '<C-o>$'
end, { expr = true, desc = 'Move to end of line (or close popup)' })
vim.keymap.set('i', '<C-h>', '<C-o>h', { desc = 'Move left' })
vim.keymap.set('i', '<C-l>', '<C-o>l', { desc = 'Move right' })
vim.keymap.set('i', '<A-p>', '<C-R>+', { desc = 'Paste from system clipboard (+)' })

-- Visual mode
vim.keymap.set('n', 'vv', '^vg_', { desc = 'Visually select line (no indent)' })
vim.keymap.set('x', '<', '<gv', { desc = 'Indent left and reselect' })
vim.keymap.set('x', '>', '>gv', { desc = 'Indent right and reselect' })
vim.keymap.set('x', '<A-j>', function()
    local last = math.max(vim.fn.line('v'), vim.fn.line('.'))
    local target = math.min(vim.api.nvim_buf_line_count(0), last + vim.v.count1)
    return target == last and '<Ignore>' or ":<C-u>'<,'>move " .. target .. '<CR>gv'
end, { expr = true, desc = 'Move selection down' })
vim.keymap.set('x', '<A-k>', function()
    local first = math.min(vim.fn.line('v'), vim.fn.line('.'))
    local target = math.max(0, first - vim.v.count1 - 1)
    return first == 1 and '<Ignore>' or ":<C-u>'<,'>move " .. target .. '<CR>gv'
end, { expr = true, desc = 'Move selection up' })
vim.keymap.set(
    'x',
    '<ESC>',
    '"+ygv<C-c>',
    { desc = 'Yank selection upon exiting visual mode' }
)
vim.keymap.set(
    'x',
    '<Leader>sa',
    ':sort i<CR>',
    { desc = '[S]ort [a]lphabetically (case-insensitive)' }
)
vim.keymap.set(
    'x',
    '<Leader>sr',
    ':s/',
    { silent = false, desc = '[S]earch and [r]eplace in selection' }
)
vim.keymap.set('x', 'G', 'G$', { desc = 'Go to end of selection' })
vim.keymap.set('x', 'L', 'g_', { desc = 'Go to last non-blank in selection' })
vim.keymap.set('x', 'Q', 'gq', { desc = 'Format selection' })
vim.keymap.set('x', '.', ':normal .<CR>', { desc = 'Repeat last change in selection' })
for _, key in ipairs({ '*', '#' }) do
    local search_selection = vim.fn.maparg(key, 'x', false, true).callback
    vim.keymap.set('x', key, function()
        search_selection()
        vim.o.hlsearch = true
        return '<Esc>'
    end, {
        expr = true,
        desc = 'Search selection ' .. (key == '*' and 'forward' or 'backward'),
    })
end

-- Command mode
vim.keymap.set('n', ';', ':', { silent = false, desc = 'Enter command-line mode' })
vim.keymap.set('c', '<A-b>', '<S-Left>', { desc = 'Move cursor left by word' })
vim.keymap.set('c', '<A-f>', '<S-Right>', { desc = 'Move cursor right by word' })
vim.keymap.set('c', '<C-a>', '<home>', { desc = 'Move to start of line' })
vim.keymap.set('c', '<C-e>', '<end>', { remap = true, desc = 'Move to end of line' })
vim.keymap.set('c', '<C-h>', '<left>', { desc = 'Move cursor left' })
vim.keymap.set('c', '<C-l>', '<right>', { desc = 'Move cursor right' })
vim.keymap.set(
    'c',
    '<C-x>',
    '<C-U>',
    { silent = false, desc = 'Delete to start of line' }
)
vim.keymap.set('c', '<A-x>', '<C-W>', { silent = false, desc = 'Delete previous word' })
vim.keymap.set(
    'c',
    '<A-p>',
    '<C-R>+',
    { silent = false, desc = 'Paste from system clipboard (+)' }
)
vim.keymap.set('c', '%%', function()
    if vim.fn.getcmdtype() == ':' then
        return u.buffer_dir() .. '/'
    else
        return '%%'
    end
end, { expr = true, silent = false, desc = 'Expand to buffer directory' })

-- Terminal mode
local terminal_escape = '<C-\\><C-n>' -- enter normal mode from terminal
vim.keymap.set('t', 'kj', terminal_escape, { desc = 'Exit terminal mode (kj)' })
vim.keymap.set(
    't',
    '<C-A-n>',
    ('%s:bn<CR>'):format(terminal_escape),
    { desc = 'Next buffer from terminal' }
)
vim.keymap.set(
    't',
    '<C-A-p>',
    ('%s:bp<CR>'):format(terminal_escape),
    { desc = 'Previous buffer from terminal' }
)
vim.keymap.set(
    't',
    '<C-h>',
    ('%s<C-W>h'):format(terminal_escape),
    { desc = 'Move to left window from terminal' }
)
vim.keymap.set(
    't',
    '<C-j>',
    ('%s<C-W>j'):format(terminal_escape),
    { desc = 'Move to below window from terminal' }
)
vim.keymap.set(
    't',
    '<C-k>',
    ('%s<C-W>k'):format(terminal_escape),
    { desc = 'Move to above window from terminal' }
)
vim.keymap.set(
    't',
    '<C-l>',
    ('%s<C-W>l'):format(terminal_escape),
    { desc = 'Move to right window from terminal' }
)
vim.keymap.set(
    't',
    '<C-[>',
    terminal_escape .. '[[f l',
    { remap = true, desc = 'Move to previous terminal prompt' }
)

-- Key disabling
-- We use f10 for recording dictation with voice control software, so we disable it in
-- insert mode to avoid inserting `<F10>` and make it switch to insert mode in normal mode
vim.keymap.set('i', '<F10>', '<nop>', { desc = 'Disable F10 in insert mode' })
vim.keymap.set('n', '<F10>', 'i', { desc = 'Enter insert mode (F10)' })
