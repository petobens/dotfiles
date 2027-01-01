local codecompanion = require('codecompanion')
local loops = require('plugin-config.codecompanion.loops')
local repo = require('plugin-config.codecompanion.helpers').repo
local u = require('utils')

local M = {}

-- Helpers
local function interrupt(chat, id)
    local conn = chat.acp_connection
    local prompt = conn._active_prompt
    local warn = vim.log.levels.WARN
    -- A Codex /goal continuation can outlive the original prompt's response
    if not prompt or not prompt._request_id or prompt._idle_timer then
        return vim.notify('Wait for this turn to finish before resuming', warn)
    end
    if vim.system({ 'tmux', 'has-session' }):wait().code ~= 0 then
        return vim.notify('Cannot reach tmux. The chat is still running.', warn)
    end
    local message = 'Stop this turn? The CLI will wait for your next instruction.'
    if vim.fn.confirm(message, '&Cancel\n&Stop and resume in tmux', 1) ~= 2 then
        return
    end
    if
        chat.acp_connection ~= conn
        or conn.session_id ~= id
        or conn._active_prompt ~= prompt
        or prompt._idle_timer
    then
        return vim.notify('The turn changed. Try again.', warn)
    end
    -- Chat:stop clears the local request immediately. Wait for the agent's reply
    -- to the original prompt before opening another client on the same session.
    local timer = vim.defer_fn(function()
        vim.notify('Still waiting for the agent to stop. Retry the shortcut later.', warn)
    end, 5000)
    conn._tmux_pending = timer
    conn._pending_callbacks[prompt._request_id] = function(reply)
        conn._tmux_pending = nil
        if timer:is_closing() then
            return
        end
        timer:close()
        local reason = reply and reply.stopReason
        if reason ~= 'cancelled' and reason ~= 'end_turn' then
            return vim.notify('Could not confirm that the agent stopped', warn)
        end
        if
            vim.api.nvim_buf_is_valid(chat.bufnr)
            and chat.acp_connection == conn
            and conn.session_id == id
            and not chat.current_request
        then
            M.open_tmux(conn.adapter.name, chat.opts.cwd, id)
        end
    end
    chat:stop()
end

local function launch(adapter)
    return function()
        local dir = repo.current_dir()
        M.open_tmux(adapter, u.git_root(dir) or dir)
    end
end

-- Tmux sessions
function M.open_tmux(adapter, cwd, session_id, chat)
    if not vim.env.TMUX then
        return vim.notify('Run Neovim inside tmux first', vim.log.levels.WARN)
    end
    if not cwd or vim.fn.isdirectory(cwd) == 0 then
        return vim.notify('Missing agent directory: ' .. (cwd or ''), vim.log.levels.WARN)
    end
    local agent = M.build().agents[adapter]
    if not agent then
        return vim.notify('No CLI for ' .. adapter, vim.log.levels.WARN)
    end
    if chat and chat.acp_connection._tmux_pending then
        return vim.notify('Waiting for the agent to stop', vim.log.levels.WARN)
    end
    if chat and chat.current_request then
        return interrupt(chat, session_id)
    end
    -- Interactive Fish loads the GitHub token wrappers. Keep IDs out of shell code
    local name = agent.cmd .. ':' .. vim.fs.basename(cwd)
    local cmd = { 'tmux', 'new-window', '-n', name, '-c', cwd }
    local run = agent.cmd .. ' $argv; or read -P "Agent failed. Press Enter to close "'
    vim.list_extend(cmd, { 'fish', '-ic', run, '--' })
    if session_id then
        local resume = adapter == 'codex' and 'resume' or '--resume'
        vim.list_extend(cmd, { resume, session_id })
    end
    local result = vim.system(cmd, { text = true }):wait()
    if result.code ~= 0 then
        vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR)
    end
end

function M.open_chat(adapter, chat)
    if adapter ~= chat.adapter.name then
        return M.open_tmux(adapter, chat.opts.cwd)
    end
    local id = chat.acp_connection and chat.acp_connection.session_id
    if not id then
        return vim.notify('No ACP session ID available', vim.log.levels.WARN)
    end
    if loops.review.in_loop(chat) then
        return vim.notify('Finish or stop the review loop first', vim.log.levels.WARN)
    end
    M.open_tmux(adapter, chat.opts.cwd, id, chat)
end

-- Mapping helpers
local function explain_selection_with_cli()
    codecompanion.cli('Can you explain this code?', {
        focus = false,
        submit = true,
    })
    vim.schedule(function()
        vim.api.nvim_input(vim.keycode('<Esc>'))
    end)
end

local function setup_codecompanion_cli_mappings(args)
    -- FileType runs before the CLI starts, so the process inherits the token
    if not vim.env.GITHUB_TOKEN or vim.env.GITHUB_TOKEN == '' then
        local token, err = u.resolve_pass('git/github/petobens/api-key')
        if token then
            vim.env.GITHUB_TOKEN = token
        else
            vim.notify(err, vim.log.levels.WARN)
        end
    end

    vim.keymap.set('t', '<C-c>', function()
        vim.api.nvim_feedkeys(vim.keycode('<C-\\><C-n>'), 'n', false)
        vim.schedule(function()
            codecompanion.toggle_cli()
        end)
    end, {
        buf = args.buf,
        desc = 'Hide CodeCompanion CLI',
    })
end

local function setup_codecompanion_cli_input_mappings(args)
    vim.keymap.set({ 'n', 'i' }, '<C-o>', function()
        if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
            vim.cmd.stopinsert()
        end
        vim.cmd.write({ bang = true })
    end, {
        buf = args.buf,
        desc = 'Write CodeCompanion CLI prompt',
    })
end

-- Config
function M.build()
    return {
        agent = 'codex',
        agents = {
            codex = { cmd = 'codex', resume_args = { 'resume', '--last' } },
            claude_code = { cmd = 'claude', resume_args = { '--continue' } },
        },
    }
end

-- Mappings
function M.setup_mappings(group)
    -- Global mappings
    vim.keymap.set('n', '<Leader>co', launch('codex'), {
        desc = 'Start [Co]dex in tmux',
    })

    vim.keymap.set('n', '<Leader>cl', launch('claude_code'), {
        desc = 'Start [Cl]aude in tmux',
    })
    -- Markdown and Fugitive use <Leader>cl for checklists and changelogs
    vim.keymap.set('n', '<A-2>', launch('claude_code'), { desc = 'Start Claude in tmux' })

    vim.keymap.set('n', '<Leader>ct', function()
        codecompanion.toggle_cli()
    end, {
        desc = '[C]odeCompanion [t]erminal CLI: toggle',
    })

    vim.keymap.set('n', '<Leader>ck', function()
        vim.cmd.CodeCompanionCLI({ 'Ask' })
    end, {
        desc = '[C]odeCompanion: as[k] in CLI',
    })

    vim.keymap.set('x', '<Leader>et', explain_selection_with_cli, {
        desc = '[E]xplain selection in [t]erminal CLI',
    })

    -- Autocmds
    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'codecompanion_cli',
        desc = 'CodeCompanion CLI mappings',
        callback = setup_codecompanion_cli_mappings,
    })

    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'codecompanion_input',
        desc = 'CodeCompanion CLI input mappings',
        callback = setup_codecompanion_cli_input_mappings,
    })
end

return M
