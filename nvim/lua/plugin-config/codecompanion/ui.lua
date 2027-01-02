local codecompanion = require('codecompanion')
local devicons = require('nvim-web-devicons')
local tool_labels = require('codecompanion.interactions.chat.tools.labels')

local u = require('utils')
local acp_helpers = require('plugin-config.codecompanion.helpers').acp
local state_helpers = require('plugin-config.codecompanion.helpers').state
local usage_helpers = require('plugin-config.codecompanion.helpers').usage
local review = require('plugin-config.codecompanion.loops').review

local M = {}

local get_turn_state = state_helpers.get_turn_state
local set_turn_state = state_helpers.set_turn_state

-- Title and footer rendering
local function truncate(text, max_width)
    text = text:gsub('%s+', ' ')
    if vim.fn.strdisplaywidth(text) <= max_width then
        return text
    end

    local length = vim.fn.strchars(text)
    repeat
        length = length - 1
        text = vim.fn.strcharpart(text, 0, length)
    until length == 0 or vim.fn.strdisplaywidth(text .. '…') <= max_width
    return text .. '…'
end

local function cwd_footer(chat)
    local cwd = vim.uv.cwd()
    if chat then
        -- Agents run at the git root (see patch_acp_cwd), so reflect that
        if not chat.opts.cwd or chat.opts.cwd == '' then
            chat.opts.cwd = u.git_root(cwd) or cwd
        end
        cwd = chat.opts.cwd
    end

    return cwd and cwd:match('([^/]+/[^/]+)$') or ''
end

local function chat_title(chat)
    -- Status counts cover every open chat, while the trailing title is local
    local counts, open_chat_count = state_helpers.get_turn_state_counts()
    local prefix = '󰭹' .. state_helpers.superscript(open_chat_count)
    local statuses = {}
    for _, state in ipairs({ 'attention', 'running', 'waiting', 'ready', 'stopped' }) do
        if counts[state] then
            local icon = state_helpers.turn_states[state].icon
            table.insert(statuses, icon .. state_helpers.superscript(counts[state]))
        end
    end
    if #statuses > 0 then
        prefix = prefix .. ' (' .. table.concat(statuses, ' ') .. ')'
    end

    prefix = prefix .. ' · '
    local width = vim.api.nvim_win_get_width(chat.ui.winnr) - 4
    local available = math.max(1, width - vim.fn.strdisplaywidth(prefix))
    local name = truncate(state_helpers.get_chat_title(chat), available)
    return { { prefix .. name, 'FloatTitle' } }
end

local function chat_footer(chat)
    local chat_number = state_helpers.get_chat_number({ bufnr = chat.bufnr }):sub(2)
    local adapter = chat.adapter
    local model_label = state_helpers.get_chat_model_effort_label(chat):gsub('^gpt%-', '')
    local parts = {
        string.format(
            '%s %s:%s',
            state_helpers.provider_icon(adapter and adapter.name),
            chat_number,
            model_label
        ),
    }
    if adapter and acp_helpers.mode_label(chat) then
        table.insert(parts, ' Plan')
    end
    local cwd = cwd_footer(chat)
    local cwd_index = #parts + 1
    if cwd ~= '' then
        table.insert(parts, ' ' .. cwd)
    end
    local turns = string.format(' %d', state_helpers.get_cycle_count(chat))
    if chat._last_duration then
        turns = turns .. ' (' .. chat._last_duration .. ')'
    end
    local turns_index = #parts + 1
    table.insert(parts, turns)
    table.insert(parts, string.format(' %s', state_helpers.format_context_usage(chat)))
    local usage = adapter and usage_helpers.get(adapter.name)
    if usage and usage.pct then
        local pct = string.format('%s%.0f%%', usage.cached and '~' or '', usage.pct)
        table.insert(parts, ' ' .. usage.window .. ' ' .. pct)
    elseif usage then
        table.insert(parts, ' n/a')
    end

    -- Neovim clips the chat number first when a centered footer overflows
    local width = vim.api.nvim_win_get_width(chat.ui.winnr)
    local reset = usage and usage.reset and ' (' .. usage.reset .. ')' or ''
    local footer = table.concat(parts, ' · ') .. reset
    if vim.fn.strdisplaywidth(footer) <= width then
        return footer
    end
    -- Tighten spacing before dropping any information
    for i, part in ipairs(parts) do
        parts[i] = part:gsub(' ', '', 1)
    end
    footer = table.concat(parts, ' ') .. reset
    if vim.fn.strdisplaywidth(footer) > width then
        table.remove(parts, turns_index)
        footer = table.concat(parts, ' ') .. reset
    end
    if cwd ~= '' and vim.fn.strdisplaywidth(footer) > width then
        table.remove(parts, cwd_index)
        footer = table.concat(parts, ' ') .. reset
    end
    if vim.fn.strdisplaywidth(footer) <= width then
        return footer
    end
    return truncate(table.concat(parts, ' '), width)
