local utils = require('codecompanion.utils')
local state_helpers = require('plugin-config.codecompanion.helpers').state
local u = require('utils')

local M = {}

local applied = false

-- Notifications and adapter controls
local function patch_attachment_notifications()
    local file = require('codecompanion.interactions.shared.slash_commands.file')
    local output = file.output
    -- Silence attachment confirmations while keeping upstream warnings and errors
    file.output = function(self, selected, opts)
        return output(
            self,
            selected,
            vim.tbl_extend('force', opts or {}, { silent = true })
        )
    end
end

local function patch_acp_model_choices()
    local adapter_ui = require('codecompanion.adapters.ui')
    local config = require('codecompanion.config')
    local select_model = adapter_ui.select_model
    -- Upstream's ACP picker ignores adapters.acp.opts.show_model_choices
    adapter_ui.select_model = function(opts)
        if
            opts.adapter.type == 'acp'
            and not config.adapters.acp.opts.show_model_choices
        then
            return opts.on_choice(nil)
        end
        return select_model(opts)
    end
end

local function patch_tool_approval_notification()
    -- Identify the requesting chat because CodeCompanion's generic notification
    -- is ambiguous when several chats are open
    local approval_prompt =
        require('codecompanion.interactions.chat.helpers.approval_prompt')
    local original_request = approval_prompt.request

    approval_prompt.request = function(chat, opts)
        local original_notify = utils.notify

        utils.notify = function(msg, level)
            if msg == 'Tool approval required' then
                msg = string.format('%s: %s', msg, state_helpers.get_chat_label(chat))
                level = vim.log.levels.WARN
            end

            return original_notify(msg, level)
        end

        local ok, result = pcall(original_request, chat, opts)
        utils.notify = original_notify

        if not ok then
            error(result)
        end

        return result
    end
end

-- ACP connections and turns
local function patch_acp_cwd()
    local Chat = require('codecompanion.interactions.chat')
    local new_chat = Chat.new
    Chat.new = function(args)
        if not args.cwd then
            local context = args.buffer_context or {}
            local path = context.buftype == '' and context.path or ''
            if context.filetype == 'fugitive' then
                path = vim.fn.FugitiveWorkTree(context.bufnr)
            end
            args.cwd = u.git_root(path) or vim.uv.cwd()
        end
        return new_chat(args)
    end

    -- Overlapping requests must keep their own working directories
    local Connection = require('codecompanion.acp')
    local new = Connection.new
    Connection.new = function(...)
        local connection = new(...)
        local cwd = connection.chat and connection.chat.opts.cwd or vim.uv.cwd()
        local job = connection.methods.job
        connection.methods.job = function(cmd, opts, ...)
            opts.cwd = cwd
            return job(cmd, opts, ...)
        end

        local send_rpc_request = connection.send_rpc_request
        connection.send_rpc_request = function(self, opts)
            if
                opts.method == Connection.METHODS.SESSION_NEW
                or opts.method == Connection.METHODS.SESSION_LOAD
                or opts.method == Connection.METHODS.SESSION_LIST
            then
                -- Session requests can yield; retain this connection's launch directory
                opts.params = vim.tbl_extend('force', opts.params, { cwd = cwd })
            end
            return send_rpc_request(self, opts)
        end
        return connection
    end
end

local function patch_steering_responses()
    -- Keep a rejected steering message from ending the running prompt
    local finish = require('plugin-config.codecompanion.helpers').acp.finish_steering
    local connection = require('codecompanion.acp')
    local store = connection.store_rpc_response
    connection.store_rpc_response = function(self, response)
        if not vim.startswith(tostring(response.id), 'steer:') then
            return store(self, response)
        end
        finish(self, response.id, response.result, response.error)
    end
end

local function patch_image_paths()
    -- ACP image blocks discard local paths, so persist each path as hidden text
    -- that can be recovered when the agent session is restored
    local Chat = require('codecompanion.interactions.chat')
    local add_image_message = Chat.add_image_message

    Chat.add_image_message = function(self, image, opts)
        if image.path then
            self:add_message({
                role = 'user',
                content = 'Image path: ' .. image.path,
            }, { visible = false })
        end
        return add_image_message(self, image, opts)
    end
