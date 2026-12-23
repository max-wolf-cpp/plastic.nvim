local config = require("plastic.config")
local M = {}

local field = "\31"
local marker = "CHANGESET" .. field

local function arguments(items)
    local args = {
        config.options.cm_path,
        "checkin",
        "--machinereadable",
        "--fieldseparator=" .. field,
        "--commentsfile=-",
    }

    local flags = {}

    for _, item in ipairs(items) do
        flags.private = flags.private or item.flags.PR
        flags.local_moves_or_deletes = flags.local_moves_or_deletes or item.flags.LM or item.flags.LD
        flags.changed = flags.changed or (item.flags.CH and not item.flags.CO)
        flags.symlink = flags.symlink or item.item_type == "symlink"
    end

    if flags.private then
        table.insert(args, "--private")
    end

    -- Limit --all to moves and deletions that have not been recorded yet.
    if flags.local_moves_or_deletes then
        table.insert(args, "--all")
    elseif flags.changed then
        table.insert(args, "--applychanged")
    end

    if flags.symlink then
        table.insert(args, "--symlink")
    end

    -- On Windows cm can misread non-ASCII paths on stdin. Pass each path
    -- in argv and reserve stdin for the UTF-8 comment. Moves use the destination.
    for _, item in ipairs(items) do
        table.insert(args, "./" .. item.path)
    end

    return args
end

local function add_parents(directories)
    local args

    -- Passing a directory to checkin would recursively include other files.
    -- Add only the reviewed private parents, without recursing into them.
    for _, directory in ipairs(directories) do
        if directory.flags.PR then
            args = args or { config.options.cm_path, "add", "--noinfo" }
            table.insert(args, "./" .. directory.path)
        end
    end

    return args
end

local function changeset(output)
    local id

    for line in output:gmatch("[^\r\n]+") do
        if line:sub(1, #marker) == marker then
            local number = line:match("^" .. marker .. "cs:(%d+)@.+$")

            if id or not number then
                return nil
            end

            id = tonumber(number)
        end
    end

    return id
end

local function failure(command, result)
    local message = vim.trim(result.stderr or "")

    if message ~= "" then
        return message
    end

    -- Dependency errors can arrive on stdout before the first CI_START.
    for line in (result.stdout or ""):gmatch("[^\r\n]+") do
        if line ~= "CI_START" and not line:find(field, 1, true) then
            return line
        end
    end

    return ("cm %s exited with code %d."):format(command, result.code)
end

local function complete(result, done)
    local output = result.stdout or ""

    if result.code == 124 or result.signal ~= 0 then
        return done(nil, nil)
    end

    if result.code == 0 then
        return done(nil, changeset(output))
    end

    if output:find(marker, 1, true) then
        return done(nil, nil)
    end

    -- cm can convert private files to added items before rejecting a checkin.
    done(failure("checkin", result), nil, true)
end

function M.run(request, done, after_add)
    -- An empty path list would check in the whole workspace.
    if not request.items[1] then
        return done("Select at least one file for checkin.")
    end

    local args = arguments(request.items)
    local options = { cwd = request.workspace.root, stdin = request.comment, text = true }
    local add = add_parents(request.directories)

    local function checkin()
        local ok, err = pcall(vim.system, args, options, function(result)
            complete(result, done)
        end)

        if not ok then
            done("Could not start cm checkin. " .. tostring(err), nil, add ~= nil)
        end
    end

    if not add then
        return checkin()
    end

    local function added(result)
        if result.code ~= 0 or result.signal ~= 0 then
            return done(failure("add", result), nil, true)
        end

        local ok, err = pcall(after_add)

        if not ok then
            return done("Could not recheck the selection. " .. tostring(err), nil, true)
        end

        if err then
            return done(err, nil, true)
        end

        checkin()
    end

    local ok, err = pcall(vim.system, add, { cwd = options.cwd, text = true }, vim.schedule_wrap(added))

    if not ok then
        done("Could not start cm add. " .. tostring(err))
    end
end

return M
