-- Adds the standard library headers the current buffer uses but does not
-- include. Only std:: qualified names are looked at.

local M = {}

local function in_literal(row, col)
    local ok, node = pcall(vim.treesitter.get_node, { pos = { row, col } })
    while ok and node do
        local type = node:type()
        if type:find("comment") or type:find("string") or type == "char_literal" then return true end
        node = node:parent()
    end
    return false
end

-- "std::chrono::steady_clock::now" is known as "std::chrono::steady_clock"
local function headers_for(map, token)
    local parts = vim.split(token, "::", { trimempty = true })
    for last = 2, #parts do
        local headers = map[table.concat(parts, "::", 1, last)]
        if headers then return headers end
    end
end

function M.add()
    local map = require("std_headers")
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    pcall(function() vim.treesitter.get_parser(0):parse() end)

    local included = {}
    for _, line in ipairs(lines) do
        local header = line:match("^%s*#%s*include%s*<([^>]+)>")
        if header then included[header] = true end
    end

    local missing = {}
    for row, line in ipairs(lines) do
        for col, token in line:gmatch("()%f[%w_](std::[%w_:]+)") do
            local headers = headers_for(map, token)
            if headers and not in_literal(row - 1, col - 1) then
                -- any one of the headers that provide the symbol is enough
                local satisfied = false
                for header in headers:gmatch("%S+") do
                    if included[header] then satisfied = true end
                end
                if not satisfied then
                    local preferred = headers:match("%S+")
                    included[preferred] = true
                    table.insert(missing, "#include <" .. preferred .. ">")
                end
            end
        end
    end

    if #missing == 0 then
        vim.notify("includes: nothing missing")
        return
    end
    table.sort(missing)
    vim.notify("includes: added " .. table.concat(missing, ", "):gsub("#include ", ""))

    local group, last_include
    for i, line in ipairs(lines) do
        if line == "// StdLib" then group = i end
        if line:match("^%s*#%s*include") then last_include = i end
    end

    if group then
        local stop = group
        while lines[stop + 1] and lines[stop + 1]:match("^#include") do
            stop = stop + 1
        end
        local block = vim.list_slice(lines, group + 1, stop)
        vim.list_extend(block, missing)
        table.sort(block)
        vim.api.nvim_buf_set_lines(0, group, stop, false, block)
    elseif last_include then
        -- an include block that ends in // is grouped, so it gets the group header
        if lines[last_include + 1] == "//" then table.insert(missing, 1, "// StdLib") end
        vim.api.nvim_buf_set_lines(0, last_include, last_include, false, missing)
    else
        local at = 0
        while lines[at + 1] and (lines[at + 1]:match("^//") or lines[at + 1]:match("^#pragma")) do
            at = at + 1
        end
        if lines[1] and lines[1]:match("^//") then
            table.insert(missing, 1, "// StdLib")
            table.insert(missing, "//")
        end
        vim.api.nvim_buf_set_lines(0, at, at, false, missing)
    end
end

return M
