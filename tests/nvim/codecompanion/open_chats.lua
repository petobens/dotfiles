local api = vim.api
local actions = require('telescope.actions')
local open_chats = require('plugin-config.codecompanion.pickers.open_chats')
local registry = require('codecompanion.interactions.shared.registry')
local state = require('plugin-config.codecompanion.helpers').state
local opened

local function chat(title)
    local buf = api.nvim_create_buf(false, true)
    registry.add(buf, {
        name = title,
        open = function()
            opened = buf
        end,
    })
    return buf
end

vim.o.columns, vim.o.lines = 200, 50
local source = chat('Fix session restore and review picker')
local best = chat('Review')
local cc = require('codecompanion')
local get_chat = cc.buf_get_chat
local last = { at = os.time() - 65, status = 'success' }
local chats = {
    [source] = {
        adapter = { name = 'codex', defaults = { model = 'gpt-5.5' } },
        opts = { cwd = '/tmp/' .. string.rep('work/', 30) .. 'dotfiles' },
        _last_turn = last,
    },
}
cc.buf_get_chat = function(buf)
    return chats[buf] or get_chat(buf)
end
api.nvim_buf_set_lines(source, 0, -1, false, vim.tbl_map(tostring, vim.fn.range(1, 100)))
open_chats.browse({ bufnr = source })
local prompt = api.nvim_get_current_buf()
local picker = require('telescope.actions.state').get_current_picker(prompt)

-- Enter before the first result must ignore another picker's selection
require('telescope.state').set_global_key(
    'selected_entry',
    { value = registry.get(best) }
)
actions.select_default(prompt)
assert(not opened and api.nvim_get_current_buf() == prompt, 'opened a stale selection')

local preview = picker.layout.preview.winid
local function line()
    return api.nvim_win_get_cursor(preview)[1]
end

assert(
    vim.wait(1000, function()
        return line() == 100
    end),
    'preview should start at bottom'
)
local label = picker:get_selection():display(picker)
assert(vim.startswith(label, '◆ ✓ 1m ago'))
assert(vim.endswith(label, '  dotfiles'))
assert(
    vim.fn.strdisplaywidth(picker.entry_prefix .. label)
        <= api.nvim_win_get_width(picker.results_win)
)
assert(picker.manager:get_entry(2).value.status == 'idle')

-- A draft can change without a status or title change
api.nvim_buf_set_lines(source, -1, -1, false, { 'draft' })
assert(
    vim.wait(2000, function()
        return line() == 101
    end),
    'preview did not follow new text'
)

api.nvim_win_set_cursor(preview, { 30, 0 })
last.at = os.time() - 3605
api.nvim_buf_set_lines(source, -1, -1, false, { 'new output' })
state.set_turn_state(best, 'attention')
assert(
    vim.wait(2000, function()
        return api.nvim_buf_line_count(api.nvim_win_get_buf(preview)) == 102
    end),
    'live refresh did not update the preview'
)
assert(picker.manager:get_entry(1).value.bufnr == best, 'expected attention first')
assert(picker:get_selection().value.bufnr == source, 'refresh moved the selection')
assert(line() == 30, 'refresh moved the preview')
assert(vim.startswith(picker:get_selection():display(picker), '◆ ✓ 1h ago'))
assert(api.nvim_win_get_width(picker.results_win) > api.nvim_win_get_width(preview))
picker:set_prompt('attention', true)
assert(
    vim.wait(1000, function()
        return picker.manager:num_results() == 1
            and picker:get_selection().value.bufnr == best
    end),
    'status search missed the agent waiting for input'
)
picker:set_prompt('codex', true)
assert(
    vim.wait(1000, function()
        local row = picker.manager:get_entry(1)
        return picker.manager:num_results() == 1 and row.value.model == 'gpt-5.5'
    end),
    'provider search missed the Neovim chat'
)
picker:set_prompt('review', true)
assert(
    vim.wait(1000, function()
        return picker:get_selection().value.bufnr == best
    end),
    'search did not select best match'
)
actions.select_default(prompt)
assert(opened == best, 'opened the wrong chat')

-- Waiting reviews stay above read results, then most recent completions first
local third = chat('Another review')
state.set_turn_state(best, 'waiting')
chats[third] = { _last_turn = { at = os.time(), status = 'error' } }
local entries = open_chats.agent_entries()
assert(entries[1].bufnr == best and entries[2].bufnr == third)
assert(state.turn_states[entries[2].status].hl == 'DiagnosticError')
opened = nil
open_chats.next_actionable()
assert(not opened, 'read failures should not steal focus')
cc.buf_get_chat = get_chat
state.set_turn_state(best, 'attention')

local function jump(from, expected)
    opened = nil
    api.nvim_buf_call(from, open_chats.next_actionable)
    assert(opened == expected, 'unexpected next chat')
