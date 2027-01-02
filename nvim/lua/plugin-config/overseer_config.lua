local overseer = require('overseer')
local M = {}

_G.OverseerConfig = {} -- to store error formats

-- Setup
overseer.setup({
    task_list = {
        min_height = 15,
        max_height = 15,
        min_width = 0.5,
        max_width = 0.5,
        separator = '',
        keymaps = {
            ['<C-k>'] = false,
            ['<C-j>'] = false,
            ['p'] = false,
            ['[t'] = 'keymap.prev_task',
            [']t'] = 'keymap.next_task',
            ['<A-v>'] = 'keymap.toggle_preview',
            ['<A-k>'] = 'keymap.scroll_output_up',
            ['<A-j>'] = 'keymap.scroll_output_down',
            ['dd'] = { 'keymap.run_action', opts = { action = 'dispose' } },
            ['ss'] = { 'keymap.run_action', opts = { action = 'stop' } },
        },
    },
})

-- Helpers
local function stop_insert(bufnr)
    if vim.api.nvim_get_current_buf() == bufnr then
        vim.cmd.stopinsert()
    end
end

-- Only remove the terminal footer once. Reopening output must preserve the last lines
local function trim_footer(bufnr)
    local last = vim.fn.prevnonblank('$')
    if not vim.fn.getline(last):match('^%[Process exited %d+%]$') then
        return
    end
    local start = last - 1
    if start > 0 and vim.fn.getline(start) == '' then
        start = start - 1
    end
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, start, -1, false, {})
    vim.bo[bufnr].modifiable = false
    vim.cmd.normal({ args = { 'G' }, bang = true })
end

-- Task output shared with Neotest
function M.open_output(task, attach)
    local output = task:get_bufnr()
    if not output then
        vim.notify('Task has no output', vim.log.levels.WARN)
        return false
    end
    task:open_output('horizontal')
    if vim.api.nvim_get_current_buf() ~= output then
        return false
    end
    vim.cmd.wincmd('J')
    vim.cmd.resize('15')
    vim.opt_local.winfixheight = true
    if attach then
        vim.cmd.startinsert()
    else
        -- Run after the toggleterm BufEnter timer that starts Terminal mode
        vim.defer_fn(function()
            stop_insert(output)
        end, 5)
        if task:is_complete() then
            trim_footer(output)
        end
    end
    return true
end

local function overseer_last_task(attach)
    local tasks = overseer.list_tasks({
        include_ephemeral = true,
        sort = function(a, b)
            return (a.time_start or 0) > (b.time_start or 0)
        end,
    })
    local task = tasks[1]
    if not task then
        vim.notify('No Overseer tasks found', vim.log.levels.WARN)
        return
    end
    if not M.open_output(task, attach) then
        return
    end
    if not attach then
        vim.opt_local.winfixbuf = true
    end
    vim.keymap.set('n', 'q', function()
        vim.cmd.close()
        vim.cmd.wincmd('p')
    end, { buf = 0, desc = 'Close Overseer output window and return' })
    vim.keymap.set('t', '<C-c>', '<C-\\><C-n>q', {
        buf = 0,
        remap = true,
        desc = 'Leave Terminal mode and close Overseer output window',
    })
end

-- Autocmd settings
vim.api.nvim_create_autocmd('FileType', {
    desc = 'Configure OverseerList window',
    pattern = 'OverseerList',
    group = vim.api.nvim_create_augroup('OverseerConfig', { clear = true }),
    callback = function(e)
        -- Options
        vim.opt_local.winfixbuf = true
        vim.defer_fn(function()
            stop_insert(e.buf)
        end, 1)
        -- Mappings
        vim.keymap.set('n', 'q', function()
            pcall(vim.api.nvim_win_close, 0, true)
            vim.cmd.wincmd('p')
        end, {
            buf = e.buf,
            desc = 'Close OverseerList window and return to previous window',
        })
    end,
})

-- Mappings
vim.keymap.set('n', '<Leader>os', function()
    vim.cmd.OverseerToggle('bottom')
end, { desc = '[O]ver[s]eer task list: toggle' })

vim.keymap.set(
    'n',
    '<Leader>oo',
    overseer_last_task,
    { desc = '[O]verseer [o]utput: open last task' }
)

vim.keymap.set('n', '<Leader>oa', function()
    overseer_last_task(true)
end, { desc = '[O]verseer [a]ttach to last task output' })

return M
