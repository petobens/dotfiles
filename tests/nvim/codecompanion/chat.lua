local Chat = require('codecompanion.interactions.chat')
local adapters = require('plugin-config.codecompanion.adapters')
local state = require('plugin-config.codecompanion.helpers').state
local title = require('plugin-config.codecompanion.background.title_refresh')
local chat = Chat.new({
    adapter = require('codecompanion.adapters').resolve('openai'),
    buffer_context = require('codecompanion.utils.context').get(0),
    hidden = true,
})

-- Replayed turns remain available after a new message arrives
chat._acp_restored_messages = {
    { role = 'user', content = 'original' },
    { role = 'llm', content = 'reply' },
    { role = 'user', content = '[Request interrupted by user]' },
}
assert(state.get_last_user_prompt(chat) == 'original')
chat:add_message({ role = 'user', content = 'new' })
assert(state.get_last_user_prompt(chat) == 'new')

local input, select_adapter, new = vim.ui.input, vim.ui.select, Chat.new
vim.ui.input = function(_, cb)
    cb('')
end
vim.ui.select = function(_, _, cb)
    cb('openai')
end
local clone = require('plugin-config.codecompanion.slash_commands.clone').clone_chat
local cloned
Chat.new = function(opts)
    opts.hidden = true
    cloned = new(opts)
    return cloned
end
clone(chat)
local first = cloned
clone(first)
vim.ui.input, vim.ui.select, Chat.new = input, select_adapter, new
assert(state.get_last_user_prompt(cloned) == 'new')
local transcript = cloned.messages[#cloned.messages].content
assert(transcript:find('user: original', 1, true))
assert(transcript:find('user: new', 1, true))
assert(not transcript:find('user: Conversation cloned', 1, true))
assert(#cloned.messages == #first.messages)
cloned:close()
first:close()

-- Old replies must be ignored even if a cleared chat reuses the same cycle
local cached_key = adapters.cached_openai_key
adapters.cached_openai_key = function()
    return 'offline'
end
local callbacks = {}
local background = {
    ask = function(_, _, opts)
        table.insert(callbacks, opts.on_done)
    end,
}
chat.cycle = 2
title.request(background, chat)
chat:clear()
assert(state.get_last_user_prompt(chat) == nil)
chat:add_message({ role = 'user', content = 'different' })
chat.cycle = 2
title.request(background, chat)
adapters.cached_openai_key = cached_key
assert(#callbacks == 2)
local result = { output = { content = '{"title":"stale"}' } }
callbacks[1](result)
assert(chat.title ~= 'stale')
chat:close()
callbacks[2](result)

-- A delayed skill selection must never insert into the underlying file
local picker = require('plugin-config.codecompanion.pickers.skills')
local browse, notify = picker.browse, vim.notify
local tick = vim.api.nvim_buf_get_changedtick(0)
picker.browse = function(cb)
    cb({ name = 'stale' })
end
vim.notify = function() end
require('plugin-config.codecompanion.slash_commands.skills').skills(chat)
picker.browse, vim.notify = browse, notify
assert(vim.api.nvim_buf_get_changedtick(0) == tick)
