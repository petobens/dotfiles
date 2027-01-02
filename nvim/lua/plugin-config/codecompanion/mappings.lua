local baseline = require('codecompanion.interactions.code_review.baseline')
local code_review = require('codecompanion.interactions.code_review')
local codecompanion = require('codecompanion')
local keymaps = require('codecompanion.interactions.chat.keymaps')
local parser = require('codecompanion.interactions.chat.parser')
local registry = require('codecompanion.interactions.shared.registry')
local u = require('utils')

local acp_sessions = require('plugin-config.codecompanion.pickers.acp_sessions')
local acp_helpers = require('plugin-config.codecompanion.helpers').acp
local chat_helpers = require('plugin-config.codecompanion.helpers').chat
local cli = require('plugin-config.codecompanion.cli')
local loops = require('plugin-config.codecompanion.loops')
local open_chats = require('plugin-config.codecompanion.pickers.open_chats')
local repo_helpers = require('plugin-config.codecompanion.helpers').repo
local skills_picker = require('plugin-config.codecompanion.pickers.skills')
local state_helpers = require('plugin-config.codecompanion.helpers').state
local usage_helpers = require('plugin-config.codecompanion.helpers').usage
local window_helpers = require('plugin-config.codecompanion.helpers').window
local worktrees = require('plugin-config.codecompanion.pickers.worktrees')

local M = {}

-- Chat window callbacks
local function hide_chats()
    codecompanion.toggle()
    vim.defer_fn(function()
        vim.cmd.stopinsert()
    end, 1)
end

local function open_options()
    keymaps.options.callback()
    vim.defer_fn(function()
        vim.cmd.stopinsert()
        vim.api.nvim_win_resize(0, math.min(160, vim.o.columns), -1)
    end, 1)
end

local function open_debug(chat_obj)
    keymaps.debug.callback(chat_obj)
    vim.defer_fn(function()
        vim.cmd.stopinsert()
        local win_id = vim.api.nvim_get_current_win()
        local win_config = vim.api.nvim_win_get_config(win_id)
        if win_config.relative == 'editor' then
            win_config.width = math.floor(vim.o.columns * 0.535)
            win_config.height = vim.o.lines - 4
            win_config.row = 1
            win_config.col = math.floor((vim.o.columns - win_config.width) / 2)
            vim.api.nvim_win_set_config(win_id, win_config)
        end
    end, 1)
end

local function resume_insert(bufnr, delay)
    vim.defer_fn(function()
        if vim.api.nvim_get_current_buf() == bufnr and vim.bo.modifiable then
            vim.cmd.startinsert({ bang = true })
        end
    end, delay)
end

local function create_chat(cwd)
    if cwd then
        local args = {
            cwd = cwd,
            buffer_context = require('codecompanion.utils.context').get(),
        }
        args.callbacks =
            require('codecompanion.interactions.shared.rules.helpers').add_callbacks(args)
        require('codecompanion.interactions.chat').new(args)
    else
        vim.cmd.CodeCompanionChat()
    end
    -- Re-enter insert mode once the new chat is ready for completion
    vim.cmd.stopinsert()
    resume_insert(vim.api.nvim_get_current_buf(), 100)
end

local function browse_worktrees()
    worktrees.browse(create_chat)
end

local function create_chat_in_directory(chat_obj)
    local cwd = chat_obj.opts.cwd or vim.uv.cwd()
    local root = u.git_root(cwd)
    vim.ui.input({
        prompt = 'Chat directory: ',
        default = (root and vim.fs.dirname(root) or cwd) .. '/',
        completion = 'dir',
    }, function(dir)
        if not dir or dir == '' then
            return
        end

        dir = vim.fs.normalize(dir)
        local stat = vim.uv.fs_stat(dir)
        if not stat or stat.type ~= 'directory' then
            return vim.notify('Not a directory: ' .. dir, vim.log.levels.ERROR)
        end

        chat_obj.ui:hide()
        create_chat(u.git_root(dir) or dir)
    end)
end

