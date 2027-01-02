local image = require('image')
local image_utils = require('image/utils')

image.setup({
    tmux_show_only_in_active_window = true,
    max_height_window_percentage = 30,
    window_overlap_clear_enabled = true,
    integrations = {
        markdown = {
            enabled = true,
            clear_in_insert_mode = true,
            only_render_image_at_cursor = true,
            only_render_image_at_cursor_mode = 'inline',
        },
        typst = { enabled = false },
    },
})

-- Helpers
local function get_image_path()
    local line = vim.api.nvim_get_current_line()
    local link = line:match('!%[[^%]]*%]%s*(%b())') or line:match('%[[^%]]*%]%s*(%b())')
    local img_path = line:match('image%s*%(%s*"([^"]+)"') -- Typst image("path")
    if not img_path and link then
        local destination = vim.trim(link:sub(2, -2))
        img_path = destination:match('^<([^>]+)>')
            or destination:match('^(.-)%s+".*"$')
            or destination:match("^(.-)%s+'.*'$")
            or destination
    end
    if not img_path then
        img_path = line:match('<image>(.-)</image>') -- html-like: <image>path</image>
    end
    if not img_path then
        -- Match the first filename-like word ending with an image extension
        img_path = line:match('([%w/%._%-:]+%.png)')
            or line:match('([%w/%._%-:]+%.jpg)')
            or line:match('([%w/%._%-:]+%.jpeg)')
            or line:match('([%w/%._%-:]+%.svg)')
            or line:match('([%w/%._%-:]+%.bmp)')
    end
    if img_path and img_path ~= '' and not img_path:match('^[%w+.-]+://') then
        local name = vim.api.nvim_buf_get_name(0)
        return vim.fs.abspath(img_path, {
            cwd = name ~= '' and vim.fs.dirname(name) or vim.uv.cwd(),
        })
    end
    return img_path
end

local function open_image_preview()
    local path = get_image_path()
    if not path or path == '' then
        vim.notify('No image path found on current line', vim.log.levels.WARN)
        return
    end

    local ok, preview = pcall(image.from_file, path, {
        max_width_window_percentage = 100,
        max_height_window_percentage = 100,
    })
    if not ok or not preview then
        return vim.notify('Cannot preview image: ' .. path, vim.log.levels.WARN)
    end
    local term_size = image_utils.term.get_size()
    if not term_size then
        return
    end
    local width, height = image_utils.math.adjust_to_aspect_ratio(
        term_size,
        preview.image_width,
        preview.image_height,
        math.floor(vim.o.columns * 0.7),
        math.floor(vim.o.lines * 0.7)
    )

    -- Back the image with a scratch float of its exact size so it sits on a
    -- solid backdrop instead of bleeding through the code buffer underneath
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = 'wipe'
    local pdf = vim.fs.ext(path):lower() == 'pdf'
    local win = vim.api.nvim_open_win(buf, true, {
        relative = 'editor',
        row = math.floor((vim.o.lines - height) / 2),
        col = math.floor((vim.o.columns - width) / 2),
        width = width,
        height = height,
        style = 'minimal',
    })
    -- Give transparent PDFs a white page background
    if pdf then
        vim.api.nvim_set_hl(0, 'PdfPreview', { bg = '#ffffff' })
        vim.api.nvim_set_option_value(
            'winhighlight',
            'NormalFloat:PdfPreview',
            { win = win }
        )
    end

    preview.window, preview.buffer = win, buf
    vim.api.nvim_create_autocmd('BufWipeout', {
        buf = buf,
        once = true,
        desc = 'Clear the image when the preview closes',
        callback = function()
            preview:clear()
        end,
    })
    vim.keymap.set('n', { 'q', '<Esc>' }, vim.cmd.close, {
        buf = buf,
        desc = 'Close image preview',
    })

    preview:render({ x = 0, y = 0, width = width, height = height })
end

local function open_image_system()
    local path = get_image_path()
    if not path or path == '' then
        vim.notify('No image path found on current line', vim.log.levels.WARN)
        return
    end
    local _, err = vim.ui.open(path)
    if err then
        vim.notify(err, vim.log.levels.ERROR)
    end
end

local function clear_images()
    for _, preview in ipairs(image.get_images()) do
        preview:clear()
    end
end

-- Mappings
vim.keymap.set(
    'n',
    '<Leader>ip',
    open_image_preview,
    { desc = '[I]mage [p]review under cursor' }
)
vim.keymap.set('n', '<Leader>iw', clear_images, { desc = '[I]mage previews: [w]ipe all' })
vim.keymap.set(
    'n',
    '<Leader>is',
    open_image_system,
    { desc = '[I]mage [s]ystem handler: open image under cursor' }
)
