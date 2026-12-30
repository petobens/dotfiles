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

-- Simulated requests must not snapshot the repository's review baseline
require('codecompanion').setup({
    interactions = {
        code_review = { enabled = false },
        chat = { roles = { llm = require('plugin-config.codecompanion.ui').llm_role } },
    },
})
dofile('tests/codecompanion/open_chats.lua')
dofile('tests/codecompanion/worktrees.lua')
dofile('tests/codecompanion/review.lua')
print('CodeCompanion tests passed')