-- Chat window keymaps
function M.chat_keymaps()
    return {
        -- Chat lifecycle
        create_chat = {
            modes = { n = '<A-c>', i = '<A-c>' },
            description = 'Create new chat',
            callback = function()
                create_chat()
            end,
        },
        create_chat_in_directory = {
            modes = { n = '<A-e>', i = '<A-e>' },
            description = 'Create new chat in directory',
            callback = create_chat_in_directory,
        },
        hide_chats = {
            modes = { n = '<C-c>', i = '<C-c>' },
            description = 'Hide chats',
            callback = hide_chats,
        },
        close = { modes = { n = '<A-x>', i = '<A-x>' } },
        clear = { modes = { n = '<A-w>', i = '<A-w>' } },
        -- Message actions
        send = { modes = { n = '<C-o>', i = '<C-o>' } },
        steer = {
            modes = { n = '<Leader>si' },
            description = '[S]teer with new [i]nstructions',
            callback = acp_helpers.steer,
        },
        stop = { modes = { n = '<C-x>', i = '<C-x>' } },
        yank_code = { modes = { n = '<C-y>', i = '<C-y>' } },
        -- Navigation
        next_chat = { modes = { n = '<A-n>', i = '<A-n>' } },
        previous_chat = { modes = { n = '<A-p>', i = '<A-p>' } },
        previous_header = { modes = { n = '<C-[>', i = '<C-[>' } },
        next_header = { modes = { n = '<C-]>', i = '<C-]>' } },
        fold_code = { modes = { n = 'zc' } },
        goto_file_under_cursor = { modes = { n = 'gf' } },
        -- Chat tools
        action_palette = {
            modes = { n = '<A-a>', i = '<A-a>' },
            description = 'Action palette',
            callback = function()
                vim.cmd.CodeCompanionActions()
            end,
        },
        options = {
            modes = { n = '<A-h>', i = '<A-h>' },
            callback = open_options,
        },
        change_adapter = { modes = { n = '<A-m>', i = '<A-m>' } },
        debug = {
            modes = { n = '<A-d>', i = '<A-d>' },
            callback = open_debug,
        },
        -- Chat modes
        _btw = { modes = { n = '<Leader>bt' } },
        clear_approvals = { modes = { n = '<Leader>ra' } },
        yolo_mode = { modes = { n = '<Leader>ym' } },
    }
end

-- Shared interactions keymaps
function M.shared_keymaps()
    return {
        accept_change = { modes = { n = 'dp' } },
        always_accept = { modes = { n = 'aa' } },
        cancel = { modes = { n = 'ct' } },
        next_hunk = { modes = { n = ']h' } },
        previous_hunk = { modes = { n = '[h' } },
        reject_change = { modes = { n = 'de' } },
        view_diff = { modes = { n = 'ds' } },
    }
end

-- Chat buffer actions
local function show_adapter_info(chat_obj)
    local adapter = chat_obj.adapter
    local model = state_helpers.get_adapter_model(adapter)
    local model_params = vim.deepcopy(adapter.defaults)
    if model_params.session_config_options then
        model_params.session_config_options.model = model
    end
    vim.print(table.concat({
        'Adapter Info',
        'name = ' .. vim.inspect(adapter.name),
        'model = ' .. vim.inspect(model),
        'model_params = ' .. vim.inspect(model_params),
    }, '\n'))
end

local function insert_last_user_prompt(chat)
    local last = state_helpers.get_last_user_prompt(chat)
    if not last or last == '' or not vim.bo.modifiable then
        return
    end
    vim.cmd.stopinsert()
    vim.api.nvim_put(last, 'c', true, true)
    resume_insert(chat.bufnr, 1)
end

local function toggle_chat_zoom()
    vim.cmd.stopinsert()
    window_helpers.toggle_cc_zoom()
end

local function yank_session_id(chat)
    local session_id = chat.acp_connection and chat.acp_connection.session_id
    if not session_id then
        vim.notify('No ACP session ID available', vim.log.levels.WARN)
        return
    end
    vim.fn.setreg('+', session_id)
    vim.fn.setreg('*', session_id)
    vim.notify('Yanked session ID: ' .. session_id, vim.log.levels.INFO)
end

