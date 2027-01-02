local run = require('run_file')
local toggleterm = require('toggleterm')

-- Options
vim.opt_local.textwidth = 90

-- Running
local function run_toggleterm()
    vim.cmd.update({ mods = { silent = true, noautocmd = true } })
    toggleterm.exec('bash ' .. vim.fn.shellescape(vim.api.nvim_buf_get_name(0)))
end

-- Mappings
vim.keymap.set(
    { 'n', 'i' },
    '<F7>',
    run.overseer('run_sh'),
    { buf = 0, desc = 'Run shell script with Overseer' }
)

vim.keymap.set(
    { 'n', 'i' },
    '<F5>',
    run.tmux('bash', 'read -n 1 -s'),
    { buf = 0, desc = 'Run shell script in new tmux window' }
)

vim.keymap.set(
    'n',
    '<Leader>rf',
    run_toggleterm,
    { buf = 0, desc = '[R]un shell [f]ile in ToggleTerm' }
)

vim.keymap.set(
    'n',
    '<Leader>ri',
    run_toggleterm,
    { buf = 0, desc = '[R]un shell script in [i]nterpreter (ToggleTerm)' }
)
