-- Client side of the debugger. The debugger is a separate process, started from
-- vim.g.dbg_cmd (a list), speaking one JSON object per line over stdio.
--
-- nvim -> debugger
--   {"cmd":"break","file":"/abs/path","line":12,"enabled":true}
--   {"cmd":"continue"} {"cmd":"next"} {"cmd":"step_in"} {"cmd":"step_out"}
-- debugger -> nvim
--   {"event":"stopped","file":"/abs/path","line":12}
--   {"event":"running"}
--   {"event":"exited","code":0}

local M = {}

local ns = vim.api.nvim_create_namespace("dbg")
local job = nil
local breakpoints = {} -- [file][line] = extmark id
local stopped = nil -- { buf, id }

local function clear_stopped()
    if not stopped then return end
    if vim.api.nvim_buf_is_valid(stopped.buf) then
        vim.api.nvim_buf_del_extmark(stopped.buf, ns, stopped.id)
    end
    stopped = nil
end

local function on_event(msg)
    if msg.event == "stopped" then
        clear_stopped()
        vim.cmd.edit(vim.fn.fnameescape(msg.file))
        vim.api.nvim_win_set_cursor(0, { msg.line, 0 })
        local buf = vim.api.nvim_get_current_buf()
        local id = vim.api.nvim_buf_set_extmark(buf, ns, msg.line - 1, 0, {
            sign_text = "=>",
            sign_hl_group = "DbgStopped",
            line_hl_group = "DbgStoppedLine",
            priority = 20,
        })
        stopped = { buf = buf, id = id }
    elseif msg.event == "running" then
        clear_stopped()
    elseif msg.event == "exited" then
        clear_stopped()
        vim.notify("dbg: exited with code " .. tostring(msg.code))
    end
end

function M.send(msg)
    if not job then
        vim.notify("dbg: not running", vim.log.levels.WARN)
        return
    end
    vim.fn.chansend(job, vim.json.encode(msg) .. "\n")
end

function M.start()
    if job then return end
    local cmd = vim.g.dbg_cmd
    if not cmd then
        vim.notify("dbg: set vim.g.dbg_cmd first", vim.log.levels.ERROR)
        return
    end

    local partial = ""
    job = vim.fn.jobstart(cmd, {
        on_stdout = function(_, data)
            -- data is split on newlines, the last element is an unfinished line
            data[1] = partial .. data[1]
            partial = table.remove(data)
            for _, line in ipairs(data) do
                local ok, msg = pcall(vim.json.decode, line)
                if ok and type(msg) == "table" then on_event(msg) end
            end
        end,
        on_exit = function()
            job = nil
            clear_stopped()
        end,
    })

    for file, lines in pairs(breakpoints) do
        for line in pairs(lines) do
            M.send({ cmd = "break", file = file, line = line, enabled = true })
        end
    end
end

function M.stop()
    if job then vim.fn.jobstop(job) end
end

function M.toggle_breakpoint()
    local buf = vim.api.nvim_get_current_buf()
    local file = vim.api.nvim_buf_get_name(buf)
    local line = vim.api.nvim_win_get_cursor(0)[1]
    breakpoints[file] = breakpoints[file] or {}

    local id = breakpoints[file][line]
    if id then
        vim.api.nvim_buf_del_extmark(buf, ns, id)
        breakpoints[file][line] = nil
    else
        breakpoints[file][line] = vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
            sign_text = "●",
            sign_hl_group = "DbgBreakpoint",
            priority = 10,
        })
    end
    if job then M.send({ cmd = "break", file = file, line = line, enabled = id == nil }) end
end

return M
