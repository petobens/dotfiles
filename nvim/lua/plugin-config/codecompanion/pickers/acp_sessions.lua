local adapters = require('plugin-config.codecompanion.adapters')
local cli = require('plugin-config.codecompanion.cli')
local codecompanion = require('codecompanion')
local registry = require('codecompanion.interactions.shared.registry')
local utils = require('codecompanion.utils')

local state_helpers = require('plugin-config.codecompanion.helpers').state
local picker_helpers = require('plugin-config.codecompanion.pickers.helpers')
local restore = require('plugin-config.codecompanion.pickers.acp_sessions.restore')
local store = require('plugin-config.codecompanion.pickers.acp_sessions.store')

local M = {}

local TITLE_WIDTH = picker_helpers.TITLE_WIDTH + 10
local ICONS = {
    current = picker_helpers.CURRENT_MARKER,
    loaded = '○',
    clock = '',
}

-- Helpers
local function open_session_map()
    local map = {}
    for _, entry in ipairs(registry.list()) do
        local chat = codecompanion.buf_get_chat(entry.bufnr)
        local sid = chat and chat.acp_connection and chat.acp_connection.session_id
        if sid then
            map[sid] = entry.bufnr
        end
    end
    return map
end

local function update_states(entries, chat)
    local open = open_session_map()
    local changed = false
    for _, e in ipairs(entries) do
        local bufnr = open[e.session_id]
        local marker = ' '
        if bufnr then
            marker = chat and bufnr == chat.bufnr and ICONS.current or ICONS.loaded
        end
        local status = state_helpers.get_turn_state(bufnr) or 'idle'
        if e.marker ~= marker or e.status ~= status then
            e.marker, e.status = marker, status
            changed = true
        end
    end
    return changed
end

-- Picker entry presentation
local function adapter_label(name)
    return ({ claude_code = 'Claude', codex = 'Codex' })[name] or name
end

local function fmt_weight(size)
    local k = (size or 0) / 4 / 1000
    return k >= 1 and string.format('~%.1fk', k) or string.format('~%d', (size or 0) / 4)
end