end

-- Window refresh
local function refresh_chat_footer(bufnr)
    local chat = codecompanion.buf_get_chat(bufnr)
    if not chat or not chat.ui:is_visible() then
        return
    end
    vim.api.nvim_win_set_config(chat.ui.winnr, {
        footer = chat_footer(chat),
        footer_pos = 'center',
    })
end

local function refresh_all_chat_titles(event)
    state_helpers.for_each_open_chat(function(chat)
        -- Hidden chats can retain a window ID now used by another chat
        if chat.ui:is_visible() then
            vim.api.nvim_win_set_config(chat.ui.winnr, {
                title = chat_title(chat),
                footer = event and event.event == 'WinResized' and chat_footer(chat)
                    or nil,
            })
        end
    end)
end

local function refresh_chat_usage(bufnr)
    local chat = codecompanion.buf_get_chat(bufnr)
    if not chat or not chat.adapter then
        return
    end
    local name = chat.adapter.name
    usage_helpers.refresh(name, function()
        -- The user may have switched chats while the shared request was in flight
        state_helpers.for_each_open_chat(function(other)
            if other.adapter and other.adapter.name == name then
                refresh_chat_footer(other.bufnr)
            end
        end)
    end)
end

local function notify_chat_done(chat)
    if not chat then
        return
    end

    local message = string.format(
        '%s finished (%s)',
        state_helpers.get_chat_model_label(chat),
        state_helpers.get_chat_name(chat)
    )
    vim.api.nvim_echo({ { message, 'DiagnosticOk' } }, true)
end

-- Chat display
function M.llm_role(adapter)
    local adapter_name = adapter.formatted_name or adapter.name or 'unknown'
    local model = state_helpers.get_adapter_model(adapter) or 'unknown'
    local effort = state_helpers.get_adapter_effort(adapter)
    if effort then
        model = string.format('%s %s', model, effort)
    end
    return string.format(
        '%s (%s) |  %s',
        adapter_name,
        model,
        os.date('%Y-%m-%d %H:%M:%S')
    )
end

function M.chat_display()
    return {
        intro_message = '',
        title = { position = false },
        input = { layout = 'buffer' },
        icons = {
            sync_all = ' ',
            sync_diff = ' ',
        },
        window = {
            layout = 'float',
            border = 'rounded',
            height = vim.o.lines - 5,
            width = 0.461,
            relative = 'editor',
            col = vim.o.columns,
            row = 1,
        },
    }
end

-- Spinner
vim.api.nvim_set_hl(0, 'CodeCompanionSpinner', { fg = '#7f848e' })

local spinner_frames = {
    '⢎ ',
    '⠎⠁',
    '⠊⠑',
    '⠈⠱',
    ' ⡱',
    '⢀⡰',
    '⢄⡠',
    '⢆⡀',
}
local spinner_ns = vim.api.nvim_create_namespace('codecompanion_spinner')
local spinners = {}

local function update_spinner(bufnr)
    local current = spinners[bufnr]
    if not current or not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    local winnr = vim.fn.bufwinid(bufnr)
    if winnr == -1 or not vim.api.nvim_win_is_valid(winnr) then
        return
    end

    vim.api.nvim_buf_set_extmark(
        bufnr,
        spinner_ns,
        vim.api.nvim_buf_line_count(bufnr) - 1,
        0,
        {
            id = 1,
            virt_text = {
                { spinner_frames[current.index], 'CodeCompanionSpinner' },
            },
            virt_text_pos = 'right_align',
        }
    )
    current.index = current.index % #spinner_frames + 1
end

