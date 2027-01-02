local u = require('utils')

local codecompanion = require('codecompanion')
local registry = require('codecompanion.interactions.shared.registry')
local utils = require('codecompanion.utils')

local cli = require('plugin-config.codecompanion.cli')
local state_helpers = require('plugin-config.codecompanion.helpers').state
local review = require('plugin-config.codecompanion.loops').review

local picker_helpers = require('plugin-config.codecompanion.pickers.helpers')
local trim_chars = picker_helpers.trim_chars
local pad_right = picker_helpers.pad_right

local M = {}

local TITLE_WIDTH = picker_helpers.TITLE_WIDTH
local priority = { attention = 1, stopped = 2, ready = 3, running = 4 }

-- Waiting reviews belong above past results but need no action
local function rank(status)
    return priority[status] or (status == 'waiting' and 5 or 6)
end

local function tmux(...)
    return vim.system({ 'tmux', ... }, { text = true }):wait(1000)
end

-- Picker rows and preview
local function make_display(entries, projects)
    local model_w, title_w, number_w, progress_w = 0, 0, 0, 0
    local show_elapsed = false
    for _, e in ipairs(entries) do
        show_elapsed = show_elapsed or e.elapsed ~= ''
        model_w = math.max(model_w, vim.fn.strdisplaywidth(e.model))
        title_w = math.max(title_w, vim.fn.strdisplaywidth(e.display_title))
        number_w = math.max(number_w, vim.fn.strdisplaywidth(e.chat_number))
        progress_w = math.max(progress_w, vim.fn.strdisplaywidth(e.progress))
    end

    return function(picker_entry, picker)
        local e = picker_entry.value
        local marker = e.active and picker_helpers.CURRENT_MARKER or ' '
        local turn_state = state_helpers.turn_states[e.status]
        local status = turn_state.icon
        local icon = state_helpers.provider_icon(e.adapter_name)
        local width = vim.api.nvim_win_get_width(picker.results_win)
            - vim.fn.strdisplaywidth(picker.entry_prefix)
        local model = width >= 90 and pad_right(e.model, model_w) .. '  ' or ''
        local number = pad_right(e.chat_number, number_w)
        local cwd = e.cwd and vim.fn.fnamemodify(e.cwd, ':~') or ''
        local prefix = string.format(
            '%s %s %s%s  %s%s  %s',
            marker,
            status,
            show_elapsed and pad_right(e.elapsed, 7) .. '  ' or '',
            icon,
            model,
            number,
            progress_w > 0 and pad_right(e.progress, progress_w) .. '  ' or ''
        )

        -- Nested agents should show their worktree, not a generic folder like src
        local available = width - vim.fn.strdisplaywidth(prefix) - 2
        if cwd ~= '' and title_w + vim.fn.strdisplaywidth(cwd) > available then
            projects[e.cwd] = projects[e.cwd] or vim.fs.basename(u.git_root(e.cwd) or cwd)
            local room = math.max(available - title_w, math.floor(available / 3))
            cwd = trim_chars(projects[e.cwd], room)
        end
        local limit = math.min(title_w, available - vim.fn.strdisplaywidth(cwd))
        local title = pad_right(trim_chars(e.display_title, limit), limit)
        local line = prefix .. title .. '  ' .. cwd

        return line,
            {
                { { 0, #marker }, 'Title' },
                { { #marker + 1, #marker + 1 + #status }, turn_state.hl },
                { { #line - #cwd, #line }, 'Comment' },
            }
    end
end

local function make_preview(self, entry)
    local buf, win = self.state.bufnr, self.state.winid
    local source, pane = entry.value.bufnr, entry.value.pane
    local version
    if pane then
        local result = tmux('capture-pane', '-p', '-t', pane)
        version = result.code == 0 and result.stdout or 'Pane unavailable'
    elseif vim.api.nvim_buf_is_loaded(source) then
        version = vim.api.nvim_buf_get_changedtick(source)
    else
        return
    end
    if entry.preview_buf == buf and entry.preview_version == version then
        return
    end
    local lines = pane and vim.split(version:gsub('%s+$', ''), '\n')
        or vim.api.nvim_buf_get_lines(source, 0, -1, false)

    -- Follow new output only while the reader is at the bottom
    local view
    if
        vim.api.nvim_win_get_buf(win) == buf
        and vim.api.nvim_win_get_cursor(win)[1] < vim.api.nvim_buf_line_count(buf)
    then
        view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if not pane and entry.preview_buf ~= buf then
        vim.bo[buf].filetype = 'codecompanion'
    end
    entry.preview_buf, entry.preview_version = buf, version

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

-- Chat state
local function review_partner(chat)
    local partner = chat
        and chat._review_partner
        and codecompanion.buf_get_chat(chat._review_partner)
    if partner and partner._review_partner == chat.bufnr then
        return registry.get(partner.bufnr)
    end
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

local function elapsed(bufnr, status, last)
    if status ~= 'running' and status ~= 'attention' then
        return last and status ~= 'waiting' and utils.make_relative(last.at) .. ' ago'
            or ''
    end
    local start = vim.b[bufnr].codecompanion_turn_started
    if not start then
        return ''
    end
    local seconds = math.floor((vim.uv.now() - start) / 1000)
    return string.format('%d:%02d', math.floor(seconds / 60), seconds % 60)
end

local function chat_entries(current_chat)
    local current_bufnr = current_chat and current_chat.bufnr
    local entries = {}

    for _, entry in ipairs(registry.list()) do
        local chat = codecompanion.buf_get_chat(entry.bufnr)
        local adapter = chat and chat.adapter
        local last = chat and chat._last_turn
        local status = state_helpers.get_turn_state(entry.bufnr)
        local finished_at
        if not status and last then
            status = last.status == 'success' and 'done' or 'interrupted'
            finished_at = last.at
        end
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
            status = status or 'idle',
            finished_at = finished_at,
            elapsed = elapsed(entry.bufnr, status, last),
            progress = progress(chat),
        }
    end

    return entries
end

-- Fish wrappers can keep the shell as the foreground process group leader
local function foreground_agents()
    local cmd = { 'ps', '-C', 'codex,claude', '-o', 'pid=,ppid=,pgid=,tpgid=,comm=' }
    local result = vim.system(cmd, { text = true }):wait(1000)
    local agents = {}
    for pid, parent, group, foreground, name in
        result.stdout:gmatch('(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%S+)')
    do
        if group == foreground then
            agents[parent] = { name = name, pid = pid }
        end
    end
    return agents
end

local function pane_status(command, pid, title)
    if command == 'codex' then
        -- Both blink phases indicate a prompt for input
        title = title:gsub('^● ', '')
        if title:find('^%[ [!.] %] Action Required') then
            return 'attention'
        end
        local frame = vim.fn.strcharpart(title, 0, 1)
        if frame ~= '' and ('⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'):find(frame, 1, true) then
            return 'running'
        end
    else
        -- Read the live process record without starting Claude on every refresh
        local dir = vim.env.CLAUDE_CONFIG_DIR or vim.fs.normalize('~/.claude')
        local text = u.read_file(dir .. '/sessions/' .. pid .. '.json')
        local ok, session = pcall(vim.json.decode, text or '')
        if ok and type(session) == 'table' and session.pid == tonumber(pid) then
            return ({ busy = 'running', waiting = 'attention' })[session.status] or 'idle'
        end
    end
    return 'idle'
end

-- A linked window can show the same pane in multiple sessions
local pane_format = table.concat({
    '#{session_id}:#{window_id}.#{pane_id}',
    '#{pane_pid}',
    '#{pane_current_command}',
    '#S:#I.#P',
    '#{pane_current_path}',
    '#{pane_title}',
}, '\t')

local function add_panes(entries)
    if not vim.env.TMUX then
        return
    end
    local result =
        tmux('list-panes', '-a', '-f', '#{==:#{pane_dead},0}', '-F', pane_format)
    if result.code ~= 0 then
        return
    end

    local children
    for line in result.stdout:gmatch('[^\n]+') do
        local pane, pid, command, location, path, title = unpack(vim.split(line, '\t'))
        if command == 'fish' or command == 'claude' then
            children = children or foreground_agents()
            local child = children[pid]
            if child then
                command, pid = child.name, child.pid
            end
        end
        if command == 'codex' or command == 'claude' then
            entries[#entries + 1] = {
                pane = pane,
                active = false,
                adapter_name = command,
                model = command,
                chat_number = 'tmux',
                title = location,
                display_title = location,
                cwd = path,
                status = pane_status(command, pid, title),
                elapsed = '',
                progress = '',
            }
        end
    end
end

function M.agent_entries(chat, cwd)
    local entries = chat_entries(chat)
    add_panes(entries)
    if cwd then
        -- Avoid spawning Git for unrelated agents on every live refresh
        entries = vim.tbl_filter(function(entry)
            local path = entry.cwd and vim.uv.fs_realpath(entry.cwd)
            return path == cwd
                or (path and vim.fs.relpath(cwd, path) and u.git_root(path) == cwd)
        end, entries)
    end

    table.sort(entries, function(a, b)
        local pa, pb = rank(a.status), rank(b.status)
        if pa ~= pb then
            return pa < pb
        end
        if a.finished_at ~= b.finished_at then
            return (a.finished_at or 0) > (b.finished_at or 0)
        end
        if a.active ~= b.active then
            return a.active
        end
        if a.pane and b.pane then
            return a.pane < b.pane
        end
        return (a.bufnr or math.huge) < (b.bufnr or math.huge)
    end)

    return entries
end

-- Chat navigation
function M.open_agent(entry)
    if entry.pane then
        local result = tmux('switch-client', '-t', entry.pane)
        if result.code ~= 0 then
            local message = vim.trim(result.stderr)
            vim.notify(
                message ~= '' and message or 'Cannot switch tmux pane',
                vim.log.levels.WARN
            )
        end
        return
    end
    entry.open()
    -- CodeCompanion can reuse a background float without focusing it
    local win = vim.fn.bufwinid(entry.bufnr)
    if win ~= -1 then
        vim.api.nvim_set_current_win(win)
    end
end

function M.open_partner()
    local partner = review_partner(codecompanion.buf_get_chat(0))
    if partner then
        return M.open_agent(partner)
    end
    vim.notify('No paired review chat is open')
end

-- Switching tmux clients leaves Neovim on the same buffer
local last_pane, last_buffer

function M.next_actionable()
    local current = vim.api.nvim_get_current_buf()
    local target, first
    for _, entry in ipairs(M.agent_entries()) do
        if not priority[entry.status] or (first and entry.status ~= first.status) then
            break
        end
        if entry.bufnr ~= current then
            first = first or entry
            if entry.pane and last_buffer == current and entry.pane == last_pane then
                target = nil
            elseif not target and (entry.pane or entry.bufnr > current) then
                target = entry
            end
        end
    end
    target = target or first
    if not target then
        return vim.notify('No other active agents')
    end
    last_pane, last_buffer = target.pane, current
    M.open_agent(target)
end

-- Open chat picker
function M.browse(chat, cwd, create_chat)
    local entries = M.agent_entries(chat, cwd)
    if #entries == 0 then
        if create_chat then
            return create_chat(cwd)
        end
        vim.notify('No open chats or tmux agents', vim.log.levels.INFO)
        return
    elseif cwd and #entries == 1 then
        return M.open_agent(entries[1])
    end

    local pickers = require('telescope.pickers')
    local finders = require('telescope.finders')
    local conf = require('telescope.config').values
    local actions = require('telescope.actions')
    local action_state = require('telescope.actions.state')
    local previewers = require('telescope.previewers')

    -- Reuse each row so Telescope can follow the selected chat when rows move
    local rows, projects = {}, {}
    local function finder()
        local display = make_display(entries, projects)
        return finders.new_table({
            results = entries,
            entry_maker = function(e)
                local key = e.pane or e.bufnr
                local row = rows[key] or {}
                rows[key] = row
                row.value = e
                row.display = display
                row.ordinal = table.concat({
                    e.adapter_name or '',
                    e.model,
                    e.title,
                    e.cwd or '',
                    key,
                    e.pane and 'tmux' or 'nvim',
                    e.status == 'interrupted' and 'stopped interrupted' or e.status,
                    e.progress,
                }, ' ')
                return row
            end,
        })
    end

    local function attach_mappings(prompt_bufnr, map)
        local picker = action_state.get_current_picker(prompt_bufnr)

        local function refresh()
            if not vim.api.nvim_buf_is_loaded(prompt_bufnr) then
                return
            end
            local updated = M.agent_entries(chat, cwd)
            local row = picker:get_selection()
            if not vim.deep_equal(entries, updated) then
                entries = updated
                picker.selection_strategy = 'follow'
                picker:refresh(finder())
            elseif row and row.value.pane then
                picker:refresh_previewer()
            elseif row and row.preview_version then
                -- Output can change without changing any picker columns
                local buf = row.value.bufnr
                if
                    vim.api.nvim_buf_is_loaded(buf)
                    and vim.api.nvim_buf_get_changedtick(buf) ~= row.preview_version
                then
                    picker:refresh_previewer()
                end
            end
            vim.defer_fn(refresh, 1000)
        end
        vim.defer_fn(refresh, 1000)

        -- Telescope's global selection can still belong to the previous picker
        actions.select_default:replace(function()
            local row = picker:get_selection()
            if not row then
                return
            end
            local entry = row.value.pane and row.value or registry.get(row.value.bufnr)
            if entry then
                actions.close(prompt_bufnr)
                M.open_agent(entry)
            end
        end)

        local function with_chat(action)
            return function()
                local row = picker:get_selection()
                local selected = row
                    and row.value.bufnr
                    and codecompanion.buf_get_chat(row.value.bufnr)
                if selected then
                    actions.close(prompt_bufnr)
                    action(selected, row.value.title)
                end
            end
        end

        local rename_chat = with_chat(function(selected, previous)
            vim.ui.input({
                prompt = 'Chat title: ',
                default = previous,
            }, function(input)
                local title = input and vim.trim(input)
                if not title or title == '' or title == previous then
                    return
                end

                if codecompanion.buf_get_chat(selected.bufnr) ~= selected then
                    return vim.notify('Chat closed before it could be renamed')
                end
                selected._title_pinned = true
                selected:set_title(title)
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
    end

    -- Picker setup
    pickers
        .new({}, {
            prompt_title = string.format(
                '%s (%s current | Chats: Alt+1 Codex, Alt+2 Claude, Alt+r rename)',
                cwd and 'Worktree agents' or 'Open agents',
                picker_helpers.CURRENT_MARKER
            ),
            layout_config = { preview_width = 0.40 },
            finder = finder(),
            on_complete = {
                function(picker)
                    -- After a refresh, let the next search select its best match
                    picker.selection_strategy = 'reset'
                end,
            },
            previewer = previewers.new_buffer_previewer({
                get_buffer_by_name = function(_, entry)
                    return entry.value.pane or tostring(entry.value.bufnr)
                end,
                define_preview = make_preview,
            }),
            sorter = conf.generic_sorter({}),
            attach_mappings = attach_mappings,
        })
        :find()
end

return M
