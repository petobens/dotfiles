local onedark_colors = _G.OneDarkishPalette
local overseer = require('overseer')
local u = require('utils')

_G.LualineConfig = {}

-- Helpers
local function is_loclist()
    return vim.fn.getloclist(0, { filewinid = 1 }).filewinid ~= 0
end

-- Custom segments/components
local codecompanion_inline = {
    function()
        return vim.tbl_get(vim.b, 'codecompanion_inline', 'status') or ''
    end,
    separator = { left = '', right = '' },
    color = { fg = onedark_colors.black, bg = onedark_colors.orange },
}

local function gitsigns_diff_source()
    local gitsigns = vim.b.gitsigns_status_dict
    if gitsigns then
        return {
            added = gitsigns.added,
            modified = gitsigns.changed,
            removed = gitsigns.removed,
        }
    end
end

local function spell_status()
    if not vim.opt.spell:get() then
        return ''
    end
    -- Get spelllang as a table, join with '/', and uppercase
    local langs = vim.opt.spelllang:get()
    local languages = string.upper(table.concat(langs, '/'))
    return ' [' .. languages .. ']'
end

local function branch_with_remote(limit)
    local branch_name = vim.fn.FugitiveHead()
    if branch_name == '' then
        return ''
    end

    local remote = vim.fn.FugitiveConfigGet('remote.origin.url')
    local branch_icon = ''
    if remote and remote:find('github', 1, true) then
        branch_icon = ' '
    elseif remote and remote:find('gitlab', 1, true) then
        branch_icon = ' '
    elseif remote and remote:find('bitbucket', 1, true) then
        branch_icon = ' '
    end
    local label = branch_icon .. ' ' .. branch_name
    if limit then
        label = vim.fn.strcharpart(label, 0, limit)
    end
    return (label:gsub('%%', '%%%%'))
end

local function pyvenv()
    if vim.bo.filetype ~= 'python' then
        return ''
    end
    local venv_name = vim.b.pyvenv
    if not venv_name or venv_name == 'none' or venv_name == '' then
        return ''
    end

    local venv = _G.PyVenv.active_venv
    return string.format('󰆍 %s-%s', venv.package_manager, venv.python_version)
end

local function trailing_whitespace()
    if vim.api.nvim_get_mode().mode:find('^n') then
        local tick = vim.api.nvim_buf_get_changedtick(0)
        -- A clean buffer stays clean until its text changes
        if vim.b.lualine_whitespace_clean_tick ~= tick then
            local space = vim.fn.search([[\s\+$]], 'nwc')
            vim.b.lualine_trailing_last = space ~= 0 and ' ' .. space or ''
            vim.b.lualine_whitespace_clean_tick = space == 0 and tick or nil
        end
    end
    return vim.b.lualine_trailing_last or ''
end

-- Resize conditions
local conds = {
    hide_winwidth_leq_80 = function()
        return vim.api.nvim_win_get_width(0) > 80
    end,
    hide_winwidth_leq_60 = function()
        return vim.api.nvim_win_get_width(0) > 60
    end,
    hide_winwidth_leq_40 = function()
        return vim.api.nvim_win_get_width(0) > 40
    end,
}

-- Custom filetype extensions
local quickfix_ext = {
    sections = {
        lualine_a = {
            {
                function()
                    return is_loclist() and 'Location' or 'Quickfix'
                end,
            },
        },
        lualine_b = {
            function()
                local title = is_loclist() and vim.fn.getloclist(0, { title = 0 }).title
                    or vim.fn.getqflist({ title = 0 }).title
                return (title:gsub('%%', '%%%%'))
            end,
        },
        lualine_z = { 'location' },
    },
    filetypes = { 'qf' },
}

local nvimtree_ext = {
    sections = {
        lualine_a = {
            function()
                return 'NvimTree'
            end,
        },
        lualine_b = {
            function()
                return vim.fs.basename(vim.uv.cwd())
            end,
        },
    },
    filetypes = { 'NvimTree' },
}

local fugitive_ext = {
    sections = {
        lualine_a = {
            function()
                return 'fugitive'
            end,
        },
        lualine_b = {
            function()
                return branch_with_remote()
            end,
        },
    },
    filetypes = { 'fugitive' },
}

local overseer_ext = {
    sections = {
        lualine_a = {
            function()
                return 'Overseer Tasks'
            end,
        },
        lualine_z = {
            {
                'overseer',
                label = '',
                colored = false,
                cond = conds.hide_winwidth_leq_60,
            },
        },
    },
    filetypes = { 'OverseerList' },
}

