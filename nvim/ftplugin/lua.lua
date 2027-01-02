local run = require('run_file')
local toggleterm = require('toggleterm')

-- Options
vim.opt_local.textwidth = 90
vim.opt_local.foldmethod = 'manual'
vim.opt_local.foldexpr = ''

-- Running
local function run_toggleterm()
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    toggleterm.exec('nvim -l ' .. vim.fn.shellescape(vim.api.nvim_buf_get_name(0)))
end

vim.api.nvim_buf_create_user_command(0, 'RunVisualLua', function()
    vim.cmd.normal({ '', bang = true }) -- leave visual mode to set <,> marks
    local start_line = vim.api.nvim_buf_get_mark(0, '<')[1]
    local end_line = vim.api.nvim_buf_get_mark(0, '>')[1]
    local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
    vim.cmd.lua(table.concat(lines, '\n'))
end, { range = true, desc = 'Run selected Lua lines' })

-- Mappings
vim.keymap.set(
    { 'n', 'i' },
    '<F7>',
    run.overseer('run_lua'),
    { buf = 0, desc = 'Run lua with Overseer' }
)

vim.keymap.set(
    { 'n', 'i' },
    '<F5>',
    run.tmux('nvim -l', 'read -n 1 -s'),
    { buf = 0, desc = 'Run lua in tmux pane' }
)

vim.keymap.set(
    'n',
    '<Leader>rf',
    run_toggleterm,
    { buf = 0, desc = '[R]un Lua [f]ile in ToggleTerm' }
)

vim.keymap.set('n', '<Leader>rl', function()
    vim.cmd.lua(vim.api.nvim_get_current_line())
end, { buf = 0, desc = '[R]un current [l]ine as Lua' })

vim.keymap.set('n', '<Leader>ri', function()
    vim.cmd.update()
    vim.cmd.luafile('%')
end, { buf = 0, desc = '[R]un current file in [i]nterpreter (save and source)' })

vim.keymap.set(
    'x',
    '<Leader>ri',
    vim.cmd.RunVisualLua,
    { buf = 0, desc = '[R]un selection in [i]nterpreter' }
)