local function open_file_link(chat)
    local target = vim.api.nvim_get_current_line():match('%b[]%((.-)%)')
    if not target or target == '' or target:match('^%a[%w+.-]*://') then
        return
    end
    local file, line = target:match('^(.-):(%d+)$')
    file = vim.fs.normalize(file or target)
    if not vim.startswith(file, '/') then
        file = vim.fs.joinpath(chat.opts.cwd or vim.uv.cwd(), file)
    end
    if vim.fn.filereadable(file) == 0 and vim.fn.isdirectory(file) == 0 then
        return vim.notify('Cannot read file: ' .. file, vim.log.levels.WARN)
    end
    u.split_open(file)
    if line then
        local row = math.max(1, math.min(tonumber(line), vim.api.nvim_buf_line_count(0)))
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        vim.cmd.normal('zz')
    end
end

-- Chat buffer mappings
local function setup_chat_mappings(e)
    local bufnr = e.data.bufnr
    local chat = codecompanion.buf_get_chat(bufnr)

    vim.keymap.set('i', '<C-h>', '<Esc><C-w>h', {
        buf = bufnr,
        desc = 'Move to left window',
    })

    vim.keymap.set({ 'i', 'n' }, '<A-i>', function()
        show_adapter_info(chat)
    end, { buf = bufnr, desc = 'Show adapter info' })

    vim.keymap.set({ 'i', 'n' }, '<C-p>', function()
        insert_last_user_prompt(chat)
    end, { buf = bufnr, desc = 'Insert last user prompt' })

    vim.keymap.set({ 'n', 'i' }, '<A-t>', toggle_chat_zoom, {
        buf = bufnr,
        desc = 'Toggle CodeCompanion zoom',
    })

    vim.keymap.set('n', '<Leader>pm', function()
        acp_helpers.toggle_plan_mode(chat)
    end, { buf = bufnr, desc = '[P]lan [m]ode: toggle' })

    vim.keymap.set({ 'n', 'i' }, '<A-l>', function()
        vim.cmd.stopinsert()
        loops.review.toggle(chat)
    end, { buf = bufnr, desc = 'Toggle agent review loop' })

    vim.keymap.set({ 'n', 'i' }, '<A-r>', function()
        vim.cmd.stopinsert()
        loops.review.opinion(chat)
    end, { buf = bufnr, desc = 'Ask the other agent to review the current chat' })

    vim.keymap.set({ 'n', 'i' }, '<A-j>', open_chats.open_partner, {
        buf = bufnr,
        desc = 'Jump to paired review chat',
    })

    vim.keymap.set('n', '<Leader>ys', function()
        yank_session_id(chat)
    end, { buf = bufnr, desc = '[Y]ank [s]ession ID to clipboard' })

    vim.keymap.set({ 'n', 'i' }, '<A-1>', function()
        cli.open_chat('codex', chat)
    end, { buf = bufnr, desc = 'Open Codex in tmux' })

    vim.keymap.set({ 'n', 'i' }, '<A-2>', function()
        cli.open_chat('claude_code', chat)
    end, { buf = bufnr, desc = 'Open Claude in tmux' })

    vim.keymap.set({ 'n', 'i' }, '<A-s>', function()
        acp_sessions.browse(chat)
    end, { buf = bufnr, desc = 'Browse ACP sessions' })

    vim.keymap.set({ 'i', 'n' }, '<A-b>', function()
        open_chats.browse(chat)
    end, { buf = bufnr, desc = 'Browse chats and tmux agents' })

    vim.keymap.set('i', '<A-g>', browse_worktrees, {
        buf = bufnr,
        desc = 'Browse Git worktrees',
    })

    vim.keymap.set('n', '<Leader>gf', function()
        open_file_link(chat)
    end, { buf = bufnr, desc = '[G]o to [f]ile link on current line' })
end

-- Global actions
local function paste_selection_to_chat()
    codecompanion.add()
    if vim.bo.filetype ~= 'codecompanion' then
        window_helpers.try_focus_chat_float()
        vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'n', false)
    end
end

