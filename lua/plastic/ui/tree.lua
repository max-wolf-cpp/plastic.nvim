local config = require("plastic.config")
local M = {}

local list_sections = {
    { key = "changed", title = "Changed", highlight = "Changed" },
    { key = "added", title = "Added", highlight = "Added" },
    { key = "deleted", title = "Deleted", highlight = "Deleted" },
    { key = "moved", title = "Moved", highlight = "Moved" },
    { key = "checked_out", title = "Checked-out (unchanged)", highlight = "Muted" },
    { key = "other", title = "Other", highlight = "Muted" },
}

local private_section = { key = "private", title = "Private", highlight = "Private" }

local function group(id, title, highlight, folded)
    return {
        id = id,
        title = title,
        highlight = highlight,
        folded = folded,
        children = {},
        entries = 0,
        total = 0,
        selected = 0,
    }
end

local function append(parent, child)
    table.insert(parent.children, child)
    child.parent = parent

    parent.total = parent.total + child.total
    parent.entries = parent.entries + (child.entries or 1)
    parent.selected = parent.selected + child.selected
end

local function make_section(key, section, items, selection)
    local id = key .. "\0" .. section.key
    local folded = config.options.sections[section.key].folded
    local node = group(id, section.title, section.highlight, folded)

    for _, item in ipairs(items) do
        local selected = item.selectable and selection[item.id]

        append(node, {
            id = "file\0" .. item.id,
            item = item,
            highlight = section.highlight,
            total = item.selectable and 1 or 0,
            selected = selected and 1 or 0,
        })
    end

    return node
end

function M.build(items, selection)
    local lists = {}
    local names = {}
    local private = {}

    for _, item in ipairs(items) do
        local name = item.changelist
        local key = item.section

        if key == "private" then
            if config.options.status.show_private then
                table.insert(private, item)
            end
        else
            if not lists[name] then
                lists[name] = {}
                table.insert(names, name)
            end

            local sections = lists[name]
            sections[key] = sections[key] or {}
            table.insert(sections[key], item)
        end
    end

    table.sort(names, function(a, b)
        if a == "Default" or b == "Default" then
            return a == "Default" and b ~= "Default"
        end

        return a < b
    end)

    local root = group("pending", "Pending Changes", "Title")

    for _, name in ipairs(names) do
        local list = group("list\0" .. name, name, "List")

        for _, section in ipairs(list_sections) do
            local members = lists[name][section.key]

            if members then
                append(list, make_section(list.id, section, members, selection))
            end
        end

        append(root, list)
    end

    if #private > 0 then
        append(root, make_section(root.id, private_section, private, selection))
    end

    return root
end

local function set_selected(node, enabled)
    node.selected = enabled and node.total or 0

    if node.children then
        for _, child in ipairs(node.children) do
            set_selected(child, enabled)
        end
    end
end

function M.clear_selection(root)
    if root then
        set_selected(root, false)
    end
end

function M.toggle(node)
    local before = node.selected
    set_selected(node, before ~= node.total)

    local delta = node.selected - before
    local ancestor = node.parent

    while ancestor do
        ancestor.selected = ancestor.selected + delta
        ancestor = ancestor.parent
    end
end

local function collect(node, selected)
    if not node or node.selected == 0 then
        return
    end

    if node.item then
        selected[node.item.id] = true
        return
    end

    for _, child in ipairs(node.children) do
        collect(child, selected)
    end
end

function M.selection(root)
    local selected = {}
    collect(root, selected)
    return selected
end

function M.folded(node, folds)
    if folds[node.id] ~= nil then
        return folds[node.id]
    end

    return node.folded or false
end

return M