local function clear_spinner(bufnr)
    local current = spinners[bufnr]
    if not current then
        return
    end

    current.timer:stop()
    current.timer:close()
    if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, spinner_ns, 0, -1)
    end
    spinners[bufnr] = nil
end

local function start_spinner(bufnr)
    clear_spinner(bufnr)
    spinners[bufnr] = { timer = vim.uv.new_timer(), index = 1 }
    spinners[bufnr].timer:start(
        0,
        100,
        vim.schedule_wrap(function()
            update_spinner(bufnr)
        end)
    )
end

-- Setup
function M.setup()
    -- Re-sourcing replaces handlers instead of registering duplicates
    local group = vim.api.nvim_create_augroup('codecompanion_ui', { clear = true })

    -- Icons
    devicons.set_icon({
        codecompanion = { icon = ' ' },
    })
    devicons.set_icon_by_filetype({ codecompanion = 'codecompanion' })

    -- Chat window lifecycle
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = {
            'CodeCompanionChatCreated',
            'CodeCompanionChatOpened',
            'CodeCompanionChatTitle',
            'CodeCompanionACPChatRestored',
            'CodeCompanionBackgroundTitleSet',
            'CodeCompanionChatCleared',
            'CodeCompanionChatClosed',
        },
        desc = 'Refresh CodeCompanion chat windows',
        callback = function(e)
            local bufnr = e.data.bufnr
            local closed = e.match == 'CodeCompanionChatClosed'
            if closed or e.match == 'CodeCompanionChatCleared' then
                local chat = codecompanion.buf_get_chat(bufnr)
                if chat then
                    chat._title_refresh = nil
                    chat._acp_restored_messages = nil
                    chat._last_turn = nil
                    chat._last_duration = nil
                    chat._turn_started = nil
                    local state = get_turn_state(bufnr)
                    if state == 'ready' or state == 'stopped' then
                        set_turn_state(bufnr, nil)
                    end
                end
                clear_spinner(bufnr)
            end
            -- Wait for CodeCompanion to finish registering or removing the chat
            vim.schedule(function()
                if not closed then
                    refresh_chat_footer(bufnr)
                end
                refresh_all_chat_titles()
            end)
        end,
    })

    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionReviewStateChanged',
        desc = 'Refresh chat titles when a review starts or ends',
        callback = refresh_all_chat_titles,
    })

    vim.api.nvim_create_autocmd('WinResized', {
        group = group,
        desc = 'Refresh CodeCompanion chat titles and footers after resize',
        callback = refresh_all_chat_titles,
    })

    -- Read-state and notification cleanup
    vim.api.nvim_create_autocmd('BufEnter', {
        group = group,
        desc = 'Clear reviewed CodeCompanion chat notifications',
        callback = function(e)
            local state = get_turn_state(e.buf)
            if state ~= 'ready' and state ~= 'attention' and state ~= 'stopped' then
                return
            end

            -- Attention stays active until its approval is handled
            vim.api.nvim_echo({ { '' } }, false)
            if state ~= 'attention' then
                set_turn_state(e.buf, nil)
                refresh_all_chat_titles()
            end
        end,
    })

    -- The chat may belong to another repository; refresh all visible Git statuses
    vim.api.nvim_create_autocmd('User', {
        desc = 'Refresh Fugitive after CodeCompanion agent changes',
        group = group,
        pattern = { 'CodeCompanionChatDone', 'CodeCompanionChatStopped' },
        callback = function()
            vim.fn['fugitive#DidChange'](0, 1)
        end,
    })

    -- Footer values that change when a turn ends or a session is restored
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = {
            'CodeCompanionChatDone',
            'CodeCompanionChatStopped',
            'CodeCompanionACPChatRestored',
        },
        desc = 'Refresh CodeCompanion chat footer',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end
            vim.defer_fn(function()
                refresh_chat_footer(bufnr)
            end, 50)
        end,
    })

    -- ACP usage fetched after chat lifecycle events
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = {
            'CodeCompanionChatCreated',
            'CodeCompanionChatOpened',
            'CodeCompanionChatDone',
            'CodeCompanionChatStopped',
        },
        desc = 'Refresh CodeCompanion usage limit',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end
            vim.defer_fn(function()
                refresh_chat_usage(bufnr)
            end, 50)
        end,
    })

    -- Footer identity after adapter or model changes
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = { 'CodeCompanionChatAdapter', 'CodeCompanionChatModel' },
        desc = 'Refresh CodeCompanion chat adapter display',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end
            vim.schedule(function()
                refresh_chat_footer(bufnr)
                refresh_chat_usage(bufnr)
            end)
        end,
    })

    -- Plan mode in the footer
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionChatACPModeChanged',
        desc = 'Refresh CodeCompanion ACP mode display',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end
            vim.schedule(function()
                refresh_chat_footer(bufnr)
            end)
        end,
    })

    -- Tool approvals and turn state
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionToolApprovalRequested',
        desc = 'Mark CodeCompanion chat as needing attention',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end
            set_turn_state(bufnr, 'attention')
            refresh_all_chat_titles()
        end,
    })

    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionToolApprovalFinished',
        desc = 'Resume CodeCompanion chat after tool approval',
        callback = function(e)
            local choice = e.data and e.data.choice
            if choice ~= 'cancelled' and not tool_labels.is_rejection(choice) then
                vim.api.nvim_echo({ { '' } }, false)
            end

            local bufnr = e.data and e.data.bufnr
            if bufnr and get_turn_state(bufnr) == 'attention' then
                set_turn_state(bufnr, spinners[bufnr] and 'running' or nil)
                refresh_all_chat_titles()
            end
        end,
    })

    -- ChatDone omits the outcome, and the chat has already reset its status
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionChatCreated',
        desc = 'Remember when and how the last chat turn ended',
        callback = function(e)
            local chat = codecompanion.buf_get_chat(e.data.bufnr)
            -- Only user turns fire this callback, so tool requests keep the same start
            chat:add_callback('on_before_submit', function(c)
                c._turn_started = vim.uv.now()
            end)
            chat:add_callback('on_completed', function(c, data)
                c._last_duration = state_helpers.turn_duration(c)
                c._turn_started = nil
                c._last_turn = { at = os.time(), status = data.status }
            end)
        end,
    })

    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionChatSubmitted',
        desc = 'Start CodeCompanion chat turn UI',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
                return
            end

            set_turn_state(bufnr, 'running')
            refresh_all_chat_titles()
            start_spinner(bufnr)
        end,
    })

    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = { 'CodeCompanionChatDone', 'CodeCompanionChatStopped' },
        desc = 'Finish CodeCompanion chat turn UI',
        callback = function(e)
            local bufnr = e.data and e.data.bufnr
            if not bufnr then
                return
            end

            local chat = codecompanion.buf_get_chat(bufnr)
            if chat and review.in_loop(chat) then
                set_turn_state(bufnr, 'waiting')
            elseif
                e.match == 'CodeCompanionChatStopped'
                or (chat and chat._last_turn and chat._last_turn.status == 'error')
            then
                set_turn_state(bufnr, 'stopped')
            elseif vim.api.nvim_get_current_buf() == bufnr then
                set_turn_state(bufnr, nil)
            elseif get_turn_state(bufnr) ~= 'stopped' then
                -- Done can follow Stopped. Keep background cancellations visible
                set_turn_state(bufnr, 'ready')
                notify_chat_done(chat)
            end
            clear_spinner(bufnr)
            refresh_all_chat_titles()
        end,
    })

    -- Running inline requests, shown by the lualine codecompanion_inline component
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = { 'CodeCompanionInlineStarted', 'CodeCompanionInlineFinished' },
        desc = 'Track running CodeCompanion inline requests',
        callback = function(e)
            local data = e.data
            if not vim.api.nvim_buf_is_valid(data.bufnr) then
                return
            end

            local buf_vars = vim.b[data.bufnr]
            if e.match == 'CodeCompanionInlineStarted' then
                buf_vars.codecompanion_inline = {
                    id = data.id,
                    status = state_helpers.provider_icon(data.adapter.name)
                        .. ' '
                        .. u.icons.running,
                }
            elseif vim.tbl_get(buf_vars, 'codecompanion_inline', 'id') == data.id then
                -- An older request finishing must not clear a newer one's status
                buf_vars.codecompanion_inline = nil
            end
            require('lualine').refresh({ place = { 'statusline' } })
        end,
    })
end

return M
