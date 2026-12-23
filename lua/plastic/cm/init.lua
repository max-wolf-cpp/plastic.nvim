local config = require("plastic.config")
local protocol = require("plastic.cm.protocol")
local M = {}

local running = 0
local queue = {}
local limit = 2

local function start(job, done)
    local decoder = protocol.new(job.info, vim.schedule_wrap(job.header))
    local stream_error

    local function stdout(err, chunk)
        if err then
            stream_error = err
        elseif chunk and not job.cancelled and not stream_error then
            local ok, message = pcall(decoder.feed, decoder, chunk)

            if not ok then
                stream_error = tostring(message)
            end
        end
    end

    local function finish(result)
        if job.cancelled then
            done(nil, "Refresh cancelled")
        elseif result.code == 124 then
            done(nil, "cm status timed out")
        elseif result.code ~= 0 or result.signal ~= 0 or stream_error then
            local message = stream_error or vim.trim(result.stderr or "")
            done(nil, message ~= "" and message or ("cm exited with code " .. result.code))
        else
            local snapshot, err = decoder:finish()

            if err and result.stderr and result.stderr ~= "" then
                err = err .. " " .. vim.trim(result.stderr)
            end

            done(snapshot, err)
        end
    end

    local args = { job.executable, "shell", "--encoding=utf-8" }
    local options = {
        cwd = job.info.root,
        stdin = decoder.stdin,
        stdout = stdout,
        timeout = 120000,
    }

    local ok, process = pcall(vim.system, args, options, vim.schedule_wrap(finish))

    if ok then
        job.process = process
    else
        vim.schedule(function()
            done(nil, "Could not start cm. " .. tostring(process))
        end)
    end
end

local function drain()
    while running < limit and #queue > 0 do
        local job = table.remove(queue, 1)

        if not job.cancelled then
            running = running + 1

            start(job, function(snapshot, err)
                running = running - 1
                drain()
                job.done(snapshot, err)
            end)
        end
    end
end

function M.refresh(info, header, done)
    local job = { info = info, header = header, done = done, executable = config.options.cm_path }
    table.insert(queue, job)
    drain()

    return function()
        job.cancelled = true

        if job.process then
            pcall(job.process.kill, job.process, 15)
        end
    end
end

M.checkin = require("plastic.cm.checkin").run

return M
