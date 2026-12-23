local api = vim.api
local config = require("plastic.config")
local workspace = require("plastic.workspace")
local tree = require("plastic.ui.tree")
local render = require("plastic.ui.render")
local M = {}

local views = {}
local window_options = {
    number = false,
    relativenumber = false,
    signcolumn = "no",
    cursorline = true,
    wrap = false,
    foldenable = false,
    spell = false,
}

local function current_node(view)
    local line = api.nvim_win_get_cursor(0)[1]
    return view.rows[line] and view.rows[line].node
end

local function jump(view, step, files)
    local start = api.nvim_win_get_cursor(0)[1]
    local stop = step > 0 and #view.rows or 1

    for i = start + step, stop, step do
        local node = view.rows[i].node

        if node and (node.item ~= nil) == files then
            api.nvim_win_set_cursor(0, { i, 0 })
            return
        end
    end
end

local function fold(view)
    local node = current_node(view)

    if node and node.children then
        view.folds[node.id] = not tree.folded(node, view.folds)
        render.draw(view)
    end
end

local function select_node(view)
    local node = current_node(view)

    if node and node.total > 0 and not view.state.checkin then
        tree.toggle(node)
        render.update_selection(view, node)
    end
end

local function visit(view)
    local node = current_node(view)

    if not node or not node.item then
        fold(view)
        return
    end

    local path = vim.fs.joinpath(view.state.info.root, node.item.path)
    local stat = vim.uv.fs_stat(path)

    if not stat or stat.type ~= "file" then
        vim.notify("Plastic: no file on disk at " .. path, vim.log.levels.WARN)
        return
    end

    local target = api.nvim_win_is_valid(view.origin) and view.origin or api.nvim_get_current_win()
    local buf = vim.fn.bufadd(path)
    vim.bo[buf].buflisted = true
    api.nvim_set_current_win(target)
    api.nvim_win_set_buf(target, buf)
end

local bindings = {
    {
        "refresh",
        "r",
        "Refresh",
        function(view)
            workspace.refresh(view.state)
        end,
    },
    {
        "checkin",
        "c",
        "Checkin",
        function(view)
            M.checkin(view.state)
        end,
    },
    {
        "help",
        "?",
        "Help",
        function(view)
            view.help = not view.help
            render.draw(view)
        end,
    },
    {
        "close",
        "q",
        "Close",
        function(view)
            M.close(view.state)
        end,
    },
    { "fold", "<Tab>", "Fold or unfold", fold },
    { "select", "<Space>", "Toggle selection", select_node },
    { "open", "<CR>", "Open file", visit },
    {
        "next_section",
        "]s",
        "Next section",
        function(view)
            jump(view, 1, false)
        end,
    },
    {
        "previous_section",
        "[s",
        "Previous section",
        function(view)
            jump(view, -1, false)
        end,
    },
    {
        "next_file",
        "]f",
        "Next file",
        function(view)
            jump(view, 1, true)
        end,
    },
    {
        "previous_file",
        "[f",
        "Previous file",
        function(view)
            jump(view, -1, true)
        end,
    },
}

local function install_mappings(view)
    local hints = {}
    view.help_lines = {}

    for i, binding in ipairs(bindings) do
        local name, default, title, action = unpack(binding)
        local key = config.key("status", name, default)

        if key then
            vim.keymap.set("n", key, function()
                action(view)
            end, { buffer = view.buf, silent = true, nowait = true, desc = "Plastic " .. title })

            if i <= 4 then
                table.insert(hints, key .. " " .. title)
            else
                table.insert(view.help_lines, ("%-10s %s"):format(key, title))
            end
        end
    end

    view.hints = table.concat(hints, "   ")
end

local function show(view)
    local layout = config.options.status.layout
    local buf = view.buf

    if layout == "tab" then
        vim.cmd("tab sbuffer " .. buf)
    elseif layout == "current" then
        api.nvim_win_set_buf(view.origin, buf)
    else
        api.nvim_open_win(buf, true, { split = layout == "split" and "below" or "right" })
    end

    local win = api.nvim_get_current_win()
    local saved = {}

    for key, value in pairs(window_options) do
        saved[key] = vim.wo[win][key]
        vim.wo[win][key] = value
    end

    if layout == "current" then
        api.nvim_create_autocmd("BufWinLeave", {
            buffer = buf,
            once = true,
            callback = function()
                if api.nvim_win_is_valid(win) then
                    for key, value in pairs(saved) do
                        vim.wo[win][key] = value
                    end
                end
            end,
        })
    end
end

local function create_view(state)
    local buf = api.nvim_create_buf(false, true)
    local view = {
        state = state,
        buf = buf,
        origin = api.nvim_get_current_win(),
        previous = api.nvim_get_current_buf(),
        rows = {},
        folds = {},
    }

    api.nvim_buf_set_name(buf, "plastic://status/" .. buf)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].undolevels = -1
    vim.bo[buf].modifiable = false
    workspace.bind(buf, state)

    api.nvim_create_autocmd("BufWipeout", {
        buffer = buf,
        once = true,
        callback = function()
            views[state] = nil
            state.on_update = nil

            if view.checkin then
                vim.schedule(function()
                    require("plastic.ui.checkin").close(view)
                end)
            end
        end,
    })

    show(view)
    vim.bo[buf].filetype = "plastic"
    install_mappings(view)
    render.highlights()

    api.nvim_create_autocmd("ColorScheme", {
        group = api.nvim_create_augroup("PlasticHighlights", { clear = true }),
        callback = render.highlights,
    })

    views[state] = view
    state.on_update = function()
        render.draw(view)
    end

    return view
end

function M.open(state)
    local view = views[state]

    if view then
        if view.checkin and view.checkin.current then
            require("plastic.ui.checkin").close(view)
        end

        local win = vim.fn.win_findbuf(view.buf)[1]

        if win then
            api.nvim_set_current_win(win)
        end
    else
        view = create_view(state)

        if state.request or state.checkin then
            render.draw(view)
        end
    end

    workspace.refresh(state)
    return view.buf
end

function M.checkin(state)
    local view = views[state]

    if not view then
        vim.notify("Plastic: open the status buffer and select files first.", vim.log.levels.WARN)
        return
    end

    local win = vim.fn.win_findbuf(view.buf)[1]

    if win and not view.checkin then
        api.nvim_set_current_win(win)
    end

    return require("plastic.ui.checkin").open(view)
end

function M.close(state)
    local view = views[state]

    if not view then
        return
    end

    if view.checkin then
        require("plastic.ui.checkin").close(view)
    end

    local win = vim.fn.win_findbuf(view.buf)[1]

    if win and (win == view.origin or #api.nvim_list_wins() == 1) then
        local buf = api.nvim_buf_is_valid(view.previous) and view.previous or api.nvim_create_buf(true, false)
        api.nvim_win_set_buf(win, buf)
    elseif win then
        api.nvim_win_close(win, false)
    end

    if api.nvim_win_is_valid(view.origin) then
        api.nvim_set_current_win(view.origin)
    end
end

function M.toggle(state)
    if views[state] then
        M.close(state)
    else
        return M.open(state)
    end
end

return M
