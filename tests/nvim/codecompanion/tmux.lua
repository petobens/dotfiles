local Chat = require('codecompanion.interactions.chat')
local Connection = require('codecompanion.acp')
local cli = require('plugin-config.codecompanion.cli')
local handler = require('codecompanion.interactions.chat.acp.handler')
local ensure, system, confirm, tmux =
    handler.ensure_connection, vim.system, vim.fn.confirm, vim.env.TMUX
handler.ensure_connection = function()
    return true
end
vim.env.TMUX = 'test'
local launches = {}
vim.system = function(cmd, ...)
    if cmd[1] ~= 'tmux' then
        return system(cmd, ...)
    end
    if cmd[2] == 'new-window' then
        table.insert(launches, cmd)
    end
    return {
        wait = function()
            return { code = 0 }
        end,
    }
end
for _, agent in ipairs({ 'codex', 'claude_code' }) do
    local chat = Chat.new({
        adapter = require('codecompanion.adapters').resolve(agent),
        buffer_context = require('codecompanion.utils.context').get(0),
        cwd = vim.uv.cwd(),
        hidden = true,
    })
    local conn = Connection.new({
        adapter = chat.adapter,
        chat = chat,
        session_id = 'test-' .. agent,
    })
    chat.acp_connection = conn
    conn._agent_info = {}
    local sent = {}
    function conn.write_message(_, data)
        table.insert(sent, vim.json.decode(data))
        return true
    end
    local function start_turn()
        chat.current_request =
            conn:session_prompt({}):with_options({ silent = true }):send()
        return sent[#sent].id
    end
    local count = #launches
    start_turn()
    local handle = chat.current_request
    vim.fn.confirm = function(_, _, default)
        return default
    end
    cli.open_chat(agent, chat)
    assert(#sent == 1 and chat.current_request == handle and #launches == count)

    -- The agent can finish while the confirmation is open
    vim.fn.confirm = function()
        conn._active_prompt:handle_done('end_turn')
        chat.current_request = nil
        return 2
    end
    cli.open_chat(agent, chat)
    assert(#sent == 1 and #launches == count, 'interrupted a completed turn')

    local request = start_turn()
    vim.fn.confirm = function()
        return 2
    end
    cli.open_chat(agent, chat)
    assert(
        sent[3].method == 'session/cancel' and sent[3].params.sessionId == conn.session_id
    )
    assert(not chat.current_request and #launches == count)
    -- Only the reply to the original prompt may launch the CLI
    conn:store_rpc_response({ id = request, result = { stopReason = 'cancelled' } })
    assert(vim.wait(500, function()
        return #launches == count + 1
    end))
    local cmd = launches[#launches]
    assert(cmd[#cmd] == conn.session_id)
    assert(cmd[#cmd - 1] == (agent == 'codex' and 'resume' or '--resume'))

    -- Expire the handoff timer without adding five seconds to the suite
    request = start_turn()
    cli.open_chat(agent, chat)
    conn._tmux_pending:close()
    cli.open_chat(agent, chat)
    assert(#launches == count + 1, 'retry launched before acknowledgement')
    conn:store_rpc_response({ id = request, result = { stopReason = 'cancelled' } })
    assert(vim.wait(500, function()
        return not conn._tmux_pending
    end))
    assert(#launches == count + 1, 'late acknowledgement opened tmux')
    cli.open_chat(agent, chat)
    assert(#launches == count + 2, 'retry after acknowledgement failed')
    chat.acp_connection = nil
    chat:close()
end
handler.ensure_connection, vim.system, vim.fn.confirm, vim.env.TMUX =
    ensure, system, confirm, tmux
