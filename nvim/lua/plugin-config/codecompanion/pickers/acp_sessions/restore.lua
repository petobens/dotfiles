local ACP = require('codecompanion.acp')
local chat_helpers = require('codecompanion.interactions.chat.helpers')
local extract_text = require('codecompanion.acp.prompt_builder').extract_text
local parser = require('codecompanion.interactions.chat.parser')
local utils = require('codecompanion.utils')

local state_helpers = require('plugin-config.codecompanion.helpers').state
local store = require('plugin-config.codecompanion.pickers.acp_sessions.store')

local M = {}

-- Helpers
local function has_text_content(message)
    local content = message and message.content
    if type(content) == 'string' then
        return content ~= ''
    elseif type(content) ~= 'table' then
        return false
    end
    return vim.iter(content):any(function(part)
        return type(part) == 'table'
            and part.type == 'text'
            and part.text
            and part.text ~= ''
    end)
end

local function model_options(connection)
    for _, option in ipairs(connection:get_config_options()) do
        if option.category == 'model' then
            return ACP.flatten_config_options(option.options or {})
        end
    end
    return {}
end

-- ACP connection
local function ensure_connection(chat)
    local handler = require('codecompanion.interactions.chat.acp.handler').new(chat)
    if not handler:ensure_connection() then
        utils.notify('No ACP connection available', vim.log.levels.WARN)
        return false
    end
    if not chat.acp_connection:can_load_session() then
        utils.notify(
            'This ACP adapter does not support loading sessions',
            vim.log.levels.WARN
        )
        return false
    end
    return true
end

local function claude_context_window(connection)
    local models = connection:get_models()
    local model = models and models.currentModelId or ''
    for _, value in ipairs(model_options(connection)) do
        if value.value == model then
            model =
                table.concat({ model, value.name or '', value.description or '' }, ' ')
            break
        end
    end
    return model:lower():match('%f[%w]1m%f[%W]') and 1000000 or 200000
end

local function claude_restored_model(connection, model)
    local normalized = model:lower():gsub('%[1m%]', '')
    for _, value in ipairs(model_options(connection)) do
        if
            type(value.value) == 'string'
            and value.value:lower():gsub('%[1m%]', '') == normalized
        then
            return value.value
        end
    end
    return model
end

-- Replay reconstruction
local function restored_user_turn_count(updates)
    local count = 0
    local in_user_message = false
    for _, update in ipairs(updates) do
        if update.sessionUpdate == 'user_message_chunk' then
            if not in_user_message then
                count = count + 1
                in_user_message = true
            end
        elseif update.sessionUpdate ~= 'agent_thought_chunk' then
            in_user_message = false
        end
    end
    return count
end

-- ACP joins replay chunks; separate messages when their IDs change
-- Codex notices omit IDs, so transitions to or from nil count too
local function restore_agent_message_boundaries(updates)
    local previous_id
    local previous_text
    for _, update in ipairs(updates) do
        if update.sessionUpdate == 'user_message_chunk' then
            previous_id = nil
            previous_text = nil
        elseif update.sessionUpdate == 'agent_message_chunk' then
            local text = extract_text(update.content)
            if text and text ~= '' then
                if
                    previous_text
                    and update.messageId ~= previous_id
                    and not previous_text:match('\n$')
                    and not text:match('^\n')
                then
                    update.content.text = '\n\n' .. text
                    text = update.content.text
                end
                previous_id = update.messageId
                previous_text = text
            end
        end
    end
end

