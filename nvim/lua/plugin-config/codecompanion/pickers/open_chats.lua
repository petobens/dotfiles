local codecompanion = require('codecompanion')
local registry = require('codecompanion.interactions.shared.registry')

local cli = require('plugin-config.codecompanion.cli')
local helpers = require('plugin-config.codecompanion.helpers')
local state_helpers = helpers.state
local review = require('plugin-config.codecompanion.loops').review

local picker_helpers = require('plugin-config.codecompanion.pickers.helpers')
local trim_chars = picker_helpers.trim_chars
local pad_right = picker_helpers.pad_right
local TITLE_WIDTH = picker_helpers.TITLE_WIDTH
local M = {}

-- Build the telescope `display` function, capturing column widths shared by
-- all rows so they only get computed once.
local function make_display(entries)
    local model_w, title_w, number_w, progress_w = 0, 0, 0, 0
    local show_elapsed = false
    for _, e in ipairs(entries) do
        show_elapsed = show_elapsed or e.elapsed ~= ''
        model_w = math.max(model_w, vim.fn.strdisplaywidth(e.model))
        title_w = math.max(title_w, vim.fn.strdisplaywidth(e.display_title))
        number_w = math.max(number_w, vim.fn.strdisplaywidth(e.chat_number))
        progress_w = math.max(progress_w, vim.fn.strdisplaywidth(e.progress))
    end

    return function(picker_entry)
        local e = picker_entry.value
        local active = e.active and '*' or ' '
        local turn_state = state_helpers.turn_states[e.status]
        local status = turn_state.icon
        local icon = state_helpers.provider_icon(e.adapter_name)
        local model = pad_right(e.model, model_w)
        local title = pad_right(e.display_title, title_w)
        local number = pad_right(e.chat_number, number_w)
        local cwd = e.cwd and vim.fn.fnamemodify(e.cwd, ':~') or ''
        local line = string.format(
            '%s%s %s  %s  %s  %s%s%s  %s',
            active,
            status,
            icon,
            model,
            number,
            show_elapsed and string.format('%6s  ', e.elapsed) or '',
            progress_w > 0 and pad_right(e.progress, progress_w) .. '  ' or '',
            title,
            cwd
        )

        local status_start = #active
        local status_end = status_start + #status
        local title_start = #line - #cwd - 2 - #title
        local title_end = title_start + #title

        return line,
            {
                { { 0, #active }, e.active and 'TelescopeSelection' or 'Comment' },
                {
                    { status_start, status_end },
                    turn_state.hl,
                },
                {
                    { title_start, title_end },
                    e.active and 'TelescopeSelection' or 'Normal',
                },
                { { title_end + 1, #line }, 'Comment' },
            }
    end
end

local function make_preview(self, entry)
    local source = entry.value.bufnr
    if not vim.api.nvim_buf_is_valid(source) then
        return
    end
    local buf, win = self.state.bufnr, self.state.winid
    local tick = vim.api.nvim_buf_get_changedtick(source)
    if vim.b[buf].preview_tick == tick then
        return
    end

    -- Follow new output only while the reader is at the bottom
    local view
    if
        vim.api.nvim_win_get_buf(win) == buf
        and vim.api.nvim_win_get_cursor(win)[1] < vim.api.nvim_buf_line_count(buf)
    then
        view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
    end
    local lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if not vim.b[buf].preview_tick then
        vim.bo[buf].filetype = 'codecompanion'
    end
    vim.b[buf].preview_tick = tick

    -- Telescope may have switched previews by the time the buffer is displayed
    vim.schedule(function()
        if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
            return
        end
        if view then
            vim.api.nvim_win_call(win, function()
                vim.fn.winrestview(view)
            end)
        else
            vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
        end
    end)
end

local function review_partner(chat)
    local partner = chat
        and chat._review_partner
        and codecompanion.buf_get_chat(chat._review_partner)
    if partner and partner._review_partner == chat.bufnr then
        return registry.get(partner.bufnr)
    end
end

function M.open_partner()
    local partner = review_partner(codecompanion.buf_get_chat(0))
    if partner then
        return partner.open()
    end
    vim.notify('No paired review chat is open')
end

local function progress(chat)
    local partner = review_partner(chat)
    if not partner then
        return ''
    end
    local number = state_helpers.get_chat_number(partner)
    return vim.trim(
        review.progress(chat) .. ' ' .. review.pair_icon(chat) .. ' ' .. number
    )
end

local function elapsed(bufnr, status)
    if status ~= 'running' and status ~= 'attention' then
        return ''
    end
    local start = vim.b[bufnr].codecompanion_turn_started
    if not start then
        return ''
    end
    local seconds = math.floor((vim.uv.now() - start) / 1000)
    return string.format('%d:%02d', math.floor(seconds / 60), seconds % 60)
end

local priority = { attention = 1, stopped = 2, ready = 3, running = 4 }

local function collect_entries(current_chat, cwd)
    local current_bufnr = current_chat and current_chat.bufnr
    local entries = {}

    for _, entry in ipairs(registry.list()) do
        local chat = codecompanion.buf_get_chat(entry.bufnr)
        local adapter = chat and chat.adapter
        local status = state_helpers.get_turn_state(entry.bufnr) or 'idle'
        local title = state_helpers.get_chat_title(chat, entry)
        entries[#entries + 1] = {
            bufnr = entry.bufnr,
            open = entry.open,
            active = entry.bufnr == current_bufnr,
            adapter_name = adapter and adapter.name,
            model = state_helpers.get_chat_model_effort_label(chat),
            chat_number = state_helpers.get_chat_number(entry),
            title = title,
            display_title = trim_chars(title, TITLE_WIDTH),
            cwd = chat and chat.opts and chat.opts.cwd,
            status = status,
            elapsed = elapsed(entry.bufnr, status),
            progress = progress(chat),
        }
    end

    if cwd then
        entries = vim.tbl_filter(function(entry)
            return entry.cwd == cwd
        end, entries)
    end

    table.sort(entries, function(a, b)
        local pa, pb = priority[a.status] or math.huge, priority[b.status] or math.huge
        if pa ~= pb then
            return pa < pb
        end
        if a.active ~= b.active then
            return a.active
        end
        return a.bufnr < b.bufnr
    end)

    return entries
end

function M.next_actionable()
    local current = vim.api.nvim_get_current_buf()
    -- Cycle by buffer number within the highest priority group
    local target
    for _, entry in ipairs(collect_entries()) do
        if not priority[entry.status] or (target and entry.status ~= target.status) then
            break
        end
        if entry.bufnr > current then
            target = entry
            break
        elseif entry.bufnr < current then
            target = target or entry
        end
    end
    if not target then
        return vim.notify('No other active chats')
    end
    target.open()
    -- CodeCompanion can reuse a background float without focusing it
    local win = vim.fn.bufwinid(target.bufnr)
    if win ~= -1 then
        vim.api.nvim_set_current_win(win)
    end
end

function M.browse(chat, cwd, create_chat)
    local entries = collect_entries(chat, cwd)
    if #entries == 0 then
        if create_chat then
            return create_chat(cwd)
        end
        vim.notify('No open CodeCompanion chats', vim.log.levels.INFO)
        return
    elseif cwd and #entries == 1 then
        return entries[1].open()
    end

    local pickers = require('telescope.pickers')
    local finders = require('telescope.finders')
    local conf = require('telescope.config').values
    local actions = require('telescope.actions')
    local action_state = require('telescope.actions.state')
    local previewers = require('telescope.previewers')

    -- Telescope's follow strategy tracks the entry table by identity
    local rows = {}
    local function finder()
        local display = make_display(entries)
        return finders.new_table({
            results = entries,
            entry_maker = function(e)
                local row = rows[e.bufnr] or {}
                rows[e.bufnr] = row
                row.value = e
                row.display = display
                row.ordinal = table.concat(
                    { e.model, e.title, e.cwd or '', e.bufnr, e.progress },
                    ' '
                )
                return row
            end,
        })
    end

    pickers
        .new({}, {
            prompt_title = (cwd and 'Worktree chats' or 'Open CodeCompanion Chats')
                .. ' (tmux: Alt+1 Codex, Alt+2 Claude | Alt+r rename)',
            finder = finder(),
            on_complete = {
                function(picker)
                    picker.selection_strategy = 'reset'
                end,
            },
            previewer = previewers.new_buffer_previewer({
                get_buffer_by_name = function(_, entry)
                    return tostring(entry.value.bufnr)
                end,
                define_preview = make_preview,
            }),
            sorter = conf.generic_sorter({}),
            attach_mappings = function(prompt_bufnr, map)
                local function refresh()
                    if not vim.api.nvim_buf_is_loaded(prompt_bufnr) then
                        return
                    end
                    local picker = action_state.get_current_picker(prompt_bufnr)
                    local updated = collect_entries(chat, cwd)
                    if not vim.deep_equal(entries, updated) then
                        entries = updated
                        picker.selection_strategy = 'follow'
                        picker:refresh(finder())
                    end
                    vim.defer_fn(refresh, 1000)
                end
                vim.defer_fn(refresh, 1000)

                actions.select_default:replace(function()
                    local sel = action_state.get_selected_entry()
                    actions.close(prompt_bufnr)
                    if sel then
                        sel.value.open()
                    end
                end)

                local function with_chat(action)
                    return function()
                        local sel = action_state.get_selected_entry()
                        local selected = sel
                            and codecompanion.buf_get_chat(sel.value.bufnr)
                        if selected then
                            actions.close(prompt_bufnr)
                            action(selected, sel.value.title)
                        end
                    end
                end

                local rename_chat = with_chat(function(selected_chat, previous)
                    vim.ui.input({
                        prompt = 'Chat title: ',
                        default = previous,
                    }, function(input)
                        local title = input and vim.trim(input)
                        if not title or title == '' or title == previous then
                            return
                        end

                        selected_chat._title_pinned = true
                        selected_chat:set_title(title)
                        M.browse(chat, cwd)
                    end)
                end)

                local function launch(adapter)
                    return with_chat(function(selected)
                        cli.open_chat(adapter, selected)
                    end)
                end
                map({ 'i', 'n' }, '<A-1>', launch('codex'))
                map({ 'i', 'n' }, '<A-2>', launch('claude_code'))
                map('n', 'r', rename_chat)
                map('i', '<A-r>', rename_chat)
                return true
            end,
        })
        :find()
end

return M
