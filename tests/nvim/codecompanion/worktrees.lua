local api = vim.api
local worktrees = require('plugin-config.codecompanion.pickers.worktrees')
local tmp = vim.fn.tempname()
local main, linked = tmp .. '/main', tmp .. '/linked tree'
vim.fn.mkdir(main, 'p')

local function git(cwd, ...)
    local result = vim.system({ 'git', '-C', cwd, ... }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
end

local function commit(file)
    vim.fn.writefile({ file }, main .. '/' .. file)
    git(main, 'add', file)
    git(main, 'commit', '-qm', file)
end

git(main, 'init', '-q', '-b', 'trunk')
git(main, 'config', 'user.name', 'Test')
git(main, 'config', 'user.email', 'test@example.org')
git(main, 'config', 'commit.gpgSign', 'false')
commit('base')
local branch_point = git(main, 'rev-parse', 'HEAD')
git(main, 'worktree', 'add', '-qb', 'feature', linked)
commit('main-only')
commit('another-main-change')
vim.fn.writefile({ 'committed' }, linked .. '/base')
git(linked, 'commit', '-qam', 'feature')
vim.fn.writefile({ 'committed', 'staged' }, linked .. '/base')
git(linked, 'add', 'base')
vim.fn.writefile({ 'unstaged' }, linked .. '/base', 'a')
vim.fn.writefile({ 'new' }, linked .. '/untracked')

local function check_diff(win)
    local function contents()
        return table.concat(
            api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false),
            '\n'
        )
    end
    assert(
        vim.wait(2000, function()
            return contents():find('+unstaged', 1, true) ~= nil
        end),
        contents()
    )
    assert(contents():find('+committed', 1, true))
    assert(contents():find('+staged', 1, true))
    assert(not contents():find('main-only', 1, true))
end

vim.o.columns, vim.o.lines = 200, 50
vim.cmd.edit(main .. '/base')
local source = api.nvim_get_current_buf()
local cwd = vim.uv.cwd()
local function select_feature(create_chat)
    worktrees.browse(create_chat or error)
    local prompt = api.nvim_get_current_buf()
    local picker = require('telescope.actions.state').get_current_picker(prompt)
    assert(vim.wait(1000, function()
        return picker:get_selection() and picker:get_selection().value.path == main
    end))
    picker:set_selection(picker:get_row(2))
    return picker
end

local commands = require('plugin-config.codecompanion.slash_commands')
commands.setup_mappings(
    api.nvim_create_augroup('test_worktree_commands', { clear = true })
)
for _, key in ipairs({ '<A-b>', '<A-s>' }) do
    local picker = select_feature()
    local preview = picker.layout.preview.winid
    check_diff(preview)
    local function rows()
        local lines = api.nvim_buf_get_lines(picker.results_bufnr, 0, -1, false)
        return table.concat(lines, ' '):gsub('%s+', ' ')
    end
    assert(
        vim.wait(1000, function()
            return rows():find('feature dirty 1 file +3 -1 ↑1 ↓2', 1, true) ~= nil
        end),
        rows()
    )
    assert(rows():find('trunk clean 0 files +0 -0', 1, true), rows())
    if key == '<A-b>' then
        -- An agent can create a checkout that sorts before the selected worktree
        local earlier = tmp .. '/another'
        git(main, 'worktree', 'add', '-qb', 'another', earlier)
        vim.fn.writefile({ 'new' }, linked .. '/after-refresh')
        vim.fn.maparg('<A-r>', 'i', false, true).callback()
        assert(
            vim.wait(2000, function()
                return api.nvim_win_call(preview, function()
                    return vim.fn.search('?? after-refresh', 'nw') > 0
                end)
            end),
            'refresh lost selection or missed untracked files'
        )
        assert(picker:get_selection().value.path == linked)
        git(main, 'worktree', 'remove', earlier)
    end
    vim.fn.maparg(key, 'i', false, true).callback()
    assert(vim.fn.FugitiveWorkTree() == linked)
    if key == '<A-b>' then
        check_diff(0)
    else
        assert(vim.bo.filetype == 'fugitive')
        -- The status buffer belongs to the linked checkout even when cwd is elsewhere
        local helpers = require('plugin-config.codecompanion.helpers')
        assert(helpers.repo.current_dir() == linked)
        local run, request = helpers.chat.run_slash_command, helpers.chat.request_skill
        local prompt
        helpers.chat.run_slash_command = function(name, opts)
            commands.build()[name].callback({}, opts)
        end
        helpers.chat.request_skill = function(_, _, text)
            prompt = text
        end
        vim.fn.maparg('<Leader>cr', 'n', false, true).callback()
        helpers.chat.run_slash_command, helpers.chat.request_skill = run, request
        assert(prompt:find(linked, 1, true), prompt)
        assert(vim.fn.search('untracked', 'nw') > 0)
    end
    vim.cmd.close()
    assert(api.nvim_get_current_buf() == source and vim.uv.cwd() == cwd)
    assert(vim.fn.FugitiveWorkTree() == main)
