vim.g.mapleader = " "
vim.g.maplocalleader = " "

local o = vim.opt
o.number = true
o.relativenumber = true
o.signcolumn = "yes"
o.cursorline = true
o.scrolloff = 8
o.wrap = false

o.expandtab = true
o.shiftwidth = 4
o.tabstop = 4
o.smartindent = true

o.ignorecase = true
o.smartcase = true

o.splitright = true
o.splitbelow = true

o.undofile = true
o.swapfile = false
o.clipboard = "unnamedplus"
o.updatetime = 250
o.shortmess:append("I")

vim.cmd.colorscheme("cp-monochrome")

if vim.g.neovide then
    vim.g.neovide_cursor_animation_length = 0.03
    vim.g.neovide_cursor_short_animation_length = 0.03
    vim.g.neovide_cursor_trail_size = 0.2
    vim.g.neovide_scroll_animation_length = 0.0
end

local map = vim.keymap.set
local autocmd = vim.api.nvim_create_autocmd

map("n", "<Esc>", "<cmd>nohlsearch<CR>")
map("n", "<C-h>", "<C-w>h")
map("n", "<C-j>", "<C-w>j")
map("n", "<C-k>", "<C-w>k")
map("n", "<C-l>", "<C-w>l")

-- file view, replaces netrw
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
require("files").setup()

-- bracket scope marks, replaces matchparen
vim.g.loaded_matchparen = 1
require("scope").setup()
require("colorlit").setup()

-- lsp
-- The compile database of the project, wherever its build directory is. The
-- project root wins, then build/, then the most recently written one.
local function compile_commands_dir(root)
    local found = vim.fn.glob(root .. "/compile_commands.json", true, true)
    vim.list_extend(found, vim.fn.glob(root .. "/build/compile_commands.json", true, true))
    local rest = vim.fn.glob(root .. "/*/compile_commands.json", true, true)
    table.sort(rest, function(x, y) return vim.fn.getftime(x) > vim.fn.getftime(y) end)
    vim.list_extend(found, rest)
    return found[1] and vim.fs.dirname(found[1])
end

-- A project built with the reflection fork (it carries cmake/toolchain-reflection.cmake) needs that fork's clangd:
-- the system one rejects -freflection-latest and cannot find the fork's libc++.
local function clangd_binary(root)
    local fork = vim.fn.expand("~/tools/clang-p2996/install/bin/clangd")
    local uses_fork = root and vim.uv.fs_stat(root .. "/cmake/toolchain-reflection.cmake")
    if uses_fork and vim.fn.executable(fork) == 1 then return fork end
    return "clangd"
end

vim.lsp.config("clangd", {
    cmd = function(dispatchers, config)
        local root = (config and config.root_dir) or vim.fn.getcwd()
        local cmd = { clangd_binary(root), "--background-index", "--clang-tidy", "--header-insertion=never" }
        return vim.lsp.rpc.start(cmd, dispatchers, { cwd = root })
    end,
    filetypes = { "c", "cpp" },
    root_markers = { ".git", { "compile_commands.json", "compile_flags.txt", ".clangd" }, "CMakeLists.txt" },
    before_init = function(params, config)
        local root = config.root_dir or vim.fn.getcwd()
        -- used for files the database does not cover, and for projects without one
        local fallback = { "-std=c++23", "-Wall", "-Wextra" }
        for _, dir in ipairs({ "include", "src" }) do
            if vim.fn.isdirectory(root .. "/" .. dir) == 1 then table.insert(fallback, "-I" .. root .. "/" .. dir) end
        end
        params.initializationOptions = {
            compilationDatabasePath = compile_commands_dir(root),
            fallbackFlags = fallback,
        }
    end,
})
vim.lsp.enable("clangd")

o.completeopt = "menuone,noselect,popup"
vim.diagnostic.config({ virtual_text = true })

