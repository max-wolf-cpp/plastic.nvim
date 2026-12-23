local api = vim.api
local config = require("plastic.config")
local tree = require("plastic.ui.tree")
local M = {}

local namespace = api.nvim_create_namespace("plastic.status")
local highlights = {
    Title = "Title",
    List = "Function",
    Added = "Added",
    Changed = "Changed",
    Deleted = "Removed",
    Moved = "Special",
    Muted = "Comment",
    Private = "Identifier",
    Selected = "DiagnosticOk",
    Error = "DiagnosticError",
}

function M.highlights()
    for group, link in pairs(highlights) do
        api.nvim_set_hl(0, "Plastic" .. group, { default = true, link = link })
    end
end

local function file_row(node, indent)
    local item = node.item
    local label = item.path
    local tags = {}

    if item.old_path then
        local arrow = config.options.status.icons and " → " or " -> "
        label = item.old_path .. arrow .. label
    end

    if item.item_type == "directory" then
        label = label .. "/"
    elseif item.file_type == "binary" then
        table.insert(tags, "binary")
    end

    if item.flags.CO and item.flags.CH then
        table.insert(tags, "checked-out")
    end

    if item.flags.LD or item.flags.LM then
        table.insert(tags, "local")
    end

    if item.flags.CP or item.flags.RP or item.section == "other" or (item.flags.CH and item.section == "moved") then
        table.insert(tags, item.status)
    end

    if #tags > 0 then
        label = label .. "  [" .. table.concat(tags, ", ") .. "]"
    end

    local mark = node.total == 0 and "    " or node.selected == 1 and "[x] " or "[ ] "
    local highlight = node.selected == 1 and "Selected" or node.highlight

    return indent .. mark .. label, highlight
end

local function append(rows, text, highlight, node)
    table.insert(rows, { text = text:gsub("[\r\n\t]", " "), highlight = highlight, node = node })
end

local function node_row(node, indent, folds)
    if node.item then
        return file_row(node, indent)
    end

    local folded = tree.folded(node, folds)
    local icons = config.options.status.icons
    local marker = folded and (icons and "▸" or ">") or (icons and "▾" or "v")
    local count = ("%d/%d"):format(node.selected, node.total)

    if node.total == 0 then
        count = tostring(node.entries)
    end

    local title = ("%s%s %s (%s)"):format(indent, marker, node.title, count)
    return title, node.highlight
end

local function append_node(rows, node, indent, folds)
    local text, highlight = node_row(node, indent, folds)
    node.line = #rows + 1
    node.indent = indent
    append(rows, text, highlight, node)

    if node.children and not tree.folded(node, folds) then
        for _, child in ipairs(node.children) do
            if child.children and #indent <= 4 then
                append(rows, "")
            end

            append_node(rows, child, indent .. "  ", folds)
        end
    end
end

local function make_rows(view)
    local state = view.state
    local info = state.preview or state.info
    local rows = {}
    local hint = config.options.status.show_hints and view.hints or ""

    append(rows, "  Plastic    " .. hint, "Title")

    if view.help then
        for _, line in ipairs(view.help_lines) do
            append(rows, "    " .. line, "Muted")
        end
    end

    append(rows, "")
    append(rows, "  Workspace   " .. (info.name or "?") .. " · " .. info.root)
    append(rows, "  Repository  " .. (info.repository or "?") .. "@" .. (info.server or "?"))

    local selector = info.selector
    local kind = selector and selector.kind or "selector"
    local label = kind:sub(1, 1):upper() .. kind:sub(2)
    local changeset = info.changeset and " · cs:" .. info.changeset or ""

    append(rows, ("  %-12s%s%s"):format(label, selector and selector.name or "?", changeset))
    append(rows, "")

    if state.checkin then
        append(rows, "  Checking in…", "Muted")
    elseif state.request then
        append(rows, "  Refreshing Pending Changes…", "Muted")
    elseif state.error then
        local prefix = state.items and "  Stale · " or "  "
        append(rows, prefix .. state.error, "Error")
    end

    if state.items ~= view.items then
        local same_workspace = view.info and view.info.guid == state.info.guid
        local same_selector = same_workspace and vim.deep_equal(view.info.selector, state.info.selector)
        local selected = same_selector and tree.selection(view.tree) or {}

        view.tree = state.items and tree.build(state.items, selected)
        view.items = state.items
        view.info = state.info
    end

    if view.tree then
        append_node(rows, view.tree, "  ", view.folds)

        if #view.tree.children == 0 then
            append(rows, #state.items == 0 and "    No pending changes" or "    Private items hidden", "Muted")
        end
    end

    return rows
end

local function highlight_row(buf, line, row)
    if row.highlight then
        api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
            end_col = #row.text,
            hl_group = "Plastic" .. row.highlight,
        })
    end
end

function M.draw(view)
    if not api.nvim_buf_is_valid(view.buf) then
        return
    end

    local win = vim.fn.win_findbuf(view.buf)[1]
    local cursor = win and api.nvim_win_get_cursor(win) or nil
    local old = cursor and view.rows[cursor[1]]
    local anchor = old and old.node and old.node.id
    local rows = make_rows(view)
    local lines = {}
    local target
    local first

    for i, row in ipairs(rows) do
        lines[i] = row.text

        if row.node then
            first = first or i

            if row.node.id == anchor then
                target = i
            end
        end
    end

    local buf = view.buf
    vim.bo[buf].modifiable = true
    api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false

    for i, row in ipairs(rows) do
        highlight_row(buf, i, row)
    end

    view.rows = rows

    if cursor then
        local line = target or (not anchor and first) or math.min(cursor[1], #rows)
        api.nvim_win_set_cursor(win, { line, math.min(cursor[2], #lines[line]) })
    end
end

function M.update_selection(view, node)
    if node.children and not tree.folded(node, view.folds) then
        M.draw(view)
        return
    end

    -- Marking one file only changes that line and its ancestor counts.
    local buf = view.buf
    vim.bo[buf].modifiable = true

    while node do
        local line = node.line
        local row = view.rows[line]
        local text, highlight = node_row(node, node.indent, view.folds)
        row.text = text:gsub("[\r\n\t]", " ")
        row.highlight = highlight

        api.nvim_buf_clear_namespace(buf, namespace, line - 1, line)
        api.nvim_buf_set_lines(buf, line - 1, line, false, { row.text })
        highlight_row(buf, line, row)
        node = node.parent
    end

    vim.bo[buf].modifiable = false
end

return M
