-- The current chat implements changes and the other agent reviews them
local adapters = require('codecompanion.adapters')
local parser = require('codecompanion.interactions.chat.parser')

local helpers = require('plugin-config.codecompanion.helpers')
local state = helpers.state

local M = { review = {} }

-- Private loop state
local review = {
    min_reviews = 1,
    max_reviews = 4,
    reviewers = { codex = 'claude_code', claude_code = 'codex' },
    -- Both chat buffers point to the same loop
    running = {},
}

local requests = {
    opinion = 'Use `review-loop` for a second opinion.\nSession: `%s`',
    review = 'Use `review-loop` as reviewer. Round %d.\nSession: `%s`',
    implement = 'Use `review-loop` as implementer. Round %d.\nSession: `%s`',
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

-- Reviewer pairing
local function feedback_reviewer_id(messages)
    -- Claude can append an interruption notice after the closing backtick
    local feedback =
        '^Use `review%-loop` as implementer%. Round %d+%.%s+Session: `([%w-]+)`'
    -- The latest feedback request identifies the reviewer after a restart
    for i = #messages, 1, -1 do
        local msg = messages[i]
        if msg.role == 'user' and type(msg.content) == 'string' then
            local id = msg.content:match(feedback)
            if id then
                return id
            end
        end
    end
end

local function reviewer_id(chat)
    return feedback_reviewer_id(chat.messages)
        or feedback_reviewer_id(chat._acp_restored_messages or {})
end

local function open_partner(Chat, chat)
    return chat._review_partner and Chat.buf_get_chat(chat._review_partner)
end

local function find_reviewer(Chat, implementer, reviewer)
    local cwd = implementer.opts.cwd
    local function matches(chat)
        return chat.adapter.name == reviewer and chat.opts.cwd == cwd
    end

    local chat = open_partner(Chat, implementer)
    if chat and chat._review_partner == implementer.bufnr and matches(chat) then
        return chat
    end

    local id = reviewer_id(implementer)
    if not id then
        return
    end
    for _, item in pairs(Chat.buf_get_chat()) do
        local conn = item.chat.acp_connection
        if conn and conn.session_id == id then
            -- A cloned conversation can refer to another chat's reviewer
            if matches(item.chat) and not open_partner(Chat, item.chat) then
                return item.chat
            end
            return
        end
    end

    local store = require('plugin-config.codecompanion.pickers.acp_sessions.store')
    for _, entry in ipairs(store.list()) do
        if entry.session_id == id and entry.adapter == reviewer and entry.cwd == cwd then
            return nil, entry
        end
    end
end

local function restore_reviewer(chat, entry)
    local restore = require('plugin-config.codecompanion.pickers.acp_sessions.restore')
    restore.load(chat, entry)
    -- CodeCompanion can fall back to a new session when loading fails
    return chat._acp_session_loaded and chat.acp_connection.session_id == entry.session_id
end

-- Either side of a saved pair can be reopened first
function M.review.restore_pair(chat)
    local Chat = require('codecompanion.interactions.chat')
    local function points_to(source, target)
        local conn = target.acp_connection
        return conn and conn.session_id and reviewer_id(source) == conn.session_id
    end

    for _, item in pairs(Chat.buf_get_chat()) do
        local other = item.chat
        if
            other.adapter.name == review.reviewers[chat.adapter.name]
            and other.opts.cwd == chat.opts.cwd
            and not open_partner(Chat, other)
            and (points_to(chat, other) or points_to(other, chat))
        then
            chat._review_partner = other.bufnr
            other._review_partner = chat.bufnr
            return
        end
    end
end

-- Notifications and chat titles
function review.notify(message, level, loop)
    local prefix = 'Review: '
    if loop then
        prefix = string.format(
            '[Chats %s %s %s] ',
            state.get_chat_name(loop.implementer):gsub('^Chat ', ''),
            M.review.pair_icon(loop.implementer),
            state.get_chat_name(loop.reviewer):gsub('^Chat ', '')
        )
    end
    vim.notify(prefix .. message, level or vim.log.levels.WARN)
end

function review.info(loop, format, ...)
    review.notify(string.format(format, ...), vim.log.levels.INFO, loop)
end

local function refresh_review_titles()
    vim.api.nvim_exec_autocmds('User', { pattern = 'CodeCompanionReviewStateChanged' })
end

-- Review loop
function review.finish(loop, reason, interrupted)
    for _, chat in ipairs({ loop.implementer, loop.reviewer }) do
        review.running[chat.bufnr] = nil
        if state.get_turn_state(chat.bufnr) == 'waiting' then
            state.set_turn_state(chat.bufnr, nil)
        end
        for event, callback in pairs(loop.callbacks) do
            chat:remove_callback(event, callback)
        end
    end
    if not loop.opinion then
        local bufnr = loop.implementer.bufnr
        if not interrupted and not loop.implementer.current_request then
            if reason then
                -- The loop can stop even after a successful individual reply
                loop.implementer._last_turn = { at = os.time(), status = 'stopped' }
                state.set_turn_state(bufnr, 'stopped')
            elseif vim.api.nvim_get_current_buf() ~= bufnr then
                state.set_turn_state(bufnr, 'ready')
            end
        end
        refresh_review_titles()
    end
    if reason then
        review.notify(reason, nil, loop)
    elseif not loop.opinion then
        local message = string.format(
            'Loop ended — Change ready (%s)',
            state.get_chat_name(loop.implementer)
        )
        vim.api.nvim_echo({ { message, 'DiagnosticOk' } }, true)
    end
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
        local message = loop.opinion and content:format(conn.session_id)
            or content:format(loop.count, conn.session_id)
        helpers.chat.submit_user_message(chat, message)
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

-- A final "Not ready" overrides an earlier approval summary
local function parse_verdict(reply, allow_summary)
    local verdict = reply:match('[^\n]*$'):lower():gsub('[*`.]', '')
    if verdict == 'not ready' then
        return false
    elseif verdict == 'change ready' then
        return true
    end
    -- ACP can join progress text directly to the implementer's final summary
    local summary = '%*%*change ready%*%*%s+### summary of changes%s'
    if allow_summary and reply:lower():find(summary) then
        return true
    end
end

function review.advance(loop, chat)
    local reply = last_reply(chat)
    if reply == '' then
        return review.finish(loop, 'stopped, the turn ended without a reply')
    elseif loop.opinion then
        return review.finish(loop)
    elseif loop.count == 0 then
        return review.request_review(loop)
    end

    local is_ready = parse_verdict(reply, chat == loop.implementer and loop.is_approved)
    if is_ready == nil then
        return review.finish(loop, 'stopped, no clear verdict in the last reply')
    elseif chat == loop.reviewer then
        -- Even after approval, the implementer must confirm no further changes
        loop.is_approved = is_ready
        return review.send(loop, loop.implementer, requests.implement)
    elseif loop.count >= review.min_reviews and loop.is_approved and is_ready then
        return review.finish(loop)
    elseif loop.count == review.max_reviews then
        local message = string.format('%d-round limit reached, check replies', loop.count)
        return review.finish(loop, message)
    end
    review.request_review(loop)
end

function review.start(implementer, opinion)
    local reviewer = review.reviewers[implementer.adapter.name]
    if not reviewer then
        return review.notify('needs a Codex or Claude chat')
    end

    -- Start from a running turn, a draft or a completed reply
    local is_busy = implementer.current_request ~= nil
    local should_submit = not is_busy and has_draft(implementer)
    if opinion and (is_busy or should_submit) then
        return review.notify('finish the turn or draft before asking for an opinion')
    elseif not is_busy and not should_submit and last_reply(implementer) == '' then
        return review.notify('no completed reply to review')
    end

    local loop = {
        opinion = opinion,
        implementer = implementer,
        waiting = implementer,
        count = 0,
        callbacks = {},
    }

    local Chat = require('codecompanion.interactions.chat')
    local agent = state.format_model_label(reviewer)
    local partner, entry = find_reviewer(Chat, implementer, reviewer)
    local status = partner and 'Reusing' or 'Started'
    if not partner then
        partner = Chat.new({
            adapter = adapters.resolve(reviewer),
            buffer_context = implementer.buffer_context,
            stop_context_insertion = true,
            cwd = implementer.opts.cwd,
            hidden = true,
        })
        if not partner then
            return review.notify('could not open the reviewer chat')
        end
    end
    loop.reviewer = partner
    if review.running[partner.bufnr] or partner.current_request or has_draft(partner) then
        return review.notify('reviewer is busy or has a draft', nil, loop)
    end

    -- A manual submission takes priority over the next automatic turn
    function loop.callbacks.on_submitted(chat)
        if chat ~= loop.waiting then
            review.finish(loop, 'stopped, another request was submitted', true)
        elseif loop.count > 0 then
            local reviewing = chat == loop.reviewer
            review.info(
                loop,
                'Round %d.%d: %s %s',
                loop.count,
                reviewing and 1 or 2,
                state.format_model_label(chat.adapter),
                reviewing and 'reviewing' or ("addressing %s's feedback"):format(agent)
            )
        end
    end

    function loop.callbacks.on_completed(chat, data)
        if chat ~= loop.waiting then
            return
        end
        loop.waiting = nil
        local failure = data.status ~= 'success'
            and 'stopped, a turn failed or was cancelled'
        -- The implementer can finish during restore. Let startup send the
        -- first review so we don't request it twice.
        if entry then
            if failure then
                review.finish(loop, failure)
            end
            return
        end
        -- Let CodeCompanion finish this turn before sending the next message
        vim.schedule(function()
            if review.running[chat.bufnr] ~= loop then
                return
            elseif failure then
                review.finish(loop, failure)
            else
                review.advance(loop, chat)
            end
        end)
    end

    function loop.callbacks.on_closed()
        review.finish(loop, 'stopped, a chat was closed', true)
    end

    for _, chat in ipairs({ implementer, loop.reviewer }) do
        review.running[chat.bufnr] = loop
        for event, callback in pairs(loop.callbacks) do
            chat:add_callback(event, callback)
        end
    end

    if not opinion then
        if not is_busy then
            state.set_turn_state(implementer.bufnr, 'waiting')
        end
        state.set_turn_state(partner.bufnr, 'waiting')
        refresh_review_titles()
    end

    if entry then
        local restored = restore_reviewer(partner, entry)
        entry = nil
        if not restored then
            if review.running[partner.bufnr] == loop then
                review.finish(loop, 'could not restore the previous reviewer session')
            end
            partner:close()
            return
        end
        if review.running[partner.bufnr] ~= loop then
            return
        end
        status = 'Restored'
    end
    implementer._review_partner = partner.bufnr
    partner._review_partner = implementer.bufnr
    review.info(loop, '%s %s reviewer', status, agent)

    if opinion then
        Chat.open({ ui = partner.ui })
        review.send(loop, partner, requests.opinion)
    elseif should_submit then
        review.send(loop, implementer)
    elseif not implementer.current_request then
        review.advance(loop, implementer)
    end
end

-- Review status and controls
function M.review.in_loop(chat)
    -- Standalone opinions share the review state but keep normal chat notifications
    local loop = review.running[chat.bufnr]
    return loop ~= nil and not loop.opinion
end

function M.review.pair_icon(chat)
    return M.review.in_loop(chat) and '󰓦' or '󰌹'
end

function M.review.progress(chat)
    local loop = review.running[chat.bufnr]
    if not loop then
        return ''
    end
    if loop.opinion then
        return chat == loop.reviewer and 'Opinion' or 'Source'
    end
    local role = chat == loop.reviewer and 'Rev' or 'Impl'
    if loop.count == 0 then
        return role
    end
    local step = loop.waiting == loop.reviewer and 1 or 2
    return string.format('%s %d.%d', role, loop.count, step)
end

function M.review.opinion(chat)
    if review.running[chat.bufnr] then
        return review.notify('a review is already running')
    end
    review.start(chat, true)
end

function M.review.toggle(chat)
    local loop = review.running[chat.bufnr]
    if loop then
        return review.finish(loop, 'stopped, running turns will still finish', true)
    end
    review.start(chat)
end

return M
