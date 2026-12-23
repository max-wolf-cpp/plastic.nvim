local api = vim.api
local discovery = require("plastic.workspace.discovery")
local pending = require("plastic.pending")
local M = {}

local buffers = {}
local workspaces = {}
local windows = vim.fn.has("win32") == 1
local initialized = false

local function notify(state)
    vim.cmd.redrawstatus()

    if state.on_update then
        state.on_update()
    end
end

local function lookup(path)
    local root = discovery.root(path)

    if not root then
        return nil
    end

    local key = windows and root:lower() or root

    local state = workspaces[key]

    if state and (state.request or state.checkin) then
        return state
    end

    local local_info = discovery.read(root)

    if not state then
        state = { info = local_info, local_info = local_info }
        workspaces[key] = state
    elseif not vim.deep_equal(state.local_info, local_info) then
        -- External switches invalidate the old workspace's file selection.
        state.local_info = local_info
        state.info = local_info
        state.items = nil
        state.counts = nil
        state.error = nil
        notify(state)
    end

    return state
end

function M.get(buf)
    local binding = buffers[buf and buf ~= 0 and buf or api.nvim_get_current_buf()]
    return binding and binding.state
end

function M.bind(buf, state)
    buffers[buf] = { state = state, pinned = true }
end

local function attach(buf, force)
    local binding = buffers[buf]

    if binding and binding.pinned then
        return binding.state
    end

    if vim.bo[buf].buftype ~= "" then
        buffers[buf] = nil
        return nil
    end

    local path = api.nvim_buf_get_name(buf)

    if path == "" and binding and binding.cwd == vim.fn.getcwd() then
        return binding.state
    end

    if path == "" or path:match("^%a[%w+.-]*://") then
        buffers[buf] = nil
        return nil
    end

    if not force and binding and binding.path == path then
        return binding.state
    end

    local state = lookup(path)
    buffers[buf] = { path = path, state = state }

    return state
end

function M.setup()
    if not initialized then
        local group = api.nvim_create_augroup("PlasticWorkspace", { clear = true })

        api.nvim_create_autocmd({ "BufEnter", "BufFilePost" }, {
            group = group,
            callback = function(event)
                attach(event.buf)
            end,
        })

        api.nvim_create_autocmd("BufWipeout", {
            group = group,
            callback = function(event)
                buffers[event.buf] = nil
            end,
        })

        api.nvim_create_autocmd("DirChanged", {
            group = group,
            callback = function()
                for buf, binding in pairs(buffers) do
                    if binding.cwd then
                        buffers[buf] = nil
                    end
                end
            end,
        })

        initialized = true
    end

    attach(api.nvim_get_current_buf())
end

function M.current()
    local buf = api.nvim_get_current_buf()

    if vim.bo[buf].buftype == "" and api.nvim_buf_get_name(buf) == "" then
        local cwd = vim.fn.getcwd()
        local state = lookup(cwd)
        buffers[buf] = { cwd = cwd, state = state }

        return state
    end

    return attach(buf, true)
end

function M.discover(path)
    if path then
        return lookup(path)
    end

    return M.current()
end

function M.metadata(state)
    if not state then
        return nil
    end

    local info = vim.deepcopy(state.info)
    info.loading = state.request ~= nil
    info.checking_in = state.checkin ~= nil
    info.error = state.error
    info.stale = state.error ~= nil and state.items ~= nil
    return info
end

local function finish(state, request, snapshot, err)
    if state.request ~= request then
        return
    end

    state.request = nil
    state.preview = nil
    state.error = err

    if snapshot then
        state.local_info = request.info
        state.tree_version = discovery.tree_version(snapshot.info.root)
        state.info = snapshot.info
        state.items = snapshot.items
        state.counts = pending.count(snapshot.items)
    end

    notify(state)

    for _, callback in ipairs(request.callbacks) do
        local result = M.metadata(state)

        vim.schedule(function()
            callback(err, result)
        end)
    end
end

function M.refresh(state, callback)
    if state.checkin then
        if callback then
            vim.schedule(function()
                callback("A checkin is already in progress.", M.metadata(state))
            end)
        end

        return
    end

    if state.request then
        if callback then
            table.insert(state.request.callbacks, callback)
        end

        return
    end

    local info = discovery.read(state.info.root)
    local request = { callbacks = { callback }, info = info }
    state.request = request
    state.error = nil

    local function header(preview)
        if state.request == request and not state.items then
            state.preview = preview
            notify(state)
        end
    end

    local function complete(snapshot, err)
        if state.request ~= request then
            return
        end

        -- External clients can switch the selector while cm scans the tree.
        if snapshot and not vim.deep_equal(info, discovery.read(info.root)) then
            snapshot = nil
            err = "Workspace changed during refresh. Refresh again."
        end

        finish(state, request, snapshot, err)
    end

    request.cancel = require("plastic.cm").refresh(info, header, complete)
    notify(state)
end

function M.cancel(state)
    local request = state and state.request

    if request then
        request.cancel()
        finish(state, request, nil, "Refresh cancelled")
    end
end

return M
