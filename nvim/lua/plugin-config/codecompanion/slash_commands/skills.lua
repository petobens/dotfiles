local skills_picker = require('plugin-config.codecompanion.pickers.skills')

local M = {}

function M.skills(chat)
    skills_picker.browse(function(skill)
        local win = vim.fn.bufwinid(chat.bufnr)
        if win == -1 or not vim.bo[chat.bufnr].modifiable then
            return vim.notify('Chat is hidden or read-only', vim.log.levels.WARN)
        end
        vim.api.nvim_set_current_win(win)
        vim.api.nvim_put({ skill.name }, 'c', true, true)
    end)
end

return M
