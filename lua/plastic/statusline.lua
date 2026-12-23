local workspace = require("plastic.workspace")
local M = {}

function M.render(opts, buf)
    local state = workspace.get(buf)

    if not state then
        return ""
    end

    opts = opts or {}

    local info = state.info
    local parts = {}

    if opts.workspace ~= false and info.name then
        table.insert(parts, info.name)
    end

    if opts.branch ~= false and info.selector then
        local selector = info.selector
        local label = selector.name

        if selector.kind ~= "branch" then
            label = selector.kind .. " " .. label
        elseif opts.icons_enabled then
            label = " " .. label
        end

        table.insert(parts, label)
    end

    if opts.changes and state.counts then
        local counts = state.counts
        local changes = ("+%d ~%d -%d ?%d"):format(counts.added, counts.changed, counts.deleted, counts.private)
        table.insert(parts, changes)
    end

    return table.concat(parts, "  ")
end

return M
