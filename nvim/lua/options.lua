local u = require('utils')

-- Helpers
local function custom_foldtext()
    local bufnr = vim.api.nvim_get_current_buf()
    local foldstart = vim.v.foldstart
    local line = vim.api.nvim_buf_get_lines(bufnr, foldstart - 1, foldstart, false)[1]
        or ''
    local marker = vim.split(vim.wo.foldmarker, ',', { plain = true })[1]
    return vim.trim((line:gsub(vim.pesc(marker) .. '%d*', '')))
end

-- Core options
vim.g.editorconfig = false
vim.opt.autowrite = true
vim.opt.clipboard = 'unnamedplus'
vim.opt.cmdwinheight = 4
vim.opt.confirm = true
vim.opt.diffopt = {
    'internal',
    'filler',
    'closeoff',
    'indent-heuristic',
    'algorithm:histogram',
    'inline:char',
    'linematch:60',
}
vim.opt.foldlevelstart = 0
vim.opt.foldopen:append({ 'insert', 'jump' })
vim.opt.foldtext = custom_foldtext
vim.opt.iskeyword:append(':')
vim.opt.lazyredraw = false
vim.opt.modeline = false
vim.opt.shortmess = 'aoOtTIcCF'
vim.opt.timeoutlen = 550
vim.opt.title = true
vim.opt.ttimeoutlen = 0
vim.opt.updatetime = 500
vim.opt.visualbell = true

require('vim._core.ui2').enable({}) -- experimental new TUI message grid

vim.api.nvim_create_autocmd('BufWritePre', {
    desc = 'Create parent directory before writing file',
    group = vim.api.nvim_create_augroup('create_dir_before_write', { clear = true }),
    callback = function(args)
        if not args.file:match('^[%w+.-]+://') then
            u.mk_non_dir(vim.fs.dirname(vim.fs.abspath(args.file)))
        end
    end,
})
vim.api.nvim_create_autocmd('FocusLost', {
    desc = 'Save writable files when Neovim loses focus',
    group = vim.api.nvim_create_augroup('focus_lost', { clear = true }),
    callback = function()
        for _, buf in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
            local bo = vim.bo[buf.bufnr]
            if buf.name ~= '' and bo.buftype == '' and not bo.readonly then
                vim.api.nvim_buf_call(buf.bufnr, function()
                    local ok, err = pcall(vim.cmd.update, { mods = { silent = true } })
                    if not ok then
                        vim.notify(
                            'Could not save ' .. buf.name .. ': ' .. err,
                            vim.log.levels.WARN
                        )
                    end
                end)
            end
        end
    end,
})

-- UI
vim.opt.completeopt = { 'menu', 'menuone', 'noselect' }
vim.opt.cursorline = true
vim.opt.fillchars = {
    eob = ' ',
    fold = ' ',
    foldclose = '',
    foldopen = '',
    foldsep = ' ',
}
vim.opt.mouse = 'a'
vim.opt.number = true
vim.opt.pumblend = 6
vim.opt.pumborder = 'rounded'
vim.opt.pumheight = 15
vim.opt.relativenumber = true
vim.opt.scrolloff = 3
vim.opt.showmode = false
vim.opt.smoothscroll = true
vim.opt.splitbelow = true
vim.opt.splitkeep = 'cursor'
vim.opt.splitright = true
vim.opt.startofline = true
vim.opt.virtualedit = { 'block', 'onemore' }
vim.opt.winblend = 6
vim.opt.winborder = 'rounded'

