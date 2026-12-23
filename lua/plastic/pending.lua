local M = {}
local windows = vim.fn.has("win32") == 1

local function category(flags)
    if flags.PR then
        return "private"
    elseif flags.MV or flags.LM then
        return "moved"
    elseif flags.DE or flags.LD then
        return "deleted"
    elseif flags.AD or flags.CP then
        return "added"
    elseif flags.CH or flags.RP then
        return "changed"
    elseif flags.CO then
        return "checked_out"
    end

    return "other"
end

local function relative_old_path(path, root)
    if path == "" then
        return nil
    end

    local prefix = root:gsub("\\", "/"):gsub("/$", "") .. "/"
    local normalized = path:gsub("\\", "/")
    local start = normalized:sub(1, #prefix)

    if start == prefix or (windows and start:lower() == prefix:lower()) then
        return normalized:sub(#prefix + 1)
    end

    return normalized
end

function M.parse(fields, root)
    local status, item_type, file_type, path, old_path, similarity, size, revision, changelist = unpack(fields)

    if #fields ~= 9 or status == "" or item_type == "" or not path:match("^/[^/]") then
        return nil, "Invalid Pending Changes record"
    end

    path = path:sub(2)

    if
        ("/" .. path .. "/"):find("/../", 1, true)
        or path:match("^%a:[/\\]")
        or (windows and path:find("\\", 1, true))
    then
        return nil, "Invalid workspace path"
    end

    local flags = {}

    for flag in status:gmatch("[^+]+") do
        flags[flag] = true
    end

    local section = category(flags)
    local previous = relative_old_path(old_path, root)
    local is_file = item_type == "file" or item_type == "symlink"

    if changelist == "" then
        changelist = "Default"
    end

    -- A deletion and a private replacement can occupy the same path.
    local id = table.concat({ path, status, previous or "", item_type, changelist, revision }, "\31")

    return {
        id = id,
        status = status,
        flags = flags,
        path = path,
        old_path = previous,
        similarity = tonumber(similarity),
        item_type = item_type,
        file_type = file_type,
        size = tonumber(size),
        revision_id = tonumber(revision),
        changelist = changelist,
        section = section,
        selectable = is_file and section ~= "checked_out" and section ~= "other",
    }
end

function M.count(items)
    local counts = { added = 0, changed = 0, deleted = 0, private = 0 }

    for _, item in ipairs(items) do
        if item.selectable then
            local key = item.section

            if key == "moved" and item.flags.CH then
                key = "changed"
            end

            if counts[key] then
                counts[key] = counts[key] + 1
            end
        end
    end

    return counts
end

return M
