vim.cmd("highlight clear")
vim.o.termguicolors = true
vim.g.colors_name = "cp-monochrome"

local fg = "#c0c0c0"
local bg = "#1a1a1a"
local dim = "#555555"
local float = "#1e1e1e"
local bar = "#252525"
local cursor_line = "#222222"
local visual = "#333333"
local accent = "#808080"
local err = "#ff5555"

local groups = {
    Normal = { fg = fg, bg = bg },
    NormalNC = { fg = fg, bg = bg },
    NormalFloat = { fg = fg, bg = float },
    FloatBorder = { fg = dim, bg = float },
    CursorLine = { bg = cursor_line },
    CursorLineNr = { fg = fg, bg = cursor_line, bold = true },
    LineNr = { fg = dim },
    Visual = { bg = visual },
    Search = { fg = bg, bg = accent },
    IncSearch = { fg = bg, bg = fg },
    CurSearch = { fg = bg, bg = fg },
    StatusLine = { fg = fg, bg = bar },
    StatusLineNC = { fg = dim, bg = float },
    WinSeparator = { fg = dim },
    Pmenu = { fg = fg, bg = bar },
    PmenuSel = { fg = bg, bg = accent },
    WildMenu = { fg = bg, bg = accent },
    QuickFixLine = { bg = visual },
    ScopeParen = { fg = "#e0af68", bold = true },
    ScopeBrace = { fg = "#ff9e64", bold = true },
    ScopeParent = { fg = "#0db9d7" },
    NonText = { fg = dim },
    SpecialKey = { fg = dim },
    Directory = { fg = fg, bold = true },
    Title = { fg = fg, bold = true },
    ModeMsg = { fg = fg, bold = true },
    MoreMsg = { fg = fg },
    Question = { fg = fg },
    WarningMsg = { fg = fg },
    ErrorMsg = { fg = err, bg = bg },
    Error = { fg = err },
    Folded = { fg = dim, bg = float },
    FoldColumn = { fg = dim, bg = bg },
    SignColumn = { fg = dim, bg = bg },
    TabLine = { fg = dim, bg = float },
    TabLineFill = { bg = float },
    TabLineSel = { fg = fg, bg = bg, bold = true },

    DiagnosticError = { fg = dim },
    DiagnosticWarn = { fg = dim },
    DiagnosticInfo = { fg = dim },
    DiagnosticHint = { fg = dim },
    DiagnosticUnderlineError = { undercurl = true, sp = err },
    DiagnosticUnderlineWarn = { undercurl = true, sp = accent },
    DiagnosticUnderlineInfo = { undercurl = true, sp = dim },
    DiagnosticUnderlineHint = { undercurl = true, sp = dim },

    DbgBreakpoint = { fg = err, bg = bg },
    DbgStopped = { fg = fg, bg = bg, bold = true },
    DbgStoppedLine = { bg = visual },
}

-- treesitter and lsp captures link to these by default, so they go mono too
local syntax = {
    "Constant", "String", "Character", "Number", "Boolean", "Float",
    "Identifier", "Function", "Statement", "Conditional", "Repeat", "Label",
    "Operator", "Keyword", "Exception", "PreProc", "Include", "Define",
    "Macro", "PreCondit", "Type", "StorageClass", "Structure", "Typedef",
    "Special", "SpecialChar", "Tag", "Delimiter", "SpecialComment", "Debug",
    "@variable",
}
for _, name in ipairs(syntax) do
    groups[name] = { fg = fg }
end
groups.Comment = { fg = dim, italic = true }

-- ansi palette for :terminal, 0-7 normal and 8-15 bright
local bright = "#e0e0e0"
for i = 0, 15 do
    vim.g["terminal_color_" .. i] = i < 8 and fg or bright
end
vim.g.terminal_color_0 = dim
vim.g.terminal_color_8 = dim

for name, opts in pairs(groups) do
    vim.api.nvim_set_hl(0, name, opts)
end
