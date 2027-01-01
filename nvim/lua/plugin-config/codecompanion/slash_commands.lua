local chat_helpers = require('plugin-config.codecompanion.helpers').chat
local prompt_library = require('plugin-config.codecompanion.prompt_library')
local u = require('utils')

-- Constants
local SLASH_COMMANDS = 'plugin-config.codecompanion.slash_commands.'
local clone = require(SLASH_COMMANDS .. 'clone')
local coding = require(SLASH_COMMANDS .. 'coding')
local git = require(SLASH_COMMANDS .. 'git')
local session = require(SLASH_COMMANDS .. 'session')
local skills = require(SLASH_COMMANDS .. 'skills')
local terminal = require(SLASH_COMMANDS .. 'terminal')

local M = {}

-- Helpers
local function explain_selection()
    local bufnr = vim.api.nvim_get_current_buf()
    local code = u.get_selection()
    vim.cmd.normal({ vim.keycode('<Esc>'), bang = true })
    chat_helpers.run_slash_command('explain_code', { bufnr = bufnr, code = code })
end

local function fugitive_command(command, prompt)
    return function()
        -- Capture the checkout before opening a chat or prompting for a branch
        local cwd = vim.fn.FugitiveWorkTree()
        if cwd == '' then
            return vim.notify('No Git worktree found', vim.log.levels.WARN)
        end
        if not prompt then
            return chat_helpers.run_slash_command(command, { cwd = cwd })
        end

        local head = vim.system(
            { 'git', '-C', cwd, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD' },
            { text = true }
        ):wait()
        local default = vim.trim(head.stdout):match('^origin/(.+)') or 'main'
        vim.ui.input({ prompt = prompt, default = default }, function(branch)
            branch = vim.trim(branch or '')
            if branch ~= '' then
                chat_helpers.run_slash_command(
                    command,
                    { cwd = cwd, base_branch = branch }
                )
            end
        end)
    end
end

local function skill_input(skill, prompt, request)
    return function(chat)
        vim.ui.input({ prompt = prompt }, function(input)
            input = vim.trim(input or '')
            if input == '' then
                return
            end
            chat_helpers.request_skill(
                chat,
                skill,
                string.format('%s `%s`', request, input)
            )
            vim.schedule(function()
                if vim.api.nvim_get_current_buf() == chat.bufnr then
                    vim.cmd.stopinsert()
                end
            end)
        end)
    end
end

-- Role commands submit the prompt directly, so they also need to attach
-- its reference files, such as the sample memos used by /writer
local function role_context_files(entry)
    local files = {}
    for _, ctx in ipairs(entry.context or {}) do
        if ctx.type == 'file' then
            vim.list_extend(files, type(ctx.path) == 'table' and ctx.path or { ctx.path })
        end
    end
    return files
end

-- Filetype mappings
local function setup_qf_filetype_mappings(args)
    vim.keymap.set('n', '<Leader>qf', function()
        chat_helpers.run_slash_command('qfix')
    end, {
        buf = args.buf,
        desc = '[Q]uick[f]ix diagnostics with CodeCompanion',
    })
end

local function setup_fugitive_filetype_mappings(args)
    local function map(keys, command, desc, prompt)
        vim.keymap.set('n', '<Leader>' .. keys, fugitive_command(command, prompt), {
            buf = args.buf,
            desc = desc,
        })
    end

    map('cc', 'conventional_commit', '[C]onventional [c]ommit message: generate')
    map(
        'bc',
        'conventional_commit',
        '[B]ase-branch [c]onventional commit message',
        'Base branch for commit diff: '
    )
    map('cr', 'code_review', '[C]ode [r]eview: perform')
    map('br', 'code_review', '[B]ase-branch code [r]eview', 'Base branch for diff: ')
    map('cl', 'changelog', '[C]hange[l]og since last release: generate')
end

-- Slash command definitions
local slash_commands = {
    -- Built-in
    ['acp_session_options'] = {
        keymaps = {
            modes = { n = '<A-o>', i = '<A-o>' },
        },
    },
    ['help'] = { opts = { max_lines = 10000 } },
    -- Keep URL fetching on Jina; the new default needs the MarkItDown CLI
    ['fetch'] = { opts = { adapter = 'jina' } },
    ['clone'] = {
        description = 'Clone this chat into a new session',
        callback = clone.clone_chat,
    },
    ['image'] = {
        description = 'Insert a screenshot',
        callback = function()
            require('telescope.builtin').find_files({
                cwd = vim.fs.joinpath(vim.env.HOME, 'Pictures', 'Screenshots'),
            })
        end,
    },
    -- ACP sessions
    ['find_session'] = {
        description = 'Find an ACP session by conversation topic',
        callback = session.find_session,
    },
    -- Google Workspace
    ['gdrive_search'] = {
        description = 'Search Google Drive files',
        callback = skill_input(
            'google-drive',
            'Google Drive search: ',
            'search Google Drive for files matching'
        ),
    },
    ['gdoc_read'] = {
        description = 'Read a Google Doc',
        callback = skill_input(
            'google-docs',
            'Google Doc URL or ID: ',
            'read the Google Doc'
        ),
    },
    ['gsheet_read'] = {
        description = 'Read a Google Sheet',
        callback = skill_input(
            'google-sheets',
            'Google Sheet URL or ID: ',
            'read the Google Sheet'
        ),
    },
    ['gslides_read'] = {
        description = 'Read a Google Slides presentation',
        callback = skill_input(
            'google-slides',
            'Google Slides URL or ID: ',
            'read the Google Slides presentation'
        ),
    },
    -- Git
    ['conventional_commit'] = {
        description = 'Generate a conventional git commit message',
        callback = git.conventional_commit,
    },
    ['code_review'] = {
        description = 'Perform a code review',
        callback = git.code_review,
    },
    ['changelog'] = {
        description = 'Generate a changelog entry from selected commits',
        callback = git.changelog,
    },
    -- Coding
    ['qfix'] = {
        description = 'Fix quickfix/loclist code diagnostics',
        callback = coding.qfix,
    },
    ['explain_code'] = {
        description = 'Explain visually selected code',
        callback = coding.explain_code,
    },
    -- Skills
    ['skills'] = {
        description = 'Pick a skill name from the skills directory',
        callback = skills.skills,
        enabled = true,
    },
    -- Terminal
    ['tmux'] = {
        description = 'Add tmux pane output (window.pane) as context',
        callback = terminal.tmux,
    },
}

-- Make each alias a slash command that starts the role immediately
-- without pasting the full prompt into the chat buffer
for _, entry in pairs(prompt_library.build()) do
    local alias = entry.opts and entry.opts.alias
    if alias then
        local content = entry.prompts[1].content
        local files = role_context_files(entry)
        slash_commands[alias] = {
            description = entry.description,
            callback = function(chat)
                if #files > 0 then
                    chat_helpers.add_context(files)
                end
                local text = type(content) == 'function' and content() or content
                chat:add_message({ role = 'user', content = text }, { visible = false })
                chat:submit({ auto_submit = true })
            end,
        }
    end
end

function M.build()
    return slash_commands
end

-- Mapping registration
function M.setup_mappings(group)
    -- Global
    vim.keymap.set('x', '<Leader>ec', explain_selection, {
        desc = '[E]xplain [c]ode selection with CodeCompanion',
    })

    -- Autocmds
    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'qf',
        desc = 'CodeCompanion quickfix mapping',
        callback = setup_qf_filetype_mappings,
    })

    vim.api.nvim_create_autocmd('FileType', {
        group = group,
        pattern = 'fugitive',
        desc = 'CodeCompanion fugitive mappings',
        callback = setup_fugitive_filetype_mappings,
    })
end

return M
