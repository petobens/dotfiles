local action_set = require('telescope.actions.set')
local action_state = require('telescope.actions.state')
local actions = require('telescope.actions')
local builtin = require('telescope.builtin')
local from_entry = require('telescope.from_entry')
local node_api = require('nvim-tree.api').node
local transform_mod = require('telescope.actions.mt').transform_mod
local tree_api = require('nvim-tree.api').tree

local custom_previewers = require('plugin-config.telescope.previewers')
local helpers = require('plugin-config.telescope.helpers')
local pickers = require('plugin-config.telescope.pickers')
local u = require('utils')

local M = {}

local function guard_selection(action)
    return function(prompt_bufnr)
        if helpers.has_selection(prompt_bufnr) then
            return action(prompt_bufnr)
        end
    end
end

local function open_commit(command)
    return helpers.with_entry(function(entry, cwd)
        local git_dir = vim.fn.FugitiveExtractGitDir(cwd)
        local path = vim.fn.FugitiveFind(entry.value, git_dir)
        -- Fugitive pins the status window, so Enter needs a separate split there
        if not command and vim.wo.winfixbuf then
            return u.split_open(path)
        end
        local open = command or vim.cmd.edit
        open(vim.fn.fnameescape(path))
    end)
end

M.custom = transform_mod({
    open_one_or_many = helpers.open_one_or_many,
    context_split = guard_selection(function(prompt_bufnr)
        local target_win = vim.fn.win_getid(vim.fn.winnr('#'))
        return action_set.edit(
            prompt_bufnr,
            u.should_vsplit(target_win) and 'vnew' or 'new'
        )
    end),
    yank = helpers.yank,
    -- The default checks out either the whole commit or just the current file
    select_commit = guard_selection(actions.select_default),
    git_checkout = guard_selection(actions.git_checkout),
    -- Open git commit using Fugitive
    fugitive_open = open_commit(),
    fugitive_split = open_commit(vim.cmd.split),
    fugitive_vsplit = open_commit(vim.cmd.vsplit),
    -- Open git commit with delta via toggleterm
    delta_term = helpers.with_entry(function(entry, cwd)
        local delta_cmd = 'git -C '
            .. vim.fn.shellescape(cwd)
            .. ' -c core.pager=delta -c delta.paging=always -c '
            .. 'delta.side-by-side=true diff '
            .. entry.value
            .. '^! --'
        require('toggleterm').exec(delta_cmd, nil, 25)
        vim.cmd.wincmd('p')
    end),
    -- Search history
    edit_search_line = helpers.with_entry(function(entry)
        vim.api.nvim_feedkeys('/' .. entry.value, 'n', true)
    end),
    -- Fix all spell mistakes in buffer
    spell_fix_all = helpers.with_entry(function(entry)
        vim.cmd.normal({ 'mz', bang = true, mods = { silent = true } })
        vim.cmd.normal({ entry.index .. 'z=', bang = true, mods = { silent = true } })
        -- E753 means there are no more words to replace
        pcall(vim.cmd.spellrepall)
        vim.cmd.normal({ '`z', bang = true, mods = { silent = true } })
    end),
    -- Show containing files of entry dir
    entry_find_files = helpers.with_entry(function(entry)
        local dir = helpers.selected_entry_dir(entry)
        builtin.find_files({
            cwd = dir,
            results_title = dir,
        })
    end),
    -- Same as above but don't gitignore
    entry_find_files_no_ignore = helpers.with_entry(function(entry)
        local dir = helpers.selected_entry_dir(entry)
        builtin.find_files({
            cwd = dir,
            results_title = dir,
            no_ignore = true,
        })
    end),
    -- Show containing dir of entry
    entry_find_dir = helpers.with_entry(function(entry)
        pickers.find_dirs({ cwd = helpers.selected_entry_dir(entry) })
    end),
    -- Show parent dirs of entry
    entry_parent_dirs = helpers.with_entry(function(entry)
        pickers.parent_dirs({ starting_dir = helpers.selected_entry_dir(entry) })
    end),
    -- Live (interactive) grep in entry dir
    entry_igrep = helpers.with_entry(function(entry)
        pickers.igrep(helpers.selected_entry_dir(entry))
    end),
    -- resume previous picker
    resume = function()
        builtin.resume()
    end,
    -- Open in nvimtree
    open_nvimtree = helpers.with_entry(function(entry)
        local path = from_entry.path(entry, false, false)
        if type(path) ~= 'string' or path:match('^%w+://') then
            path = vim.uv.cwd()
        end
        local stat = vim.uv.fs_stat(path)
        local is_file = stat and stat.type == 'file'
        tree_api.open()
        vim.cmd.sleep('3m') -- Allow the tree to take focus
        tree_api.change_root(is_file and vim.fs.dirname(path) or path)
        if is_file then
            tree_api.find_file({ buf = path })
        else
            node_api.navigate.sibling.first()
        end
    end),
    -- Delete buffers
    delete_buffer = function(prompt_bufnr)
        local entries = helpers.selected_entries(prompt_bufnr)
        for _, entry in ipairs(entries) do
            vim.api.nvim_buf_delete(entry.bufnr, {})
        end
    end,
    -- Send selection to quickfix and open
    send2qf = function(prompt_bufnr)
        actions.send_to_qflist(prompt_bufnr)
        actions.open_qflist(prompt_bufnr)
    end,
    -- Open (filter) aerial buffer
    open_aerial = helpers.with_entry(function(entry)
        require('aerial').focus()
        vim.fn.search('\\V' .. vim.fn.escape(entry.name, '\\'))
        vim.cmd.normal({ '0', bang = true })
    end),
    -- Delete frecency entries
    delete_frecency = pickers.delete_frecency,
    -- Focus preview window
    focus_preview = function(prompt_bufnr)
        local picker = action_state.get_current_picker(prompt_bufnr)
        local winid = picker.preview_win
        if not winid then
            return
        end
        local bufnr = vim.api.nvim_win_get_buf(winid)
        vim.keymap.set('n', { 'q', '<C-c>' }, function()
            actions.close(prompt_bufnr)
        end, { buf = bufnr, desc = 'Close Telescope picker' })
        vim.keymap.set('n', '<C-h>', function()
            vim.api.nvim_set_current_win(picker.prompt_win)
        end, { buf = bufnr, desc = 'Return to Telescope prompt' })
        vim.cmd.lua({
            args = {
                ('vim.api.nvim_set_current_win(%s)'):format(winid),
            },
            mods = { noautocmd = true },
        })
    end,
    -- Add files as a reference/context to codecompanion
    add_codecompanion_references = function(prompt_bufnr)
        local files = helpers.selected_files(prompt_bufnr)
        if #files > 0 then
            _G.CodeCompanionConfig.add_context(files)
        end
    end,
    -- Add PDF paths as context for the ACP agent to read
    add_codecompanion_documents = function(prompt_bufnr)
        local files = vim.iter(helpers.selected_files(prompt_bufnr))
            :filter(function(file)
                return vim.fs.ext(file):lower() == 'pdf'
            end)
            :totable()

        if vim.tbl_isempty(files) then
            vim.notify('Select at least one PDF', vim.log.levels.WARN)
            return
        end
        _G.CodeCompanionConfig.add_context(files)
    end,
    -- Add images to CodeCompanion
    add_codecompanion_images = function(prompt_bufnr)
        local files = vim.iter(helpers.selected_files(prompt_bufnr))
            :filter(function(file)
                return custom_previewers.supported_images[vim.fs.ext(file):lower()]
            end)
            :totable()

        if vim.tbl_isempty(files) then
            vim.notify('Select at least one image', vim.log.levels.WARN)
            return
        end
        _G.CodeCompanionConfig.add_images(files)
    end,
    -- Keep Git requests tied to the checkout used by the commit picker
    codecompanion_code_review = helpers.with_entry(function(entry, cwd)
        _G.CodeCompanionConfig.run_slash_command('code_review', {
            commit_sha = entry.value,
            cwd = cwd,
        })
    end),
    codecompanion_changelog = function(prompt_bufnr)
        local entries, cwd = helpers.selected_entries(prompt_bufnr)
        if #entries > 0 then
            _G.CodeCompanionConfig.run_slash_command('changelog', {
                commit_shas = vim.tbl_map(function(entry)
                    return entry.value
                end, entries),
                cwd = cwd,
            })
        end
    end,
})

return M
