local M = {}

local PRIVATE_DIR = vim.fs.joinpath(vim.env.HOME, 'git-repos', 'private')
local PROMPT_DIR = vim.fs.joinpath(PRIVATE_DIR, 'ai-harness', 'prompts')
local MEMOS_DIR = vim.fs.joinpath(PRIVATE_DIR, 'notes', 'mutt', 'ops', 'memos')

function M.prompt(name)
    local path = vim.fs.joinpath(PROMPT_DIR, name .. '.md')
    local file, err = io.open(path, 'r')
    if not file then
        vim.notify(err, vim.log.levels.ERROR)
        return nil
    end

    local content, read_err = file:read('*a')
    file:close()
    content = vim.trim(content or '')
    if content == '' then
        vim.notify(path .. ': ' .. (read_err or 'empty prompt'), vim.log.levels.ERROR)
        return nil
    end
    return content
end

-- The action palette and slash commands share the same prompts and files
M.roles = {
    writer = {
        name = ' Writer at Work',
        description = 'Write the way I write at work.',
        content = M.prompt('writer_at_work'),
        files = {
            vim.fs.joinpath(MEMOS_DIR, '1_tdms.md'),
            vim.fs.joinpath(MEMOS_DIR, '2_new_structure.md'),
            vim.fs.joinpath(MEMOS_DIR, '3_portfolios_practices.md'),
            vim.fs.joinpath(MEMOS_DIR, '4_incentives.md'),
        },
    },
    slides_role = {
        name = '󰐨 Slides Generator',
        description = 'Act as a slides strategy writing assistant.',
        content = M.prompt('slides_generator'),
    },
}

function M.build()
    local prompts = {}
    for alias, role in pairs(M.roles) do
        if role.content then
            prompts[role.name] = {
                interaction = 'chat',
                description = role.description,
                opts = { alias = alias, ignore_system_prompt = true },
                prompts = { { role = 'user', content = role.content } },
                context = role.files and { { type = 'file', path = role.files } },
            }
        end
    end
    return prompts
end

return M
