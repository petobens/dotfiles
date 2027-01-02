local gitsigns = require('gitsigns')

-- Setup
gitsigns.setup({
    signcolumn = false, -- disable by default
    current_line_blame_opts = {
        delay = 0,
    },
})

-- Autocmds
vim.api.nvim_create_autocmd('FileType', {
    pattern = 'gitsigns-blame',
    desc = 'Set up Gitsigns blame width and quit mapping',
    callback = function(args)
        -- Leave room for the gutter and the full commit date
        vim.api.nvim_win_set_width(0, vim.api.nvim_win_get_width(0) + 6)

        local win = vim.fn.win_getid(vim.fn.winnr('#'))
        vim.keymap.set('n', 'q', function()
            vim.cmd.close()
            if not vim.api.nvim_win_is_valid(win) then
                return
            end
            vim.api.nvim_set_current_win(win)
            local source = vim.w[win].blame_source
            vim.w[win].blame_source = nil
            if
                source
                and source ~= vim.api.nvim_get_current_buf()
                and vim.api.nvim_buf_is_valid(source)
            then
                vim.api.nvim_win_set_buf(win, source)
            end
        end, {
            buf = args.buf,
            desc = 'Close blame and return to the original file',
        })
    end,
})

vim.api.nvim_create_autocmd('FileType', {
    pattern = 'gitsigns-diff',
    desc = 'Set up navigation, previews and staging in the Gitsigns diff panel',
    callback = function(args)
        -- Match the Aerial outline. Gitsigns marks the opened file with QuickFixLine,
        -- which would otherwise cover part of the cursor line.
        vim.opt_local.winhighlight = 'CursorLine:AerialLine,QuickFixLine:AerialLine'
        vim.keymap.set('n', '-', '<Space>', {
            buf = args.buf,
            remap = true,
            desc = 'Toggle file or directory staging',
        })

        -- Move without opening files. Tree rows are indented and directories end in /
        local function move_file(flags)
            local count = vim.v.count1
            -- A backward search from mid-line would match the current file
            vim.cmd.normal({ args = { '0' }, bang = true })
            for _ = 1, count do
                if vim.fn.search('^ .*[^/]$', flags) == 0 then
                    break
                end
            end
            vim.cmd.normal({ args = { 'zv' }, bang = true })
        end

        vim.keymap.set('n', 'j', function()
            move_file('W')
        end, { buf = args.buf, desc = 'Next changed file' })
        vim.keymap.set('n', 'k', function()
            move_file('bW')
        end, { buf = args.buf, desc = 'Previous changed file' })

        local preview_id = 0
        vim.api.nvim_create_autocmd('CursorMoved', {
            buf = args.buf,
            desc = 'Open the Gitsigns panel entry under the cursor',
            callback = function()
                -- Ignore older previews even if the cursor returns to the same row
                preview_id = preview_id + 1
                local id = preview_id
                vim.defer_fn(function()
                    if
                        id == preview_id
                        and vim.api.nvim_get_current_buf() == args.buf
                    then
                        -- Same as <S-CR>: open the file and keep focus in the panel
                        vim.fn.maparg('<S-CR>', 'n', false, true).callback()
                    end
                end, 150)
            end,
        })
    end,
})

-- Mappings
vim.keymap.set(
    'n',
    '<Leader>gg',
    gitsigns.toggle_signs,
    { desc = '[G]it [g]utter: toggle signs (Gitsigns)' }
)

vim.keymap.set('n', '<Leader>ge', function()
    -- Focus this tab's panel; Gitsigns would otherwise stack a second diff tab
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == 'gitsigns-diff' then
            return vim.api.nvim_set_current_win(win)
        end
    end
    gitsigns.diff()
end, { desc = '[G]it [e]xplore changes' })

vim.keymap.set('n', ']h', function()
    if vim.wo.diff then
        return ']c'
    end
    local count = vim.v.count1
    vim.schedule(function()
        gitsigns.nav_hunk(
            'next',
            { count = count, navigation_message = false, foldopen = true }
        )
    end)
    return '<Ignore>'
end, { expr = true, desc = 'Next git hunk' })

vim.keymap.set('n', '[h', function()
    if vim.wo.diff then
        return '[c'
    end
    local count = vim.v.count1
    vim.schedule(function()
        gitsigns.nav_hunk(
            'prev',
            { count = count, navigation_message = false, foldopen = true }
        )
    end)
    return '<Ignore>'
end, { expr = true, desc = 'Previous git hunk' })

vim.keymap.set('n', '<Leader>hp', gitsigns.preview_hunk, { desc = '[H]unk [p]review' })

vim.keymap.set('n', '<Leader>bL', function()
    -- r and R recreate the blame panel but reuse the source window
    vim.w.blame_source = vim.api.nvim_get_current_buf()
    gitsigns.blame()
end, {
    desc = '[B]lame [L]ines: open Gitsigns blame',
})

vim.keymap.set('n', '<Leader>gm', function()
    gitsigns.blame_line({ full = true })
end, { desc = '[G]it blame [m]essage for current line' })

vim.keymap.set(
    'n',
    '<Leader>ib',
    gitsigns.toggle_current_line_blame,
    { desc = '[I]nline git [b]lame: toggle' }
)
