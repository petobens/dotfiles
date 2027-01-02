local action_state = require('telescope.actions.state')
local actions = require('telescope.actions')
local from_entry = require('telescope.from_entry')

local M = {}

-- Picker mode
-- luacheck:ignore 631
-- See: https://github.com/nvim-telescope/telescope.nvim/issues/559#issuecomment-1311441898
function M.stopinsert(callback)
    return function(prompt_bufnr)
        vim.cmd.stopinsert()
        vim.schedule(function()
            if action_state.get_current_picker(prompt_bufnr) then
                callback(prompt_bufnr)
            end
        end)
    end
end

-- Native actions read Telescope's global selection, which can outlive its picker
function M.has_selection(prompt_bufnr)
    local picker = action_state.get_current_picker(prompt_bufnr)
    local entry = picker and picker:get_selection()
    return entry ~= nil and entry == action_state.get_selected_entry()
end

-- Shared actions
function M.open_one_or_many(prompt_bufnr)
    local picker = action_state.get_current_picker(prompt_bufnr)
    local multi = picker:get_multi_selection()
    -- CodeCompanion handles its own marked files, even after filtering them out
    if picker.prompt_title == 'Select file(s)' or #multi == 0 then
        if #multi > 0 or M.has_selection(prompt_bufnr) then
            actions.select_default(prompt_bufnr)
        end
        return
    end

    actions.close(prompt_bufnr)
    for _, entry in ipairs(multi) do
        local filename = entry.path or entry.filename
        if filename then
            vim.cmd.edit({
                args = { filename },
                magic = { file = false, bar = false },
            })
            if entry.col and entry.lnum then
                local lnum =
                    math.max(1, math.min(entry.lnum, vim.api.nvim_buf_line_count(0)))
                vim.api.nvim_win_set_cursor(0, { lnum, math.max(entry.col - 1, 0) })
            end
        end
    end
end

function M.with_entry(callback)
    return function(prompt_bufnr)
        local picker = action_state.get_current_picker(prompt_bufnr)
        local entry = picker:get_selection()
        if entry then
            actions.close(prompt_bufnr)
            callback(entry, picker.cwd)
        end
    end
end

M.yank = M.with_entry(function(entry)
    vim.fn.setreg('+', entry.path or entry.value or entry.filename)
end)

-- Multi-selection actions fall back to the highlighted row
function M.selected_entries(prompt_bufnr)
    local picker = action_state.get_current_picker(prompt_bufnr)
    local entries = picker:get_multi_selection()
    if #entries == 0 then
        entries = { picker:get_selection() }
    end
    if #entries > 0 then
        actions.close(prompt_bufnr)
    end
    return entries, picker.cwd
end

function M.selected_files(prompt_bufnr)
    local entries, cwd = M.selected_entries(prompt_bufnr)
    return vim.iter(entries)
        :map(function(entry)
            local path = from_entry.path(entry, false, false)
            if type(path) ~= 'string' then
                return nil
            end
            path = vim.fs.normalize(path)
            return vim.startswith(path, '/') and path
                or vim.fs.joinpath(entry.cwd or cwd or vim.uv.cwd(), path)
        end)
        :totable()
end

function M.selected_entry_dir(entry)
    local path = from_entry.path(entry, false, false)
    if type(path) ~= 'string' or path:match('^%w+://') then
        return vim.uv.cwd()
    end
    local stat = vim.uv.fs_stat(path)
    return stat and stat.type == 'file' and vim.fs.dirname(path) or path
end

return M
