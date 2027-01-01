local adapters = require('plugin-config.codecompanion.adapters')
local native = require('codecompanion.interactions.background.builtin.chat_make_title')
local utils = require('codecompanion.utils')

local M = {}

local REFRESH_EVERY_N_TURNS = 3

-- Mirror upstream: request a JSON title so native.on_done decodes a field
-- instead of dumping the raw model reply as the title
local TITLE_SCHEMA = {
    name = 'title',
    schema = {
        type = 'object',
        properties = {
            title = {
                type = 'string',
                description = 'A specific title of 8 words or fewer capturing the chat',
            },
        },
        required = { 'title' },
        additionalProperties = false,
    },
    strict = true,
}

function M.request(background, chat)
    local cycle = chat.cycle or 1
    local completed_turns = cycle - 1
    -- A cancelled unlock at startup should not prompt again after a reply
    if chat._title_pinned or not adapters.cached_openai_key() then
        return
    end
    -- Clearing a chat restarts the cycle count and invalidates earlier requests
    local state = chat._title_refresh or {}
    chat._title_refresh = state
    if state.pending and state.pending >= cycle then
        return
    end

    -- A restored chat can be ready before ACP has replayed its messages
    local transcript = native.format_messages(chat.messages)
    if vim.trim(transcript) == '' then
        return
    end

    if state.baseline == nil then
        -- Keep a restored session's title; replace titles pushed during a live
        -- ACP chat with one generated from the real conversation
        state.baseline = completed_turns - (chat._acp_session_loaded and 1 or 0)
        if chat._acp_session_loaded and chat.title and chat.title ~= '' then
            return
        end
    else
        local turns_since_title = completed_turns - state.baseline
        if turns_since_title <= 0 or turns_since_title % REFRESH_EVERY_N_TURNS ~= 0 then
            return
        end
    end

    state.pending = cycle
    background:ask({
        {
            role = 'system',
            content = table.concat({
                'Write a specific title of 8 words or fewer for this chat that',
                'uses its most useful retrieval terms.',
                'Capture the durable implementation, diagnosis, or decision.',
                'Keep a short user request unchanged when it already makes a',
                'good title.',
                'Include two clearly distinct substantial topics when both fit.',
                'Do not let a tiny final tweak replace the main topic.',
                'Reply with only the title.',
            }, ' '),
        },
        {
            role = 'user',
            content = 'Chat transcript:\n\n' .. transcript,
        },
    }, {
        method = 'async',
        silent = true,
        structured_output = TITLE_SCHEMA,
        on_done = function(result)
            if chat._title_refresh ~= state or state.pending ~= cycle then
                return
            end
            state.pending = nil
            if chat._title_pinned then
                return
            end
            local title = native.on_done(result)
            if not title then
                return
            end
            chat._background_title_set = true
            chat:set_title(title)
            state.baseline = completed_turns
            utils.fire('BackgroundTitleSet', {
                bufnr = chat.bufnr,
                id = chat.id,
                title = title,
            })
        end,
        on_error = function()
            if state.pending == cycle then
                state.pending = nil
            end
        end,
    })
end

return M
