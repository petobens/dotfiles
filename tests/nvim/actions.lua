local api = vim.api
vim.opt.runtimepath:prepend(vim.uv.cwd() .. '/nvim')
vim.o.swapfile = false
local site = vim.fn.stdpath('data') .. '/site/pack/core/opt/'
for _, plugin in ipairs({ 'plenary.nvim', 'telescope.nvim', 'nvim-tree.lua' }) do
    vim.opt.runtimepath:append(site .. plugin)
end

-- A rectangular selection should keep only the selected columns on each line
api.nvim_buf_set_lines(0, 0, -1, false, { 'abcd', 'efgh' })
vim.cmd.normal({ vim.keycode('<C-v>jl'), bang = true })
assert(require('utils').get_selection() == 'ab\nef')
vim.cmd.normal({ vim.keycode('<Esc>'), bang = true })
vim.bo.modified = false

-- A picker with no results must ignore Telescope's previous global selection
require('telescope').setup({ defaults = { history = false } })
require('plugin-config.telescope.customizations').setup()
package.loaded.image = {
    get_images = function()
        return {}
    end,
}
local actions = require('plugin-config.telescope.actions').custom
local source = api.nvim_get_current_buf()
local state = require('telescope.actions.state')
require('telescope.builtin').buffers({ previewer = false })
assert(vim.wait(1000, function()
    return state.get_selected_entry() ~= nil
end))
require('telescope.actions').close(api.nvim_get_current_buf())
require('telescope.builtin').buffers({ previewer = false, default_text = 'no-match' })
local prompt = api.nvim_get_current_buf()
assert(not state.get_current_picker(prompt):get_selection())
assert(not state.get_selected_entry())

-- Custom actions must also reject a mismatched selection after startup
require('telescope.state').set_global_key(
    'selected_entry',
    { bufnr = source, value = 'old' }
)
local utils = require('telescope.utils')
local run_command = utils.get_os_command_output
utils.get_os_command_output = function()
    error('An empty picker tried to run a Git command')
end
for _, name in ipairs({
    'delete_buffer',
    'open_one_or_many',
    'context_split',
    'git_checkout',
    'select_commit',
}) do
    actions[name](prompt)
    assert(api.nvim_buf_is_valid(source) and api.nvim_get_current_buf() == prompt, name)
end
utils.get_os_command_output = run_command
require('telescope.actions').close(prompt)

-- Simulate a search replacing the task's quickfix list before completion
local complete
package.loaded.overseer = {
    run_task = function(_, callback)
        callback({
            id = 7,
            metadata = { run_cmd = 'test' },
            subscribe = function(_, _, handler)
                complete = handler
            end,
        })
    end,
}
require('run_file').overseer('run_sh')()
vim.fn.setqflist({}, ' ', { title = 'search', items = { { text = 'match' } } })
complete()
assert(vim.fn.getqflist({ title = 0 }).title == 'search')
vim.fn.setqflist({}, ' ', { context = 7, items = { { text = 'error', lnum = 2 } } })
local nr = vim.fn.getqflist({ nr = 0 }).nr
complete()
local list = vim.fn.getqflist({ nr = 0, title = 0, items = 0 })
assert(list.nr == nr and list.title == 'test' and list.items[1].type == 'E')
vim.cmd.cclose()

-- Empty tmux panes must leave the current list and window alone
_G.OverseerConfig = {}
_G.PyVenv = {}
package.loaded.toggleterm = {}
dofile('nvim/ftplugin/python.lua')
local system = vim.system
local pane = '\n\n'
vim.system = function()
    return {
        wait = function()
            return { code = 0, stdout = pane }
        end,
    }
end
vim.cmd.Tmux2Qf('1')
list = vim.fn.getqflist({ nr = 0, winid = 0 })
assert(list.nr == nr and list.winid == 0)
pane = 'first\n\nsecond\n'
vim.cmd.Tmux2Qf('1')
vim.system = system
local items = vim.fn.getqflist()
assert(#items == 2 and items[1].text == 'first' and items[2].text == 'second')
-- Forward search must only mark the temporary copy, even for linked files
vim.opt.runtimepath:append(site .. 'nvim-treesitter-textobjects')
vim.opt.runtimepath:append(vim.fn.stdpath('data') .. '/site')
local root = vim.fn.tempname()
local project = root .. '/paper #1'
local original = root .. '/source.typ'
local chapter = project .. '/chapter.typ'
vim.fn.mkdir(project, 'p')
vim.fn.writefile({ 'Original' }, original)
assert(vim.uv.fs_symlink(original, chapter))
vim.fn.writefile({}, project .. '/chapter.pdf')
require('utils').split_open(chapter)
assert(api.nvim_buf_get_name(0) == chapter)
vim.bo.filetype = 'typst'
dofile('nvim/ftplugin/typst.lua')
local marked
vim.system = function(command, ...)
    if command[1] == 'typst' then
        marked = vim.fn.readfile(command[#command - 1])[1]
        return
    end
    return system(command, ...)
end
vim.fn.maparg('<Leader>sl', 'n', false, true).callback()
vim.system = system
assert(marked:find('nvim-sync', 1, true))
assert(vim.fn.readfile(original)[1] == 'Original')
print('Neovim action tests passed')
