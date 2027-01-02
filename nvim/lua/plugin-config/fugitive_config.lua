local u = require('utils')

_G.fugitiveConfig = {}

local status_stats_namespace = vim.api.nvim_create_namespace('fugitive_status_stats')

-- Helpers
local function open_file_at_commit_split()
    local bufname = vim.api.nvim_buf_get_name(0)
    local commit = bufname:match('//([0-9a-f]+)$')
    local line = vim.api.nvim_get_current_line()
    local file = line:match('^diff %-%-git a/.- b/(.+)$')
    if commit and file then
        u.split_open(vim.fn.fnameescape(vim.fn.FugitiveFind(commit .. ':' .. file)))
    else
        vim.notify(
            'Not on a diff --git line or not in a commit buffer',
            vim.log.levels.WARN
        )
    end
end

local function arrange_status()
    vim.cmd.wincmd('J')
    vim.cmd.resize('15')
    vim.cmd.normal({ args = { '4j' }, bang = true })
    _G.fugitiveConfig.gstatus_winid = vim.api.nvim_get_current_win()
end

local function open_git_status()
    vim.cmd.lcd(vim.fn.fnameescape(u.buffer_dir()))
    vim.cmd.Git({ mods = { split = 'botright' } })
    arrange_status()
end

local function open_worktree(path, diff)
    -- :Git prefers the buffer's repository over :lcd and rejects -C
    local dir = vim.fn.FugitiveExtractGitDir(path .. '/')
    if dir == '' then
        return vim.notify('No Git checkout at ' .. path, vim.log.levels.ERROR)
    end
    local args = diff and table.concat(diff, ' ') or ''
    -- Difftool resolves revisions through the current buffer even with an explicit dir
    local buf = vim.b[vim.api.nvim_get_current_buf()]
    local previous = buf.git_dir
    buf.git_dir = dir
    local ok, command =
        pcall(vim.fn['fugitive#Command'], 1, -1, 0, 0, 'botright', args, dir)
    buf.git_dir = previous
    assert(ok, command)
    vim.cmd(command)
    if not diff then
        arrange_status()
    end
end

local function status_file()
    -- Fugitive resolves renames and spaces and returns an Ex-escaped path
    local path = vim.fn['fugitive#PorcelainCfile']():gsub('\\(.)', '%1')
    local file = vim.fn.FugitiveReal(path)
    if vim.fn.filereadable(file) == 1 then
        return file
    end
    vim.notify('No readable file under cursor', vim.log.levels.WARN)
end

local function open_status_file_diff()
    local file = status_file()
    if not file then
        return
    end

    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_get_config(win).relative ~= '' then
            vim.api.nvim_win_hide(win)
        end
    end

    u.quit_return()
    vim.cmd.edit(vim.fn.fnameescape(file))
    vim.cmd.Gdiffsplit({ bang = true })

    vim.keymap.set('n', '<Leader>de', function()
        vim.keymap.del('n', '<Leader>de', { buf = 0 })
        vim.fn['fugitive#DiffClose']()
        open_git_status()
    end, { buf = 0, desc = '[D]iff [e]nd: return to Fugitive status' })

    vim.cmd.normal({ args = { 'gg' }, bang = true })
    pcall(vim.cmd.normal, { args = { ']c' }, bang = true })
    vim.cmd.normal({ args = { 'zz' }, bang = true })
end