local function restored_messages(updates, claude_headers)
    local messages, headers = {}, {}
    for _, update in ipairs(updates) do
        local role = ({
            user_message_chunk = 'user',
            agent_message_chunk = 'llm',
        })[update.sessionUpdate]
        local text = role and extract_text(update.content)
        if text and text ~= '' then
            local previous = messages[#messages]
            if previous and previous.role == role then
                previous.content = previous.content .. text
            else
                table.insert(messages, { role = role, content = text })
                if claude_headers and role == 'llm' then
                    table.insert(headers, claude_headers[update.messageId] or {})
                end
            end
        end
    end
    return messages, headers
end

local function restore_header_metadata(chat, headers, active_model)
    local lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local marker = ' |  '
    local role = chat.adapter.formatted_name or chat.adapter.name
    local pattern = '^(## ' .. vim.pesc(role) .. ' )%((.-)%)' .. marker .. '(.*)$'
    local header_index = 1
    for i, line in ipairs(lines) do
        local prefix, label, timestamp = line:match(pattern)
        if prefix then
            local header = headers[header_index] or {}
            local model = header.model
                    and state_helpers.format_model_label(chat.adapter, header.model)
                or active_model
            if model then
                local effort = header.effort
                    or state_helpers.get_adapter_effort(chat.adapter)
                label = effort and string.format('%s %s', model, effort) or model
            end
            local restored_timestamp = type(header.timestamp) == 'string'
                    and utils.timestamp_from_iso(header.timestamp)
                or nil
            if restored_timestamp then
                timestamp = os.date('%Y-%m-%d %H:%M:%S', restored_timestamp)
            end
            local restored_line = prefix .. '(' .. label .. ')' .. marker .. timestamp
            if restored_line ~= line then
                vim.api.nvim_buf_set_text(
                    chat.bufnr,
                    i - 1,
                    0,
                    i - 1,
                    #line,
                    { restored_line }
                )
            end
            header_index = header_index + 1
        end
    end
end

-- Codex also labels injected context as user messages. Older logs omit the kinds
local function is_user_prompt(payload)
    local kinds = vim.tbl_get(
        payload,
        'internal_chat_message_metadata_passthrough',
        'content_item_kinds'
    )
    if type(kinds) ~= 'table' or #kinds == 0 then
        return true
    end
    return vim.iter(kinds):any(function(kind)
        return type(kind) == 'string' and vim.startswith(kind, 'user.')
    end)
end

-- ACP replay omits token usage, model settings and original reply timestamps
local function session_metadata(entry)
    local meta = { headers = {}, summary_ids = {} }
    local awaiting_agent = false
    store.read_jsonl(entry.path, nil, function(d)
        if entry.adapter == 'codex' then
            local payload = d.payload
            if type(payload) ~= 'table' then
                return
            end
            if d.type == 'turn_context' and type(payload.model) == 'string' then
                meta.model = payload.model
                meta.effort = type(payload.effort) == 'string' and payload.effort or nil
            end
            local total = vim.tbl_get(payload, 'info', 'last_token_usage', 'total_tokens')
            if type(total) == 'number' then
                meta.tokens = total
            end
            local size = vim.tbl_get(payload, 'info', 'model_context_window')
            if type(size) == 'number' then
                meta.context_window = size
            end
            if d.type == 'response_item' and payload.type == 'message' then
                if payload.role == 'user' and is_user_prompt(payload) then
                    awaiting_agent = true
                elseif payload.role == 'assistant' and awaiting_agent then
                    table.insert(meta.headers, {
                        timestamp = d.timestamp,
                        model = meta.model,
                        effort = meta.effort,
                    })
                    awaiting_agent = false
                end
            end
        elseif entry.adapter == 'claude_code' then
            local message = type(d.message) == 'table' and d.message or {}
            if d.type == 'assistant' and type(message.model) == 'string' then
                meta.model = message.model
                meta.effort = store.claude_effort(d)
            end
            local usage = message.usage
            if type(usage) == 'table' then
                meta.tokens = (tonumber(usage.input_tokens) or 0)
                    + (tonumber(usage.output_tokens) or 0)
                    + (tonumber(usage.cache_read_input_tokens) or 0)
                    + (tonumber(usage.cache_creation_input_tokens) or 0)
            end
            if d.isCompactSummary == true and type(d.uuid) == 'string' then
                meta.summary_ids[d.uuid] = true
            elseif d.type == 'assistant' and has_text_content(message) then
                -- Compacted sessions can replay only a suffix of the native history
                local id = type(message.id) == 'string'
                        and message.id ~= ''
                        and message.id
                    or d.uuid
                if type(id) == 'string' and not meta.headers[id] then
                    meta.headers[id] = {
                        timestamp = d.timestamp,
                        model = meta.model,
                        effort = meta.effort,
                    }
                end
            end
        end
    end)
    return meta
end

-- Restored context
local function restore_context(context, paths, icon, path)
    if not paths[path] then
        table.insert(context, { icon = icon, path = path })
        paths[path] = true
    end
end

local function restore_file_markers(text, context, paths)
    local marker = 'Sharing the following file as context: '
    -- A newline delimits the full path, which may contain spaces
    text = text:gsub(marker .. '(/[^\r\n]+)', function(path)
        if vim.fn.filereadable(path) == 1 then
            restore_context(context, paths, '󰈙', path)
            return ''
        end
    end)

    -- Older sessions joined the prompt directly to the filename. Only try
    -- shorter filenames without a delimiter, and stop at the parent directory
    return text:gsub(marker .. '(/%S+)()', function(candidate, after)
        if text:find('[\r\n]', after) then
            return
        end
        local path = candidate
        while path:sub(-1) ~= '/' do
            if vim.fn.filereadable(path) == 1 then
                restore_context(context, paths, '󰈙', path)
                return candidate:sub(#path + 1)
            end
            path = path:sub(1, -2)
        end
    end)
end

-- Extract context markers and discard encoded media from ACP replay updates
local function prepare_session_update(update, context, paths)
    local text = vim.tbl_get(update, 'content', 'text')
    if update.sessionUpdate == 'user_message_chunk' and type(text) == 'string' then
        for _, extension in ipairs({ 'png', 'jpg', 'jpeg', 'svg', 'bmp' }) do
            local pattern = 'Image path: (/%S-%.' .. extension .. ')'
            text = text:gsub(pattern, function(path)
                restore_context(context, paths, '󰋩', path)
                return ''
            end)
        end
        text = restore_file_markers(text, context, paths)
        text = text:gsub('Sharing `([^`]+)`:', function(path)
            restore_context(context, paths, '󰈙', path)
            return ''
        end)
        text = text:gsub('(<comment [^\n]+>\n)````[^\n]*\n[ \t\n]-````\n', '%1')
        text = text:gsub('(<comment [^\n]+>)\n(```+)', '%1\n\n%2')
        text = text:gsub('</comment>(%S)', '</comment>\n\n%1')
        update.content.text = text
        if text == '' then
            return
        end
    end
    if
        vim.tbl_get(update, 'content', 'type') == 'image'
        or type(text) == 'string' and text:match('^%[@image%]%(data:image/')
    then
        return
    end
    return update
end

-- Session loading
-- Replay clears the target buffer, including drafts and attached context
local function target_chat(chat, entry)
    local reusable = chat
        and chat.adapter
        and chat.adapter.name == entry.adapter
        and (not entry.cwd or chat.opts.cwd == entry.cwd)
        and vim.api.nvim_buf_is_loaded(chat.bufnr)
        and not chat._acp_session_loaded
        and not chat.current_request
        and not chat._turn_in_progress
        and not chat_helpers.has_user_messages(chat.messages)
        and vim.tbl_isempty(chat.context_items)
        and not parser.messages(chat, chat.header_line)

    if reusable then
        return chat
    end

    local args = {
        adapter = entry.adapter,
        cwd = entry.cwd or vim.uv.cwd(),
        buffer_context = require('codecompanion.utils.context').get(),
        auto_submit = false,
    }
    args.callbacks =
        require('codecompanion.interactions.shared.rules.helpers').add_callbacks(args)
    local new_chat = require('codecompanion.interactions.chat').new(args)

    if not new_chat then
        local labels = { claude_code = 'Claude', codex = 'Codex' }
        utils.notify(
            'Failed to create ' .. (labels[entry.adapter] or entry.adapter) .. ' chat',
            vim.log.levels.ERROR
        )
    end

    return new_chat
end

local function load_entry(chat, entry)
    if not ensure_connection(chat) then
        return
    end

    local meta = session_metadata(entry)
    local parent_updates = {}
    local replayed_updates = {}
    local restored_context = {}
    local restored_context_paths = {}
    local ok = chat.acp_connection:load_session(entry.session_id, {
        on_session_update = function(update, opts)
            local session_id = opts and opts.session_id
            -- Subagent replay belongs in its own transcript, not the parent's context
            if not session_id then
                -- Claude replays compaction summaries as if the user had typed them
                if
                    update.sessionUpdate == 'user_message_chunk'
                    and meta.summary_ids[update.messageId]
                then
                    return
                end
                update = prepare_session_update(
                    update,
                    restored_context,
                    restored_context_paths
                )
                if not update then
                    return
                end
                table.insert(parent_updates, update)
            end
            table.insert(replayed_updates, { update = update, session_id = session_id })
        end,
    })
    -- CodeCompanion can report success after falling back to a new session
    if not ok or chat.acp_connection.session_id ~= entry.session_id then
        return utils.notify('Failed to load ACP session', vim.log.levels.ERROR)
    end

    -- Model requests can deliver live updates for subagents announced during replay
    restore_agent_message_boundaries(parent_updates)
    require('codecompanion.interactions.chat.acp.commands').link_buffer_to_session(
        chat.bufnr,
        chat.acp_connection.session_id
    )
    require('codecompanion.interactions.chat.acp.render').restore_session(
        chat,
        replayed_updates
    )

    if meta.model then
        local model = entry.adapter == 'claude_code'
                and claude_restored_model(chat.acp_connection, meta.model)
            or meta.model
        local settings_ok = chat.acp_connection:set_model(model)
        if settings_ok and meta.effort then
            local effort_config_id = entry.adapter == 'claude_code' and 'effort'
                or 'reasoning_effort'
            settings_ok =
                chat.acp_connection:set_config_option(effort_config_id, meta.effort)
        end
        if not settings_ok then
            utils.notify(
                'Failed to restore ACP session model settings',
                vim.log.levels.WARN
            )
        end
    end
    if entry.adapter == 'claude_code' then
        meta.context_window = claude_context_window(chat.acp_connection)
    end
    local models = chat.acp_connection:get_models()
    local active_model = models and models.currentModelId
    if entry.adapter == 'codex' and active_model ~= meta.model then
        meta.context_window = nil
    end

    local restored_turns = restored_user_turn_count(parent_updates)
    local claude_headers = entry.adapter == 'claude_code' and meta.headers
    local messages, replay_headers = restored_messages(parent_updates, claude_headers)
    chat._acp_restored_messages = messages
    -- A replay ending in a user message (including Claude's interruption marker)
    -- leaves the prompt at line 1, so earlier requests look like an unsent draft
    if messages[#messages] and messages[#messages].role == 'user' then
        chat:add_buf_message({ role = 'user', content = '' }, { force_role = true })
        chat.prompt:set_header_line({ messages = messages })
    end
    restore_header_metadata(
        chat,
        claude_headers and replay_headers or meta.headers,
        active_model
    )
    for _, context in ipairs(restored_context) do
        chat.context:add({
            id = ('%s %s'):format(context.icon, context.path),
            path = context.path,
        })
    end
    chat.cycle = math.max(chat.cycle or 1, restored_turns + 1)
    chat.tokens = meta.tokens or chat.tokens
    if active_model and meta.context_window then
        chat.context_windows = chat.context_windows or {}
        if type(chat.context_windows[active_model]) ~= 'number' then
            chat.context_windows[active_model] = meta.context_window
        end
    end
    chat._acp_session_loaded = true
    require('plugin-config.codecompanion.loops').review.restore_pair(chat)

    local restored_event = {
        bufnr = chat.bufnr,
        id = chat.id,
        session_id = chat.acp_connection.session_id,
        title = chat.title,
    }
    if entry.title and entry.title ~= '' then
        chat:set_title(entry.title)
        restored_event.title = entry.title
    end
    chat:update_metadata()
    utils.fire('ACPChatRestored', restored_event)
end

function M.load(chat, entry)
    if entry.cwd then
        local stat = vim.uv.fs_stat(entry.cwd)
        if not stat or stat.type ~= 'directory' then
            return utils.notify(
                'Session directory not found: ' .. entry.cwd,
                vim.log.levels.ERROR
            )
        end
    end
    local selected_chat = target_chat(chat, entry)
    if selected_chat then
        load_entry(selected_chat, entry)
    end
end

return M
