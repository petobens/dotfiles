local api = vim.api
local dir = vim.fn.tempname()
vim.env.CACHE = dir
vim.opt.runtimepath:prepend(vim.uv.cwd() .. '/nvim')
require('options')
vim.o.shadafile = 'NONE'

local function modified(path)
    local buf = api.nvim_create_buf(true, false)
    api.nvim_buf_set_name(buf, path)
    api.nvim_buf_set_lines(buf, 0, -1, false, { 'edit' })
    return buf
end

-- A regular file in place of the parent directory makes the first write fail
vim.fs.mkdir(dir)
vim.fn.writefile({}, dir .. '/blocked')
local failed = modified(dir .. '/blocked/file')
local readonly = modified(dir .. '/readonly')
vim.bo[readonly].readonly = true
local writable = modified(dir .. '/writable')

local warning = api.nvim_cmd(
    { cmd = 'doautocmd', args = { 'FocusLost' } },
    { output = true }
)
assert(not vim.bo[writable].modified, 'a failed write blocked the next save')
assert(vim.fn.readfile(dir .. '/writable')[1] == 'edit')
assert(vim.bo[failed].modified and warning:find('blocked/file', 1, true))
assert(vim.bo[readonly].modified and not vim.uv.fs_stat(dir .. '/readonly'))
print('Autosave tests passed')
