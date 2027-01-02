local api = vim.api
local Chat = require('codecompanion.interactions.chat')
local adapters = require('plugin-config.codecompanion.adapters')
local state = require('plugin-config.codecompanion.helpers').state
local sessions = require('plugin-config.codecompanion.pickers.acp_sessions')
local store = require('plugin-config.codecompanion.pickers.acp_sessions.store')

local function chat(id, status)
    local c = Chat.new({
        adapter = require('codecompanion.adapters').resolve('openai'),
        buffer_context = require('codecompanion.utils.context').get(0),
        hidden = true,
    })
    c.acp_connection = { session_id = id }
    state.set_turn_state(c.bufnr, status)
    return c
end

local current = chat('current', 'waiting')
local other = chat('other', 'running')

-- Keep title generation, pruning and deletion away from real sessions
local list, delete, prune = store.list, store.delete, store.ensure_periodic_prune
local deleted = {}
store.list = function()
    local entries = {}
    for _, id in ipairs({ 'current', 'other', 'old-a', 'old-b' }) do
        table.insert(entries, { session_id = id, adapter = 'codex', path = id })
    end
    return entries
end
store.delete = function(path)
    table.insert(deleted, path)
    return true
end
store.ensure_periodic_prune = function() end
local system, key = vim.system, adapters.cached_openai_key
adapters.cached_openai_key = function()
    return ''
end
vim.system = function(cmd, ...)
    if cmd[1] ~= 'ai_session_title' then
        return system(cmd, ...)
    end
end
sessions.browse(current)
vim.system, adapters.cached_openai_key = system, key

local prompt = api.nvim_get_current_buf()
local picker = require('telescope.actions.state').get_current_picker(prompt)
-- Before the first result, Telescope can still point at another picker's file
require('telescope.state').set_global_key(
    'selected_entry',
    { value = { path = 'stale' } }
)
vim.fn.maparg('<A-d>', 'i', false, true).callback()
assert(#deleted == 0, 'deleted a stale selection')

local function visible(text)
    local lines = api.nvim_buf_get_lines(picker.results_bufnr, 0, -1, false)
    return table.concat(lines, '\n'):find(text, 1, true) ~= nil
end

assert(vim.wait(1000, function()
    return visible('old-b')
end))
assert(visible('◆ ' .. state.turn_states.waiting.icon))
assert(visible('○ ' .. state.turn_states.running.icon))
assert(picker.manager:get_entry(3):display():sub(1, 2) == '  ', 'marked a closed session')
picker:add_selection(picker:get_row(3))
picker:add_selection(picker:get_row(4))
picker:set_selection(picker:get_row(2))
local selected = picker:get_selection()
assert(selected.value.session_id == 'other')
state.set_turn_state(other.bufnr, 'attention')
assert(
    vim.wait(2500, function()
        return visible('○ ' .. state.turn_states.attention.icon)
    end),
    'session status did not refresh'
)
assert(picker:get_selection() == selected, 'refresh moved the cursor')
assert(#picker:get_multi_selection() == 2, 'refresh lost marked sessions')

-- Delete must use both marked sessions, never the open chat under the cursor
vim.fn.maparg('<A-d>', 'i', false, true).callback()
table.sort(deleted)
assert(vim.deep_equal(deleted, { 'old-a', 'old-b' }), 'wrong sessions deleted')
assert(vim.wait(1000, function()
    return not visible('old-') and visible('other')
end))
assert(picker:get_selection() == selected, 'delete moved the cursor')
require('telescope.actions').close(prompt)

-- Resume must pick up changes made while closed and keep refreshing
state.set_turn_state(other.bufnr, 'running')
require('telescope.builtin').resume()
prompt = api.nvim_get_current_buf()
picker = require('telescope.actions.state').get_current_picker(prompt)
assert(vim.wait(1000, function()
    return visible('○ ' .. state.turn_states.running.icon)
end))
state.set_turn_state(other.bufnr, 'ready')
assert(
    vim.wait(2500, function()
        return visible('○ ' .. state.turn_states.ready.icon)
    end),
    'resumed picker stopped refreshing'
)
require('telescope.actions').close(prompt)
store.list, store.delete, store.ensure_periodic_prune = list, delete, prune
for _, c in ipairs({ current, other }) do
    c.acp_connection = nil
    c:close()
end
