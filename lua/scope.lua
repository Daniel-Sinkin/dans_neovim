-- Marks what the bracket text objects would act on from the cursor: the ()
-- pair that ib targets is ScopeParen, the {} pair that iB targets ScopeBrace.
-- target() follows current_block() in nvim's textobject.c, including its quirks.
--
-- ScopeParent is the pair around the innermost pair of any kind, ignoring
-- brackets in strings and comments when the buffer has a treesitter parser.

local M = {}

local ns = vim.api.nvim_create_namespace("scope")
local closer = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local literal_types = { "string_literal", "raw_string_literal", "char_literal", "system_lib_string", "string", "comment" }

local literal_queries = {} -- lang -> query, false when the grammar has none of the node types
local cache = {} -- buf -> { tick, mixed, parens, braces }

local function literal_query(lang)
    if literal_queries[lang] == nil then
        local patterns = {}
        for _, type in ipairs(literal_types) do
            local pattern = "(" .. type .. ") @lit"
            if pcall(vim.treesitter.query.parse, lang, pattern) then table.insert(patterns, pattern) end
        end
        literal_queries[lang] = #patterns > 0 and vim.treesitter.query.parse(lang, table.concat(patterns, "\n"))
    end
    return literal_queries[lang]
end

-- row -> list of { start_col, end_col } covered by a string or comment
local function literal_spans(buf)
    local spans = {}
    local ok, parser = pcall(vim.treesitter.get_parser, buf)
    if not ok or not parser then return spans end
    local query = literal_query(parser:lang())
    if not query then return spans end

    for _, node in query:iter_captures(parser:parse()[1]:root(), buf) do
        local start_row, start_col, end_row, end_col = node:range()
        for row = start_row, end_row do
            spans[row] = spans[row] or {}
            table.insert(spans[row], { row == start_row and start_col or 0, row == end_row and end_col or math.huge })
        end
    end
    return spans
end

-- brackets is a list of { row, col, char, in_literal, quoted } in document order

-- Columns of the double quotes that % counts on a line: not escaped, not '"'.
local function quote_cols(line)
    local cols = {}
    local at = 1
    while true do
        at = line:find('["\\]', at)
        if not at then break end
        if line:sub(at, at) == "\\" then
            at = at + 2
        else
            if not (line:sub(at - 1, at - 1) == "'" and line:sub(at + 1, at + 1) == "'") then table.insert(cols, at - 1) end
            at = at + 1
        end
    end
    return cols
end

