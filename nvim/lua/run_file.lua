local M = {}

-- Run the saved file from its own directory. Pass the path separately so Bash
-- never interprets characters in the filename as part of the command
function M.tmux(command, pause)
    return function()
        if not vim.env.TMUX then
            return vim.notify('Run Neovim inside tmux first', vim.log.levels.WARN)
        end
        vim.cmd.update({ mods = { silent = true, noautocmd = true } })
        local path = vim.api.nvim_buf_get_name(0)
        vim.system({
            'tmux',
            'new-window',
            '-c',
            vim.fs.dirname(path),
            '-n',
            vim.fs.basename(path),
            'bash',
            '-c',
            command .. ' "$1"; ' .. pause,
            'bash',
            path,
        })
        vim.cmd.stopinsert()
    end
end

-- Quickfix output
function M.quickfix_items(items)
    return vim.tbl_filter(function(item)
        return item.valid > 0 or item.text ~= ''
    end, items)
end

local function show_errors(items, title)
    for _, item in ipairs(items) do
        if item.lnum > 0 then
            item.type = 'E'
        end
    end
    vim.fn.setqflist({}, 'r', { items = items, title = title })
    vim.cmd.copen()
end

local function finish_task(task, show_output)
    -- A different task or search may have taken over the quickfix window
    local list = vim.fn.getqflist({ context = 0, items = 0 })
    if list.context ~= task.id then
        return
    end
    local items = M.quickfix_items(list.items)
    if #items == 0 then
        return
    end
    local win = vim.api.nvim_get_current_win()
    show_output(items, task.metadata.run_cmd)
    if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_set_current_win(win)
    end
end

function M.overseer(name, show_output)
    return function()
        vim.cmd.update({ mods = { silent = true, noautocmd = true } })
        require('overseer').run_task({ name = name }, function(task)
            if not task then
                return
            end
            vim.cmd.cclose()
            task:subscribe('on_complete', function()
                finish_task(task, show_output or show_errors)
            end)
        end)
        vim.cmd.stopinsert()
    end
end

return M
