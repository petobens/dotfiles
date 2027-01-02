local ACP = require('codecompanion.acp')
local codecompanion = require('codecompanion')
local config = require('codecompanion.config')
local registry = require('codecompanion.interactions.shared.registry')
local u = require('utils')

local M = {
    repo = {},
    state = {},
    chat = {},
    window = {},
    acp = {},
    usage = {},
}

-- Repository paths and Git
-- Chat and Fugitive buffers can belong to a different worktree than Neovim's cwd
function M.repo.current_dir()
    local chat = codecompanion.buf_get_chat(0)
    if chat and chat.opts.cwd then
        return chat.opts.cwd
    end
    if vim.bo.filetype == 'fugitive' then
        local tree = vim.fn.FugitiveWorkTree()
        return tree ~= '' and tree or vim.fn.FugitiveGitDir()
    end
    return u.buffer_dir()
end

function M.repo.git_root_or_notify(path)
    local root = u.git_root(path)
    if root then
        return root
    end

    vim.notify(
        'Not inside a Git repository. Could not determine the project root.',
        vim.log.levels.ERROR
    )
    return nil
end

function M.repo.git(args, cwd)
    local result =
        vim.system(vim.list_extend({ 'git' }, args), { cwd = cwd, text = true }):wait()
    if result.code ~= 0 then
        -- Some failures, such as merge conflicts, are reported on stdout
        vim.notify(vim.trim(result.stdout .. result.stderr), vim.log.levels.ERROR)
        return nil
    end
    return result.stdout
end