end

local actions = require('telescope.actions')
do
    local picker = select_feature()
    assert(picker.cache_picker == false, 'resume would reuse the old checkout')
    local border = picker.prompt_border
    for _, height in ipairs({ 30, 50 }) do
        local row = api.nvim_win_get_position(picker.prompt_win)[1]
        vim.o.lines = height
        assert(vim.wait(1000, function()
            return api.nvim_win_get_position(picker.prompt_win)[1] ~= row
        end))
        local bottom = vim.fn.getwininfo(border.winid)[1].botline
        local footer = api.nvim_buf_get_lines(border.bufnr, bottom - 1, bottom, false)[1]
        assert(footer:find('Alt+h:help', 1, true), 'Worktree footer hidden after resize')
    end
    actions.close(picker.prompt_bufnr)
end

do
    local picker = select_feature()
    local toggle = vim.fn.maparg('<A-h>', 'i', false, true).callback
    local function open_help()
        local windows = api.nvim_list_wins()
        toggle()
        assert(api.nvim_get_current_buf() == picker.prompt_bufnr)
        for _, win in ipairs(api.nvim_list_wins()) do
            if not vim.list_contains(windows, win) then
                local buf = api.nvim_win_get_buf(win)
                local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
                assert(table.concat(lines, '\n'):find('Alt+m', 1, true))
                return buf
            end
        end
        error('Missing worktree help')
    end
    local help = open_help()
    toggle()
    assert(not api.nvim_buf_is_valid(help))
    help = open_help()
    actions.close(picker.prompt_bufnr)
    assert(not api.nvim_buf_is_valid(help))
end

local function new_chat(path)
    return require('codecompanion.interactions.chat').new({
        adapter = require('codecompanion.adapters').resolve('openai'),
        buffer_context = require('codecompanion.utils.context').get(0),
        cwd = path,
        hidden = true,
    })
end