end

state.set_turn_state(source, 'stopped')
state.set_turn_state(third, 'ready')
jump(third, best)
jump(best, source)
state.set_turn_state(source, 'running')
jump(best, third)
state.set_turn_state(best, 'waiting')
state.set_turn_state(third, 'running')
jump(best, third)
jump(third, source)
jump(source, third)
state.set_turn_state(third, nil)
jump(source, nil)
state.set_turn_state(best, 'attention')
state.set_turn_state(source, 'attention')
state.set_turn_state(third, 'attention')
jump(best, third)
jump(third, source)

for _, buf in ipairs({ source, best, third }) do
    registry.remove(buf)
    api.nvim_buf_delete(buf, { force = true })
end

-- The picker also works when all agents are outside Neovim
local system = vim.system
vim.env.TMUX = 'test'
local config = vim.env.CLAUDE_CONFIG_DIR
local dir = vim.fn.tempname()
vim.env.CLAUDE_CONFIG_DIR = dir
vim.fn.mkdir(dir .. '/sessions', 'p')
local session = dir .. '/sessions/41.json'
vim.fn.writefile({ '{"pid":41,"status":"waiting"}' }, session)
local panes = table.concat({
    '$1:@1.%2\t20\tfish\tdev:1.1\t/tmp\tfish',
    '$1:@2.%3\t30\tcodex\tdev:2.1\t/tmp/my repo\t⠋ Working',
    '$2:@3.%4\t40\tfish\tother:1.2\t/tmp\tClaude',
    '$3:@3.%4\t40\tfish\tlinked:1.2\t/tmp\tClaude',
    '$4:@4.%5\t50\tclaude\tdev:3.1\t/tmp\tClaude',
}, '\n')
local switched
vim.system = function(cmd, ...)
    local output
    if cmd[1] == 'ps' then
        output = '21 20 21 20 codex\n41 40 40 40 claude\n'
    elseif cmd[1] ~= 'tmux' then
        return system(cmd, ...)
    elseif cmd[2] == 'list-panes' then
        assert(cmd[#cmd]:find('#{session_id}:#{window_id}.#{pane_id}', 1, true))
        output = panes
    elseif cmd[2] == 'capture-pane' then
        output = 'Preview ' .. cmd[#cmd]
    else
        assert(cmd[2] == 'switch-client')
        switched = cmd[#cmd]
    end
    return {
        wait = function()
            return { code = 0, stdout = output }
        end,
    }
end
local running = chat('Local agent')
state.set_turn_state(running, 'running')
open_chats.next_actionable()
assert(switched == '$2:@3.%4')
open_chats.next_actionable()
assert(switched == '$3:@3.%4')
registry.remove(running)
api.nvim_buf_delete(running, { force = true })
open_chats.browse()
prompt = api.nvim_get_current_buf()
picker = require('telescope.actions.state').get_current_picker(prompt)
assert(vim.wait(1000, function()
    return picker.manager and picker.manager:num_results() == 4
end))
assert(picker.manager:get_entry(1).value.title == 'other:1.2')
assert(picker.manager:get_entry(2).value.title == 'linked:1.2')
assert(picker.manager:get_entry(3).value.cwd == '/tmp/my repo')
local function status(i)
    local row = picker.manager:get_entry(i)
    return row and row.value.status
end
assert(status(1) == 'attention' and status(2) == 'attention')
assert(status(3) == 'running' and status(4) == 'idle')
panes = panes:gsub('⠋ Working', '[ . ] Action Required')
vim.fn.writefile({ '{"pid":41,"status":"busy"}' }, session)
local direct = dir .. '/sessions/50.json'
vim.fn.writefile({ '{"pid":50,"status":"waiting"}' }, direct)
assert(vim.wait(2000, function()
    return status(1) == 'attention'
        and status(2) == 'attention'
        and status(4) == 'running'
end))
panes = panes:gsub('%[ %. %] Action Required', 'my repo')
vim.fn.writefile({ '{"pid":41,"status":"idle"}' }, session)
vim.fn.writefile({ '{"pid":50,' }, direct)
assert(vim.wait(2000, function()
    return status(1) == 'idle' and status(2) == 'idle' and status(4) == 'idle'
end))
picker:set_prompt('claude other', true)
assert(vim.wait(1000, function()
    local buf = api.nvim_win_get_buf(picker.layout.preview.winid)
    return api.nvim_buf_get_lines(buf, 0, 1, false)[1] == 'Preview $2:@3.%4'
end))
actions.select_default(prompt)
assert(switched == '$2:@3.%4')
vim.system, vim.env.TMUX = system, nil
vim.env.CLAUDE_CONFIG_DIR = config
vim.fn.delete(dir, 'rf')