local function add_review_comment(range)
    if vim.bo.buftype ~= '' or vim.api.nvim_buf_get_name(0) == '' then
        vim.notify('Review comments require a regular file buffer', vim.log.levels.WARN)
        return
    end
    vim.cmd.CodeCompanionCodeReview({ args = { 'Comment' }, range = range })
end

local function review_path(root, comment)
    return vim.startswith(comment.path, '/') and comment.path
        or vim.fs.joinpath(root, comment.path)
end

local function explore_review_comments()
    local comments = code_review.pending()
    if #comments == 0 then
        vim.notify('No pending CodeCompanion review comments', vim.log.levels.WARN)
        return
    end

    local root = baseline.storage_root()
    local items = vim.iter(comments)
        :map(function(comment)
            return {
                filename = review_path(root, comment),
                lnum = comment.start_line,
                end_lnum = comment.end_line,
                text = comment.comment:gsub('%s+', ' '),
            }
        end)
        :totable()
    vim.fn.setqflist({}, ' ', {
        title = 'CodeCompanion Review Comments',
        items = items,
    })
    vim.cmd.copen()
end

local function send_review_comments()
    local warn = vim.log.levels.WARN
    local comments = code_review.pending()
    if #comments == 0 then
        return vim.notify('No pending CodeCompanion review comments', warn)
    end

    -- CodeCompanion stores comments under Neovim's cwd even for files elsewhere
    local root = baseline.storage_root()
    local directories = { [root] = root }
    local function worktree(dir)
        directories[dir] = directories[dir]
            or u.git_root(dir)
            or (vim.fs.relpath(root, dir) and root or dir)
        return directories[dir]
    end
    local roots = {}
    for _, comment in ipairs(comments) do
        roots[worktree(vim.fs.dirname(review_path(root, comment)))] = true
    end
    local matches = {}
    local single = vim.tbl_count(roots) == 1
    if single then
        state_helpers.for_each_open_chat(function(chat)
            if chat.opts.cwd and roots[worktree(chat.opts.cwd)] then
                matches[#matches + 1] = chat
            end
        end)
    end

    local function send(chat)
        if not chat then
            return
        end
        if
            codecompanion.buf_get_chat(chat.bufnr) ~= chat
            or baseline.storage_root() ~= root
            or not vim.deep_equal(comments, code_review.pending())
        then
            return vim.notify('Chat or review comments changed. Retry sending.', warn)
        end
        local busy = chat.current_request or chat._turn_in_progress
        if busy or parser.messages(chat, chat.header_line) then
            return vim.notify('CodeCompanion chat is busy or has a draft', warn)
        end
        if not require('codecompanion.config').can_send_code() then
            return vim.notify('Sending code is disabled', warn)
        end
        local cwd = chat.opts.cwd
        if not single or not cwd or not roots[worktree(cwd)] then
            local question = ('Send review comments from %s to %s in %s?'):format(
                table.concat(vim.tbl_keys(roots), ', '),
                state_helpers.get_chat_label(chat),
                cwd or 'an unknown directory'
            )
            if vim.fn.confirm(question, '&Cancel\n&Send', 1) ~= 2 then
                return
            end
        end

        local prompt = 'Please address #{code_review}'
        if root ~= cwd then
            prompt = prompt .. '. Review paths are relative to `' .. root .. '`.'
        end
        chat_helpers.submit_user_message(chat, prompt)
        open_chats.open_agent(registry.get(chat.bufnr))
    end
    if #matches > 1 then
        return vim.ui.select(matches, {
            prompt = 'Send review comments to',
            format_item = state_helpers.get_chat_label,
        }, send)
    end
    local chat = matches[1] or codecompanion.last_chat()
    if not chat then
        return vim.notify('No CodeCompanion chat available', warn)
    end
    send(chat)
end

local function show_ai_usage()
    vim.api.nvim_echo({ { 'Retrieving rate limits...' } }, false)
    usage_helpers.run(nil, function(out)
        vim.schedule(function()
            if out == '' then
                vim.api.nvim_echo({ { '' } }, false)
                vim.notify('ai_session_usage: no output', vim.log.levels.WARN)
            else
                vim.api.nvim_echo({ { out } }, false)
            end
        end)
    end)
end

local function edit_repo_rules()
    local root = repo_helpers.git_root_or_notify(repo_helpers.current_dir())
    if not root then
        return
    end
    for _, name in ipairs({ 'AGENTS.md', 'CLAUDE.md' }) do
        local file = vim.fs.joinpath(root, name)
        if vim.fn.filereadable(file) == 1 then
            return u.split_open(file)
        end
    end
    vim.notify(
        'No AGENTS.md or CLAUDE.md found at the repository root',
        vim.log.levels.WARN
    )
end

-- Global mappings
local function setup_global_mappings()
    -- AI rate limits
    vim.keymap.set('n', '<Leader>ai', show_ai_usage, {
        desc = '[A]I usage [i]nfo (rate limits)',
    })

    -- Chat and command entry mappings
    vim.keymap.set('n', '<Leader>cg', window_helpers.focus_or_toggle_chat, {
        desc = '[C]hat[G]PT: go to or toggle CodeCompanion',
    })

    vim.keymap.set({ 'n', 'x' }, '<Leader>cr', function()
        vim.api.nvim_input(':CodeCompanion ')
    end, {
        desc = '[C]odeCompanion [r]un command-line',
    })

    vim.keymap.set({ 'n', 'x' }, '<Leader>ca', vim.cmd.CodeCompanionActions, {
        desc = '[C]odeCompanion [a]ctions: open',
    })

    vim.keymap.set('n', '<Leader>cb', function()
        open_chats.browse(codecompanion.buf_get_chat(0))
    end, {
        desc = '[C]hat [b]uffers: browse chats and tmux agents',
    })

    vim.keymap.set('n', '<Leader>cf', open_chats.next_actionable, {
        desc = '[C]hat: [f]ocus next active agent by priority',
    })

    vim.keymap.set('n', '<Leader>gt', browse_worktrees, {
        desc = '[G]it work[t]rees: chat, review, create, merge, or remove',
    })

    vim.keymap.set('n', '<Leader>cs', function()
        acp_sessions.browse(codecompanion.buf_get_chat(0))
    end, {
        desc = '[C]hat [s]essions: browse ACP history',
    })

    vim.keymap.set('n', '<Leader>sb', skills_picker.open_file, {
        desc = '[S]kills: [b]rowse files',
    })

    vim.keymap.set('n', '<Leader>ea', edit_repo_rules, {
        desc = '[E]dit repo [a]gent rules file',
    })

    -- Selection and context mappings
    vim.keymap.set('n', '<Leader>ac', function()
        local path = vim.api.nvim_buf_get_name(0)
        if vim.bo.buftype ~= '' or vim.fn.filereadable(path) == 0 then
            return vim.notify('No readable file to attach', vim.log.levels.WARN)
        end
        chat_helpers.add_context({ path })
    end, {
        desc = '[A]dd [c]urrent file to CodeCompanion',
    })

    vim.keymap.set('x', '<Leader>cp', paste_selection_to_chat, {
        desc = '[C]hat [p]aste: add selection to CodeCompanion',
    })

    -- Code review
    vim.keymap.set('n', '<Leader>rc', add_review_comment, {
        desc = '[R]eview [c]omment: add with CodeCompanion',
    })

    vim.keymap.set('x', '<Leader>rc', function()
        local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
        local anchor_line = vim.fn.line('v')
        vim.cmd.normal({ vim.keycode('<Esc>'), bang = true })
        add_review_comment({
            math.min(anchor_line, cursor_line),
            math.max(anchor_line, cursor_line),
        })
    end, { desc = '[R]eview [c]omment: add with CodeCompanion' })

    vim.keymap.set('n', '<Leader>rs', send_review_comments, {
        desc = '[R]eview comments: [s]end to CodeCompanion',
    })

    vim.keymap.set('n', '<Leader>re', explore_review_comments, {
        desc = '[R]eview comments: [e]xplore in quickfix',
    })
end

-- Setup
function M.setup(group)
    -- The Options popup shares the chat filetype but has no chat session
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionChatCreated',
        desc = 'Set CodeCompanion chat mappings',
        callback = setup_chat_mappings,
    })
    setup_global_mappings()
end

return M