local function show_status_line_stats(e)
    local buf = e.buf
    vim.api.nvim_buf_clear_namespace(buf, status_stats_namespace, 0, -1)

    local work_tree = vim.fn.FugitiveWorkTree(buf)
    if work_tree == '' then
        return
    end

    local diff = { 'git', '-C', work_tree, 'diff', '--unified=0', '--no-prefix' }
    local commands = {
        Staged = vim.list_extend(vim.deepcopy(diff), { '--cached' }),
        Unstaged = diff,
    }
    local stats = {}

    for name, command in pairs(commands) do
        stats[name] = {}
        local file, old_file, reading_header
        local output = vim.system(command):wait().stdout

        for line in vim.gsplit(output, '\n', { plain = true }) do
            if line:match('^diff %-%-git ') then
                old_file, reading_header = nil, true
            elseif reading_header then
                local old_path = line:match('^%-%-%- ([^\t]+)')
                if old_path then
                    old_file = vim.fn['fugitive#Unquote'](old_path)
                end
                local new_file = line:match('^%+%+%+ ([^\t]+)')
                if new_file then
                    new_file = vim.fn['fugitive#Unquote'](new_file)
                    file = new_file ~= '/dev/null' and new_file or old_file
                    stats[name][file] = { 0, 0, 0 }
                    reading_header = false
                end
            else
                local removed, added = line:match('^@@ %-%d+,?(%d*) %+%d+,?(%d*)')
                if removed then
                    removed, added = tonumber(removed) or 1, tonumber(added) or 1
                    local changed = math.min(added, removed)
                    local counts = stats[name][file]
                    counts[1] = counts[1] + added - changed
                    counts[2] = counts[2] + changed
                    counts[3] = counts[3] + removed - changed
                end
            end
        end
    end
    local section
    local labels = {
        { '+', 'GitSignsAdd' },
        { '~', 'GitSignsChange' },
        { '-', 'GitSignsDelete' },
    }

    for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        section = line:match('^(Staged) %(') or line:match('^(Unstaged) %(') or section

        local filename = line:match('^[%u?] (.+)$')
        if filename and stats[section] then
            local counts = stats[section][filename:match('.* %-> (.*)$') or filename]
            if counts then
                local text = { { ' (', 'Comment' } }
                for i, count in ipairs(counts) do
                    if count > 0 then
                        text[#text + 1] = { #text > 1 and ' ' or '', 'Comment' }
                        text[#text + 1] = { labels[i][1] .. count, labels[i][2] }
                    end
                end
                text[#text + 1] = { ')', 'Comment' }

                vim.api.nvim_buf_set_extmark(buf, status_stats_namespace, row - 1, 0, {
                    virt_text = text,
                })
            end
        end
    end
end

-- Autocmds
local fugitive_group = vim.api.nvim_create_augroup('ps_fugitive', { clear = true })

vim.api.nvim_create_autocmd('User', {
    desc = 'Show line-change counts in Fugitive status',
    group = fugitive_group,
    pattern = 'FugitiveIndex',
    callback = show_status_line_stats,
})

vim.api.nvim_create_autocmd('FileType', {
    desc = 'Set up Fugitive git status options and mappings',
    group = fugitive_group,
    pattern = { 'fugitive' },
    callback = function(e)
        -- Options
        vim.opt_local.winfixheight = true
        vim.opt_local.winfixbuf = true

        -- Mappings
        vim.keymap.set(
            'n',
            'q',
            u.quit_return,
            { buf = e.buf, desc = 'Quit Fugitive and return to previous window' }
        )
        vim.keymap.set('n', ']h', ']c', { buf = e.buf, remap = true, desc = 'Next hunk' })
        vim.keymap.set(
            'n',
            '[h',
            '[c',
            { buf = e.buf, remap = true, desc = 'Previous hunk' }
        )
        vim.keymap.set('n', '<Leader>ds', open_status_file_diff, {
            buf = e.buf,
            desc = '[D]iff [s]tart: open file and close Fugitive status',
        })

        vim.keymap.set('n', '<Leader>gp', function()
            vim.cmd.Git('push')
        end, { buf = e.buf, desc = '[G]it [p]ush' })

        vim.keymap.set('n', '<Leader>gF', function()
            vim.cmd.Git('push --force-with-lease')
        end, { buf = e.buf, desc = '[G]it [F]orce push with lease' })

        vim.keymap.set('n', '<Leader>gP', function()
            vim.cmd.Git('pull')
        end, { buf = e.buf, desc = '[G]it [P]ull' })

        vim.keymap.set('n', 'ci', function()
            vim.cmd.Git('commit -n')
        end, { buf = e.buf, desc = 'Commit ignore check (no verify)' })

        vim.keymap.set('n', '<Leader>nd', function()
            local file = status_file()
            if not file then
                return
            end
            vim.notify(
                'Opening browser with nbdiff-web HEAD for: ' .. file,
                vim.log.levels.INFO
            )
            vim.system(
                { 'nbdiff-web', 'HEAD', file },
                { cwd = vim.fn.FugitiveWorkTree(), detach = true }
            )
        end, { buf = e.buf, desc = '[N]otebook [d]iff for file under cursor' })

        vim.keymap.set('n', '<Leader>dm', function()
            local height = vim.w.fugitive_restore_height
            if height then
                vim.api.nvim_win_resize(0, -1, height)
                vim.w.fugitive_restore_height = nil
            else
                vim.w.fugitive_restore_height = vim.api.nvim_win_get_height(0)
                vim.cmd.wincmd('_')
            end
        end, { buf = e.buf, desc = '[D]iff [m]aximize Fugitive height: toggle' })
    end,
})

vim.api.nvim_create_autocmd('FileType', {
    desc = 'Set up git filetype (diffs & commit history) options and mappings',
    group = vim.api.nvim_create_augroup('git_ft', { clear = true }),
    pattern = { 'git' },
    callback = function(e)
        -- Options
        vim.opt_local.foldlevel = 1 -- open commits unfolded

        -- Mappings
        vim.keymap.set(
            'n',
            'q',
            u.quit_return,
            { buf = e.buf, desc = 'Quit and return to previous window' }
        )
        vim.keymap.set(
            'n',
            '<Leader>gh',
            open_file_at_commit_split,
            { buf = e.buf, desc = '[G]it [h]istory: open file at commit in split' }
        )
    end,
})

vim.api.nvim_create_autocmd('FileType', {
    desc = 'Set up gitcommit filetype options and mappings',
    group = vim.api.nvim_create_augroup('git_commit_ft', { clear = true }),
    pattern = { 'gitcommit' },
    callback = function(e)
        -- Options
        vim.opt_local.spell = true

        -- Mappings
        vim.keymap.set('n', '<Leader>ac', function()
            vim.api.nvim_buf_set_lines(e.buf, 0, -1, false, {})
            vim.cmd.update({ mods = { silent = true, noautocmd = true } })
            vim.cmd.bd()
        end, { buf = e.buf, desc = '[A]bort [c]ommit' })
    end,
})

local git_commit_edit = vim.api.nvim_create_augroup('git_commit_edit', { clear = true })
vim.api.nvim_create_autocmd({ 'BufEnter' }, {
    desc = 'Startinsert and highlight commit message summary',
    group = git_commit_edit,
    pattern = 'COMMIT_EDITMSG',
    callback = function()
        vim.cmd.wincmd('15_')
        vim.cmd.normal({ args = { 'gg0' }, bang = true })
        if vim.api.nvim_get_current_line() == '' then
            vim.cmd.startinsert()
        end
        vim.cmd.syntax(
            -- Extend gitcommitSummary highlight to 72 columns
            [[region gitcommitSummary start='\%^\%1l' end='.\{72}\|$' keepend]]
        )
    end,
})
vim.api.nvim_create_autocmd({ 'BufLeave' }, {
    desc = 'Go back to git status window after leaving commit message buffer',
    group = git_commit_edit,
    pattern = 'COMMIT_EDITMSG',
    callback = function()
        local win = _G.fugitiveConfig.gstatus_winid
        if win and vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_set_current_win(win)
        end
    end,
})

-- Mappings
vim.keymap.set('n', '<Leader>gs', open_git_status, { desc = '[G]it [s]tatus (Fugitive)' })

vim.keymap.set('n', '<Leader>gd', function()
    vim.cmd.Gdiffsplit({ bang = true })
end, { desc = '[G]it [d]iff split (Gdiffsplit)' })

vim.keymap.set('n', '<Leader>gD', function()
    vim.cmd.Git('diff')
end, { desc = '[G]it [D]iff prompt' })

vim.keymap.set('n', '<Leader>gM', function()
    vim.cmd.Git('mergetool')
end, { desc = '[G]it [M]ergetool' })

vim.keymap.set('n', '<Leader>gr', function()
    vim.cmd.Git('rebase -i')
end, { desc = '[G]it interactive [r]ebase' })

vim.keymap.set('n', '<Leader>gp', function()
    vim.cmd.lcd(vim.fn.fnameescape(u.buffer_dir()))
    vim.cmd.Git('push')
end, { desc = '[G]it [p]ush' })

vim.keymap.set('n', '<Leader>gF', function()
    vim.cmd.lcd(vim.fn.fnameescape(u.buffer_dir()))
    vim.cmd.Git('push --force-with-lease')
end, { desc = '[G]it [F]orce push with lease' })

vim.keymap.set('n', '<Leader>gP', function()
    vim.cmd.lcd(vim.fn.fnameescape(u.buffer_dir()))
    vim.cmd.Git('pull')
end, { desc = '[G]it [P]ull' })

vim.keymap.set({ 'n', 'x' }, '<Leader>gb', ':GBrowse<CR>', {
    desc = '[G]it [b]rowse object',
})

vim.keymap.set(
    { 'n', 'x' },
    '<Leader>gB',
    ':GBrowse!<CR>',
    { desc = '[G]it [B]rowse permalink: copy' }
)

vim.keymap.set('n', '<Leader>bl', function()
    vim.cmd.Git({ args = { 'blame' }, range = { 0, 3 } })
    vim.cmd.wincmd('j')
    vim.cmd.normal({ args = { '5j' }, bang = true })
    vim.cmd.wincmd('25_')
end, { desc = '[B]lame [l]ines: open Git blame' })

return { open_worktree = open_worktree }
