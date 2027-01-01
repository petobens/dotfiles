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

-- A draft can change without a status or title change
api.nvim_buf_set_lines(source, -1, -1, false, { 'draft' })
assert(
    vim.wait(2000, function()
        return line() == 101
    end),
    'preview did not follow new text'
)

api.nvim_win_set_cursor(preview, { 30, 0 })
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
picker:set_prompt('review', true)
assert(
    vim.wait(1000, function()
        return picker:get_selection().value.bufnr == best
    end),
    'search did not select best match'
)
actions.select_default(prompt)
assert(opened == best, 'opened the wrong chat')

local third = chat('Another review')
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
