local adapters = require('codecompanion.adapters')
local parser = require('codecompanion.interactions.chat.parser')

local helpers = require('plugin-config.codecompanion.helpers')
local state = helpers.state

local M = {
    review = {},
}

local requests = {
    lookup = 'Round %d. Use `analyze-agent-sessions` to read the latest completed '
        .. 'assistant reply in session `%s`. If unavailable, stop and report '
        .. 'the problem without a verdict. ',

    review = 'Use `review-diff` to review the uncommitted changes from that '
        .. 'session, including new files. Do not edit files. Check edge cases, test '
        .. 'coverage and opportunities to simplify safely. Include worthwhile '
        .. 'optional fixes, but only material issues should block approval. End with '
        .. '`Ready to commit` or `Not ready to commit` alone on the last line.',

    implement = 'Use `finish-change` to verify that review, including '
        .. 'optional suggestions. Fix real issues, simplify where useful and test '
        .. 'the result. Leave sound code alone. Do not commit. Before the verdict, '
        .. 'summarize the original change and any fixes across all rounds in one '
        .. 'or two short sentences. Mention any remaining blockers. End with `Ready to '
        .. 'commit` alone on the last line only if you changed no files and nothing '
        .. 'is left to fix. Otherwise end with `Not ready to commit` so the reviewer '
        .. 'checks again.',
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

-- Review loop: one agent implements in the current chat and the other reviews its changes
local review = {
    min_reviews = 2,
    max_reviews = 4,
    reviewers = { codex = 'claude_code', claude_code = 'codex' },
    -- Both chat buffers point to the same loop
    running = {},
}

function review.notify(message, level, loop)
    local prefix = 'Review loop'
    if loop then
        prefix = string.format(
            '%s [%s → %s]',
            prefix,
            state.get_chat_name(loop.implementer),
            state.get_chat_name(loop.reviewer)
        )
    end
    vim.notify(prefix .. ': ' .. message, level or vim.log.levels.WARN)
end

function review.info(loop, format, ...)
    review.notify(string.format(format, ...), vim.log.levels.INFO, loop)
end

function review.finish(loop, message, level)
    for _, chat in ipairs({ loop.implementer, loop.reviewer }) do
        review.running[chat.bufnr] = nil
        for event, callback in pairs(loop.callbacks) do
            chat:remove_callback(event, callback)
        end
    end
    review.notify(message, level, loop)
end

function review.send(loop, chat, content)
    if chat.current_request or (content and has_draft(chat)) then
        return review.finish(loop, 'stopped, the next chat is busy or has a draft')
    end
    loop.waiting = chat
    if content then
        local source = chat == loop.reviewer and loop.implementer or loop.reviewer
        local conn = source.acp_connection
        if not conn or not conn.session_id then
            return review.finish(
                loop,
                'stopped, missing session ID for ' .. state.get_chat_name(source)
            )
        end
        local lookup = string.format(requests.lookup, loop.count, conn.session_id)
        helpers.chat.submit_user_message(chat, lookup .. content)
    else
        chat:submit()
    end
    if not chat.current_request and review.running[chat.bufnr] == loop then
        review.finish(loop, 'stopped, the request did not start')
    end
end

function review.request_review(loop)
    loop.count = loop.count + 1
    review.send(loop, loop.reviewer, requests.review)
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
        return review.send(loop, loop.implementer, requests.implement)
    elseif loop.count >= review.min_reviews and loop.is_approved and is_ready then
        local message = string.format('ready to commit after %d rounds', loop.count)
        return review.finish(loop, message, vim.log.levels.INFO)
    elseif loop.count == review.max_reviews then
        local message = string.format('%d-round limit reached, check replies', loop.count)
        return review.finish(loop, message)
    end
    review.request_review(loop)
end

function review.start(implementer)
    local reviewer = review.reviewers[implementer.adapter.name]
    if not reviewer then
        return review.notify('needs a Codex or Claude chat')
    end

    -- Start from a running turn, a draft or a completed reply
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

    -- Remember the pair across runs without keeping closed chats alive
    local Chat = require('codecompanion.interactions.chat')
    local bufnr = implementer._review_partner
    local partner = bufnr and Chat.buf_get_chat(bufnr)
    local agent = state.format_model_label(reviewer)
    if
        partner
        and partner._review_partner == implementer.bufnr
        and partner.adapter.name == reviewer
        and partner.opts.cwd == implementer.opts.cwd
    then
        loop.reviewer = partner
        if partner.current_request or has_draft(partner) then
            return review.notify('reviewer is busy or has a draft', nil, loop)
        end
        review.info(loop, 'reusing %s reviewer', agent)
    else
        loop.reviewer = Chat.new({
            adapter = adapters.resolve(reviewer),
            buffer_context = implementer.buffer_context,
            cwd = implementer.opts.cwd,
            hidden = true,
        })
        if not loop.reviewer then
            return review.notify('could not open the reviewer chat')
        end
        implementer._review_partner = loop.reviewer.bufnr
        loop.reviewer._review_partner = implementer.bufnr
        review.info(loop, 'started %s reviewer', agent)
    end

    -- Stop if either chat submits out of turn
    function loop.callbacks.on_submitted(chat)
        if chat ~= loop.waiting then
            review.finish(loop, 'stopped, another request was submitted')
        elseif loop.count > 0 then
            local action = chat == loop.reviewer and 'reviewing' or 'checking feedback'
            review.info(
                loop,
                'Round %d: %s %s',
                loop.count,
                state.format_model_label(chat.adapter),
                action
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

    -- Watch both chats so either one can stop the loop
    for _, chat in ipairs({ implementer, loop.reviewer }) do
        review.running[chat.bufnr] = loop
        for event, callback in pairs(loop.callbacks) do
            chat:add_callback(event, callback)
        end
    end

    -- A running turn will trigger on_completed on its own
    if should_submit then
        review.send(loop, implementer)
    elseif not is_busy then
        review.request_review(loop)
    end
end

function M.review.toggle(chat)
    local loop = review.running[chat.bufnr]
    if loop then
        return review.finish(loop, 'stopped, running turns will still finish')
    end
    review.start(chat)
end

return M
