local Chat = require('codecompanion.interactions.chat')
local adapters = require('codecompanion.adapters')
local handler = require('codecompanion.interactions.chat.acp.handler')
local parser = require('codecompanion.interactions.chat.parser')
local utils = require('codecompanion.utils')

local review = require('plugin-config.codecompanion.loops').review
local open_chats = require('plugin-config.codecompanion.pickers.open_chats')
local state = require('plugin-config.codecompanion.helpers').state

-- Keep CodeCompanion's real replay, prompt parser and callbacks offline
function Chat:_submit_acp()
    self.current_request = {}
end

function handler.ensure_connection()
    return true
end

local path = vim.fn.tempname() .. ' session.jsonl'
local saved_text = 'partial reply quoting Image path: /tmp/example.png'

local function new_chat(name, interrupted_prompt)
    local chat = Chat.new({
        adapter = adapters.resolve(name),
        buffer_context = require('codecompanion.utils.context').get(0),
        cwd = vim.uv.cwd(),
        hidden = true,
    })
    chat.acp_connection = {
        session_id = 'session-' .. chat.bufnr,
        get_models = function()
            return { currentModelId = 'test' }
        end,
        get_config_options = function()
            return {}
        end,
        build_name_map = function()
            return {}
        end,
        can_load_session = function()
            return true
        end,
        load_session = function(conn, id, opts)
            conn.session_id = id
            local function replay(role, message_id, text)
                opts.on_session_update({
                    sessionUpdate = role .. '_message_chunk',
                    messageId = message_id,
                    content = { type = 'text', text = text },
                })
            end
            replay('user', 'summary', 'compaction summary')
            local marker = 'Sharing the following file as context: '
            replay('user', 'request', marker .. path .. '\nold request')
            replay('agent', 'latest', saved_text)
            if interrupted_prompt then
                replay('user', 'feedback', interrupted_prompt)
            end
            replay('user', 'stop', '[Request interrupted by user]')
            return true
        end,
    }
    return chat
end

local source = new_chat('codex')
local partner = new_chat('claude_code')
local feedback = 'Use `review-loop` as implementer. Round 1.\nSession: `%s`'
source._acp_restored_messages = {
    { role = 'user', content = feedback:format('previous-review') },
}

-- Claude may replay only the suffix of a compacted transcript
local function saved_reply(id, timestamp)
    return vim.json.encode({
        type = 'assistant',
        timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ', timestamp),
        message = { id = id, content = saved_text },
    })
end

local latest = os.time({ year = 2025, month = 4, day = 12, hour = 10 })
vim.fn.writefile({
    'null',
    saved_reply('first', latest - 86400),
    '{"type":"user","uuid":"summary","isCompactSummary":true}',
    saved_reply('latest', latest),
}, path)
local restore = require('plugin-config.codecompanion.pickers.acp_sessions.restore')
local entry = {
    adapter = 'claude_code',
    session_id = 'previous-review',
    path = path,
    cwd = vim.uv.cwd(),
}

-- A successful connection can still land in a fresh session
local draft = new_chat('claude_code')
draft.acp_connection.load_session = function()
    return true
end
restore.load(draft, entry)
assert(not draft._acp_session_loaded, 'accepted a different session')

-- Redirect new chat creation to the offline reviewer and preserve the draft
vim.api.nvim_buf_set_lines(draft.bufnr, -1, -1, false, { 'unsent' })
local create_chat = Chat.new
Chat.new = function()
    return partner
