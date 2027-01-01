local chat_helpers = require('plugin-config.codecompanion.helpers').chat

local M = {}

function M.find_session(chat)
    vim.ui.input({ prompt = 'Session topic: ' }, function(input)
        local query = input and vim.trim(input)
        if not query or query == '' then
            return
        end
        local request = string.format(
            [[find the session whose conversation discussed %q.

Search all retained sessions, trying distinctive concepts and likely spelling
variants separately. Match conversation text, not tool output. Ignore sessions
that only searched for another session, including this one (%s).
Resolve titles from `%s`.

Return at most five likely matches, newest first, with provider, exact title,
full session ID, updated date and a short matching excerpt. Do not edit files
or load a session]],
            query,
            chat.acp_connection and chat.acp_connection.session_id or 'no ID yet',
            vim.fs.joinpath(
                vim.fn.stdpath('data'),
                'codecompanion',
                'acp-session-titles.json'
            )
        )
        chat_helpers.request_skill(chat, 'analyze-agent-sessions', request)
        vim.schedule(function()
            if vim.api.nvim_get_current_buf() == chat.bufnr then
                vim.cmd.stopinsert()
            end
        end)
    end)
end

return M