local function make_display(entries)
    local title_w, model_w, id_w, weight_w, time_w = 0, 0, 0, 0, 0
    for _, e in ipairs(entries) do
        e.display_title = picker_helpers.trim_chars(e.title or e.session_id, TITLE_WIDTH)
        local model = state_helpers.format_model_label(e.adapter, e.model)
        e.display_model = state_helpers.format_model_effort_label(model, e.effort)
        e.display_id = e.session_id and e.session_id:sub(-7) or '?'
        e.display_weight = fmt_weight(e.size)
        e.display_time = e.updated_at and utils.make_relative(e.updated_at) or '?'
        e.display_timestamp = e.updated_at and os.date('%Y-%m-%d %H:%M', e.updated_at)
            or '?'
        title_w = math.max(title_w, vim.fn.strdisplaywidth(e.display_title))
        model_w = math.max(model_w, vim.fn.strdisplaywidth(e.display_model))
        id_w = math.max(id_w, vim.fn.strdisplaywidth(e.display_id))
        weight_w = math.max(weight_w, vim.fn.strdisplaywidth(e.display_weight))
        time_w = math.max(time_w, vim.fn.strdisplaywidth(e.display_time))
    end

    return function(picker_entry)
        local e = picker_entry.value
        local status = state_helpers.turn_states[e.status]
        local prefix = e.marker .. ' ' .. status.icon
        local icon = state_helpers.provider_icon(e.adapter)
        local title = picker_helpers.pad_right(e.display_title, title_w)
        local model = picker_helpers.pad_right(e.display_model, model_w)
        local id = picker_helpers.pad_right(e.display_id, id_w)
        local weight_pad = string.rep(
            ' ',
            math.max(weight_w - vim.fn.strdisplaywidth(e.display_weight), 0)
        )
        local time = picker_helpers.pad_right(e.display_time, time_w)
        local cwd = e.cwd and vim.fn.fnamemodify(e.cwd, ':~') or ''
        local meta = string.format(
            '(%s)%s   %s %s (%s)',
            e.display_weight,
            weight_pad,
            ICONS.clock,
            time,
            e.display_timestamp
        )
        local line = string.format(
            '%s %s  %s  %s  %s  %s  %s',
            prefix,
            icon,
            title,
            model,
            id,
            meta,
            cwd
        )
        local title_start = #prefix + 1 + #icon + 2
        local title_end = title_start + #title
        local model_end = title_end + 2 + #model
        local current = e.marker == ICONS.current
        return line,
            {
                { { 0, #e.marker }, current and 'Title' or 'Comment' },
                { { #e.marker + 1, #prefix }, status.hl },
                { { title_start, title_end }, current and 'Title' or 'Normal' },
                { { model_end + 1, #line }, 'Comment' },
            }
    end
end

local function make_finder(entries, previous)
    local display = make_display(entries)
    local existing = {}
    for _, entry in ipairs(previous and previous.results or {}) do
        existing[entry.value] = entry
    end
    return require('telescope.finders').new_table({
        results = entries,
        entry_maker = function(e)
            -- Telescope follows selections by entry identity across refreshes
            local entry = existing[e] or { value = e }
            entry.display = display
            entry.ordinal = table.concat({
                adapter_label(e.adapter),
                e.title or '',
                e.session_id,
                e.display_time,
                e.display_timestamp,
                e.cwd or '',
            }, ' ')
            return entry
        end,
    })
end

-- Picker actions
local function picker_mappings(chat, entries)
    local actions = require('telescope.actions')
    local action_state = require('telescope.actions.state')

    return function(prompt_bufnr, map)
        local current = action_state.get_current_picker(prompt_bufnr)
        -- Telescope also attaches mappings when resuming a cached picker
        local function refresh()
            if not vim.api.nvim_buf_is_loaded(prompt_bufnr) then
                return
            end
            if update_states(entries, chat) then
                -- Reuse the finder so marked sessions survive status updates
                current:refresh()
            end
            vim.defer_fn(refresh, 1000)
        end
        update_states(entries, chat)
        vim.defer_fn(refresh, 1000)

        local session_selected = false
        vim.api.nvim_create_autocmd('BufWipeout', {
            buf = prompt_bufnr,
            once = true,
            desc = 'Prune ACP sessions after dismissing the picker',
            callback = function()
                if not session_selected then
                    store.ensure_periodic_prune()
                end
            end,
        })

        -- Telescope's global selection can still belong to the previous picker
        local function selected_entries()
            local selections = current:get_multi_selection()
            return #selections > 0 and selections or { current:get_selection() }
        end

        local selection_hl =
            vim.api.nvim_get_hl(0, { name = 'TelescopeSelection', link = false })
        selection_hl.bold = true
        vim.api.nvim_set_hl(0, 'CodeCompanionSessionSelection', selection_hl)
        vim.wo[current.results_win].winhighlight = table.concat(
            vim.tbl_filter(function(part)
                return part ~= ''
            end, {
                vim.wo[current.results_win].winhighlight,
                'TelescopeSelection:CodeCompanionSessionSelection',
            }),
            ','
        )

        actions.select_default:replace(function()
            local selections = selected_entries()
            if #selections == 0 then
                return
            end
            session_selected = true
            actions.close(prompt_bufnr)
            for _, selection in ipairs(selections) do
                local entry = selection.value
                local bufnr = open_session_map()[entry.session_id]
                if bufnr then
                    codecompanion.restore(bufnr)
                else
                    restore.load(chat, entry)
                end
            end
        end)

        local function delete()
            local selections = selected_entries()
            if #selections == 0 then
                return
            end
            local deleted = {}
            for _, selection in ipairs(selections) do
                if store.delete(selection.value.path) then
                    deleted[selection.value] = true
                end
            end
            for i = #entries, 1, -1 do
                if deleted[entries[i]] then
                    table.remove(entries, i)
                end
            end
            local n = vim.tbl_count(deleted)
            if n > 0 then
                current:refresh(
                    make_finder(entries, current.finder),
                    { reset_prompt = false }
                )
            end
            utils.notify(
                string.format('Deleted %d session%s', n, n == 1 and '' or 's'),
                n > 0 and vim.log.levels.INFO or vim.log.levels.WARN
            )
        end

        local function map_session(key, action)
            map({ 'i', 'n' }, key, function()
                local selection = current:get_selection()
                if selection then
                    session_selected = true
                    actions.close(prompt_bufnr)
                    action(selection.value)
                end
            end)
        end

        local function launch(adapter)
            return function(entry)
                local bufnr = open_session_map()[entry.session_id]
                if bufnr then
                    return cli.open_chat(adapter, codecompanion.buf_get_chat(bufnr))
                end
                local id = adapter == entry.adapter and entry.session_id or nil
                cli.open_tmux(adapter, entry.cwd, id)
            end
        end
        map_session('<A-1>', launch('codex'))
        map_session('<A-2>', launch('claude_code'))
        map_session('<C-y>', function(entry)
            vim.fn.setreg('+', entry.session_id)
        end)
        map('n', 'd', delete)
        map('i', '<A-d>', delete)
        return true
    end
end

-- Background title refresh
local function refresh_titles(picker, entries)
    local cmd = { 'ai_session_title', '--paths' }
    for i = 1, math.min(15, #entries) do
        cmd[#cmd + 1] = entries[i].path
    end
    local key = adapters.cached_openai_key()
    local opts = { text = true, env = { OPENAI_API_KEY = key } }
    vim.system(cmd, opts, function(obj)
        if
            obj.code ~= 0
            or tonumber((obj.stdout or ''):match('generated (%d+)')) == 0
        then
            return
        end
        vim.schedule(function()
            if
                not picker.prompt_bufnr
                or not vim.api.nvim_buf_is_valid(picker.prompt_bufnr)
            then
                return
            end
            if store.refresh_titles(entries) then
                picker:refresh(make_finder(entries, picker.finder), {
                    reset_prompt = false,
                    multi = picker._multi,
                })
            end
        end)
    end)
end

-- Picker orchestration
local function browse(chat)
    local entries = store.list()
    if #entries == 0 then
        return utils.notify('No ACP sessions found', vim.log.levels.INFO)
    end

    local pickers = require('telescope.pickers')
    local conf = require('telescope.config').values

    local picker = pickers.new({}, {
        prompt_title = string.format(
            'ACP Sessions (%s current %s loaded | tmux: Alt+1 Codex, Alt+2 Claude'
                .. ' | Ctrl+y yank ID, Alt+d delete)',
            ICONS.current,
            ICONS.loaded
        ),
        finder = make_finder(entries),
        sorter = conf.generic_sorter({}),
        selection_strategy = 'follow',
        tiebreak = function()
            return false
        end,
        attach_mappings = picker_mappings(chat, entries),
    })
    picker:find()
    refresh_titles(picker, entries)
end

function M.browse(chat)
    store.after_prune(function()
        browse(chat)
    end)
end

return M