-- Setup
require('lualine').setup({
    options = {
        theme = 'onedarkish',
        section_separators = { left = '', right = '' },
    },
    sections = {
        lualine_a = {
            {
                'mode',
                fmt = function(str)
                    return str:sub(1, 1)
                end,
            },
            {
                spell_status,
                cond = conds.hide_winwidth_leq_80,
            },
        },
        lualine_b = {
            {
                function()
                    return branch_with_remote(30)
                end,
                separator = '',
                cond = conds.hide_winwidth_leq_80,
            },
            {
                'diff',
                colored = true,
                diff_color = {
                    added = 'LualineGitAdd',
                    modified = 'LualineGitChange',
                    removed = 'LualineGitDelete',
                },
                padding = { left = 0, right = 1 },
                source = gitsigns_diff_source,
                cond = conds.hide_winwidth_leq_80,
            },
        },
        lualine_c = {
            codecompanion_inline,
            {
                'filename',
                file_status = true,
                path = 1,
                symbols = {
                    modified = '[+]',
                    readonly = ' ',
                    unnamed = '[No Name]',
                },
            },
        },
        lualine_x = {
            {
                'aerial',
                depth = -1,
                colored = false,
                component_separators = { left = '', right = '' },
                fmt = function(str)
                    return str:sub(1, 40)
                end,
                cond = conds.hide_winwidth_leq_80,
            },
            {
                'lsp_status',
                component_separators = { left = '', right = '' },
                icon = '󰒋',
                symbols = {
                    done = '',
                    separator = '- ',
                },
                ignore_lsp = { 'copilot' },
                cond = conds.hide_winwidth_leq_60,
            },
            {
                pyvenv,
                component_separators = { left = '', right = '' },
                cond = conds.hide_winwidth_leq_80,
            },
        },
        lualine_y = {
            {
                'filetype',
                colored = false,
                cond = conds.hide_winwidth_leq_60,
            },
        },
        lualine_z = {
            {
                'progress',
                separator = '',
                cond = conds.hide_winwidth_leq_40,
            },
            {
                function()
                    return '%l'
                end,
                icon = '',
                separator = '',
                padding = { left = 1, right = 0 },
                color = { gui = 'bold' },
                cond = conds.hide_winwidth_leq_40,
            },
            {
                function()
                    return ':%v'
                end,
                padding = { left = 0, right = 1 },
                cond = conds.hide_winwidth_leq_40,
            },
            {
                'diagnostics',
                sources = { 'nvim_diagnostic' },
                colored = false,
                color = { fg = onedark_colors.black, bg = onedark_colors.orange },
                symbols = {
                    -- We need to add extra space to get proper icon font size
                    error = u.icons.error .. ' ',
                    warn = u.icons.warning .. ' ',
                    info = u.icons.info .. ' ',
                    hint = u.icons.hint .. ' ',
                },
                separator = { left = '', right = '' },
                cond = conds.hide_winwidth_leq_60,
            },
            {
                trailing_whitespace,
                separator = { left = '', right = '' },
                component_separators = { left = '', right = '' },
                color = { fg = onedark_colors.black, bg = onedark_colors.orange },
                cond = conds.hide_winwidth_leq_60,
            },
            {
                'overseer',
                label = '',
                colored = false,
                color = {
                    fg = onedark_colors.black,
                    bg = onedark_colors.purple,
                },
                symbols = {
                    [overseer.STATUS.RUNNING] = u.icons.running,
                },
                status = { overseer.STATUS.RUNNING },
                separator = { left = '', right = '' },
                cond = conds.hide_winwidth_leq_60,
            },
        },
    },
    inactive_sections = {
        lualine_c = {
            codecompanion_inline,
            {
                'filename',
                file_status = true,
                path = 4,
                symbols = {
                    modified = '[+]',
                    readonly = ' ',
                    unnamed = '[No Name]',
                },
            },
        },
        lualine_x = {},
        lualine_y = {
            {
                'filetype',
                colored = false,
                cond = conds.hide_winwidth_leq_60,
            },
        },
        lualine_z = {
            {
                'progress',
                separator = '',
                cond = conds.hide_winwidth_leq_40,
            },
            {
                'location',
                icon = '',
                cond = conds.hide_winwidth_leq_40,
            },
        },
    },
    tabline = {
        lualine_a = {
            {
                'buffertab',
                filetype_names = { fugitive = 'gitstatus' },
                component_separators = { left = ' ' },
                max_length = function()
                    -- Reserve the label, its padding and both section separators
                    return vim.o.columns - vim.api.nvim_strwidth(' buffers ') - 2
                end,
                padding = { left = 0, right = 0 },
            },
        },
        lualine_z = {
            {
                function()
                    return 'buffers'
                end,
                color = { gui = 'bold' },
            },
        },
    },
    extensions = {
        'aerial',
        fugitive_ext,
        nvimtree_ext,
        overseer_ext,
        quickfix_ext,
    },
})

-- Buffertab mappings
for i = -1, 9 do
    local key = i == -1 and '$' or i
    vim.keymap.set('n', '<Leader>' .. key, function()
        _G.LualineBuffertab.select_buf(i)
    end, { desc = '[' .. (i == -1 and '$' or i) .. '] Buffer tab' })
end
