local api = vim.api
local checkin = require("plastic.checkin")
local config = require("plastic.config")
local tree = require("plastic.ui.tree")
local workspace = require("plastic.workspace")
local M = {}

local namespace = api.nvim_create_namespace("plastic.checkin")

local function warn(message)
    vim.notify("Plastic: " .. message, vim.log.levels.WARN)
end

local function clear_warning(session)
    if session.warning_id then
        api.nvim_buf_del_extmark(session.editor, namespace, session.warning_id)
        session.warning_id = nil
    end
end

local function show_warning(session, message)
    -- Insert mode can redraw the command line immediately after vim.notify.
    local row = api.nvim_win_get_cursor(session.win)[1] - 1
    session.warning_tick = api.nvim_buf_get_changedtick(session.editor)
    session.warning_id = api.nvim_buf_set_extmark(session.editor, namespace, row, 0, {
        id = session.warning_id,
        virt_text = { { "  " .. vim.fn.strtrans(message), "DiagnosticWarn" } },
    })

    warn(message)
end

local function scratch(state, kind)
    local buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(buf, "plastic://" .. kind .. "/" .. buf)
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].undofile = false
    workspace.bind(buf, state)

    return buf
end

local function bind(buf, modes, action, default, label, fn)
    local key = config.key("checkin", action, default)

    if not key then
        return ""
    end

    -- A printable review key must still be usable in the comment.
    if action == "review" and not key:match("^<[^>]+>$") then
        modes = "n"
    end

    vim.keymap.set(modes, key, fn, { buffer = buf, silent = true, nowait = true, desc = "Plastic " .. label })
    return "    " .. key .. " " .. label
end

local function save_draft(session)
    if session.sent or not api.nvim_buf_is_loaded(session.editor) then
        return
    end

    local lines = api.nvim_buf_get_lines(session.editor, 0, -1, false)
    session.view.state.drafts[session.key] = lines
end

local function owns_window(session)
    if not api.nvim_win_is_valid(session.win) then
        return false
    end

    local buf = api.nvim_win_get_buf(session.win)
    return buf == session.editor or buf == session.review
end

local function dispose(session)
    local view = session.view

    if view.checkin ~= session then
        return
    end

    view.checkin = nil

    for _, buf in ipairs({ session.editor, session.review }) do
        if api.nvim_buf_is_valid(buf) then
            api.nvim_buf_delete(buf, { force = true })
        end
    end

    if session.current and api.nvim_buf_is_valid(view.buf) then
        vim.bo[view.buf].bufhidden = "wipe"

        if #vim.fn.win_findbuf(view.buf) == 0 then
            api.nvim_buf_delete(view.buf, { force = true })
        end
    end
end

function M.close(view)
    local session = view.checkin

    if not session then
        return
    end

    save_draft(session)

    if owns_window(session) then
        if session.current and api.nvim_buf_is_valid(view.buf) then
            api.nvim_win_set_buf(session.win, view.buf)
        elseif #api.nvim_list_wins() > 1 then
            api.nvim_win_close(session.win, false)
        else
            api.nvim_win_set_buf(session.win, api.nvim_create_buf(true, false))
        end
    end

    dispose(session)
end

local function watch(session, buf)
    api.nvim_create_autocmd({ "BufHidden", "BufUnload" }, {
        buffer = buf,
        callback = function()
            if session.view.checkin ~= session then
                return
            end

            save_draft(session)

            -- The editor and the review share one window. A buffer switch
            -- inside it is not the same as closing the window with :q.
            vim.schedule(function()
                if not owns_window(session) then
                    dispose(session)
                end
            end)
        end,
    })
end

local function edit(session)
    if session.view.state.checkin then
        return
    end

    vim.bo[session.editor].modifiable = true
    api.nvim_win_set_buf(session.win, session.editor)
    vim.wo[session.win][0].spell = config.options.checkin.spell_check

    api.nvim_win_call(session.win, function()
        vim.fn.winrestview(session.position)
    end)
end

local function finish(session, failure, changeset, refresh)
    local view = session.view

    if failure then
        if refresh and view.checkin == session then
            M.close(view)
        elseif view.checkin == session and owns_window(session) then
            edit(session)
        end

        warn(failure)
        return
    end

    session.sent = true
    view.state.drafts[session.key] = nil
    tree.clear_selection(view.tree)

    if view.checkin == session then
        M.close(view)
    end

    vim.notify(("Plastic: checked in cs:%d"):format(changeset))
end

