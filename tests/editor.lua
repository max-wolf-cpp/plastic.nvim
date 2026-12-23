local api = vim.api
local plastic = require("plastic")

local support = dofile("tests/support.lua")
local file = support.file
local make_workspace = support.make_workspace
local edit = support.edit
local key = support.key
local find = support.find
local go = support.go
local wait_for = support.wait_for

return function(test, eq, fixture)
    local root, source = make_workspace("game", "/main")
    local _, second = make_workspace("other", "/dev/100%")
    local outside = file(vim.fn.tempname(), "unrelated.lua", { "return nil" })

    local real_system = vim.system
    local calls = {}

    vim.system = function(args, options, on_exit)
        local call = { args = args, options = options, exit = on_exit }
        table.insert(calls, call)

        function call:kill()
            self.killed = true
        end

        return call
    end

    local records = {
        fixture.record("CH", "/src/one.lua"),
        fixture.record("CO+CH", "/src/two.lua"),
        fixture.record("AD", "/src/folder", "Default", "", "directory"),
        fixture.record("CO", "/map.umap"),
        fixture.record("DE", "/gone"),
        fixture.record("PR", "/gone"),
        fixture.record("MV", "/new", "Feature", root .. "/old"),
    }

    local function respond(call, output, code, stderr)
        call.options.stdout(nil, output)
        call.exit({ code = code or 0, signal = 0, stderr = stderr or "" })
    end

    local function complete(changes)
        respond(calls[#calls], fixture.output(changes))

        wait_for(function()
            return not plastic.get_workspace().loading
        end)
    end

    test("ordinary buffers and statusline never spawn cm", function()
        plastic.setup()
        edit(outside)
        eq(nil, plastic.get_workspace())
        eq("", plastic.statusline())

        edit(source)
        local buf = api.nvim_get_current_buf()
        eq("game", plastic.get_workspace().name)
        eq("/main", plastic.get_branch())
        eq(nil, plastic.get_pending_changes())
        eq("game  /main", plastic.statusline({ changes = true }))

        edit(second)
        eq("other  /dev/100%", plastic.statusline())
        eq("/main", plastic.get_branch(buf))
        eq(0, #calls)
        edit(source)
    end)

    test("open immediately, group changes and coalesce concurrent refreshes", function()
        vim.cmd("Plastic")
        eq(2, #api.nvim_list_tabpages())
        eq("plastic", vim.bo.filetype)
        eq(false, vim.bo.modifiable)
        assert(find("Refreshing"))

        local done = 0

        plastic.refresh(function(err, info)
            eq(nil, err)
            eq(42, info.changeset)
            done = done + 1
        end)

        plastic.open()
        eq(2, #api.nvim_list_tabpages())
        eq(1, #calls)
        eq({ "cm", "shell", "--encoding=utf-8" }, calls[1].args)
        assert(calls[1].options.stdin:find("status --all --iscochanged --changelists", 1, true))

        complete(records)

        wait_for(function()
            return done == 1
        end)

        eq("game  /main/dev branch  +0 ~2 -1 ?1", plastic.statusline({ changes = true }))
        assert(find("Pending Changes (0/5)"))
        assert(find("old → new"))
        assert(find("Checked-out (unchanged) (1)"))
        assert(find("Feature (0/1)"))
        assert(find("src/folder/"))
        eq(7, #plastic.get_pending_changes())

        local copy = plastic.get_pending_changes()
        copy[1].path = "changed"
        eq("src/one.lua", plastic.get_pending_changes()[1].path)
    end)

    test("folded selection, cursor and new files survive refresh", function()
        go("src/one.lua")
        key("<Space>")
        go("Changed (1/2)")
        key("<Tab>")
        eq(nil, find("src/one.lua"))
        key("r")

        local refreshed = vim.list_extend({ fixture.record("CH", "/src/extra.lua") }, records)
        complete(refreshed)

        assert(api.nvim_get_current_line():find("Changed (1/3)", 1, true))
        eq(nil, find("src/extra.lua"))
        key("<Tab>")
        assert(find("[ ] src/extra.lua"))
        assert(find("[x] src/one.lua"))

        go("Default (1/4)")
        key("<Space>")
        assert(find("Default (4/4)"))
        go("Pending Changes (4/6)")
        key("<Space>")
        assert(find("Pending Changes (6/6)"))
        key("<Space>")
        assert(find("Pending Changes (0/6)"))
        eq(2, #calls)
    end)

    test("failure preserves the last snapshot and cancellation discards late output", function()
        key("r")
        respond(calls[#calls], "access denied\r\nCommandResult 1\r\n", 0)

        wait_for(function()
            return plastic.get_workspace().stale
        end)

        assert(find("access denied"))
        assert(find("extra.lua"))

        plastic.refresh()
        local cancelled = calls[#calls]
        plastic.cancel()
        assert(cancelled.killed)

        plastic.refresh()
        respond(cancelled, fixture.output({}))
        complete(records)
        eq(7, #plastic.get_pending_changes())
        eq(false, plastic.get_workspace().stale)
        eq(nil, plastic.get_workspace().error)
    end)

    test("file navigation, help, closing and reopening a cached tab", function()
        key("?")
        assert(find("Next file"))
        go("Pending Changes")
        key("]f")
        assert(api.nvim_get_current_line():find("one.lua", 1, true))

        key("<CR>")
        eq(source, vim.fs.normalize(api.nvim_buf_get_name(0)))

        plastic.open()
        assert(find("one.lua"))
        complete(records)
        key("q")

        eq(1, #api.nvim_list_tabpages())
        eq("", vim.fn.maparg("r", "n"))
        plastic.open()
        assert(find("one.lua"))
        complete({})
        assert(find("No pending changes"))
        eq({}, plastic.get_pending_changes())
        plastic.close()
    end)

    test("alternative layouts and buffer-local key overrides", function()
        for _, layout in ipairs({ "current", "split", "vsplit" }) do
            plastic.setup({
                status = { layout = layout, show_private = false, icons = false },
                keymaps = { use_defaults = false, status = { close = "Q" } },
            })

            local before = api.nvim_get_current_buf()
            local number = vim.wo.number
            plastic.toggle()
            complete(records)

            eq(nil, find("Private"))
            assert(find("old -> new"))
            eq("", vim.fn.maparg("q", "n"))
            key("Q")
            eq(before, api.nvim_get_current_buf())
            eq(number, vim.wo.number)
            eq(1, #api.nvim_list_wins())
        end
    end)

    test("large lists only rewrite the selected file and its headings", function()
        plastic.setup()
        local buf = plastic.open()
        local changes = {}

        for i = 1, 5000 do
            changes[i] = fixture.record("CH", "/src/test" .. i .. ".lua")
        end

        complete(changes)
        go("test2500.lua")

        local touched = 0

        api.nvim_buf_attach(buf, false, {
            on_lines = function(_, _, _, first, last)
                touched = touched + last - first
            end,
        })

        key("<Space>")

        eq(4, touched)
        assert(find("Pending Changes (1/5000)"))
        assert(api.nvim_get_current_line():find("[x] src/test2500.lua", 1, true))
        plastic.close()
    end)

    test("an external switch during the scan discards the result and clears old marks", function()
        plastic.open()
        complete(records)
        go("src/one.lua")
        key("<Space>")
        key("r")

        file(root, ".plastic/plastic.selector", { 'br "/main/other"' })
        complete({})

        assert(find("Workspace changed during refresh"))
        eq(7, #plastic.get_pending_changes())
        eq(true, plastic.get_workspace().stale)

        key("r")
        local updated = fixture.output(records):gsub("/main/dev branch", "/main/other")
        respond(calls[#calls], updated)

        wait_for(function()
            return not plastic.get_workspace().loading
        end)

        eq("/main/other", plastic.get_branch())
        assert(find("Pending Changes (0/5)"))
        plastic.close()
    end)

    test("two workspaces refresh independently and report timeout or stderr", function()
        local buf = api.nvim_get_current_buf()
        local error_one, error_two

        plastic.refresh(function(err)
            error_one = err
        end)

        local first = calls[#calls]
        edit(second)

        plastic.refresh(function(err)
            error_two = err
        end)

        local other = calls[#calls]
        assert(first.options.cwd ~= other.options.cwd)
        respond(other, "", 124)
        respond(first, "", 1, "test failure")

        wait_for(function()
            return error_one and error_two
        end)

        eq("test failure", error_one)
        eq("cm status timed out", error_two)
        eq(nil, plastic.get_pending_changes())
        eq(7, #plastic.get_pending_changes(buf))
        edit(source)
    end)

    test("a real spawn error completes the request without losing cached data", function()
        vim.system = real_system
        plastic.setup({ cm_path = root .. "/absent executable" })
        local message

        plastic.refresh(function(err)
            message = err
        end)

        wait_for(function()
            return message ~= nil
        end)

        assert(message:find("Could not start cm", 1, true))
        eq(7, #plastic.get_pending_changes())
        eq(true, plastic.get_workspace().stale)
    end)
end
