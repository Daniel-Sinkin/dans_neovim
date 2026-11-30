-- Offline cppreference, installed by scripts/install_cppreference.py.

local M = {}

local root = vim.fn.stdpath("data") .. "/cppreference/"
local index = nil -- name -> page
local tails = nil -- last one or two components of a name -> name
local names = nil

local function load()
    if index then return true end
    local file = io.open(root .. "index.tsv")
    if not file then return false end

    index, tails, names = {}, {}, {}
    for line in file:lines() do
        local name, page = line:match("^(.-)\t(.+)$")
        if name then
            index[name] = page
            table.insert(names, name)
        end
    end
    file:close()

    -- shorter names claim a tail first, so "sort" is std::sort and not std::ranges::sort
    local by_length = vim.deepcopy(names)
    table.sort(by_length, function(a, b) return #a < #b end)
    for _, name in ipairs(by_length) do
        local parts = vim.split(name, "::")
        if #parts >= 2 and not name:find("[ (]") then
            local one = parts[#parts]
            local two = parts[#parts - 1] .. "::" .. one
            tails[one] = tails[one] or name
            tails[two] = tails[two] or name
        end
    end
    return true
end

local function strip_templates(name)
    local previous
    repeat
        previous = name
        name = name:gsub("%b<>", "")
    until name == previous
    return name
end

-- The index name for something written in code or in a page, or nil.
function M.find(name)
    if not load() then return nil end
    name = strip_templates(name):gsub("::__[%w_]+", ""):gsub("^::", "")
    if index[name] then return name end
    if index["std::" .. name] then return "std::" .. name end
    return tails[name]
end

function M.open(name)
    local lines = vim.fn.readfile(root .. "pages/" .. index[name])

    -- reuse the window of the page that is already open
    local win = nil
    for _, other in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.b[vim.api.nvim_win_get_buf(other)].cppref then win = other end
    end
    if win then
        vim.api.nvim_set_current_win(win)
    else
        vim.cmd(vim.o.columns >= 180 and "botright vsplit" or "botright split")
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.b[buf].cppref = true
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_win_set_buf(0, buf)
    vim.bo[buf].filetype = "markdown"
    vim.wo[0][0].wrap = true
    vim.wo[0][0].number = false
    vim.wo[0][0].relativenumber = false
    vim.wo[0][0].signcolumn = "no"

    vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, nowait = true })
    vim.keymap.set("n", "K", function()
        local line = vim.api.nvim_get_current_line()
        local col = vim.api.nvim_win_get_cursor(0)[2] + 1
        -- the name the cursor is in, colons included
        local from, to = col, col
        while from > 1 and line:sub(from - 1, from - 1):match("[%w_:]") do
            from = from - 1
        end
        while line:sub(to + 1, to + 1):match("[%w_:]") do
            to = to + 1
        end
        local word = line:sub(from, to):gsub("^:+", ""):gsub(":+$", "")
        local found = M.find(word)
        if found then
            M.open(found)
        else
            vim.notify("cppref: nothing for " .. word)
        end
    end, { buffer = buf })
end

-- What a clangd hover result is about, as candidate names from most to least specific.
local function candidates(hover)
    local kind, name = hover:match("### ([%w%-]+) `([^`]+)`")
    if not name or kind == "namespace" then return {} end
    name = strip_templates(name)

    local out = {}
    local namespace = hover:match("// In namespace ([%w_:]+)")
    local scope = hover:match("// In ([^\n]+)")
    local is_std = hover:find("provided by `<", 1, true) ~= nil
    if namespace then
        table.insert(out, namespace .. "::" .. name)
    elseif scope and is_std then
        scope = strip_templates(scope)
        table.insert(out, scope .. "::" .. name)
        table.insert(out, scope)
    end

    -- a local or a member of a standard type leads to the type
    local type = hover:match("Type: `([^`]+)`")
    local std_type = type and strip_templates(type):match("std::[%w_:]+")
    if std_type then table.insert(out, std_type) end
    return out
end

-- K: the reference page for a standard library symbol, the normal hover for the rest
function M.hover()
    local client = vim.lsp.get_clients({ bufnr = 0, method = "textDocument/hover" })[1]
    if not client or not load() then
        vim.lsp.buf.hover()
        return
    end

    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    client:request("textDocument/hover", params, function(_, result)
        local value = result and result.contents and result.contents.value
        for _, candidate in ipairs(type(value) == "string" and candidates(value) or {}) do
            local found = M.find(candidate)
            if found then
                M.open(found)
                return
            end
        end
        vim.lsp.buf.hover()
    end, 0)
end

function M.setup()
    vim.api.nvim_create_user_command("CppRef", function(opts)
        local found = M.find(opts.args)
        if found then
            M.open(found)
        elseif not index then
            vim.notify("cppref: not installed, run scripts/install_cppreference.py", vim.log.levels.ERROR)
        else
            vim.notify("cppref: nothing for " .. opts.args)
        end
    end, {
        nargs = 1,
        complete = function(arg)
            if not load() then return {} end
            if arg == "" then return names end
            return vim.list_slice(vim.fn.matchfuzzy(names, arg), 1, 100)
        end,
    })
end

return M
