-- Shows colour values in C++ by writing the whole value in the colour itself:
--   Color{137, 52, 32}   Color{137, 52, 32, 255}   Color name{...}   rgb(137, 52, 32)
--   Rgba8{.r = 1, .g = 2, .b = 3}
--   and every use of a named colour constant, such as ink::k_danger
local M = {}

local ns = vim.api.nvim_create_namespace("colorlit")
local groups = {}

local function group_for(r, g, b)
    local hex = string.format("%02x%02x%02x", r, g, b)
    local name = "ColorLit_" .. hex
    if not groups[name] then
        -- Black or white text, whichever reads better on the colour.
        local luma = 0.299 * r + 0.587 * g + 0.114 * b
        vim.api.nvim_set_hl(0, name, { bg = "#" .. hex, fg = luma > 140 and "#101010" or "#f0f0f0" })
        vim.api.nvim_set_hl(0, name .. "_swatch", { fg = "#" .. hex, bold = true })
        groups[name] = true
    end
    return name
end

-- The whole value, type word, braces and numbers, is written in the colour itself.
local function mark(buf, row, from, to, r, g, b)
    if r > 255 or g > 255 or b > 255 then return end
    vim.api.nvim_buf_set_extmark(buf, ns, row, from, {
        end_col = to,
        hl_group = group_for(r, g, b) .. "_swatch",
        priority = 250,
    })
end

-- Named colours: every `constexpr Color k_name{r, g, b}` in the project, keyed "namespace::k_name" by the innermost
-- namespace it is defined in. Uses such as ink::k_danger are then written in that colour too.
local palettes = {}

local function build_palette(root)
    local found = {}
    local files = vim.fn.systemlist({ "rg", "-l", "--glob", "*.hpp", "--glob", "*.cpp", "--glob", "!external",
        "constexpr Color k_", root })
    for _, path in ipairs(files) do
        local space
        local ok, lines = pcall(vim.fn.readfile, path)
        if ok then
            for _, line in ipairs(lines) do
                local opened = line:match("^%s*namespace%s+([%w_:]+)")
                if opened then space = opened:match("([%w_]+)$") end
                local name, r, g, b = line:match("constexpr%s+Color%s+(k_[%w_]+)%s*{%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)")
                if name and space then
                    found[space .. "::" .. name] = { tonumber(r), tonumber(g), tonumber(b) }
                end
            end
        end
    end
    return found
end

local function palette_for(buf)
    local root = vim.fs.root(buf, ".git")
    if not root then return {} end
    if not palettes[root] then palettes[root] = build_palette(root) end
    return palettes[root]
end

local function scan_names(buf, row, line, palette)
    local at = 1
    while true do
        local s, e, space, name = line:find("([%w_]+)::(k_[%w_]+)", at)
        if not s then break end
        local rgb = palette[space .. "::" .. name]
        if rgb then mark(buf, row, s - 1, e, rgb[1], rgb[2], rgb[3]) end
        at = e + 1
    end
end

local function scan_line(buf, row, line)
    local at
    -- Color{r, g, b[, a]} and rgb(r, g, b)
    for _, pattern in ipairs({ "Color[%s%w_]*{%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)[^}]*}", "rgb%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*%)" }) do
        at = 1
        while true do
            local s, e, r, g, b = line:find(pattern, at)
            if not s then break end
            mark(buf, row, s - 1, e, tonumber(r), tonumber(g), tonumber(b))
            at = e + 1
        end
    end
    -- Rgba8{.r = 1, .g = 2, .b = 3[, .a = 4]}
    at = 1
    while true do
        local s, e, r, g, b = line:find("Rgba8[%s%w_]*{%s*%.r%s*=%s*(%d+)u?%s*,%s*%.g%s*=%s*(%d+)u?%s*,%s*%.b%s*=%s*(%d+)u?[^}]*}", at)
        if not s then break end
        mark(buf, row, s - 1, e, tonumber(r), tonumber(g), tonumber(b))
        at = e + 1
    end
end

local function refresh(buf)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local palette = palette_for(buf)
    for row, line in ipairs(lines) do
        if line:find("::k_", 1, true) then scan_names(buf, row - 1, line, palette) end
        if line:find("Color", 1, true) or line:find("rgb(", 1, true) or line:find("Rgba8", 1, true) then
            scan_line(buf, row - 1, line)
        end
    end
end

function M.setup()
    local group = vim.api.nvim_create_augroup("colorlit", { clear = true })
    vim.api.nvim_create_autocmd({ "BufWinEnter", "BufWritePost", "TextChanged", "InsertLeave" }, {
        group = group,
        pattern = { "*.cpp", "*.hpp", "*.h", "*.cc", "*.glsl" },
        callback = function(ev) refresh(ev.buf) end,
    })
    -- A saved file that defines named colours makes the project's palette stale.
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = group,
        pattern = { "*.cpp", "*.hpp" },
        callback = function(ev)
            local text = table.concat(vim.api.nvim_buf_get_lines(ev.buf, 0, -1, false), "\n")
            if not text:find("constexpr Color k_", 1, true) then return end
            local root = vim.fs.root(ev.buf, ".git")
            if root then palettes[root] = nil end
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(buf) then refresh(buf) end
            end
        end,
    })
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = function()
            groups = {}
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(buf) then refresh(buf) end
            end
        end,
    })
    vim.api.nvim_create_user_command("ColorLitRefresh", function() refresh(vim.api.nvim_get_current_buf()) end, {})
end

return M
