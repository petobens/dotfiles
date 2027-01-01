local M = {}

local function conversation(source)
    return vim.iter(source or {})
        :filter(function(message)
            return type(message.content) == 'string'
                and (message.role == 'user' or message.role == 'llm')
                and not (message._meta and message._meta.clone_transcript)
        end)
        :totable()
end

function M.clone_chat(chat)
    -- ACP replays old turns in the buffer and stores only new turns in chat.messages
    local messages = conversation(chat._acp_restored_messages)
    vim.list_extend(messages, conversation(chat.messages))

    if #messages == 0 then
        return vim.notify('No messages to clone', vim.log.levels.WARN)
    end

    vim.ui.input({ prompt = 'Last N messages (blank for all): ' }, function(input)
        if input == nil then
            return
        end
        input = vim.trim(input)
        local count = input == '' and #messages or tonumber(input)
        if not count or count < 1 or count % 1 ~= 0 then
            return vim.notify('Enter a positive whole number', vim.log.levels.WARN)
        end
        messages = vim.list_slice(messages, math.max(1, #messages - count + 1))

        local adapter_ui = require('codecompanion.adapters.ui')
        vim.ui.select(adapter_ui.get_adapters_list(chat.adapter.name), {
            prompt = 'Clone adapter: ',
        }, function(adapter)
            if not adapter then
                return
            end

            local cloned_messages = vim.deepcopy(messages)
            for _, message in ipairs(cloned_messages) do
                if message.role == 'user' then
                    message._meta = message._meta or {}
                    message._meta.sent = true
                end
            end
            -- Send the transcript once to the new agent and skip it on future clones
            table.insert(cloned_messages, {
                role = 'user',
                content = 'Conversation cloned from another chat:\n\n'
                    .. vim.iter(messages)
                        :map(function(message)
                            return message.role .. ': ' .. message.content
                        end)
                        :join('\n\n'),
                opts = { visible = false },
                _meta = { sent = false, clone_transcript = true },
            })
            table.insert(cloned_messages, { role = 'user', content = '' })

            require('codecompanion.interactions.chat').new({
                adapter = adapter,
                cwd = chat.opts.cwd,
                messages = cloned_messages,
                stop_context_insertion = true,
                title = 'Clone of: ' .. (chat.title or 'Chat'),
            })
        end)
    end)
end

return M