-- List the repository's worktrees with the main checkout first
function M.repo.worktrees(path)
    local root = u.git_root(path)
    if not root then
        return vim.notify('No worktrees: not a Git repository: ' .. path)
    end
    local listing = M.repo.git({ 'worktree', 'list', '--porcelain', '-z' }, root)
    if not listing then
        return nil
    end
    local trees = {}
    for line in listing:gmatch('[^%z]+') do
        local tree_path = line:match('^worktree (.+)')
        local branch = line:match('^branch refs/heads/(.+)')
        if tree_path then
            trees[#trees + 1] = { path = tree_path }
        elseif branch then
            trees[#trees].branch = branch
        elseif line:match('^HEAD ') and not line:match('^HEAD 0+$') then
            -- Git reports an all-zero HEAD before a branch's first commit
            trees[#trees].head = line:sub(6)
        elseif line:match('^locked') then
            trees[#trees].locked = true
        elseif line:match('^prunable') then
            trees[#trees].prunable = true
        end
    end
    return trees, root
end

-- Turn state shared by chat titles and picker rows
M.state.turn_states = {
    attention = { icon = '', hl = 'DiagnosticWarn' },
    running = { icon = u.icons.running, hl = 'DiagnosticInfo' },
    waiting = { icon = '', hl = 'Comment' },
    ready = { icon = '●', hl = 'DiagnosticOk' },
    done = { icon = '✓', hl = 'Comment' },
    interrupted = { icon = '×', hl = 'DiagnosticError' },
    stopped = { icon = '×', hl = 'DiagnosticError' },
    idle = { icon = ' ', hl = 'Comment' },
}

local superscript_digits = {
    ['0'] = '⁰',
    ['1'] = '¹',
    ['2'] = '²',
    ['3'] = '³',
    ['4'] = '⁴',
    ['5'] = '⁵',
    ['6'] = '⁶',
    ['7'] = '⁷',
    ['8'] = '⁸',
    ['9'] = '⁹',
}

function M.state.get_turn_state(bufnr)
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        return vim.b[bufnr].codecompanion_turn_state
    end
end

function M.state.set_turn_state(bufnr, state)
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        vim.b[bufnr].codecompanion_turn_state = state
    end
end

function M.state.turn_duration(chat)
    local start = chat and chat._turn_started
    if start then
        local seconds = math.floor((vim.uv.now() - start) / 1000)
        return string.format('%d:%02d', math.floor(seconds / 60), seconds % 60)
    end
end

function M.state.superscript(number)
    local formatted = tostring(number):gsub('%d', superscript_digits)
    return formatted
end

-- Chat names and numbers
local function get_chat_ordinal(bufnr)
    for i, chat_bufnr in ipairs(_G.codecompanion_buffers or {}) do
        if chat_bufnr == bufnr then
            return i
        end
    end
end

function M.state.get_chat_name(chat)
    local ordinal = get_chat_ordinal(chat.bufnr)
    if ordinal then
        return 'Chat ' .. ordinal
    end
    local entry = registry.get(chat.bufnr)
    return entry and entry.name ~= '' and entry.name or 'Chat ' .. chat.bufnr
end

function M.state.get_chat_label(chat)
    local label = M.state.get_chat_name(chat)
    local title = chat.title
    if title and title ~= '' then
        label = string.format('%s · %s', label, title)
    end

    return label
end

function M.state.get_chat_title(chat, entry)
    local accepted_title = chat
        and (
            chat._acp_session_loaded
            or chat._background_title_set
            or chat._title_pinned
            or (chat.opts and chat.opts.title and chat.opts.title ~= '')
        )
    if accepted_title and chat.title and chat.title ~= '' then
        return chat.title
    end

    if entry and entry.name then
        local ordinal = get_chat_ordinal(entry.bufnr)
        return ordinal and ('Chat ' .. ordinal) or entry.name
    end

    return chat and M.state.get_chat_name(chat) or 'Chat'
end

function M.state.get_chat_number(entry)
    local number = get_chat_ordinal(entry and entry.bufnr)
        or (entry and entry.name or ''):match('Chat%s+(%d+)')
    return number and ('#' .. number) or ('#' .. tostring(entry and entry.bufnr or '?'))
end

-- Open chats and conversation history
function M.state.for_each_open_chat(callback)
    for _, entry in ipairs(codecompanion.buf_get_chat()) do
        callback(entry.chat, entry)
    end
end

function M.state.get_turn_state_counts()
    local counts = {}
    local open_chat_count = 0
    M.state.for_each_open_chat(function(chat)
        open_chat_count = open_chat_count + 1
        local state = M.state.get_turn_state(chat.bufnr)
        if state then
            counts[state] = (counts[state] or 0) + 1
        end
    end)
    return counts, open_chat_count
end

local function last_prompt(messages)
    for i = #messages, 1, -1 do
        local msg = messages[i]
        if
            msg.role == 'user'
            and not msg.context
            and not (msg.opts and msg.opts.visible == false)
            and type(msg.content) == 'string'
        then
            local text = vim.trim(msg.content)
            if text ~= '' and text ~= '[Request interrupted by user]' then
                return msg.content
            end
        end
    end
end

function M.state.get_last_user_prompt(chat)
    chat = chat or codecompanion.last_chat()
    if chat then
        -- ACP renders replayed turns without adding them to chat.messages
        return last_prompt(chat.messages)
            or last_prompt(chat._acp_restored_messages or {})
    end
end

function M.state.get_cycle_count(chat)
    return (chat and chat.cycle) or 0
end

-- Model and effort labels
function M.state.get_adapter_model(adapter)
    -- ACP model changes live on the connection, not the adapter defaults
    local model
    M.state.for_each_open_chat(function(chat)
        if model or chat.adapter ~= adapter or not chat.acp_connection then
            return
        end

        local models = chat.acp_connection:get_models()
        model = models and models.currentModelId
    end)

    return model
        or vim.tbl_get(adapter, 'defaults', 'session_config_options', 'model')
        or vim.tbl_get(adapter, 'defaults', 'model')
end

function M.state.format_model_label(adapter, model)
    local adapter_name = type(adapter) == 'table' and adapter.name or adapter
    local labels = { claude_code = 'Claude', codex = 'Codex' }
    if not model then
        return labels[adapter_name] or adapter_name or 'unknown'
    end

    if adapter_name == 'claude_code' then
        model = model:gsub('^claude%-', ''):gsub('%-%d%d%d%d%d%d%d%d$', '')
        model = model:gsub('(%d+)%-(%d+)$', '%1.%2')
    end

    return model
end

function M.state.get_chat_model_label(chat)
    local adapter = chat and chat.adapter
    if not adapter then
        return 'unknown'
    end

    local connection = chat.acp_connection
    local models = connection and connection:get_models()
    local model = models and models.currentModelId or M.state.get_adapter_model(adapter)
    if adapter.name == 'claude_code' and models then
        -- IDs such as opus[1m] omit the version supplied in the display name
        for _, option in ipairs(models.availableModels or {}) do
            if option.modelId == model then
                local family, version = (option.name or '')
                    :lower()
                    :gsub('^claude%s+', '')
                    :match('^(%a+)%s+(%d+%.?%d*)')
                if family and version then
                    model = family .. '-' .. version
                end
                break
            end
        end
    end
    return M.state.format_model_label(adapter, model)
end

function M.state.get_adapter_effort(adapter)
    local effort = vim.tbl_get(adapter, 'defaults', 'effort')

    if effort and effort ~= '' and effort ~= 'none' then
        return tostring(effort)
    end
end

function M.state.format_model_effort_label(model, effort)
    local code = ({ low = 'L', medium = 'M', high = 'H', xhigh = 'X' })[effort]
    return code and string.format('%s (%s)', model, code) or model
end

function M.state.get_chat_model_effort_label(chat)
    local adapter = chat and chat.adapter
    local effort = adapter and M.state.get_adapter_effort(adapter)
    local option_id = adapter
        and ({ claude_code = 'effort', codex = 'reasoning_effort' })[adapter.name]
    local connection = chat and chat.acp_connection
    if connection and option_id then
        local option = vim.iter(connection:get_config_options()):find(function(item)
            return item.id == option_id
        end)
        effort = option and option.currentValue or effort
    end

    return M.state.format_model_effort_label(M.state.get_chat_model_label(chat), effort)
end

function M.state.provider_icon(name)
    name = (name or ''):lower()
    if name:find('claude') then
        return '' -- cod-claude
    elseif name:find('codex') or name:find('openai') then
        return '' -- cod-openai
    end
    return '󰚩' -- md-robot
end

-- Context usage
local function get_chat_context_window(chat)
    if type(chat) ~= 'table' then
        return nil
    end

    local adapter = chat.adapter
    local connection = chat.acp_connection
    local models = connection and connection:get_models()
    local model = models and models.currentModelId or M.state.get_adapter_model(adapter)
    if not model then
        return nil
    end

    local context_window = chat.context_windows and chat.context_windows[model]
    if type(context_window) == 'number' then
        return context_window
    end

    context_window = vim.tbl_get(
        adapter,
        'schema',
        'model',
        'choices',
        model,
        'meta',
        'context_window'
    )
    if type(context_window) == 'number' then
        return context_window
    end

    return nil
end

local function format_token_count(tokens)
    return string.format('%.1fk', tokens / 1000)
end

function M.state.format_context_usage(chat)
    local tokens = (chat and chat.tokens) or 0

    local max_ctx = get_chat_context_window(chat)
    if not max_ctx then
        return format_token_count(tokens) .. ' (ctx?)'
    end

    return string.format(
        '%.1f%% (%s)',
        (tokens / max_ctx) * 100,
        format_token_count(tokens)
    )
end

-- ACP agent config files
function M.acp.claude_config()
    local text = u.read_file(vim.env.HOME .. '/.claude/settings.json')
    local ok, settings =
        pcall(vim.json.decode, text or '', { luanil = { object = true } })
    if not ok or type(settings) ~= 'table' then
        return {}
    end
    return {
        model = settings.model,
        effort = settings.effortLevel,
        mode = vim.tbl_get(settings, 'permissions', 'defaultMode'),
    }
end

function M.acp.codex_config()
    local text = u.read_file(vim.env.HOME .. '/.codex/config.toml') or ''
    local settings = {}
    -- Read only top-level strings so profile overrides stay local to their profile
    for line in text:gmatch('[^\r\n]+') do
        if line:match('^%s*%[') then
            break
        end
        local key, value = line:match([[^%s*([%w_]+)%s*=%s*["']([^"']+)]])
        if key == 'model' then
            settings.model = value
        elseif key == 'model_reasoning_effort' then
            settings.effort = value
        end
    end
    return settings
end

-- ACP steering
-- Ignore late replies and timeouts for completed requests
function M.acp.finish_steering(conn, id, result, err)
    local callback = conn._pending_callbacks[id]
    if callback then
        conn._pending_callbacks[id] = nil
        callback(result and result.outcome, err and err.message)
    end
end

function M.acp.steer(chat)
    local conn, turn = chat.acp_connection, chat.current_request
    local warn = vim.log.levels.WARN
    if not conn or not turn or not turn.prompt then
        return vim.notify('No running ACP turn', warn)
    end
    if not vim.tbl_get(conn._agent_info, '_meta', 'steering', 'supported') then
        return vim.notify('This agent does not support steering', warn)
    end

    local session = conn.session_id
    local function current_session()
        return vim.api.nvim_buf_is_valid(chat.bufnr)
            and chat.acp_connection == conn
            and conn.session_id == session
            and not turn.cancelled
    end

    vim.ui.input({ prompt = 'Steer: ' }, function(input)
        local text = vim.trim(input or '')
        if text == '' or not current_session() then
            return
        end

        local function follow_up()
            -- Queue until the original prompt finishes on the client
            if chat.current_request == turn then
                return chat:btw(text)
            end
            local parser = require('codecompanion.interactions.chat.parser')
            if chat.current_request or parser.messages(chat, chat.header_line) then
                return vim.notify('Chat changed. Not sent: ' .. text, warn)
            end
            M.chat.submit_user_message(chat, text)
        end
        if chat.current_request ~= turn then
            return follow_up()
        end

        local id = 'steer:' .. conn._state.id_gen:next()
        local rpc = require('codecompanion.utils.jsonrpc')
        local request = rpc.request(id, '_session/steering', {
            sessionId = session,
            prompt = { { type = 'text', text = text } },
            -- Let CodeCompanion own the next turn if this one just finished
            _meta = { steering = { idleBehavior = 'promptRequired' } },
        })
        if not conn:write_message(conn.methods.encode(request) .. '\n') then
            local error_msg = 'Could not send steering message: ' .. text
            return vim.notify(error_msg, vim.log.levels.ERROR)
        end
        conn._pending_callbacks[id] = function(outcome, reason)
            if not current_session() then
                return
            elseif outcome == 'promptRequired' then
                return follow_up()
            elseif outcome ~= 'injected' then
                local warning = 'Steering: ' .. (reason or 'delivery unconfirmed')
                return vim.notify(warning .. '. Message: ' .. text, warn)
            end

            local message = { role = config.constants.USER_ROLE, content = text }
            -- Keep the correction in history without resending it on the next turn
            chat:add_message(message, { _meta = { sent = true } })
            if chat.current_request ~= turn then
                return vim.notify('Steered: ' .. text)
            end
            chat:add_buf_message(message, { force_role = true })
            chat:add_buf_message({ role = config.constants.LLM_ROLE, content = '' })
        end
        vim.defer_fn(function()
            M.acp.finish_steering(conn, id)
        end, 10000)
    end)
end

-- ACP session state
local function acp_value_is_plan(value)
    local text = (tostring(value.value or '') .. tostring(value.name or '')):lower()
    return text:find('plan', 1, true) ~= nil
end

local function acp_value_matches(value, expected)
    if not expected then
        return false
    end

    local normalized = tostring(expected):lower()
    return tostring(value.value or ''):lower() == normalized
        or tostring(value.name or ''):lower() == normalized
end

local function acp_default_mode(chat)
    local mode =
        vim.tbl_get(chat, 'adapter', 'defaults', 'session_config_options', 'mode')
    if type(mode) == 'function' then
        mode = mode(chat.adapter)
    end
    return mode
end

local function acp_mode(chat)
    local connection = chat and chat.acp_connection
    if not connection then
        return nil
    end

    local opt = vim.iter(connection:get_config_options()):find(function(opt)
        if opt.type ~= 'select' then
            return false
        end
        return vim.iter(ACP.flatten_config_options(opt.options or {}))
            :any(acp_value_is_plan)
    end)
    if not opt then
        return nil
    end

    local values = ACP.flatten_config_options(opt.options or {})
    local current = vim.iter(values):find(function(value)
        return value.value == opt.currentValue
    end) or { value = opt.currentValue, name = opt.currentValue }
    return opt,
        {
            value = current.value,
            name = current.name,
            is_plan = acp_value_is_plan(current),
        },
        values
end

function M.acp.mode_label(chat)
    local _, mode = acp_mode(chat)
    if mode and mode.is_plan then
        return 'plan'
    end
end

function M.acp.toggle_plan_mode(chat)
    if not chat or not chat.acp_connection then
        vim.notify('No ACP connection available', vim.log.levels.WARN)
        return
    end

    local opt, current, values = acp_mode(chat)
    if not opt then
        vim.notify('This ACP adapter does not expose a mode option', vim.log.levels.WARN)
        return
    end

    local want_plan = not (current and current.is_plan)
    local target = not want_plan
        and vim.iter(values):find(function(value)
            return value.value ~= opt.currentValue
                and acp_value_matches(value, acp_default_mode(chat))
        end)

    target = target
        or vim.iter(values):find(function(value)
            return value.value ~= opt.currentValue
                and acp_value_is_plan(value) == want_plan
        end)

    if not target then
        vim.notify(
            'No alternate ACP mode value is available for this adapter',
            vim.log.levels.WARN
        )
        return
    end

    if not chat.acp_connection:set_config_option(opt.id, target.value) then
        vim.notify('Failed to change ACP mode', vim.log.levels.ERROR)
        return
    end

    vim.notify('ACP mode: ' .. (target.name or target.value), vim.log.levels.INFO)
    vim.api.nvim_exec_autocmds('User', {
        pattern = 'CodeCompanionChatACPModeChanged',
        data = {
            bufnr = chat.bufnr,
            session_id = chat.acp_connection.session_id,
        },
    })
end

-- Usage limits
local usage_cache = {}
local usage_labels = { claude_code = 'Claude', codex = 'Codex' }
local usage_flags = { claude_code = '--claude', codex = '--codex' }
local usage_last_run = {}
local USAGE_TTL = 120

-- Run the ai_session_usage script and hand back its ANSI-stripped output
function M.usage.run(name, cb)
    vim.system({ 'ai_session_usage', usage_flags[name] }, { text = true }, function(obj)
        local out = (obj.stdout or ''):gsub('\27%[[0-9;]*m', ''):gsub('%s+$', '')
        cb(out)
    end)
end

function M.usage.get(name)
    return usage_cache[name]
end

function M.usage.refresh(name, cb)
    if not usage_labels[name] then
        return
    end
    -- Throttle on time regardless of success so a rate-limited window can recover
    if os.time() - (usage_last_run[name] or 0) < USAGE_TTL then
        if cb then
            vim.schedule(cb)
        end
        return
    end
    usage_last_run[name] = os.time()
    M.usage.run(name, function(out)
        local label = usage_labels[name]
        local window, pct, reset =
            out:match(label .. '%s+(%d+[hd]):%s+([%d%.]+)%%%s+%(resets ([^)]+)%)')
        if not pct then
            window, pct = out:match(label .. '%s+(%d+[hd]):%s+([%d%.]+)')
        end
        usage_cache[name] = {
            pct = tonumber(pct),
            reset = reset,
            window = window,
            cached = out:find('(cached)', 1, true) ~= nil,
        }
        if cb then
            vim.schedule(cb)
        end
    end)
end

-- Chat attachments
local function get_or_create_chat()
    return codecompanion.last_chat() or codecompanion.chat()
end

function M.chat.add_context(files)
    local chat = get_or_create_chat()

    for _, file in ipairs(files) do
        local normalized_file = vim.fs.normalize(file)
        local id = string.format('<file>%s</file>', normalized_file)

        -- ACP agents read files themselves; keep binary data out of chat history
        -- Add context manually because chat:add_context drops the path ACP needs
        chat:add_message({
            role = 'user',
            content = 'File path: ' .. normalized_file,
        }, {
            visible = false,
            context = { id = id, path = normalized_file },
            _meta = { tag = 'file' },
        })
        chat.context:add({ id = id, path = normalized_file })
    end

    M.window.focus_or_toggle_chat({ startinsert = false })
end

-- Keep JPEG copies of HEIC attachments so saved chats can still load them
local function image_attachment_path(path)
    path = vim.fs.normalize(path)
    local ext = vim.fs.ext(path):lower()
    if ext ~= 'heic' and ext ~= 'heif' then
        return path
    end

    local dir = vim.fs.joinpath(vim.env.HOME, 'Pictures', 'nvim-images')
    u.mk_non_dir(dir)
    local name = vim.fs.basename(path):gsub('%.[^.]+$', '.jpg')
    local output = vim.fs.joinpath(dir, name)
    local temporary = output .. '.tmp.jpg'
    local result = vim.system({
        'magick',
        path .. '[0]',
        '-auto-orient',
        '-quality',
        '92',
        temporary,
    }, { text = true }):wait()
    if result.code ~= 0 then
        vim.uv.fs_unlink(temporary)
        return nil, vim.trim(result.stderr)
    end
    local ok, err = vim.uv.fs_rename(temporary, output)
    if not ok then
        vim.uv.fs_unlink(temporary)
        return nil, err
    end
    return output
end

function M.chat.add_images(files)
    local image_utils = require('codecompanion.utils.images')
    local chat = get_or_create_chat()

    for _, file in ipairs(files) do
        local path, err = image_attachment_path(file)
        local image = path and image_utils.encode_image({ path = path, id = path }) or err
        if type(image) == 'string' then
            vim.notify(
                string.format('Could not encode %s: %s', file, image),
                vim.log.levels.ERROR
            )
        else
            chat:add_image_message(image)
        end
    end

    M.window.focus_or_toggle_chat({ startinsert = false })
end

-- Chat commands and messages
function M.chat.run_slash_command(name, opts)
    opts = opts or {}

    local chat = get_or_create_chat()
    local cmd = config.interactions.chat.slash_commands[name]

    if cmd and type(cmd.callback) == 'function' then
        cmd.callback(chat, opts)
        M.window.focus_or_toggle_chat({ startinsert = false })
    else
        vim.notify('Slash command not found: ' .. tostring(name), vim.log.levels.ERROR)
    end
end

function M.chat.submit_user_message(chat, content)
    chat:add_buf_message({
        role = config.constants.USER_ROLE,
        content = content,
    })
    chat:submit()
end

function M.chat.request_skill(chat, skill, request)
    M.chat.submit_user_message(
        chat,
        string.format('Use your `%s` skill to %s.', skill, request)
    )
end

-- Chat windows
function M.window.try_focus_chat_float()
    for _, win_id in ipairs(vim.api.nvim_list_wins()) do
        local conf = vim.api.nvim_win_get_config(win_id)
        local bufnr = vim.api.nvim_win_get_buf(win_id)
        -- Options and Telescope previews share the chat filetype
        if
            conf.focusable
            and conf.relative ~= ''
            and codecompanion.buf_get_chat(bufnr)
        then
            vim.api.nvim_set_current_win(win_id)
            return true
        end
    end

    return false
end

function M.window.focus_or_toggle_chat(opts)
    opts = opts or {}

    if M.window.try_focus_chat_float() then
        return
    end

    local startinsert = opts.startinsert
    if startinsert == nil then
        startinsert = next(codecompanion.buf_get_chat()) == nil
    end

    codecompanion.toggle_chat()

    if startinsert then
        local buf = vim.api.nvim_get_current_buf()
        vim.defer_fn(function()
            if vim.api.nvim_get_current_buf() == buf and vim.bo.modifiable then
                vim.cmd.startinsert()
            end
        end, 10)
    end
end

function M.window.toggle_cc_zoom()
    local win = vim.api.nvim_get_current_win()
    local win_config = vim.api.nvim_win_get_config(win)
    local saved = vim.w.cc_default_float_conf

    if saved then
        vim.api.nvim_win_set_config(win, saved)
        vim.w.cc_default_float_conf = nil
        return
    end

    vim.w.cc_default_float_conf = win_config
    vim.api.nvim_win_set_config(win, {
        relative = 'editor',
        row = 1,
        col = math.floor(vim.o.columns * 0.10),
        width = math.floor(vim.o.columns * 0.80),
        height = vim.o.lines - 4,
    })
end

return M
