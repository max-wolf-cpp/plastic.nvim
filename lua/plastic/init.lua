local config = require("plastic.config")
local workspace = require("plastic.workspace")
local M = {}

function M.setup(opts)
    config.setup(opts)
    workspace.setup()
end

function M.discover(path)
    return workspace.metadata(workspace.discover(path))
end

function M.get_workspace(buf)
    return workspace.metadata(workspace.get(buf))
end

function M.get_branch(buf)
    local state = workspace.get(buf)
    return state and state.info.branch
end

function M.get_changeset(buf)
    local state = workspace.get(buf)
    return state and state.info.changeset
end

function M.get_pending_changes(buf)
    local state = workspace.get(buf)
    return state and state.items and vim.deepcopy(state.items)
end

function M.statusline(opts, buf)
    return require("plastic.statusline").render(opts, buf)
end

local function current()
    workspace.setup()
    return workspace.current()
end

local function show(action)
    local state = current()

    if not state then
        vim.notify("Plastic: no workspace here", vim.log.levels.INFO)
        return
    end

    return require("plastic.ui.status")[action](state)
end

function M.open()
    return show("open")
end

function M.checkin()
    return show("checkin")
end

function M.close()
    local state = workspace.get()

    if state then
        require("plastic.ui.status").close(state)
    end
end

function M.toggle()
    return show("toggle")
end

function M.refresh(callback)
    local state = current()

    if not state then
        local message = "Plastic: no workspace here"

        if callback then
            vim.schedule(function()
                callback(message)
            end)
        else
            vim.notify(message, vim.log.levels.INFO)
        end

        return
    end

    workspace.refresh(state, callback or function(err)
        if err and not state.on_update then
            vim.notify("Plastic: " .. err, vim.log.levels.WARN)
        end
    end)
end

function M.cancel()
    workspace.cancel(workspace.get())
end

return M
