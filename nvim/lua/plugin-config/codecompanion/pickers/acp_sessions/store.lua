local u = require('utils')

local utils = require('codecompanion.utils')

local M = {}

local PRUNE_INTERVAL = 2 * 60 * 60
local TITLE_CACHE =
    vim.fs.joinpath(vim.fn.stdpath('data'), 'codecompanion', 'acp-session-titles.json')
local session_settings = {}
local pruning = false
local on_pruned

-- Session files
local function clean_title(title)
    if type(title) == 'string' then
        local text = vim.trim(title:gsub('%s+', ' '))
        return text ~= '' and text or nil
    end
end

local function decode_record(line)
    local ok, record = pcall(vim.json.decode, line, { luanil = { object = true } })
    if ok and type(record) == 'table' then
        return record
    end
end

local function load_title_cache()
    local data = decode_record(u.read_file(TITLE_CACHE) or '') or {}
    local titles = {}
    for key, entry in pairs(data) do
        if type(entry) == 'table' then
            titles[key] = clean_title(entry.title)
        end
    end
    return titles
end

function M.read_jsonl(path, max_lines, visit)
    local file = io.open(path, 'r')
    if not file then
        return
    end
    local count = 0
    for line in file:lines() do
        local record = decode_record(line)
        count = count + 1
        if (record and visit(record)) or (max_lines and count >= max_lines) then
            break
        end
    end
    file:close()
end

-- Read backward in chunks so finding the latest model does not scan entire sessions
local function find_last_jsonl(path, kind, extract)
    local file = io.open(path, 'rb')
    if not file then
        return
    end

    local offset = file:seek('end') or 0
    local suffix = ''
    while offset > 0 do
        local size = math.min(offset, 64 * 1024)
        offset = offset - size
        file:seek('set', offset)
        local lines = vim.split((file:read(size) or '') .. suffix, '\n', {
            plain = true,
        })
        suffix = table.remove(lines, 1) or ''
        if offset == 0 then
            table.insert(lines, 1, suffix)
        end

        for i = #lines, 1, -1 do
            if lines[i]:find('"type"%s*:%s*"' .. kind .. '"') then
                local record = decode_record(lines[i])
                if record and record.type == kind and extract(record) then
                    file:close()
                    return
                end
            end
        end
    end

    file:close()
end

-- Claude stores effort on the turn in newer transcripts
function M.claude_effort(record)
    if type(record.perTurnEffort) == 'string' then
        return record.perTurnEffort
    end
    return type(record.effort) == 'string' and record.effort or nil
end

local function saved_session_values(adapter, path, stat)
    local cached = session_settings[path]
    if
        cached
        and cached.size == stat.size
        and cached.mtime.sec == stat.mtime.sec
        and cached.mtime.nsec == stat.mtime.nsec
    then
        return cached.values
    end

    local values = {}
    local kind = adapter == 'codex' and 'turn_context' or 'assistant'
    find_last_jsonl(path, kind, function(d)
        local message = adapter == 'codex' and d.payload or d.message
        if type(message) ~= 'table' then
            return
        end
        if type(message.model) == 'string' then
            values.model = values.model or message.model
        end
        if adapter == 'claude_code' then
            values.effort = values.effort or M.claude_effort(d)
        elseif type(message.effort) == 'string' then
            values.effort = values.effort or message.effort
        end
        return values.model and values.effort
    end)
    session_settings[path] = { size = stat.size, mtime = stat.mtime, values = values }
    return values
end

-- Adapter scanners
local function add_session(entries, adapter, path, id, cwd, title)
    local stat = vim.uv.fs_stat(path)
    if not stat or type(cwd) ~= 'string' or cwd == '' then
        return
    end
    local settings = saved_session_values(adapter, path, stat)
    entries[#entries + 1] = {
        adapter = adapter,
        session_id = id,
        cwd = cwd,
        title = title,
        updated_at = stat.mtime.sec,
        size = stat.size,
        path = path,
        model = settings.model,
        effort = settings.effort,
    }