autocmd("LspAttach", {
    callback = function(ev)
        local client = assert(vim.lsp.get_client_by_id(ev.data.client_id))
        if client:supports_method("textDocument/completion") then
            -- autotrigger only fires on the server's trigger characters, so make every
            -- printable character one and the menu follows normal typing too
            local chars = {}
            for i = 33, 126 do table.insert(chars, string.char(i)) end
            client.server_capabilities.completionProvider.triggerCharacters = chars
            vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
        end
        map("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf })
        map("n", "K", require("cppref").hover, { buffer = ev.buf })
        if client:supports_method("textDocument/formatting") then
            -- format on save through the language server, so the project's .clang-format decides
            autocmd("BufWritePre", {
                group = vim.api.nvim_create_augroup("format_on_save_" .. ev.buf, { clear = true }),
                buffer = ev.buf,
                callback = function()
                    if vim.b[ev.buf].no_format or vim.g.no_format then return end
                    vim.lsp.buf.format({ bufnr = ev.buf, id = client.id, timeout_ms = 2000 })
                end,
            })
        end
    end,
})

require("cppref").setup()

-- Enter and Tab take the selected completion entry, or the first one
local accept = function(key)
    return function()
        if vim.fn.pumvisible() == 0 then return key end
        return vim.fn.complete_info({ "selected" }).selected == -1 and "<C-n><C-y>" or "<C-y>"
    end
end
map("i", "<CR>", accept("<CR>"), { expr = true })
map("i", "<Tab>", accept("<Tab>"), { expr = true })

vim.api.nvim_create_user_command("AddIncludes", function() require("includes").add() end, {})
map("n", "<leader>i", "<cmd>AddIncludes<CR>")

-- finding
function _G.find_files(arg)
    local files = vim.fn.systemlist({ "rg", "--files", "--hidden", "--glob", "!.git" })
    if arg == "" then return files end
    return vim.fn.matchfuzzy(files, arg)
end
o.findfunc = "v:lua.find_files"
o.grepprg = "rg --vimgrep --smart-case --hidden --glob !.git"

autocmd("QuickFixCmdPost", { pattern = "grep", command = "cwindow" })

map("n", "<leader>f", ":find ")
map("n", "<leader>g", ":silent grep! ")
map("n", "<leader>b", ":buffer ")
map("n", "]q", "<cmd>cnext<CR>")
map("n", "[q", "<cmd>cprev<CR>")

-- treesitter, for every filetype that has a parser (scripts/install_parsers.sh)
autocmd("FileType", {
    callback = function(ev) pcall(vim.treesitter.start, ev.buf) end,
})

-- terminal
local term_buf = -1
local function toggle_terminal()
    local win = vim.fn.bufwinid(term_buf)
    if win ~= -1 then
        vim.api.nvim_win_close(win, false)
        return
    end
    vim.cmd("botright 15split")
    if vim.api.nvim_buf_is_valid(term_buf) then
        vim.api.nvim_win_set_buf(0, term_buf)
    else
        vim.cmd.terminal()
        term_buf = vim.api.nvim_get_current_buf()
    end
    vim.cmd.startinsert()
end

autocmd("TermOpen", {
    callback = function()
        vim.opt_local.number = false
        vim.opt_local.relativenumber = false
        vim.opt_local.signcolumn = "no"
    end,
})

map({ "n", "t" }, "<C-t>", toggle_terminal)
map("t", "<Esc><Esc>", "<C-\\><C-n>")
map("t", "<C-h>", "<C-\\><C-n><C-w>h")
map("t", "<C-j>", "<C-\\><C-n><C-w>j")
map("t", "<C-k>", "<C-\\><C-n><C-w>k")
map("t", "<C-l>", "<C-\\><C-n><C-w>l")

-- debugger
local dbg = require("dbg")
map("n", "<leader>dr", dbg.start)
map("n", "<leader>dq", dbg.stop)
map("n", "<leader>db", dbg.toggle_breakpoint)
map("n", "<leader>dc", function() dbg.send({ cmd = "continue" }) end)
map("n", "<leader>dn", function() dbg.send({ cmd = "next" }) end)
map("n", "<leader>di", function() dbg.send({ cmd = "step_in" }) end)
map("n", "<leader>do", function() dbg.send({ cmd = "step_out" }) end)