local function confirm(session)
    local view = session.view

    if view.state.checkin then
        return
    end

    local selected = tree.selection(view.tree)

    local ok, err = checkin.submit(
        view.state,
        session.plan,
        selected,
        session.comment,
        function(failure, changeset, refresh)
            finish(session, failure, changeset, refresh)
        end
    )

    if not ok then
        edit(session)
        show_warning(session, err)
        return
    end

    local progress = ("Checking in %d selected…"):format(#session.plan.items)
    vim.bo[session.review].modifiable = true
    api.nvim_buf_set_lines(session.review, 0, 1, false, { progress })
    vim.bo[session.review].modifiable = false
end

local function review(session)
    local view = session.view
    local lines = api.nvim_buf_get_lines(session.editor, 0, -1, false)
    local comment = table.concat(lines, "\n")
    local err = checkin.validate(view.state, session.plan, tree.selection(view.tree), comment)

    if err then
        show_warning(session, err)
        return
    end

    clear_warning(session)
    vim.cmd.stopinsert()
    session.comment = comment
    session.position = vim.fn.winsaveview()

    local info = session.plan.info
    local target = ("%s · %s@%s · %s"):format(info.name, info.repository, info.server, info.selector.name)
    local preview = { session.title .. session.review_hints, target, "Selected changes" }

    for _, item in ipairs(session.plan.items) do
        local path = item.old_path and (item.old_path .. " -> " .. item.path) or item.path
        local row = ("  %-6s [%s] %s"):format(item.status, item.changelist, path)
        table.insert(preview, vim.fn.strtrans(row))
    end

    if #session.plan.directories > 0 then
        vim.list_extend(preview, { "", "Required directories" })

        for _, directory in ipairs(session.plan.directories) do
            local action = directory.flags.PR and "Add" or "Added"
            table.insert(preview, ("  %-6s %s/"):format(action, vim.fn.strtrans(directory.path)))
        end
    end

    vim.list_extend(preview, { "", "Comment" })
    vim.list_extend(preview, lines)

    local buf = session.review
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, preview)
    vim.bo[buf].modifiable = false
    api.nvim_buf_clear_namespace(buf, namespace, 0, -1)

    for _, line in ipairs({ 1, 3, #preview - #lines }) do
        api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, { end_col = #preview[line], hl_group = "Title" })
    end

    api.nvim_win_set_buf(session.win, buf)
    vim.bo[session.editor].modifiable = false
    vim.wo[session.win][0].spell = false
    vim.wo[session.win][0].wrap = true
    api.nvim_win_set_cursor(session.win, { 1, 0 })
end

local function setup_editor(session)
    local view = session.view
    local buf = session.editor
    local lines = view.state.drafts[session.key] or { "" }

    api.nvim_buf_set_lines(buf, 0, -1, false, lines)

    local review_hint = bind(buf, { "n", "i" }, "review", "<C-s>", "Review", function()
        review(session)
    end)

    local cancel_hint = bind(buf, "n", "cancel", "q", "Cancel", function()
        M.close(view)
    end)

    local confirm_hint = bind(session.review, "n", "confirm", "y", "Check in", function()
        confirm(session)
    end)

    local back_hint = bind(session.review, "n", "back", "q", "Edit", function()
        edit(session)
    end)

    session.review_hints = confirm_hint .. back_hint

    -- Keep the header out of the editable text and out of the comment.
    api.nvim_buf_set_extmark(buf, namespace, 0, 0, {
        virt_lines = { { { session.title .. review_hint .. cancel_hint, "Title" } } },
        virt_lines_above = true,
        right_gravity = false,
    })

    api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
        buffer = buf,
        callback = function()
            if session.warning_id and api.nvim_buf_get_changedtick(buf) ~= session.warning_tick then
                clear_warning(session)
            end
        end,
    })

    watch(session, buf)
    watch(session, session.review)
end

local function show(session)
    local view = session.view
    local layout = config.options.checkin.layout

    if layout == "current" then
        session.current = true
        vim.bo[view.buf].bufhidden = "hide"
        api.nvim_win_set_buf(0, session.editor)
    elseif layout == "tab" then
        vim.cmd("tab sbuffer " .. session.editor)
    else
        local direction = layout == "split" and "below" or "right"
        api.nvim_open_win(session.editor, true, { split = direction })
    end

    local win = api.nvim_get_current_win()
    session.win = win

    vim.bo[session.editor].filetype = "plastic-checkin"
    vim.bo[session.review].filetype = "plastic-review"

    vim.wo[win][0].spell = config.options.checkin.spell_check
    vim.wo[win][0].wrap = true
    vim.wo[win][0].number = false
    vim.wo[win][0].relativenumber = false
    vim.wo[win][0].signcolumn = "no"

    if layout == "split" then
        api.nvim_win_set_height(win, math.min(12, api.nvim_win_get_height(win)))
    end

    -- Virtual lines before the first editable line start above the viewport.
    vim.fn.winrestview({ topline = 1, topfill = 1 })
    vim.cmd.startinsert()
end

function M.open(view)
    if view.checkin then
        if owns_window(view.checkin) then
            api.nvim_set_current_win(view.checkin.win)
            return view.checkin.editor
        end

        dispose(view.checkin)
    end

    local state = view.state
    local plan, err = checkin.prepare(state, tree.selection(view.tree))

    if not plan then
        warn(err)
        return
    end

    local info = plan.info
    local selector = info.selector

    state.drafts = state.drafts or {}

    local session = {
        view = view,
        plan = plan,
        key = table.concat({ info.guid, selector.kind, selector.name }, "\0"),
        title = ("Checkin · %d selected"):format(#plan.items),
        editor = scratch(state, "checkin"),
        review = scratch(state, "review"),
    }

    view.checkin = session
    setup_editor(session)
    show(session)

    return session.editor
end

return M
