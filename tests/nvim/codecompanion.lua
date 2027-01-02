-- Never switch to a real agent pane during navigation tests
vim.env.TMUX = nil
vim.opt.runtimepath:prepend(vim.uv.cwd() .. '/nvim')
local site = vim.fn.stdpath('data') .. '/site'
vim.opt.runtimepath:append(site)
for _, plugin in ipairs({
    'codecompanion.nvim',
    'plenary.nvim',
    'telescope.nvim',
    'vim-fugitive',
    'nvim-web-devicons',
}) do
    vim.opt.runtimepath:append(site .. '/pack/core/opt/' .. plugin)
end

vim.cmd.runtime('plugin/fugitive.vim')
require('telescope').setup({ defaults = { history = false } })

local ui = require('plugin-config.codecompanion.ui')
-- Simulated requests must not snapshot the repository's review baseline
require('codecompanion').setup({
    display = { chat = ui.chat_display() },
    interactions = {
        code_review = { enabled = false },
        chat = { roles = { llm = ui.llm_role } },
    },
})
dofile('tests/nvim/codecompanion/open_chats.lua')
dofile('tests/nvim/codecompanion/worktrees.lua')
dofile('tests/nvim/codecompanion/acp_sessions.lua')
require('plugin-config.codecompanion.helpers').usage.refresh = function() end
ui.setup()
dofile('tests/nvim/codecompanion/chat.lua')
dofile('tests/nvim/codecompanion/tmux.lua')
dofile('tests/nvim/codecompanion/review.lua')
print('CodeCompanion tests passed')