end

local function patch_acp_context_window()
    -- Preserve the context size reported with ACP token usage because
    -- CodeCompanion otherwise discards it
    local Connection = require('codecompanion.acp')
    local handle_message = Connection.handle_incoming_request_or_notification

    Connection.handle_incoming_request_or_notification = function(self, message)
        local update = type(message) == 'table'
            and vim.tbl_get(message, 'params', 'update')
        if
            update
            and update.sessionUpdate == 'usage_update'
            and type(update.size) == 'number'
        then
            local chat = self:get_chat(message.params.sessionId)
            local models = self:get_models()
            local model = models and models.currentModelId
            if chat and model then
                chat.context_windows = chat.context_windows or {}
                chat.context_windows[model] = update.size
            end
        end

        return handle_message(self, message)
    end
end

local function patch_acp_turn_completion()
    -- Report interrupted turns as errors and wait for Codex to finish /goal
    local Connection = require('codecompanion.acp')
    local Prompt = require('codecompanion.acp.prompt_builder')
    local handle_message = Connection.handle_incoming_request_or_notification
    local handle_done = Prompt.handle_done

    Prompt.handle_done = function(self, reason)
        local conn = self.connection
        -- The chat completion handler ignores the stop reason and assumes success
        if conn.chat and reason and reason ~= 'end_turn' then
            conn.chat.status = 'error'
        end
        if not conn.chat or conn.adapter.name ~= 'codex' or reason ~= 'end_turn' then
            return handle_done(self, reason)
        end
        -- Codex answers /goal after the first turn and starts the rest itself
        -- Each new idle interval replaces the timer for the previous turn
        local timer
        timer = vim.defer_fn(function()
            if
                conn._active_prompt == self
                and self._idle_timer == timer
                and self._codex_status ~= 'active'
            then
                handle_done(self, reason)
            end
        end, 200)
        self._idle_timer = timer
    end

    Connection.handle_incoming_request_or_notification = function(self, message)
        local prompt = self._active_prompt
        local params = type(message) == 'table' and message.params
        local status = prompt
            and params
            and params.sessionId == self.session_id
            and vim.tbl_get(params, 'update', '_meta', 'codex', 'threadStatus', 'type')
        if status and status ~= prompt._codex_status then
            prompt._codex_status = status
            if prompt._idle_timer then
                if status == 'active' then
                    prompt.handlers.message_chunk('\n\n')
                else
                    prompt:handle_done('end_turn')
                end
            end
        end
        return handle_message(self, message)
    end
end

-- Code review
local function patch_review_comments()
    -- A stray .git directory makes CodeCompanion try to snapshot a non-repo
    local baseline = require('codecompanion.interactions.code_review.baseline')
    baseline.get_root = function()
        return u.git_root(vim.uv.cwd())
    end

    local review = require('codecompanion.interactions.code_review')
    local ui = require('codecompanion.interactions.code_review.ui')
    -- Upstream skips absolute paths when redrawing pending comments
    for _, method in ipairs({ 'refresh', 'render' }) do
        local redraw = ui[method]
        ui[method] = function(buffer)
            redraw(buffer)
            for index, comment in ipairs(review.pending()) do
                local buf = vim.fn.getbufinfo(buffer or comment.path)[1]
                if buf and buf.loaded == 1 and buf.name == comment.path then
                    ui.place_comment({
                        bufnr = buf.bufnr,
                        row = math.min(comment.start_line, buf.linecount) - 1,
                        comment = comment.comment,
                        index = index,
                    })
                end
            end
        end
    end
end

-- Setup
function M.apply()
    if applied then
        return
    end

    patch_attachment_notifications()
    patch_acp_model_choices()
    patch_tool_approval_notification()
    patch_acp_cwd()
    patch_steering_responses()
    patch_image_paths()
    patch_acp_context_window()
    patch_acp_turn_completion()
    patch_review_comments()

    applied = true
end

return M