-- One bracket kind, literals included. top[i] is the nearest open that is
-- still unclosed right behind bracket i.
local function unclosed(brackets)
    local top = {}
    local stack = {}
    for i, bracket in ipairs(brackets) do
        if closer[bracket[3]] then
            table.insert(stack, i)
        else
            table.remove(stack)
        end
        top[i] = stack[#stack]
    end
    return { brackets = brackets, top = top }
end

local function pair_up(brackets)
    -- an unbalanced bracket stays unmatched
    local match = {}
    local stack = {}
    for i, bracket in ipairs(brackets) do
        if closer[bracket[3]] then
            table.insert(stack, i)
        else
            for depth = #stack, 1, -1 do
                if closer[brackets[stack[depth]][3]] == bracket[3] then
                    match[i] = stack[depth]
                    match[stack[depth]] = i
                    for _ = depth, #stack do table.remove(stack) end
                    break
                end
            end
        end
    end

    -- parent[open] is the pair around it, after[i] is the open that encloses
    -- the text right behind bracket i
    local parent = {}
    local after = {}
    stack = {}
    for i, bracket in ipairs(brackets) do
        if match[i] and closer[bracket[3]] then
            parent[i] = stack[#stack]
            table.insert(stack, i)
        elseif match[i] then
            table.remove(stack)
        end
        after[i] = stack[#stack]
    end

    return { brackets = brackets, match = match, parent = parent, after = after }
end

local function index(buf)
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    if cache[buf] and cache[buf].tick == tick then return cache[buf] end

    local spans = literal_spans(buf)
    local mixed, parens, braces = {}, {}, {}
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        local row = i - 1
        local quotes = nil
        local from = 1
        while true do
            local at = line:find("[%(%)%[%]{}]", from)
            if not at then break end
            local bracket = { row, at - 1, line:sub(at, at) }

            for _, span in ipairs(spans[row] or {}) do
                if bracket[2] >= span[1] and bracket[2] < span[2] then bracket[4] = true end
            end

            -- % only trusts quotes on a line with an even number of them. There,
            -- quoted is the number of quotes before a bracket that sits inside a pair.
            quotes = quotes or quote_cols(line)
            if #quotes % 2 == 0 then
                local before = 0
                for _, col in ipairs(quotes) do
                    if col < bracket[2] then before = before + 1 end
                end
                if before % 2 == 1 then bracket[5] = before end
            end
            -- % also steps over a bracket that is a character constant
            local is_char = line:sub(at - 1, at - 1) == "'" or line:sub(at - 2, at - 1) == "'\\"
            if is_char and line:sub(at + 1, at + 1) == "'" then bracket[5] = -1 end
            if not bracket[4] then table.insert(mixed, bracket) end
            if bracket[3] == "(" or bracket[3] == ")" then table.insert(parens, bracket) end
            if bracket[3] == "{" or bracket[3] == "}" then table.insert(braces, bracket) end

            from = at + 1
        end
    end

    cache[buf] = { tick = tick, mixed = pair_up(mixed), parens = unclosed(parens), braces = unclosed(braces) }
    return cache[buf]
end

-- index of the last bracket before (row, col), including one exactly there if inclusive
local function last_before(brackets, row, col, inclusive)
    local lo, hi = 1, #brackets
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local bracket = brackets[mid]
        if bracket[1] < row or (bracket[1] == row and (bracket[2] < col or (inclusive and bracket[2] == col))) then
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    return hi
end

-- the open bracket of the innermost pair the cursor is in or on
local function innermost(set, row, col)
    local last = last_before(set.brackets, row, col, true)
    if last == 0 then return nil end

    local bracket = set.brackets[last]
    local on_close = bracket[1] == row and bracket[2] == col and not closer[bracket[3]]
    if on_close and set.match[last] then return set.match[last] end
    return set.after[last]
end

-- The pair `ib` (or `iB`) acts on, as indices of its open and close bracket.
local function target(buf, set, open_char, row, col)
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    if open_char == "{" and line:sub(1, col + 1):match("^%s*$") then
        local first = line:find("%S")
        if first then
            col = first - 1
        else
            row, col = row + 1, 0
            line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
        end
    end
    if line:sub(col + 1, col + 1) == open_char then col = col + 1 end

    -- the nearest unclosed open before the cursor, else the next open ahead
    -- that is not swallowed by a close in between
    local brackets = set.brackets
    local last = last_before(brackets, row, col, false)
    local open = set.top[last]
    if not open then
        local depth = 0
        for i = last_before(brackets, row, col, true) + 1, #brackets do
            if not closer[brackets[i][3]] then
                depth = depth + 1
            elseif depth == 0 then
                open = i
                break
            else
                depth = depth - 1
            end
        end
    end
    if not open then return nil end

    -- its close is found the way % does it, which steps over quoted brackets
    -- unless they sit in the same quotes as the open
    local first = brackets[open]
    local depth = 0
    for i = open + 1, #brackets do
        local bracket = brackets[i]
        if not bracket[5] or (bracket[1] == first[1] and bracket[5] == first[5]) then
            if closer[bracket[3]] then
                depth = depth + 1
            elseif depth == 0 then
                return open, i
            else
                depth = depth - 1
            end
        end
    end
end

local function update()
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    if vim.bo[buf].buftype ~= "" then return end

    local idx = index(buf)
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row, col = cursor[1] - 1, cursor[2]

    local paint = function(set, open, close, group, priority)
        if not open then return end
        for _, bracket in ipairs({ set.brackets[open], set.brackets[close] }) do
            vim.api.nvim_buf_set_extmark(buf, ns, bracket[1], bracket[2], {
                end_col = bracket[2] + 1,
                hl_group = group,
                priority = priority,
            })
        end
    end

    local mixed = idx.mixed
    local inner = innermost(mixed, row, col)
    local parent = inner and mixed.parent[inner]
    paint(mixed, parent, parent and mixed.match[parent], "ScopeParent", 200)

    local open, close = target(buf, idx.parens, "(", row, col)
    paint(idx.parens, open, close, "ScopeParen", 201)
    open, close = target(buf, idx.braces, "{", row, col)
    paint(idx.braces, open, close, "ScopeBrace", 201)
end

function M.setup()
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "TextChanged", "TextChangedI", "BufEnter" }, {
        callback = update,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        callback = function(ev) cache[ev.buf] = nil end,
    })
end

return M
