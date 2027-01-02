local cli = require('plugin-config.codecompanion.cli')
local codecompanion = require('codecompanion')
local helpers = require('plugin-config.codecompanion.helpers')
local open_chats = require('plugin-config.codecompanion.pickers.open_chats')
local u = require('utils')
local git = helpers.repo.git

local M = {}

-- Full diffs close the picker, so keep their revisions until the next merge
local reviewed = {}

-- Git helpers
local function revisions(tree, main)
    return { tree.branch, tree.head, main.branch, main.head }
end

local function missing_checkout(tree)
    return tree.prunable or vim.fn.isdirectory(tree.path) == 0
end

-- Git's unmerged porcelain codes contain U, except for both added or both deleted
local function conflict_count(status)
    local count = 0
    for line in status:gmatch('[^\n]+') do
        local code = line:sub(1, 2)
        if code:find('U') or code == 'AA' or code == 'DD' then
            count = count + 1
        end
    end
    return count
end

-- Include tracked edits, but exclude commits made only in the main checkout
local function diff_args(tree, ...)
    local args = { 'diff', ... }
    if tree.main_head then
        return vim.list_extend(args, { '--merge-base', tree.main_head, '--' })
    end
    return vim.list_extend(args, { tree.base, '--' })
end

-- Worktree rows and statistics
local function make_finder(trees, root, selected)
    local width = 0
    local rows, chats = {}, {}
    for _, tree in ipairs(trees) do
        local highlights = {}
        if tree.path == root then
            highlights[1] = { { 0, 1 }, 'DiagnosticOk' }
            table.insert(rows, 1, tree)
        else
            rows[#rows + 1] = tree
        end
        chats[tree.path] = { text = '', highlights = highlights }
        tree.label = tree.branch or 'detached'
        width = math.max(width, vim.fn.strdisplaywidth(tree.label))
        tree.base = tree.head and 'HEAD' or '--cached'
        if tree ~= trees[1] and tree.head then
            tree.main_head = trees[1].head
        end
    end
    local chat_width, max_width = 0, 12
    for _, agent in ipairs(open_chats.agent_entries()) do
        local path = agent.cwd
        local column = chats[path] or (path and chats[u.git_root(path)])
        if column then
            local state = agent.status
            local status = helpers.state.turn_states[state]
            local label = agent.pane and helpers.state.provider_icon(agent.adapter_name)
                or agent.chat_number
            local prefix = column.text .. ' ' .. status.icon
            -- Reserve the last cell for Telescope's ellipsis on truncated rows
            if state ~= 'idle' and vim.fn.strdisplaywidth(prefix) < max_width then
                local start = #column.text + 2 -- Active marker and space
                table.insert(
                    column.highlights,
                    { { start, start + #status.icon }, status.hl }
                )
            end
            column.text = prefix .. label
            chat_width = math.max(chat_width, vim.fn.strdisplaywidth(column.text))
        end
    end
    local display = require('telescope.pickers.entry_display').create({
        separator = '  ',
        items = {
            { width = 1 + math.min(chat_width, max_width) },
            { width = math.min(width, 30) },
            { width = 8 },
            { width = 9 },
            {},
            {},
            {},
            {},
            {},
        },
    })
    return require('telescope.finders').new_table({
        results = rows,
        entry_maker = function(tree)
            local active = tree.path == root
            local tag = tree == trees[1] and ' main' or tree.locked and ' locked' or ''
            local info = (tree.head or ''):sub(1, 8) .. tag
            local chat = chats[tree.path]
            local path = vim.fn.strtrans(vim.fn.fnamemodify(tree.path, ':~'))
            -- Telescope follows the selected entry by table identity across refreshes
            local entry = selected and selected.value.path == tree.path and selected or {}
            entry.value = tree
            entry.ordinal = table.concat({ tree.label, chat.text, info, tree.path }, ' ')
            entry.display = function()
                local line, highlights = display({
                    (active and '*' or ' ') .. chat.text,
                    { tree.label, active and 'Title' or 'Normal' },
                    {
                        tree.state or '…',
                        tree.state == 'conflict' and 'DiagnosticError'
                            or tree.state == 'clean' and 'DiagnosticOk'
                            or 'DiagnosticWarn',
                    },
                    tree.files or '',
                    { string.format('%5s', tree.added or ''), 'GitSignsAdd' },
                    { string.format('%5s', tree.removed or ''), 'GitSignsDelete' },
                    { tree.commits or '       ', 'DiagnosticInfo' },
                    { info, 'Identifier' },
                    { path, 'Comment' },
                })
                return line, vim.list_extend(highlights, chat.highlights)
            end
            return entry
        end,
    })
end

local function set_stats(tree, output)
    local files, added, removed = 0, 0, 0
    for line in output:gmatch('[^\n]+') do
        -- Binary files have dashes in both line-count columns
        local plus, minus = line:match('^(%d+)\t(%d+)\t')
        files = files + 1
        added = added + (tonumber(plus) or 0)
        removed = removed + (tonumber(minus) or 0)
    end
    tree.files = files .. (files == 1 and ' file' or ' files')
    tree.added = '+' .. added
    tree.removed = '-' .. removed
end

local function load_stats(picker)
    local finder = picker.finder
    local pending = 0
    local function run(tree, name, args)
        pending = pending + 1
        local collect = vim.schedule_wrap(function(result)
            if
                picker.finder ~= finder
                or not vim.api.nvim_buf_is_loaded(picker.prompt_bufnr)
            then
                return
            end
            if name == 'status' then
                tree.status = result.code == 0 and result.stdout or result.stderr
                tree.state = tree.status == '' and 'clean' or 'dirty'
                if result.code ~= 0 then
                    tree.state = 'error'
                elseif conflict_count(tree.status) > 0 then
                    tree.state = 'conflict'
                end
            elseif name == 'commits' then
                local ahead, behind = result.stdout:match('^(%d+)%s+(%d+)')
                if ahead then
                    tree.commits = string.format('↑%-2s ↓%-2s', ahead, behind)
                end
            elseif result.code == 0 then
                set_stats(tree, result.stdout)
            else
                tree.files = 'error'
            end
            pending = pending - 1
            -- Redraw once when all rows are ready, keeping the current selection
            if pending == 0 then
                picker.selection_strategy = 'follow'
                picker:refresh()
            end
        end)
        local cmd = vim.list_extend({ 'git', '-C', tree.path }, args)
        vim.system(cmd, { text = true }, collect)
    end

    for _, entry in ipairs(finder.results) do
        local tree = entry.value
        if missing_checkout(tree) then
            tree.state = 'missing'
        else
            if tree.main_head then
                local range = tree.head .. '...' .. tree.main_head
                run(tree, 'commits', { 'rev-list', '--left-right', '--count', range })
            end
            run(tree, 'status', { '--no-optional-locks', 'status', '--porcelain' })
            run(tree, 'diff', diff_args(tree, '--no-color', '--numstat'))
        end
    end
end

-- Diff preview
local function preview(self, entry)
    local tree, buf = entry.value, self.state.bufnr
    if not tree.status then
        local message = tree.state == 'missing' and 'Missing checkout'
            or 'Loading status…'
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { message })
        return
    end
    local args = diff_args(tree, '--no-color', '--stat', '--patch')
    local cmd = vim.list_extend({ 'git', '-C', tree.path }, args)
    vim.system(
        cmd,
        { text = true },
        vim.schedule_wrap(function(result)
            if not vim.api.nvim_buf_is_valid(buf) then
                return
            end
            local output = result.code == 0 and result.stdout or result.stderr
            if output == '' then
                output = 'No tracked changes'
            end
            if tree.status ~= '' then
                output = 'Uncommitted\n' .. tree.status .. '\n' .. output
            end
            if #output > 100000 then
                output = output:sub(1, 100000) .. '\n… Alt+b opens the full diff'
            end
            vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(output, '\n'))
            vim.bo[buf].filetype = 'diff'
        end)
    )
end

-- File and Git views
local function open(tree, chat, action)
    if
        chat
        and vim.api.nvim_get_current_buf() == chat.bufnr
        and vim.api.nvim_win_get_config(0).relative ~= ''
    then
        chat.ui:hide()
    end
    local path = tree.path
    if action == 'files' then
        return require('telescope.builtin').find_files({
            cwd = path,
            results_title = path,
        })
    end
    local diff
    if action == 'diff' then
        diff = diff_args(tree)
    elseif action == 'committed' then
        diff = { 'diff', tree.main_head .. '...' .. tree.head, '--' }
    elseif action == 'quickfix' then
        -- Fugitive needs the base commit for each quickfix entry
        local base = tree.base
        if tree.main_head then
            local output = git({ 'merge-base', 'HEAD', tree.main_head }, path)
            if not output then
                return
            end
            base = vim.trim(output)
        end
        -- Fugitive uses Git's printed paths verbatim for quickfix filenames
        diff = { '-c', 'core.quotePath=false', 'difftool', '--name-status', base, '--' }
    end
    require('plugin-config.fugitive_config').open_worktree(path, diff)
end

-- Picker footer and help
local function window_options(picker, columns, lines)
    local layout =
        require('telescope.pickers.window').get_window_options(picker, columns, lines)
    local width = layout.prompt.width
    -- Reserve space for help and the padding on both sides of the footer
    local title, suffix = 'Worktrees (', 'Alt+h:help)'
    local hints = { 'Alt+n:create', 'Alt+d:remove', 'Enter:agents', 'Ctrl+t:files' }
    for _, hint in ipairs(hints) do
        local next_title = title .. hint .. ', '
        if #next_title + #suffix + 2 > width then
            break
        end
        title = next_title
    end
    layout.prompt.title = { { pos = 'S', text = title .. suffix } }
    -- Let Telescope move the prompt before Plenary redraws the border.
    -- Redrawing at the old position can hide the footer on a smaller screen.
    if picker.prompt_border then
        picker.prompt_border._border_win_options.title = layout.prompt.title
    end
    return layout
end

local function attach_help(picker, prompt_bufnr, map)
    local help_win
    local function close_help()
        if help_win and vim.api.nvim_win_is_valid(help_win) then
            vim.api.nvim_win_close(help_win, true)
        end
        help_win = nil
    end
    vim.api.nvim_create_autocmd('BufLeave', {
        buffer = prompt_bufnr,
        desc = 'Close worktree help',
        callback = close_help,
    })
    map('i', '<A-h>', function()
        if help_win and vim.api.nvim_win_is_valid(help_win) then
            return close_help()
        end
        local lines = {
            'Alt+n   Create worktree',
            'Alt+d   Remove worktree',
            'Enter   Browse agents',
            'Ctrl+t  Browse files',
            'Alt+c   New chat',
            'Alt+r   Refresh worktrees',
            'Alt+1   Codex in tmux',
            'Alt+2   Claude in tmux',
            'Alt+m   Merge into main checkout',
            'Alt+s   Git status',
            'Alt+b   Working diff',
            'Alt+B   Committed diff',
            'Alt+q   Working diff in quickfix',
        }
        -- Keep the bottom result visible in short terminals
        local width = 32
        if
            vim.api.nvim_win_get_height(picker.results_win) < #lines + 3
            and vim.o.columns >= 62
        then
            width = 58
            local rows = math.ceil(#lines / 2)
            for i = 1, #lines - rows do
                lines[i] =
                    string.format('%-26s%s', lines[i], table.remove(lines, rows + 1))
            end
        end
        local buf = vim.api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = 'wipe'
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        help_win = vim.api.nvim_open_win(buf, false, {
            relative = 'win',
            win = picker.results_win,
            row = 0,
            col = 1,
            width = width,
            height = #lines,
            title = ' Worktrees (Alt+h:close) ',
            border = 'rounded',
            style = 'minimal',
            focusable = false,
            zindex = 100,
        })
    end, { desc = 'Toggle worktree help' })
end

-- Only trusted repositories opt in to running code from a new checkout
local function worktree_image(main, path)
    local project = git({
        'config',
        '--local',
        '--default',
        '',
        '--get',
        'worktree.dockerProject',
    }, main)
    if project and vim.trim(project) ~= '' then
        return vim.trim(project) .. ':wt-' .. vim.fn.sha256(path)
    end
end

local building = {}
local function build_image(path, image)
    if vim.fn.executable('just') == 0 then
        return vim.notify('Install just to build ' .. image, vim.log.levels.WARN)
    end
    -- Older branches may still point at the shared latest tag
    local check = { 'just', '-f', 'justfile', '--evaluate', 'docker_image' }
    local tag = vim.system(check, { cwd = path }):wait()
    if tag.code ~= 0 or vim.trim(tag.stdout) ~= image then
        return vim.notify(
            'Skipped Docker build. Check docker_image in ' .. path,
            vim.log.levels.WARN
        )
    end
    building[path] = true
    vim.notify('Building Docker image for ' .. path)
    vim.system(
        { 'just', '-f', 'justfile', '--set', 'docker_image', image, 'image' },
        { cwd = path, text = true },
        vim.schedule_wrap(function(result)
            building[path] = nil
            if result.code == 0 then
                vim.notify('Docker ready in ' .. path)
            else
                vim.notify(
                    'Retry just image in '
                        .. path
                        .. '\n'
                        .. vim.trim(result.stderr):sub(-1200),
                    vim.log.levels.ERROR
                )
            end
        end)
    )
end

-- Picker setup
function M.browse(create_chat)
    local chat = codecompanion.buf_get_chat(0)
    local trees, root = helpers.repo.worktrees(helpers.repo.current_dir())
    if not trees then
        return
    end
    local main = trees[1].path
    local actions = require('telescope.actions')
    local action_state = require('telescope.actions.state')

    local function attach_mappings(prompt_bufnr, map)
        local picker = action_state.get_current_picker(prompt_bufnr)
        load_stats(picker)

        -- Refresh and selection
        local function refresh()
            local updated = helpers.repo.worktrees(main)
            if updated then
                trees = updated
                picker.selection_strategy = 'follow'
                picker:refresh(make_finder(trees, root, picker:get_selection()))
                load_stats(picker)
            end
        end

        -- Telescope's global selection can still point to another picker
        local function selected_tree()
            local row = picker:get_selection()
            return row and row.value
        end

        -- A branch can advance without changing its name or checkout path
        local function revisions_match(tree, merging)
            local updated = helpers.repo.worktrees(main)
            if not updated then
                return false
            end
            local current = vim.iter(updated):find(function(item)
                return item.path == tree.path
            end)
            local expected = revisions(tree, trees[1])
            local review = merging and reviewed[tree.path]
            local warning = 'Worktrees changed. Check the selection and retry.'
            if merging and current and missing_checkout(current) then
                warning = 'Missing checkout: ' .. tree.path
            elseif
                current
                and vim.deep_equal(expected, revisions(current, updated[1]))
                and (not review or vim.deep_equal(expected, review))
            then
                return true
            elseif merging then
                reviewed[tree.path] = nil
                warning = 'Source or target changed. Review the diff before retrying.'
            end
            refresh()
            vim.notify(warning, vim.log.levels.WARN)
            return false
        end

        local function choose(action)
            return function()
                local tree = selected_tree()
                if not tree then
                    return
                end
                if missing_checkout(tree) then
                    refresh()
                    return vim.notify(
                        'Missing checkout: ' .. tree.path,
                        vim.log.levels.WARN
                    )
                end
                if action == 'committed' and not tree.main_head then
                    return vim.notify('Select a linked worktree with commits')
                end
                if action == 'diff' or action == 'committed' or action == 'quickfix' then
                    reviewed[tree.path] = revisions(tree, trees[1])
                end
                actions.close(prompt_bufnr)
                if action == 'chat' then
                    open_chats.browse(chat, tree.path, create_chat)
                elseif action == 'new_chat' then
                    create_chat(tree.path)
                elseif action == 'codex' or action == 'claude_code' then
                    cli.open_tmux(action, tree.path)
                else
                    open(tree, chat, action)
                end
            end
        end

        -- Worktree creation
        local function create()
            -- Telescope's last search can lag behind the text in the prompt
            local typed = vim.trim(picker:_get_prompt())
            actions.close(prompt_bufnr)
            vim.ui.input(
                { prompt = 'New worktree branch: ', default = typed },
                function(branch)
                    branch = vim.trim(branch or '')
                    if branch == '' then
                        return
                    end
                    -- Sibling directory, e.g. ~/repo-feat for branch feat
                    local path = main .. '-' .. branch:gsub('/', '-')
                    if git({ 'worktree', 'add', '-b', branch, path }, main) then
                        local image = worktree_image(main, path)
                        if image then
                            build_image(path, image)
                        end
                        create_chat(path)
                    end
                end
            )
        end

        -- Merge into the main checkout
        local function show_pending_merge(failure)
            local status = git({ 'status', '--porcelain', '-uno' }, main)
            if not status then
                return true
            end
            local count = conflict_count(status)
            -- MERGE_HEAD stays until the merge is committed or aborted
            local head =
                { 'git', '-C', main, 'rev-parse', '-q', '--verify', 'MERGE_HEAD' }
            if count == 0 and vim.system(head):wait().code ~= 0 then
                return false
            end
            actions.close(prompt_bufnr)
            open(trees[1], chat, 'status')
            local message = 'Finish or abort the pending merge in the main checkout'
            if count > 0 then
                local files = count == 1 and 'file' or 'files'
                message = ('%d conflicted %s in the main checkout'):format(count, files)
            elseif failure then
                message = failure .. '\n' .. message
            end
            vim.notify(message, vim.log.levels.WARN)
            return true
        end

        local function merge()
            local tree = selected_tree()
            local branch = tree and tree.branch
            if not branch or not tree.head or tree.path == main then
                return vim.notify('Select a worktree branch to merge')
            end
            if not revisions_match(tree, true) or show_pending_merge() then
                return
            end
            local status = git({ 'status', '--porcelain', '-unormal' }, tree.path)
            if not status then
                return
            end
            if status ~= '' then
                local warning = branch
                    .. ' has uncommitted changes. They will be left behind.'
                local choices = '&Cancel\n&Merge committed changes only'
                if vim.fn.confirm(warning, choices, 1) ~= 2 then
                    return
                end
            end
            -- Either checkout can advance during status checks or confirmation
            if not revisions_match(tree, true) then
                return
            end
            reviewed[tree.path] = nil
            local subject = "Merge branch '" .. branch .. "'"
            local target = trees[1].branch
            if target and target ~= 'master' then
                subject = subject .. ' into ' .. target
            end
            local head = tree.head
            local cmd = { 'git', '-C', main, 'merge', '--no-edit', '-m', subject, head }
            local result = vim.system(cmd, { text = true }):wait()
            -- Reload open buffers whose files the merge changed
            vim.cmd.checktime()
            if result.code == 0 then
                vim.notify(branch .. '\n' .. vim.trim(result.stdout))
            else
                local failure = vim.trim(result.stdout .. result.stderr)
                if show_pending_merge(failure) then
                    return
                end
                vim.notify(failure, vim.log.levels.ERROR)
            end
            refresh()
        end

        -- Worktree and branch removal
        local function remove()
            local tree = selected_tree()
            if not tree then
                return
            end
            local path = tree.path
            if path == main then
                return vim.notify('The main checkout cannot be removed')
            end
            if building[path] then
                return vim.notify('Docker image is still building for ' .. path)
            end
            if path == root then
                local message = 'Remove the current worktree?\n' .. path
                if vim.fn.confirm(message, '&Cancel\n&Remove', 1) ~= 2 then
                    return
                end
            end
            if not revisions_match(tree) then
                return
            end
            -- Let Git refuse dirty or locked worktrees
            if not git({ 'worktree', 'remove', path }, main) then
                return
            end
            local image = worktree_image(main, path)
            if image and vim.fn.executable('docker') == 1 then
                vim.system(
                    { 'docker', 'image', 'rm', image },
                    { cwd = main },
                    vim.schedule_wrap(function(result)
                        -- A skipped or failed build may have left no image
                        local err = vim.trim(result.stderr)
                        if
                            result.code ~= 0 and not err:find('No such image:', 1, true)
                        then
                            vim.notify(err, vim.log.levels.WARN)
                        end
                    end)
                )
            end
            reviewed[path] = nil
            local message = 'Removed ' .. path
            local branch = tree.branch
            if branch and tree.head then
                -- Git's -d may check the upstream. Check the main checkout instead
                -- and keep the branch if it moved since the worktree was removed
                local merged = git({
                    'branch',
                    '--list',
                    '--merged',
                    'HEAD',
                    '--points-at',
                    tree.head,
                    branch,
                }, main)
                if merged and merged ~= '' and git({ 'branch', '-D', branch }, main) then
                    message = message .. ' and branch ' .. branch
                else
                    message = message .. '; kept branch ' .. branch
                end
            end
            vim.notify(message)
            refresh()
        end

        -- Key mappings
        attach_help(picker, prompt_bufnr, map)
        actions.select_default:replace(choose('chat'))
        map({ 'i', 'n' }, '<A-c>', choose('new_chat'))
        map({ 'i', 'n' }, '<A-1>', choose('codex'))
        map({ 'i', 'n' }, '<A-2>', choose('claude_code'))
        map({ 'i', 'n' }, '<C-t>', choose('files'))
        map('i', '<A-s>', choose('status'))
        map('i', '<A-b>', choose('diff'))
        map('i', '<A-B>', choose('committed'))
        map('i', '<A-q>', choose('quickfix'))
        map('i', '<A-r>', refresh)
        map('i', '<A-n>', create)
        map('i', '<A-m>', merge)
        map('i', '<A-d>', remove)
        map('n', 's', choose('status'))
        map('n', 'b', choose('diff'))
        map('n', 'B', choose('committed'))
        map('n', 'Q', choose('quickfix'))
        map('n', 'r', refresh)
        map('n', 'd', remove)
        return true
    end

    require('telescope.pickers')
        .new({}, {
            prompt_title = 'Worktrees',
            -- Resuming from another checkout would reuse the old removal guard
            cache_picker = false,
            get_window_options = window_options,
            results_title = false,
            preview_title = 'Working diff (Alt+Shift+b for committed)',
            previewer = require('telescope.previewers').new_buffer_previewer({
                define_preview = preview,
            }),
            finder = make_finder(trees, root),
            on_complete = {
                function(picker)
                    picker.selection_strategy = 'reset'
                end,
            },
            sorter = require('telescope.config').values.generic_sorter({}),
            attach_mappings = attach_mappings,
        })
        :find()
end

return M
