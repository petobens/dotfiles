if vim.bo.buftype ~= '' then
    return
end

-- Neovim reruns this file on reload. Setting foldlevel again resets manual folds
if not vim.b.markdown_foldlevel_set then
    vim.opt_local.foldlevel = 2
    vim.b.markdown_foldlevel_set = true
end

local indent_width = vim.fs.root(0, 'zensical.toml') and 4 or 2
vim.opt_local.shiftwidth = indent_width
vim.opt_local.softtabstop = indent_width
vim.opt_local.tabstop = indent_width
vim.opt_local.formatoptions = 'trjw'
vim.opt_local.comments = {}

-- Highlight container, admonition, and tab markers missing from the parser
local namespace = vim.api.nvim_create_namespace('markdown_extensions')

local function highlight_range(bufnr, row, group, start_col, end_col)
    vim.hl.range(bufnr, namespace, group, { row, start_col }, { row, end_col })
end

local function highlight_extensions(args)
    local bufnr = args.buf
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    for row, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
        -- Pandoc containers, Zensical admonitions (`!!! note`), and tabs (`=== "Title"`)
        local indent, token = line:match('^(%s*)(:::+.*)$')
        if not token then
            indent, token = line:match('^(%s*)(!!!%s+[%w_-]+)')
        end
        if not token then
            indent, token = line:match('^(%s*)(%?%?%?%+?%s+[%w_-]+)')
        end
        if not token then
            indent, token = line:match('^(%s*)(===%+?%s+"[^"]*")')
        end
        if token then
            highlight_range(bufnr, row - 1, 'PreProc', #indent, #indent + #token)
        end
    end
end

vim.api.nvim_create_autocmd({ 'BufEnter', 'TextChanged', 'TextChangedI' }, {
    group = vim.api.nvim_create_augroup(
        'markdown_extensions_' .. vim.api.nvim_get_current_buf(),
        { clear = true }
    ),
    buf = 0,
    desc = 'Highlight Markdown extension syntax',
    callback = highlight_extensions,
})
