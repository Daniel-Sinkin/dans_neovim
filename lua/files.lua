-- Directory view. A buffer whose name is a directory lists its entries, one per line.

local M = {}

local focus = nil -- entry name the next render puts the cursor on

local function dir_of(buf)
    local dir = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p")
    if dir:sub(-1) ~= "/" then dir = dir .. "/" end
    return dir
end

local function render(buf)
    local dir = dir_of(buf)
    local entries = {}
    for name, type in vim.fs.dir(dir) do
        local is_dir = type == "directory" or (type == "link" and vim.fn.isdirectory(dir .. name) == 1)
        table.insert(entries, { name = name, is_dir = is_dir })
    end
    table.sort(entries, function(a, b)
        if a.is_dir ~= b.is_dir then return a.is_dir end
        return a.name < b.name
    end)

    local lines = {}
    local row = vim.api.nvim_win_get_cursor(0)[1]
    for i, entry in ipairs(entries) do
        lines[i] = entry.is_dir and entry.name .. "/" or entry.name
        if entry.name == focus then row = i end
    end
    focus = nil

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_win_set_cursor(0, { math.max(1, math.min(row, #lines)), 0 })
end

local function entry_under_cursor()
    local line = vim.api.nvim_get_current_line()
    if line == "" then return nil end
    return (line:gsub("/$", ""))
end

-- One-line float holding `text`. <CR> confirms, <Esc> or q in normal mode cancels.
local function input(title, text, col, insert, on_confirm)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { text })
    local win = vim.api.nvim_open_win(buf, true, {
        relative = "cursor",
        row = 1,
        col = 0,
        width = math.min(math.max(#text + 20, 50), vim.o.columns - 4),
        height = 1,
        style = "minimal",
        border = "single",
        title = " " .. title .. " ",
    })

    local function close()
        vim.cmd.stopinsert()
        pcall(vim.api.nvim_win_close, win, true)
    end
    local function confirm()
        local value = vim.api.nvim_get_current_line()
        close()
        on_confirm(value)
    end

    vim.keymap.set({ "n", "i" }, "<CR>", confirm, { buffer = buf })
    vim.keymap.set("n", "<Esc>", close, { buffer = buf })
    vim.keymap.set("n", "q", close, { buffer = buf })
    vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })

    if insert then
        vim.cmd("startinsert!")
    else
        vim.api.nvim_win_set_cursor(win, { 1, col })
    end
end

local function open_entry()
    local name = entry_under_cursor()
    if name then vim.cmd.edit(vim.fn.fnameescape(dir_of(0) .. name)) end
end

local function up()
    local dir = dir_of(0)
    focus = vim.fn.fnamemodify(dir, ":h:t")
    vim.cmd.edit(vim.fn.fnameescape(vim.fn.fnamemodify(dir, ":h:h")))
end

local function rename()
    local name = entry_under_cursor()
    if not name then return end
    local buf = vim.api.nvim_get_current_buf()
    local dir = dir_of(buf)
    local old = dir .. name

    input("rename", old, #dir, false, function(value)
        local new = vim.fn.fnamemodify(value, ":p"):gsub("/$", "")
        if new == "" or new == old then return end
        if vim.uv.fs_lstat(new) then
            vim.notify("files: " .. new .. " already exists", vim.log.levels.ERROR)
            return
        end
        vim.fn.mkdir(vim.fn.fnamemodify(new, ":h"), "p")
        if vim.fn.rename(old, new) ~= 0 then
            vim.notify("files: rename failed", vim.log.levels.ERROR)
            return
        end

        -- open buffers of the renamed file, or of files below a renamed directory, follow it
        for _, other in ipairs(vim.api.nvim_list_bufs()) do
            local other_name = vim.api.nvim_buf_get_name(other)
            if other ~= buf and (other_name == old or vim.startswith(other_name, old .. "/")) then
                vim.api.nvim_buf_set_name(other, new .. other_name:sub(#old + 1))
                -- set_name leaves an unlisted buffer behind under the old name
                for _, stale in ipairs(vim.api.nvim_list_bufs()) do
                    if stale ~= other and vim.api.nvim_buf_get_name(stale) == other_name then
                        vim.api.nvim_buf_delete(stale, { force = true })
                    end
                end
                if not vim.bo[other].modified then
                    vim.api.nvim_buf_call(other, function() vim.cmd("silent! edit!") end)
                end
            end
        end

        focus = vim.fn.fnamemodify(new, ":t")
        render(buf)
    end)
end

local function delete()
    local name = entry_under_cursor()
    if not name then return end
    local buf = vim.api.nvim_get_current_buf()
    local path = dir_of(buf) .. name
    local is_dir = vim.fn.isdirectory(path) == 1 and vim.uv.fs_lstat(path).type ~= "link"

    local question = is_dir and "Delete %s/ and everything in it?" or "Delete %s?"
    if vim.fn.confirm(question:format(name), "&Yes\n&No", 2) ~= 1 then return end
    if vim.fn.delete(path, is_dir and "rf" or "") ~= 0 then
        vim.notify("files: delete failed", vim.log.levels.ERROR)
    end
    render(buf)
end

-- A trailing slash creates a directory, anything else opens a new file.
local function create()
    local buf = vim.api.nvim_get_current_buf()
    local dir = dir_of(buf)

    input("new", dir, #dir, true, function(value)
        local path = vim.fn.fnamemodify(value, ":p")
        if path == dir then return end
        if path:sub(-1) == "/" then
            vim.fn.mkdir(path, "p")
            focus = path:sub(#dir + 1):match("^[^/]+")
            render(buf)
        else
            vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
            vim.cmd.edit(vim.fn.fnameescape(path))
        end
    end)
end

local function init(buf)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "files"
    vim.api.nvim_buf_call(buf, function() vim.cmd([[syntax match Directory "^.*/$"]]) end)

    local map = function(lhs, rhs) vim.keymap.set("n", lhs, rhs, { buffer = buf, nowait = true }) end
    map("<CR>", open_entry)
    map("-", up)
    map("R", rename)
    map("D", delete)
    map("%", create)
end

-- Opens the directory of the current file, with the cursor on that file.
function M.open()
    local name = vim.api.nvim_buf_get_name(0)
    local dir = vim.fn.getcwd()
    if vim.bo.buftype == "" and name ~= "" then
        focus = vim.fn.fnamemodify(name, ":t")
        dir = vim.fn.fnamemodify(name, ":h")
    end
    vim.cmd.edit(vim.fn.fnameescape(dir))
end

function M.setup()
    vim.api.nvim_create_autocmd("BufEnter", {
        callback = function(ev)
            if vim.fn.isdirectory(vim.api.nvim_buf_get_name(ev.buf)) == 0 then return end
            if vim.bo[ev.buf].filetype ~= "files" then init(ev.buf) end
            render(ev.buf)
        end,
    })
    vim.keymap.set("n", "-", M.open)
    vim.api.nvim_create_user_command("Ex", M.open, {})
end

return M