local unrelated = new_chat(main)
do
    local system, switched = vim.system, nil
    vim.env.TMUX = 'test'
    local nested = linked .. '/' .. string.rep('src/', 30) .. 'lua'
    vim.fn.mkdir(nested, 'p')
    vim.system = function(cmd, ...)
        if cmd[1] ~= 'tmux' then
            return system(cmd, ...)
        end
        local panes = '$1:@1.%1\t20\tcodex\tdev:1.1\t'
            .. main
            .. '\tMain\n'
            .. '$1:@2.%2\t30\tcodex\tdev:2.1\t'
            .. nested
            .. '\t[ ! ] Action Required'
        if cmd[2] == 'switch-client' then
            switched = cmd[#cmd]
        end
        return {
            wait = function()
                return { code = 0, stdout = panes }
            end,
        }
    end
    local picker = select_feature()
    local state = require('plugin-config.codecompanion.helpers').state
    local marker = state.turn_states.attention.icon .. state.provider_icon('codex')
    assert(picker:get_selection().ordinal:find(marker, 1, true))
    actions.select_default(picker.prompt_bufnr)
    assert(switched == '$1:@2.%2', 'expected the agent in the worktree subdirectory')
    local local_chat = new_chat(linked)
    actions.select_default(select_feature().prompt_bufnr)
    local prompt = api.nvim_get_current_buf()
    local agents = require('telescope.actions.state').get_current_picker(prompt)
    assert(vim.wait(1000, function()
        return agents.manager and agents.manager:num_results() == 2
    end))
    local pane = agents.manager:get_entry(1)
    assert(pane.value.pane == switched)
    local label = pane:display(agents)
    assert(vim.endswith(label, '  linked tree'), label)
    assert(pane.ordinal:find(nested, 1, true))
    assert(agents.manager:get_entry(2).value.bufnr == local_chat.bufnr)
    actions.close(prompt)
    local_chat:close()
    vim.system, vim.env.TMUX = system, nil
end
local created = {}
local function create_chat(path)
    assert(path == linked)
    created[#created + 1] = new_chat(path)
end
actions.select_default(select_feature(create_chat).prompt_bufnr)
assert(#created == 1)
actions.select_default(select_feature().prompt_bufnr)
assert(api.nvim_get_current_buf() == created[1].bufnr, 'expected existing chat')
created[1].ui:hide()

-- Another picker can leave a different checkout in Telescope's global selection
local selected = select_feature(create_chat)
require('telescope.state').set_global_key('selected_entry', selected.manager:get_entry(1))
vim.fn.maparg('<A-c>', 'i', false, true).callback()
assert(#created == 2)
actions.select_default(select_feature().prompt_bufnr)
local chat_prompt = api.nvim_get_current_buf()
local chats = require('telescope.actions.state').get_current_picker(chat_prompt)
assert(
    vim.wait(1000, function()
        return chats.manager and chats.manager:num_results() == 2
    end),
    'expected only the selected worktree chats'
)
for i = 1, 2 do
    assert(chats.manager:get_entry(i).value.cwd == linked)
end
chats:set_selection(chats:get_row(2))
actions.select_default(chat_prompt)
assert(api.nvim_get_current_buf() == created[2].bufnr)
created[2].ui:hide()
created[2]:close()
created[1]:close()
unrelated:close()

select_feature()
vim.fn.maparg('<C-t>', 'i', false, true).callback()
local files =
    require('telescope.actions.state').get_current_picker(api.nvim_get_current_buf())
assert(files.cwd == linked)
files:set_prompt('untracked', true)
assert(
    vim.wait(2000, function()
        local entry = files:get_selection()
        return entry and entry.path == linked .. '/untracked'
    end),
    'file finder did not select a worktree file'
)
require('telescope.actions').close(api.nvim_get_current_buf())

-- Check the earlier full diff before quickfix can replace its saved revisions
local function expect_blocked(stale, reason)
    local head = git(main, 'rev-parse', 'HEAD')
    local confirm = vim.fn.confirm
    vim.fn.confirm = function()
        error('stale revisions must stop the merge before confirmation')
    end
    local notify, warning = vim.notify
    vim.notify = function(message)
        warning = message
    end
    vim.fn.maparg('<A-m>', 'i', false, true).callback()
    vim.fn.confirm = confirm
    vim.notify = notify
    assert(
        warning and warning:find(reason or 'Source or target changed', 1, true),
        warning
    )
    assert(git(main, 'rev-parse', 'HEAD') == head, 'merged an unreviewed revision')
    actions.close(stale.prompt_bufnr)
end
commit('after-full-diff')
expect_blocked(select_feature())

-- A local revert can hide an entire committed change from the working diff
local edits = vim.fn.readfile(linked .. '/base')
vim.fn.writefile({ 'base' }, linked .. '/base')
assert(git(linked, 'diff', '--merge-base', 'trunk') == '')
select_feature()
vim.fn.maparg('<A-B>', 'i', false, true).callback()
assert(vim.fn.FugitiveWorkTree() == linked)
assert(vim.wait(2000, function()
    return vim.fn.search('^+committed$', 'nw') > 0
end))
assert(vim.fn.search('main-only\\|staged', 'nw') == 0)
vim.cmd.close()
vim.fn.writefile(edits, linked .. '/base')
commit('after-committed-diff')
expect_blocked(select_feature())

-- Git quotes non-ASCII paths by default, but quickfix needs the actual filename
local accented = 'área pendiente.txt'
vim.fn.writefile({ 'draft' }, linked .. '/' .. accented)
git(linked, 'add', accented)

-- A chat can leave the picker over a buffer outside any Git repository
local original = api.nvim_get_current_win()
select_feature()
local outside = api.nvim_create_buf(false, true)
api.nvim_buf_set_name(outside, tmp .. '/outside')
api.nvim_win_set_buf(original, outside)
vim.fn.maparg('<A-q>', 'i', false, true).callback()
local list = vim.fn.getqflist({ items = 1, context = 1 })
assert(#list.items == 2)
local paths = {}
for i, item in ipairs(list.items) do
    paths[api.nvim_buf_get_name(item.bufnr)] = true
    local base = list.context.items[i].diff[1].filename
    assert(base:match('//(%x+)/') == branch_point)
end
assert(paths[linked .. '/base'] and paths[linked .. '/' .. accented])
assert(not vim.b[outside].git_dir or vim.b[outside].git_dir == '')
vim.cmd.cclose()
api.nvim_set_current_buf(source)

git(linked, 'commit', '--only', '--allow-empty', '-qm', 'after quickfix')
expect_blocked(select_feature())

-- Create can run before Telescope finishes filtering the latest input
do
    local branch
    local input = vim.ui.input
    vim.ui.input = function(opts, submit)
        branch = opts.default
        submit(nil)
    end
    select_feature():set_prompt('new/topic')
    vim.fn.maparg('<A-n>', 'i', false, true).callback()
    vim.ui.input = input
    assert(branch == 'new/topic', 'new branch lost the last typed characters')
end

-- Removing another checkout selects the current one on refresh
local current, other = tmp .. '/current', tmp .. '/other'
git(main, 'worktree', 'add', '-qb', 'current', current)
git(main, 'worktree', 'add', '-qb', 'other', other)
git(main, 'commit', '--allow-empty', '-qm', 'advance')
vim.cmd.edit(current .. '/base')
worktrees.browse(error)
local prompt = api.nvim_get_current_buf()
local picker = require('telescope.actions.state').get_current_picker(prompt)
local function current_selected()
    return picker:get_selection() and picker:get_selection().value.path == current
end
assert(vim.wait(1000, current_selected))
picker:set_selection(picker:get_row(4))
assert(picker:get_selection().value.path == other)
local remove = vim.fn.maparg('<A-d>', 'i', false, true).callback
git(other, 'switch', '-qc', 'replacement')
remove()
assert(vim.uv.fs_stat(other), 'removal ignored a branch switch')
assert(git(main, 'branch', '--list', 'other') ~= '', 'deleted the previous branch')
assert(vim.wait(1000, function()
    local entry = picker:get_selection()
    return entry and entry.value.branch == 'replacement'
end))

-- A fast-forward leaves the branch name unchanged
git(other, 'merge', '--ff-only', 'trunk')
local advanced = git(other, 'rev-parse', 'HEAD')
remove()
assert(vim.uv.fs_stat(other), 'removed a checkout that advanced')
assert(vim.wait(1000, function()
    local entry = picker:get_selection()
    return entry and entry.value.head == advanced and entry.value.path == other
end))
remove()
assert(git(main, 'branch', '--list', 'replacement') == '', 'kept a merged branch')
assert(not vim.uv.fs_stat(other) and vim.wait(1000, current_selected))
local confirm = vim.fn.confirm
local asked = false
vim.fn.confirm = function(message, _, default)
    assert(message:find(current, 1, true) and default == 1)
    asked = true
    return default
end
remove()
assert(asked and vim.uv.fs_stat(current), 'repeat removal must default to cancel')
vim.fn.confirm = function()
    return 2
end
vim.fn.maparg('d', 'n', false, true).callback()
vim.fn.confirm = confirm
assert(not vim.uv.fs_stat(current), 'explicit confirmation should allow removal')
require('telescope.actions').close(prompt)
vim.cmd.bdelete()
api.nvim_set_current_buf(source)

local stale_picker = select_feature()
git(linked, 'commit', '--only', '--allow-empty', '-qm', 'while picker open')
expect_blocked(stale_picker)

-- Git still lists a checkout whose directory disappeared
do
    local missing = select_feature()
    assert(vim.uv.fs_rename(linked, tmp .. '/moved'))
    expect_blocked(missing, 'Missing checkout: ' .. linked)
    assert(vim.uv.fs_rename(tmp .. '/moved', linked))
end

-- Another process can switch the merge target while the picker is open
do
    local target_picker = select_feature()
    local head = git(main, 'rev-parse', 'HEAD')
    git(main, 'switch', '-qc', 'unexpected')
    vim.fn.maparg('<A-m>', 'i', false, true).callback()
    assert(git(main, 'rev-parse', 'HEAD') == head, 'merged into a different branch')
    assert(vim.wait(1000, function()
        return target_picker.finder.results[1].value.branch == 'unexpected'
    end))
    actions.close(target_picker.prompt_bufnr)
    git(main, 'switch', '-q', 'trunk')
end

-- An agent can commit while the confirmation is open
vim.fn.confirm = function()
    commit('during-confirmation')
    return 2
end
local pending = select_feature()
vim.fn.maparg('<A-m>', 'i', false, true).callback()
assert(git(main, 'log', '-1', '--format=%s') == 'during-confirmation')
actions.close(pending.prompt_bufnr)

-- A dirty merge defaults to cancel
local confirmations = 0
vim.fn.confirm = function(message, choices, default)
    assert(message:find('feature') and choices:find('committed changes only'))
    assert(default == 1)
    confirmations = confirmations + 1
    return confirmations == 1 and default or 2
end
local cancelled = select_feature()
local before = git(main, 'rev-parse', 'HEAD')
vim.fn.maparg('<A-m>', 'i', false, true).callback()
assert(confirmations == 1 and git(main, 'rev-parse', 'HEAD') == before)
actions.close(cancelled.prompt_bufnr)

-- Conflict resolution belongs to the main checkout even from a linked worktree
-- A tag with the same name must not redirect the merge to the branch point
git(main, 'tag', '--no-sign', 'feature', branch_point)
vim.fn.writefile({ 'trunk version' }, main .. '/base')
git(main, 'commit', '-qam', 'conflicting edit')
vim.cmd.edit(linked .. '/base')
local function merge_feature(expect_success)
    worktrees.browse(error)
    local current_picker =
        require('telescope.actions.state').get_current_picker(api.nvim_get_current_buf())
    assert(vim.wait(2000, function()
        return current_picker:get_selection()
            and current_picker:get_selection().value.path == linked
    end))
    local notify, message = vim.notify
    vim.notify = function(text)
        message = text
    end
    vim.fn.maparg('<A-m>', 'i', false, true).callback()
    vim.notify = notify
    if expect_success then
        actions.close(current_picker.prompt_bufnr)
    else
        assert(vim.bo.filetype == 'fugitive' and vim.fn.FugitiveWorkTree() == main)
        vim.cmd.close()
    end
    return message
end

assert(merge_feature():find('1 conflicted file', 1, true))
assert(git(main, 'rev-parse', 'MERGE_HEAD') == git(linked, 'rev-parse', 'HEAD'))
worktrees.browse(error)
local conflict_prompt = api.nvim_get_current_buf()
local conflict_picker =
    require('telescope.actions.state').get_current_picker(conflict_prompt)
assert(
    vim.wait(2000, function()
        local lines = api.nvim_buf_get_lines(conflict_picker.results_bufnr, 0, -1, false)
        return table.concat(lines, ' '):find('trunk%s+conflict') ~= nil
    end),
    'missing conflict indicator'
)
actions.close(conflict_prompt)
assert(merge_feature():find('1 conflicted file', 1, true))
vim.fn.writefile({ 'resolved' }, main .. '/base')
git(main, 'add', 'base')
assert(merge_feature():find('pending merge', 1, true))
git(main, 'merge', '--abort')

-- Merge only committed changes, even when the selected worktree is dirty
git(main, 'revert', '--no-edit', 'HEAD')
merge_feature(true)
assert(git(main, 'log', '-1', '--format=%s') == "Merge branch 'feature' into trunk")
assert(git(main, 'show', 'HEAD:base') == 'committed')
assert(not merge_feature(true):find('Merged', 1, true))
git(linked, 'commit', '-qam', 'tracked edits')
local previous = confirmations
merge_feature(true)
assert(confirmations == previous + 1, 'untracked files need confirmation')
git(linked, 'add', 'untracked', 'after-refresh')
git(linked, 'commit', '-qm', 'remaining files')
merge_feature(true)
assert(confirmations == previous + 1, 'clean merge asked for confirmation')
vim.fn.confirm = confirm
vim.cmd.bdelete(linked .. '/base')
api.nvim_set_current_buf(source)
vim.cmd.bdelete()

-- Build from the new checkout and release only its tag after successful removal
do
    local path = main .. '-docker-test'
    local image = 'example:wt-' .. vim.fn.sha256(path)
    local log = tmp .. '/images'
    local old_path = vim.env.PATH
    vim.fn.writefile({ '#!/bin/sh', 'echo "$@" >> "' .. log .. '"' }, tmp .. '/docker')
    vim.fn.setfperm(tmp .. '/docker', 'rwx------')
    vim.env.PATH = tmp .. ':' .. old_path
    vim.cmd.edit(main .. '/base')
    local function create(branch)
        local input, opened = vim.ui.input
        vim.ui.input = function(_, submit)
            submit(branch)
        end
        select_feature(function(dir)
            opened = dir
        end)
        vim.fn.maparg('<A-n>', 'i', false, true).callback()
        vim.ui.input = input
        assert(opened == main .. '-' .. branch:gsub('/', '-'))
    end

    -- A missing recipe must not cause just to evaluate a parent directory's file
    git(main, 'config', 'worktree.dockerProject', 'example')
    vim.fn.writefile({ 'docker_image := `docker parent`' }, tmp .. '/justfile')
    create('missing')
    assert(not vim.uv.fs_stat(log))

    vim.fn.writefile({
        [[docker_image := "example:wt-" + sha256(justfile_directory())]],
        'image:',
        '    docker build -t {{docker_image}} .',
    }, main .. '/justfile')
    git(main, 'add', 'justfile')
    git(main, 'commit', '-qm', 'Docker recipe')
    local notify, ready = vim.notify, false
    vim.notify = function(message)
        ready = message == 'Docker ready in ' .. path
    end
    create('docker/test')
    assert(
        vim.wait(2000, function()
            return ready
        end),
        'expected a checkout-specific image build'
    )
    vim.notify = notify
    assert(vim.fn.readfile(log)[1] == 'build -t ' .. image .. ' .')
    local tree_picker = select_feature()
    for i = 1, tree_picker.manager:num_results() do
        tree_picker:set_selection(tree_picker:get_row(i))
        if tree_picker:get_selection().value.path == path then
            break
        end
    end
    assert(tree_picker:get_selection().value.path == path)
    local remove_tree = vim.fn.maparg('<A-d>', 'i', false, true).callback
    vim.fn.writefile({ 'dirty' }, path .. '/dirty-file')
    remove_tree()
    assert(vim.uv.fs_stat(path))
    vim.fn.delete(path .. '/dirty-file')
    remove_tree()
    assert(not vim.uv.fs_stat(path))
    assert(vim.wait(2000, function()
        return vim.fn.readfile(log)[2] == 'image rm ' .. image
    end))
    assert(#vim.fn.readfile(log) == 2)
    actions.close(tree_picker.prompt_bufnr)
    vim.cmd.bdelete(main .. '/base')
    vim.env.PATH = old_path
end
vim.fn.delete(tmp, 'rf')