vim.api.nvim_create_autocmd('VimResized', {
    desc = 'Equalize all window splits when the Neovim window is resized',
    group = vim.api.nvim_create_augroup('vim_resized', { clear = true }),
    callback = function()
        vim.cmd.wincmd('=')
    end,
})
local cline_acg = vim.api.nvim_create_augroup('cline', { clear = true })
vim.api.nvim_create_autocmd('WinLeave', {
    desc = 'Hide cursorline and save last window id on leaving window',
    group = cline_acg,
    callback = function()
        vim.opt_local.cursorline = false
        _G.LastWinId = vim.api.nvim_get_current_win()
    end,
})
vim.api.nvim_create_autocmd({ 'VimEnter', 'WinEnter', 'BufWinEnter' }, {
    desc = 'Show cursorline in the active window',
    group = cline_acg,
    callback = function()
        vim.opt_local.cursorline = true
    end,
})

-- Status column
vim.opt.foldcolumn = 'auto'
vim.opt.signcolumn = 'number'
local statuscolumn = require('statuscol')
vim.o.statuscolumn = statuscolumn

vim.api.nvim_create_autocmd({ 'BufWinEnter', 'FileType' }, {
    desc = 'Set status column for the current window',
    group = vim.api.nvim_create_augroup('statuscolumn', { clear = true }),
    callback = function()
        local hide_column = vim.bo.buftype == 'terminal'
            or vim.bo.filetype == 'NvimTree'
            or vim.api.nvim_win_get_config(0).relative ~= ''
        vim.opt_local.statuscolumn = hide_column and '' or statuscolumn
    end,
})

-- Backups, sessions, undo, shada
vim.opt.backup = true
vim.opt.backupdir = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'backup') .. '//'
vim.opt.directory = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'swap') .. '//'
vim.opt.sessionoptions:remove('tabpages')
vim.opt.sessionoptions:append({ 'winpos', 'resize' })
vim.opt.shada = [[!,'150,<50,s10,h,r/tmp/]]
vim.opt.shadafile = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'shada', 'main.shada')
vim.opt.undodir = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'undo') .. '//'
vim.opt.undofile = true
vim.opt.viewdir = vim.fs.joinpath(vim.env.CACHE, 'tmp', 'view') .. '//'
vim.opt.viewoptions:remove('curdir')

local session_acg = vim.api.nvim_create_augroup('session', { clear = true })
vim.api.nvim_create_autocmd('VimLeavePre', {
    desc = 'Save session on exit if UI is attached',
    group = session_acg,
    callback = function()
        if #vim.api.nvim_list_uis() > 0 then
            vim.cmd.mksession({ args = { u.vim_session_file() }, bang = true })
        end
    end,
})
local session_patterns = { '*.*', 'config' }
vim.api.nvim_create_autocmd('BufWinLeave', {
    desc = 'Save view when leaving buffer window',
    group = session_acg,
    pattern = session_patterns,
    callback = function(args)
        if vim.bo[args.buf].buftype == '' and not vim.wo.previewwindow then
            vim.api.nvim_buf_call(args.buf, function()
                vim.cmd.mkview()
            end)
        end
    end,
})
vim.api.nvim_create_autocmd('BufWinEnter', {
    desc = 'Restore view when entering buffer window',
    group = session_acg,
    pattern = session_patterns,
    callback = function(args)
        if vim.bo[args.buf].buftype == '' and not vim.wo.previewwindow then
            vim.api.nvim_buf_call(args.buf, function()
                pcall(vim.cmd.loadview)
            end)
        end
    end,
})

-- Search, matching, substitution, yanking
vim.opt.gdefault = true
vim.opt.hlsearch = true
vim.opt.ignorecase = true
vim.opt.matchtime = 1
vim.opt.showmatch = true
vim.opt.smartcase = true
if vim.fn.executable('rg') == 1 then
    vim.opt.grepprg = 'rg --smart-case --vimgrep --no-heading'
    vim.opt.grepformat = { '%f:%l:%c:%m', '%f:%l:%m' }
end
vim.api.nvim_create_autocmd('TextYankPost', {
    desc = 'Briefly highlight yanked text',
    group = vim.api.nvim_create_augroup('highlight_yank', { clear = true }),
    callback = function()
        vim.hl.hl_op({ higroup = 'Visual', timeout = 300 })
    end,
})

