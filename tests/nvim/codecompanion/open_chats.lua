local api = vim.api
local actions = require('telescope.actions')
local registry = require('codecompanion.interactions.shared.registry')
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
require('plugin-config.codecompanion.pickers.open_chats').browse({ bufnr = source })
local prompt = api.nvim_get_current_buf()
local picker = require('telescope.actions.state').get_current_picker(prompt)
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
api.nvim_win_set_cursor(preview, { 30, 0 })
api.nvim_buf_set_lines(source, -1, -1, false, { 'new output' })
require('plugin-config.codecompanion.helpers').state.set_turn_state(best, 'attention')
assert(
    vim.wait(2000, function()
        return api.nvim_buf_line_count(api.nvim_win_get_buf(preview)) == 101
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

for _, buf in ipairs({ source, best }) do
    registry.remove(buf)
    api.nvim_buf_delete(buf, { force = true })
end
