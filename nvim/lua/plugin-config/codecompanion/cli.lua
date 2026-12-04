local codecompanion = require('codecompanion')
local u = require('utils')

local M = {}

-- Helpers
local function explain_selection_with_cli()
    codecompanion.cli('Can you explain this code?', {
        focus = false,
        submit = true,
    })
    vim.schedule(function()
        vim.api.nvim_input(vim.keycode('<Esc>'))
    end)
end

local function setup_codecompanion_cli_mappings(args)
    -- FileType runs before the CLI starts, so the process inherits the token
    if not vim.env.GITHUB_TOKEN or vim.env.GITHUB_TOKEN == '' then
        local token, err = u.resolve_pass('git/github/petobens/api-key')
        if token then
            vim.env.GITHUB_TOKEN = token
        else
            vim.notify(err, vim.log.levels.WARN)
        end
    end

    vim.keymap.set('t', '<C-c>', function()
        vim.api.nvim_feedkeys(vim.keycode('<C-\\><C-n>'), 'n', false)
        vim.schedule(function()
            codecompanion.toggle_cli()
        end)
    end, {
        buf = args.buf,
        desc = 'Hide CodeCompanion CLI',
    })
end

local function setup_codecompanion_cli_input_mappings(args)
    vim.keymap.set({ 'n', 'i' }, '<C-o>', function()
        if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
            vim.cmd.stopinsert()
        end
        vim.cmd.write({ bang = true })
    end, {
        buf = args.buf,
        desc = 'Write CodeCompanion CLI prompt',
    })
end

-- Config
function M.build()
    return {
        agent = 'codex',
        agents = {
            codex = { cmd = 'codex', resume_args = { 'resume', '--last' } },
            claude_code = { cmd = 'claude', resume_args = { '--continue' } },
        },
    }
end

-- Mappings
function M.setup_mappings(group)
    -- Global
    vim.keymap.set('n', '<Leader>ct', function()
        codecompanion.toggle_cli()
    end, {
        desc = '[C]odeCompanion [t]erminal CLI: toggle',
    })

    vim.keymap.set('n', '<Leader>ck', function()
        vim.cmd.CodeCompanionCLI({ 'Ask' })
    end, {
        desc = '[C]odeCompanion: as[k] in CLI',
    })

    vim.keymap.set('x', '<Leader>et', explain_selection_with_cli, {
        desc = '[E]xplain selection in [t]erminal CLI',
    })

    -- Autocmds
    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'codecompanion_cli',
        desc = 'CodeCompanion CLI mappings',
        callback = setup_codecompanion_cli_mappings,
    })

    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'codecompanion_input',
        desc = 'CodeCompanion CLI input mappings',
        callback = setup_codecompanion_cli_input_mappings,
    })
end

return M
