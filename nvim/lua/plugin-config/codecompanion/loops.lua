local adapters = require('codecompanion.adapters')
local parser = require('codecompanion.interactions.chat.parser')

local helpers = require('plugin-config.codecompanion.helpers')
local state = helpers.state

local M = {
    review = {},
}

-- Chat helpers
local function has_draft(chat)
    local draft = parser.messages(chat, chat.header_line)
    return draft and vim.trim(draft.content) ~= ''
end

local function last_reply(chat)
    local message = chat.messages[#chat.messages]
    if not message or message.role == 'system' then
        local restored = chat._acp_restored_messages or {}
        message = restored[#restored]
    end
    return message and message.role == 'llm' and vim.trim(message.content or '') or ''
end

-- Fence replies so CodeCompanion does not parse their headings or quotes as its own
-- It expands #{context} even inside fences, so escape that too
local function quote(reply)
    local fence = '~~~~~~~~'
    while reply:find(fence, 1, true) do
        fence = fence .. '~'
    end
    return '\n' .. fence .. 'markdown\n' .. reply:gsub('#{', '#\\{') .. '\n' .. fence
end

-- Review loop: one agent implements in the current chat and the other reviews its changes
local review = {
    min_reviews = 2,
    max_reviews = 4,
    reviewers = { codex = 'claude_code', claude_code = 'codex' },
    -- Both chat buffers point to the same loop
    running = {},
}

function review.notify(message, level)
    vim.notify('Review loop: ' .. message, level or vim.log.levels.WARN)
end

function review.info(format, ...)
    review.notify(string.format(format, ...), vim.log.levels.INFO)
end

function review.finish(loop, message, level)
    for _, chat in ipairs({ loop.implementer, loop.reviewer }) do
        review.running[chat.bufnr] = nil
        for event, callback in pairs(loop.callbacks) do
            chat:remove_callback(event, callback)
        end
    end
    review.notify(message, level)
end

function review.send(loop, chat, content)
    if chat.current_request or (content and has_draft(chat)) then
        return review.finish(loop, 'stopped, the next chat is busy or has a draft')
    end
    loop.waiting = chat
    if content then
        helpers.chat.submit_user_message(chat, content)
    else
        chat:submit()
    end
    if not chat.current_request and review.running[chat.bufnr] == loop then
        review.finish(loop, 'stopped, the request did not start')
    end
end

function review.request_review(loop)
    local conn = loop.implementer.acp_connection
    if not conn or not conn.session_id then
        return review.finish(loop, 'stopped, no implementation session to review')
    end
    loop.count = loop.count + 1
    local request = string.format(
        'Use your `review-diff` skill to review the uncommitted changes from session '
            .. '`%s`, including new files. Do not edit files. Check edge cases, test '
            .. 'coverage and opportunities to simplify safely. Include worthwhile '
            .. 'optional fixes, but only material issues should block approval. End with '
            .. '`Ready to commit` or `Not ready to commit` alone on the last line.',
        conn.session_id
    )
    if loop.count > 1 then
        request = request
            .. " The author's reply to your last review:\n"
            .. quote(last_reply(loop.implementer))
    end
    review.send(loop, loop.reviewer, request)
end

-- Finish once the reviewer approves and the implementer has nothing left to change
function review.advance(loop, chat)
    local reply = last_reply(chat)
    local verdict = reply:match('[^\n]*$'):lower():gsub('[*`.]', '')
    local is_ready = verdict == 'ready to commit'
    -- The initial implementation needs no verdict
    if loop.count > 0 and not is_ready and verdict ~= 'not ready to commit' then
        return review.finish(loop, 'stopped, no clear verdict in the last reply')
    elseif chat == loop.reviewer then
        loop.is_approved = is_ready
        local request = 'Use your `finish-change` skill to verify this review, including '
            .. 'optional suggestions. Fix real issues, simplify where useful and test '
            .. 'the result. Leave sound code alone. Do not commit. End with `Ready to '
            .. 'commit` alone on the last line only if you changed no files and nothing '
            .. 'is left to fix. Otherwise end with `Not ready to commit` so the reviewer '
            .. 'checks again.\n'
        return review.send(loop, loop.implementer, request .. quote(reply))
    elseif loop.count >= review.min_reviews and loop.is_approved and is_ready then
        local message = string.format('ready to commit after %d reviews', loop.count)
        return review.finish(loop, message, vim.log.levels.INFO)
    elseif loop.count == review.max_reviews then
        return review.finish(loop, 'review limit reached, check the last replies')
    end
    review.request_review(loop)
end

function review.start(implementer)
    local reviewer = review.reviewers[implementer.adapter.name]
    if not reviewer then
        return review.notify('needs a Codex or Claude chat')
    end
    local is_busy = implementer.current_request ~= nil
    local should_submit = not is_busy and has_draft(implementer)
    if not is_busy and not should_submit and last_reply(implementer) == '' then
        return review.notify('write a request or open a chat with completed work')
    end

    local loop = {
        implementer = implementer,
        waiting = implementer,
        count = 0,
        callbacks = {},
    }
    loop.reviewer = require('codecompanion.interactions.chat').new({
        adapter = adapters.resolve(reviewer),
        buffer_context = implementer.buffer_context,
        cwd = implementer.opts.cwd,
        hidden = true,
    })
    if not loop.reviewer then
        return review.notify('could not open the reviewer chat')
    end
    local agent = state.format_model_label(reviewer)
    review.info('started %s reviewer (%s)', agent, state.get_chat_name(loop.reviewer))

    function loop.callbacks.on_submitted(chat)
        if chat ~= loop.waiting then
            review.finish(loop, 'stopped, another request was submitted')
        elseif chat == loop.reviewer then
            review.info('%s reviewing (%d/%d)', agent, loop.count, review.max_reviews)
        elseif loop.count > 0 then
            review.info(
                '%s checking feedback (%s)',
                state.format_model_label(chat.adapter),
                state.get_chat_name(chat)
            )
        end
    end
    function loop.callbacks.on_completed(chat, data)
        if chat ~= loop.waiting then
            return
        elseif data.status ~= 'success' then
            return review.finish(loop, 'stopped, a turn failed or was cancelled')
        end
        loop.waiting = nil
        -- Let CodeCompanion finish this turn before sending the next message
        vim.schedule(function()
            if review.running[chat.bufnr] == loop then
                review.advance(loop, chat)
            end
        end)
    end
    function loop.callbacks.on_closed()
        review.finish(loop, 'stopped, a chat was closed')
    end
    for _, chat in ipairs({ implementer, loop.reviewer }) do
        review.running[chat.bufnr] = loop
        for event, callback in pairs(loop.callbacks) do
            chat:add_callback(event, callback)
        end
    end

    if should_submit then
        review.send(loop, implementer)
    elseif not is_busy then
        review.request_review(loop)
    end
end

-- Send the draft, wait for the running turn or go straight to the review
function M.review.toggle(chat)
    local loop = review.running[chat.bufnr]
    if loop then
        return review.finish(loop, 'stopped, running turns will still finish')
    end
    review.start(chat)
end

return M
