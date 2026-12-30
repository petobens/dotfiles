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
local function select_feature()
    worktrees.browse(error)
    local prompt = api.nvim_get_current_buf()
    local picker = require('telescope.actions.state').get_current_picker(prompt)
    assert(vim.wait(1000, function()
        return picker:get_selection() and picker:get_selection().value.path == main
    end))
    picker:set_selection(picker:get_row(2))
    return picker
end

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
        assert(vim.fn.search('untracked', 'nw') > 0)
    end
    vim.cmd.close()
    assert(api.nvim_get_current_buf() == source and vim.uv.cwd() == cwd)
    assert(vim.fn.FugitiveWorkTree() == main)
end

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

-- Removing another checkout selects the current one on refresh
local current, other = tmp .. '/current', tmp .. '/other'
git(main, 'worktree', 'add', '-qb', 'current', current)
git(main, 'worktree', 'add', '-qb', 'other', other)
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
remove()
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
api.nvim_set_current_buf(source)
vim.cmd.bdelete()
vim.fn.delete(tmp, 'rf')