end
restore.load(draft, entry)
Chat.new = create_chat
assert(parser.messages(draft, draft.header_line).content == 'unsent')
draft.acp_connection = nil
draft:close()
assert(partner._acp_session_loaded)
local replay = table.concat(vim.api.nvim_buf_get_lines(partner.bufnr, 0, -1, false), '\n')
assert(replay:find(saved_text, 1, true), 'changed an agent reply quoting an image marker')
assert(#partner.context_items == 1 and partner.context_items[1].path == path)
assert(not replay:find('compaction summary'), 'summary leaked')
local date = os.date('%Y-%m-%d %H:%M:%S', latest)
assert(replay:find(date, 1, true), 'wrong reply date')
assert(not parser.messages(partner, partner.header_line), 'interruption became a draft')
assert(source._review_partner == partner.bufnr, 'restore did not reconnect the pair')

-- Claude can append the interruption marker before any implementer reply
local codex = new_chat('codex')
local interrupted =
    new_chat('claude_code', feedback:format(codex.acp_connection.session_id))
restore.load(interrupted, {
    adapter = 'claude_code',
    session_id = 'interrupted',
    path = path,
    cwd = vim.uv.cwd(),
})
vim.fn.delete(path)
assert(interrupted._review_partner == codex.bufnr, 'interruption lost the reviewer')

source._acp_restored_messages = nil
source.messages = { { role = 'llm', content = 'Implemented' } }

local function messages()
    return vim.api.nvim_cmd({ cmd = 'messages' }, { output = true })
end

local function check_states(implementer, reviewer)
    assert(state.get_turn_state(source.bufnr) == implementer, 'wrong implementer state')
    assert(state.get_turn_state(partner.bufnr) == reviewer, 'wrong reviewer state')
end

local function row(chat)
    return vim.iter(open_chats.agent_entries()):find(function(agent)
        return agent.bufnr == chat.bufnr
    end)
end

local function finish(chat, text, status)
    assert(chat.current_request, 'expected a request for ' .. chat.adapter.name)
    chat.current_request = nil
    chat:add_message({ role = 'llm', content = text })
    chat:add_buf_message({ role = 'llm', content = text })
    if status == 'cancelled' then
        utils.fire('ChatStopped', { bufnr = chat.bufnr })
    end
    chat.status = status or 'success'
    chat:finish()
    -- Wait for the scheduled handoff before checking either chat
    local drained = false
    vim.schedule(function()
        drained = true
    end)
    assert(vim.wait(1000, function()
        return drained
    end))
end

local summary = [[**Change ready**

### Summary of changes

- In the worktree picker, press `Alt+n` to create a worktree.
- Press `Alt+h` to see all shortcuts.]]

local source_id = source.acp_connection.session_id
review.toggle(source)
assert(
    state.get_last_user_prompt(partner)
        == ('Use `review-loop` as reviewer. Round 1.\nSession: `%s`'):format(source_id),
    'reviewer needs the implementer session'
)
check_states('waiting', 'running')
utils.fire('ToolApprovalRequested', { bufnr = partner.bufnr })
check_states('waiting', 'attention')
utils.fire('ToolApprovalFinished', { bufnr = partner.bufnr, choice = 'approve' })
check_states('waiting', 'running')
finish(partner, 'Change ready')
assert(
    state.get_last_user_prompt(source) == feedback:format('previous-review'),
    'implementer needs the restored reviewer session'
)
check_states('running', 'waiting')
finish(source, 'I will check the feedback.' .. summary)
check_states('ready', nil)
assert(row(source).elapsed:find('ago'), 'missing unread completion age')
assert(row(partner).status == 'done', 'reviewer lost its completion')
source._last_turn.at = os.time() - 65
vim.api.nvim_buf_call(source.bufnr, function()
    vim.api.nvim_exec_autocmds('BufEnter', { buffer = source.bufnr })
end)
assert(row(source).status == 'done' and row(source).elapsed == '1m ago')
partner:clear()
assert(row(partner).status == 'idle' and row(partner).elapsed == '')
assert(review.progress(source) == '', 'two approvals should end round one')
local history = messages()
assert(not history:find(' finished (Chat ', 1, true), 'unexpected turn notification')
local approval = 'Loop ended — Change ready (' .. state.get_chat_name(source) .. ')'
assert(history:find(approval, 1, true), 'missing approval for the implementer')
assert(vim.fn.count(history, 'Loop ended') == 1, 'duplicate approval')

-- Cloning a conversation copies the feedback prompt, including the reviewer ID
local clone = new_chat('codex')
clone.messages = vim.deepcopy(source.messages)
review.toggle(clone)
assert(partner._review_partner == source.bufnr, 'clone took the original reviewer')
assert(not partner.current_request, 'clone submitted to the original reviewer')
assert(clone._review_partner and clone._review_partner ~= partner.bufnr)
review.toggle(clone)
assert(state.get_turn_state(clone.bufnr) == nil)
assert(state.get_turn_state(clone._review_partner) == 'running')

-- Reconnect from the actual feedback prompt in either reopening order
for _, reopened in ipairs({ partner, source }) do
    source._review_partner, partner._review_partner = nil, nil
    review.restore_pair(reopened)
    assert(source._review_partner == partner.bufnr, 'lost reviewer on reopen')
    assert(partner._review_partner == source.bufnr, 'lost implementer on reopen')
end

review.toggle(source)
finish(partner, 'Not ready')
finish(source, 'Change ready')
assert(review.progress(partner) == 'Rev 2.1', 'reviewer rejected the result')
assert(state.get_last_user_prompt(partner):find('Round 2.', 1, true))
finish(partner, 'Change ready')
finish(source, summary .. '\n\nFound a blocker.\n\nNot ready')
assert(review.progress(partner) == 'Rev 3.1', 'fixes need another review')
finish(partner, 'Change ready')
finish(source, 'No further fixes needed.\n\nChange ready')
assert(review.progress(source) == '')

review.toggle(source)
for _ = 1, 4 do
    finish(partner, 'Not ready')
    finish(source, 'Not ready')
end
assert(review.progress(source) == '', 'loop passed the four-round limit')
check_states('stopped', nil)
assert(not partner.current_request, 'loop requested a fifth review')

local function expect_stop(reply, status)
    review.toggle(source)
    finish(partner, reply, status)
    check_states('stopped', nil)
    assert(
        review.progress(source) == '' and review.progress(partner) == '',
        'loop still active'
    )
    assert(not source.current_request, 'unexpected follow-up')
end

expect_stop('')
expect_stop('unclear')
expect_stop(summary)
expect_stop('Change ready', 'cancelled')
expect_stop('', 'error')

-- A manual submission takes priority even if the reviewer later approves
review.toggle(source)
require('plugin-config.codecompanion.helpers').chat.submit_user_message(
    source,
    'New task'
)
assert(review.progress(source) == '', 'manual submission did not stop the review')
check_states('running', 'running')
vim.cmd.messages('clear')
finish(source, 'Done')
assert(messages():find(' finished (Chat ', 1, true), 'missing chat notification')
finish(partner, 'Change ready')
assert(not source.current_request, 'late approval restarted the review')

local previous_window = vim.api.nvim_get_current_win()
review.opinion(source)
assert(
    state.get_last_user_prompt(partner)
        == ('Use `review-loop` for a second opinion.\nSession: `%s`'):format(source_id),
    'opinion needs the source session without a round'
)
vim.api.nvim_set_current_win(previous_window)
assert(review.progress(source) == 'Source' and review.progress(partner) == 'Opinion')
vim.cmd.messages('clear')
finish(partner, 'Change ready')
assert(messages():find(' finished (Chat ', 1, true), 'missing opinion notification')
assert(
    review.progress(source) == '' and not source.current_request,
    'opinion triggered edits'
)

-- Starting the loop mid-turn must not send an empty result for review
source.current_request = {}
review.toggle(source)
assert(review.progress(source) == 'Impl')
finish(source, '')
check_states('stopped', nil)
assert(not partner.current_request and review.progress(source) == '', 'empty review')

open_chats.next_actionable()
assert(vim.api.nvim_get_current_buf() == source.bufnr)
check_states(nil, nil)
assert(row(source).status == 'interrupted', 'read stop looks successful')
open_chats.open_partner()
assert(vim.api.nvim_get_current_buf() == partner.bufnr)
open_chats.open_partner()
assert(vim.api.nvim_get_current_buf() == source.bufnr)

-- The result is already read if the implementer is focused
source.current_request = {}
review.toggle(source)
finish(source, 'Implemented')
assert(row(source).elapsed == '', 'waiting chat shows its previous completion')
finish(partner, 'Change ready')
assert(source._turn_started)
source._turn_started = vim.uv.now() - 746000
assert(row(source).elapsed == '12:26')
finish(source, 'Change ready')
check_states(nil, nil)
assert(row(source).status == 'done', 'missing focused completion')
-- A centered footer loses the chat number if the usage details push it past the border
do
    local usage = require('plugin-config.codecompanion.helpers').usage
    local get, model, context =
        usage.get, state.get_chat_model_effort_label, state.format_context_usage
    local dir, cycle = source.opts.cwd, source.cycle
    source.opts.cwd, source.cycle = '/private/dotfiles', 25
    usage.get = function()
        return { window = '7d', pct = 12, reset = 'Fri 09:38' }
    end
    state.get_chat_model_effort_label = function()
        return 'gpt-6.3-astra (M)'
    end
    state.format_context_usage = function()
        return '77.0% (199.1k)'
    end
    local win = source.ui.winnr
    local original_width = vim.api.nvim_win_get_width(win)
    for _, width in ipairs({ 97, 90, 80, 65, 97 }) do
        vim.api.nvim_win_set_width(win, width)
        vim.api.nvim_exec_autocmds('WinResized', {})
        local footer = vim.api.nvim_win_get_config(win).footer[1][1]
        assert(vim.fn.strdisplaywidth(footer) <= width - 2, footer)
        assert((footer:find('25 (12:26)', 1, true) ~= nil) == (width >= 90), footer)
        assert((footer:find('private/dotfiles', 1, true) ~= nil) == (width >= 80), footer)
        assert(footer:find('7d 12% (Fri 09:38)', 1, true), footer)
    end
    usage.get, state.get_chat_model_effort_label, state.format_context_usage =
        get, model, context
    source.opts.cwd, source.cycle = dir, cycle
    vim.api.nvim_win_set_width(win, original_width)
end

-- Only background cancellations should draw the user back to a chat
source.current_request = {}
finish(source, '', 'cancelled')
check_states(nil, nil)
assert(row(source).status == 'interrupted', 'cancelled turn looks successful')
partner.current_request = {}
finish(partner, '', 'cancelled')
check_states(nil, 'stopped')
source.current_request = {}
finish(source, '', 'error')
check_states('stopped', 'stopped')

-- Check for reviewer drafts before waiting for the current turn to finish
source.current_request = {}
partner:add_buf_message({ role = 'user', content = 'real draft' })
review.toggle(source)
assert(
    review.progress(source) == ''
        and parser.messages(partner, partner.header_line).content == 'real draft',
    'review started with an unsent draft'
)

-- A stray .git directory outside the chat repo must not trigger a snapshot
local cwd = vim.uv.cwd()
local root = vim.fn.tempname()
vim.fn.mkdir(root .. '/.git', 'p')
vim.cmd.cd(root)
local opts = require('codecompanion.config').interactions.code_review.opts
local storage_dir = opts.storage_dir
opts.storage_dir = root .. '/reviews'
local store = require('codecompanion.interactions.code_review.store')
store.add_comment(root, {
    path = 'project/test.lua',
    start_line = 2,
    end_line = 3,
    code = 'local x = 1',
    comment = 'Explain this line #{code_review}',
})
local chat = new_chat('codex')
chat.opts.cwd = root .. '/project'
vim.api.nvim_set_current_buf(chat.bufnr)
require('plugin-config.codecompanion.monkeypatches').apply()
require('plugin-config.codecompanion.mappings').setup(
    vim.api.nvim_create_augroup('ReviewTest', {})
)
local send = vim.fn.maparg('<Leader>rs', 'n', false, true).callback
local explore = vim.fn.maparg('<Leader>re', 'n', false, true).callback

explore()
local item = vim.fn.getqflist()[1]
assert(item.text == 'Explain this line #{code_review}')
assert(item.lnum == 2 and item.end_lnum == 3)
assert(vim.api.nvim_buf_get_name(item.bufnr) == root .. '/project/test.lua')
vim.cmd.cclose()

chat.current_request = {}
send()
assert(#store.comments(root) == 1)
chat.current_request = nil

vim.api.nvim_set_current_buf(partner.bufnr)
partner.opts.cwd = root
local select = vim.ui.select
local choose
vim.ui.select = function(items, options, callback)
    assert(
        #items == 2 and vim.tbl_contains(items, partner) and vim.tbl_contains(items, chat)
    )
    assert(options.format_item(chat) ~= options.format_item(partner))
    choose = callback
end
send()
choose(nil)
assert(not chat.current_request and #store.comments(root) == 1)
send()
vim.cmd.cd(cwd)
choose(chat)
vim.cmd.cd(root)
assert(not chat.current_request and #store.comments(root) == 1)
send()
choose(partner)
assert(parser.messages(partner, partner.header_line).content == 'real draft')
assert(not partner.current_request and #store.comments(root) == 1)

-- Only the matching chat receives comments, even when another chat was last
vim.ui.select = select
partner.opts.cwd = cwd
send()
assert(chat.current_request and vim.api.nvim_get_current_buf() == chat.bufnr)
local transcript =
    table.concat(vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false), '\n')
assert(transcript:find('project/test.lua:2-3', 1, true), transcript)
assert(transcript:find('Explain this line #{code_review}', 1, true))
local blocks =
    require('codecompanion.adapters.acp.helpers').build_messages(chat.adapter, {
        messages = chat.messages,
    })
assert(#blocks == 2 and blocks[1].text:find('Explain this line #{code_review}', 1, true))
assert(blocks[2].text:find(root, 1, true))
assert(blocks[1].text:find('local x = 1', 1, true))
assert(blocks[1].text:find('project/test.lua', 1, true))
assert(#store.comments(root) == 0)

-- Sent comments must not be listed or sent again
finish(chat, 'Done')
local count = #chat.messages
send()
assert(#chat.messages == count and not chat.current_request)
vim.fn.setqflist({ { text = 'unrelated' } })
explore()
assert(vim.fn.getqflist()[1].text == 'unrelated' and vim.bo.buftype ~= 'quickfix')

-- Comments can point outside Neovim's working directory
local other = vim.fn.tempname()
assert(vim.system({ 'git', 'init', '-q', other }):wait().code == 0)
vim.fn.mkdir(other .. '/src')
store.add_comment(root, {
    path = other .. '/src/file.lua',
    start_line = 1,
    end_line = 1,
    code = 'return 1',
    comment = 'Check this',
})
local confirm = vim.fn.confirm
local answer
vim.fn.confirm = function(question, _, default)
    assert(default == 1 and question:find(other, 1, true))
    assert(question:find(chat.opts.cwd, 1, true))
    answer = (answer or 0) + 1
    return answer
end
send()
assert(answer == 1 and not chat.current_request and #store.comments(root) == 1)
send()
assert(answer == 2 and chat.current_request and #store.comments(root) == 0)
vim.fn.confirm = confirm
vim.fn.delete(other, 'rf')

opts.storage_dir = storage_dir
vim.cmd.cd(cwd)
vim.fn.delete(root, 'rf')
