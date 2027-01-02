-- luacheck: globals ya cx fs Url

local get_cwd = ya.sync(function()
    return tostring(cx.active.current.cwd)
end)

local get_options = ya.sync(function(state)
    return state.options
end)

-- Other Yazi windows can change the file while this one is open
local function read()
    local options = get_options()
    local bookmarks = options.bookmarks or {}
    local file, err, code = io.open(options.path, 'r')
    if file then
        for line in file:lines() do
            local key, path = line:match('^(.)\t(.+)$')
            if key then
                bookmarks[key] = path
            end
        end
        file:close()
    elseif code ~= 2 then -- Only a missing file is safe to create
        error(err)
    end
    return bookmarks, options.path
end

local function write(path, bookmarks)
    local keys = {}
    for key in pairs(bookmarks) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    -- Replace the previous file only after the complete list is on disk
    assert(fs.create('dir_all', Url(path).parent))
    local tmp = path .. '.' .. os.getenv('YAZI_ID')
    local file = assert(io.open(tmp, 'w'))
    for _, key in ipairs(keys) do
        assert(file:write(string.format('%s\t%s\n', key, bookmarks[key])))
    end
    assert(file:close())
    assert(os.rename(tmp, path))
end

local function jump(bookmarks)
    local candidates = {}
    for key, path in pairs(bookmarks) do
        candidates[#candidates + 1] = { on = key, desc = path, path = path }
    end
    table.sort(candidates, function(a, b)
        return a.on < b.on
    end)
    local choice = ya.which({ cands = candidates })
    if choice then
        ya.emit('cd', { candidates[choice].path })
    end
end

local function save()
    local candidates = {}
    local keys = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
    for i = 1, #keys do
        local key = keys:sub(i, i)
        candidates[#candidates + 1] = { on = key, desc = 'Set bookmark ' .. key }
    end
    local choice = ya.which({ cands = candidates })
    if not choice then
        return
    end
    local bookmarks, path = read()
    local cwd = get_cwd()
    assert(not cwd:find('\n'), 'Bookmark paths cannot contain line breaks')
    bookmarks[candidates[choice].on] = cwd
    write(path, bookmarks)
end

return {
    setup = function(state, options)
        state.options = options
    end,
    entry = function(_, job)
        if job.args[1] == 'save' then
            save()
        elseif job.args[1] == 'jump' then
            jump(read())
        end
    end,
}
