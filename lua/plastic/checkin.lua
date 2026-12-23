local api = vim.api
local discovery = require("plastic.workspace.discovery")
local workspace = require("plastic.workspace")
local M = {}

local windows = vim.fn.has("win32") == 1

local function readiness(state)
    if state.checkin then
        return "A checkin is already in progress."
    end

    if state.request then
        return "Wait for the workspace refresh to finish."
    end

    if state.error or not state.items then
        return "Refresh Pending Changes before preparing a checkin."
    end

    local root = state.info.root

    if
        not vim.deep_equal(state.local_info, discovery.read(root))
        or not vim.deep_equal(state.tree_version, discovery.tree_version(root))
    then
        return "The workspace changed. Refresh Pending Changes."
    end
end

local function path_key(path)
    return windows and vim.fn.tolower(path) or path
end

local function literal_path(path)
    local wrapped = "/" .. path .. "/"

    return not path:find("[\\*?%z\r\n]")
        and not path:match("^%a:")
        and not wrapped:find("//", 1, true)
        and not wrapped:find("/./", 1, true)
        and not wrapped:find("/../", 1, true)
end

local function required_directories(items, snapshot)
    local ancestors = {}

    for _, item in ipairs(items) do
        local parent = item.path:match("^(.+)/")

        while parent and not ancestors[parent] do
            ancestors[parent] = true
            parent = parent:match("^(.+)/")
        end
    end

    local directories = {}

    for _, item in ipairs(snapshot) do
        if item.item_type == "directory" and ancestors[item.path] and (item.flags.PR or item.flags.AD) then
            table.insert(directories, item)
        end
    end

    -- cm add needs each parent before its children.
    table.sort(directories, function(a, b)
        return a.path < b.path
    end)

    return directories
end

local function selected_paths(root, items, snapshot)
    local paths = {}
    local owners = {}

    for _, item in ipairs(items) do
        for _, path in ipairs({ item.path, item.old_path }) do
            if not literal_path(path) then
                return nil, "Cannot check in this path literally: " .. vim.fn.strtrans(path)
            end

            owners[path_key(path)] = item
            paths[path_key(vim.fs.joinpath(root, path))] = path
        end
    end

    -- cm addresses files by path, even when status shows two different
    -- records there (for example a deletion and a private replacement).
    for _, item in ipairs(snapshot) do
        for _, path in ipairs({ item.path, item.old_path }) do
            local owner = owners[path_key(path)]

            if owner and owner ~= item then
                return nil, "Multiple pending changes share " .. path .. ". Resolve them in Plastic and refresh."
            end
        end
    end

    return paths
end

local function unsaved_error(paths)
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
            local name = api.nvim_buf_get_name(buf)
            local path = name ~= "" and paths[path_key(vim.fs.normalize(name, { expand_env = false }))]

            if path then
                return "Unsaved changes in " .. path .. ". Save the buffer and refresh."
            end
        end
    end
end

local function file_versions(paths)
    local unsaved = unsaved_error(paths)

    if unsaved then
        return nil, unsaved
    end

    local versions = {}

    for path in pairs(paths) do
        local stat, _, code = vim.uv.fs_lstat(path)

        if stat then
            versions[path] = { type = stat.type, size = stat.size, mtime = stat.mtime, ino = stat.ino }
        elseif code == "ENOENT" or code == "ENOTDIR" then
            -- Deleted files and the source of a move may already be absent.
            versions[path] = false
        else
            return nil, "Cannot inspect " .. paths[path] .. "."
        end
    end

    return versions
end

local function check_file_types(root, items, versions)
    for _, item in ipairs(items) do
        local version = versions[path_key(vim.fs.joinpath(root, item.path))]
        local expected = item.item_type == "symlink" and "link" or item.item_type

        -- cm checks in directories recursively. A directory that replaced
        -- a file since the last refresh must never reach the command line.
        if version and version.type ~= expected then
            return "File type changed for " .. item.path .. ". Refresh Pending Changes."
        end

        local missing = not version

        if missing ~= (item.section == "deleted") then
            return "File presence changed for " .. item.path .. ". Refresh Pending Changes."
        end
    end
end

function M.prepare(state, selection)
    local err = readiness(state)

    if err then
        return nil, err
    end

    if not next(selection) then
        return nil, "Select at least one file for checkin."
    end

    local items = {}

    for _, item in ipairs(state.items) do
        if selection[item.id] and item.selectable then
            table.insert(items, item)
        end
    end

    if #items ~= vim.tbl_count(selection) then
        return nil, "The selection is out of date. Refresh Pending Changes."
    end

    local directories = required_directories(items, state.items)
    local reviewed = vim.list_extend(vim.list_slice(items), directories)
    local paths, path_error = selected_paths(state.info.root, reviewed, state.items)

    if not paths then
        return nil, path_error
    end

    local versions, failure = file_versions(paths)

    if not versions then
        return nil, failure
    end

    local type_error = check_file_types(state.info.root, reviewed, versions)

    if type_error then
        return nil, type_error
    end

    return {
        info = vim.deepcopy(state.info),
        snapshot = state.items,
        selection = vim.deepcopy(selection),
        items = items,
        directories = directories,
        paths = paths,
        versions = versions,
    }
end

local function check_files(plan)
    local versions, failure = file_versions(plan.paths)

    if failure then
        return failure
    end

    if not vim.deep_equal(versions, plan.versions) then
        return "A selected file changed on disk. Refresh Pending Changes."
    end
end

function M.validate(state, plan, selection, comment)
    local err = readiness(state)

    if err then
        return err
    end

    if plan.snapshot ~= state.items or not vim.deep_equal(plan.info, state.info) then
        return "The status has been updated. Reopen the checkin to review the new snapshot."
    end

    if not vim.deep_equal(selection, plan.selection) then
        return "The selection changed. Reopen the checkin to review it."
    end

    if not comment:find("%S") then
        return "Enter a checkin comment."
    end

    return check_files(plan)
end

function M.submit(state, plan, selection, comment, callback)
    local err = M.validate(state, plan, selection, comment)

    if err then
        return nil, err
    end

    local request = {
        workspace = vim.deepcopy(plan.info),
        items = vim.deepcopy(plan.items),
        directories = vim.deepcopy(plan.directories),
        comment = comment,
    }

    state.checkin = request

    local function after_add()
        -- Adding directories changes plastic.wktree. The workspace identity,
        -- selector and reviewed files must still match before the checkin.
        if state.checkin ~= request or not vim.deep_equal(state.local_info, discovery.read(plan.info.root)) then
            return "The workspace changed while adding directories. Checkin stopped."
        end

        return check_files(plan)
    end

    local function finish(failure, changeset, refresh)
        if state.checkin ~= request then
            return
        end

        state.checkin = nil

        if failure then
            callback(failure, nil, refresh)

            if refresh then
                workspace.refresh(state)
            elseif state.on_update then
                state.on_update()
            end
        elseif type(changeset) == "number" and changeset > 0 and changeset % 1 == 0 then
            callback(nil, changeset)
            workspace.refresh(state)
        else
            state.error = "Unknown checkin result. Verify the changeset and refresh before retrying."

            if state.on_update then
                state.on_update()
            end

            callback(state.error)
        end
    end

    local done = vim.schedule_wrap(finish)
    local ok = pcall(require("plastic.cm").checkin, request, done, after_add)

    if not ok then
        -- A transport exception cannot tell us whether the server accepted it.
        done(nil, nil)
    end

    if state.on_update then
        state.on_update()
    end

    return true
end

return M