-- Editing, tabs, indent
vim.opt.autoindent = true
vim.opt.breakindent = true
vim.opt.colorcolumn = { '+1' }
vim.opt.expandtab = true
vim.opt.formatoptions = 'jcql'
vim.opt.linebreak = true
vim.opt.listchars = {
    eol = '¬',
    extends = '»',
    nbsp = '␣',
    precedes = '«',
    tab = '▸ ',
    trail = '•',
}
vim.opt.shiftround = true
vim.opt.shiftwidth = 4
vim.opt.softtabstop = 4
vim.opt.tabstop = 4
vim.opt.textwidth = 80
vim.opt.whichwrap = vim.o.whichwrap .. ',<,>,h,l,[,]'
vim.opt.wrap = true

-- Wildmenu
vim.opt.wildignore = {
    '*.dat',
    '*.o',
    '*.obj',
    '*.out',
    '*.swp',
    '*.toc',
    '*.zip',
    '*~',
}
vim.opt.wildignorecase = true
vim.opt.wildmode = { 'longest:full', 'full' }

-- Spelling
vim.opt.spellfile =
    vim.fs.joinpath(vim.env.DOTVIM, 'spell', 'custom-dictionary.utf-8.add')
vim.opt.spelllang = { 'en', 'es' }

-- Filetype detection
vim.filetype.add({
    filename = {
        ['fdignore'] = 'gitignore',
        ['gitconfig'] = 'gitconfig',
        ['gitignore'] = 'gitignore',
        ['luacheckrc'] = 'lua',
        ['matplotlibrc'] = 'confini',
        ['pdbrc'] = 'python',
        ['ripgreprc'] = 'confini',
        ['sqlfluff'] = 'toml',
    },
    pattern = {
        ['.*/%.github/workflows/.*%.ya?ml'] = 'ghaction',
        ['.*fish/themes/.*%.theme'] = 'fish',
        ['.*imv/config'] = 'confini',
        ['.*mako/config'] = 'confini',
        ['.*onedrive/config'] = 'confini',
        ['.*pgcli/config'] = 'dosini',
        ['.*ssh/config'] = 'sshconfig',
    },
})

-- Filetype-specific options
local ft_options = vim.api.nvim_create_augroup('FtOptions', { clear = true })
local function set_ft_option(ft, vim_cmd)
    vim.api.nvim_create_autocmd('FileType', {
        desc = ('Set filetype-specific options: %s'):format(vim.inspect(ft)),
        pattern = ft,
        group = ft_options,
        command = vim_cmd,
    })
end
set_ft_option({ 'crontab' }, 'setlocal nobackup nowritebackup')
set_ft_option({ 'html' }, 'setlocal shiftwidth=2 tabstop=2 softtabstop=2')
set_ft_option({ 'sh' }, 'setlocal foldmethod=marker')
set_ft_option({ 'text' }, 'setlocal shiftwidth=2 tabstop=2 softtabstop=2 spell')
set_ft_option({ 'vim' }, 'setlocal foldmethod=marker formatoptions-=ro')
---- Python
_G.PyVenv = { active_venv = {} } -- if set inside ftplugin file it will be reset
vim.api.nvim_create_autocmd('BufEnter', {
    desc = 'Switch Python environments when entering a file',
    group = vim.api.nvim_create_augroup('auto_venv', { clear = true }),
    callback = function(args)
        -- ToggleTerm enters an unlisted buffer before spawning the project shell
        if vim.bo.buftype ~= '' or not vim.bo.buflisted then
            return
        end
        local fname = vim.api.nvim_buf_get_name(args.buf)
        if
            vim.bo.filetype == 'python'
            and vim.endswith(fname, '.py')
            and not fname:find('/.git/', 1, true)
            and not vim.startswith(fname, 'copilot')
        then
            _G.PyVenv.activate()
        elseif _G.PyVenv.active_venv.path then
            _G.PyVenv.deactivate()
        end
    end,
})