end

-- Claude's project directory encodes the path, so read the actual cwd from a message
local function scan_claude_sessions(titles)
    local entries = {}
    local files =
        vim.fn.glob(vim.fn.expand('~/.claude/projects') .. '/*/*.jsonl', true, true)
    for _, file in ipairs(files) do
        local session_id = vim.fn.fnamemodify(file, ':t:r')
        local cached = titles['claude_code:' .. session_id]
        local cwd, ai_title
        M.read_jsonl(file, 500, function(d)
            cwd = cwd or d.cwd
            ai_title = clean_title(d.aiTitle) or ai_title
            return cwd and cached
        end)
        add_session(entries, 'claude_code', file, session_id, cwd, cached or ai_title)
    end
    return entries
end

-- Codex stores the session ID and cwd in the first session_meta record
local function scan_codex_sessions(titles)
    local entries = {}
    local files = vim.fn.glob(
        vim.fn.expand('~/.codex/sessions') .. '/**/rollout-*.jsonl',
        true,
        true
    )
    for _, file in ipairs(files) do
        local meta
        M.read_jsonl(file, 50, function(d)
            if d.type == 'session_meta' and type(d.payload) == 'table' then
                meta = d.payload
                return true
            end
        end)
        local is_subagent = meta and type(meta.source) == 'table' and meta.source.subagent
        if meta and type(meta.id) == 'string' and meta.id ~= '' and not is_subagent then
            local title = titles['codex:' .. meta.id]
            add_session(entries, 'codex', file, meta.id, meta.cwd, title)
        end
    end
    return entries
end

-- Store operations
function M.after_prune(callback)
    if pruning then
        -- Repeated reopen requests should produce only one picker
        on_pruned = callback
    else
        callback()
    end
end

function M.list()
    local titles = load_title_cache()
    local entries = scan_claude_sessions(titles)
    vim.list_extend(entries, scan_codex_sessions(titles))
    table.sort(entries, function(a, b)
        return a.updated_at > b.updated_at
    end)
    return entries
end

function M.refresh_titles(entries)
    local titles = load_title_cache()
    local changed = false
    for _, entry in ipairs(entries) do
        local title = titles[entry.adapter .. ':' .. entry.session_id]
        if title and title ~= entry.title then
            entry.title = title
            changed = true
        end
    end
    return changed
end

-- Prune old/single-exchange sessions in the background after closing the picker
function M.ensure_periodic_prune()
    local stamp = vim.fs.joinpath(vim.fn.stdpath('cache'), 'ai_session_prune_stamp')
    local last = tonumber(vim.trim(u.read_file(stamp) or '')) or 0
    if pruning or os.time() - last < PRUNE_INTERVAL then
        return
    end

    pruning = true
    local ok, err = pcall(
        vim.system,
        { 'ai_session_prune' },
        { text = true },
        vim.schedule_wrap(function(result)
            pruning = false
            if result.code == 0 then
                local n = tonumber((result.stdout or ''):match('total: deleted (%d+)'))
                    or 0
                if n > 0 then
                    utils.notify(
                        string.format('Deleted %d session%s', n, n == 1 and '' or 's'),
                        vim.log.levels.INFO
                    )
                end
                local fd = io.open(stamp, 'w')
                if fd then
                    fd:write(tostring(os.time()))
                    fd:close()
                end
            else
                utils.notify('Session prune failed', vim.log.levels.ERROR)
            end

            if on_pruned then
                local callback = on_pruned
                on_pruned = nil
                callback()
            end
        end)
    )
    if not ok then
        pruning = false
        utils.notify('Session prune failed: ' .. tostring(err), vim.log.levels.ERROR)
    end
end

function M.delete(path)
    return vim.uv.fs_unlink(path)
end

return M
