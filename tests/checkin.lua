local api = vim.api
local plastic = require("plastic")
local cm = require("plastic.cm")
local support = dofile("tests/support.lua")
local key = support.key
local go = support.go
local find = support.find
local wait_for = support.wait_for

local function lines()
    return api.nvim_buf_get_lines(0, 0, -1, false)
end

local function write_comment(text)
    api.nvim_buf_set_lines(0, 0, -1, false, text)
end

return function(test, eq, fixture)
    local root, source = support.make_workspace("review", "/main/dev branch")
    local original_notify, original_system, original_checkin = vim.notify, vim.system, cm.checkin
    local notices = {}
    local reads = 0
    local writes = {}
    local records

    support.file(root, "src/два файла.cpp", { "code" })
    support.file(root, "src/new.lua", { "moved" })
    support.file(root, "private & #1.txt", { "new" })

    local defaults = {
        fixture.record("CH", "/src/one.lua"),
        fixture.record("CO+CH", "/src/два файла.cpp"),
        fixture.record("CO", "/map.umap"),
        fixture.record("AD", "/folder", "Default", "", "directory"),
        fixture.record("MV", "/src/new.lua", "Feature", root .. "/src/old.lua"),
        fixture.record("DE", "/gone.txt"),
        fixture.record("PR", "/private & #1.txt"),
    }

    vim.notify = function(message)
        table.insert(notices, message)
    end

    vim.system = function(args, opts, exit)
        if args[2] == "checkin" or args[2] == "add" then
            table.insert(writes, { args = args, opts = opts, exit = exit })
            return {}
        end

        eq({ require("plastic.config").options.cm_path, "shell", "--encoding=utf-8" }, args)
        eq(root, opts.cwd)

        for line in opts.stdin:gmatch("[^\n]+") do
            assert(line == "exit" or line == "wi" or line:match("^status "), line)
        end

        reads = reads + 1
        opts.stdout(nil, fixture.output(records))
        exit({ code = 0, signal = 0, stderr = "" })
        return {}
    end

    local function idle()
        wait_for(function()
            return not plastic.get_workspace().loading
        end)
    end

    local function open(opts, changes)
        records = changes or vim.list_slice(defaults)
        plastic.setup(opts)
        support.edit(source)
        plastic.open()
        idle()
    end

    local function mark(path)
        go(path)
        key("<Space>")
    end

    local comment = { "Изменения в бою", "", "Handle 100% of cases. 🎮" }

    test("empty selection and empty comments stop before review", function()
        open()
        key("c")
        eq("plastic", vim.bo.filetype)
        assert(notices[#notices]:find("Select at least one", 1, true))

        mark("src/one.lua")
        key("c")
        eq("plastic-checkin", vim.bo.filetype)
        eq("nofile", vim.bo.buftype)
        eq(2, #api.nvim_tabpage_list_wins(0))
        eq(true, vim.wo.spell)
        eq(false, vim.bo.swapfile)
        eq(1, vim.fn.winsaveview().topfill)

        write_comment({ " ", "", "  " })
        key("<C-s>")
        eq("plastic-checkin", vim.bo.filetype)
        assert(notices[#notices]:find("comment"))
        key("q")
        eq("plastic", vim.bo.filetype)
        plastic.close()
    end)

    test("empty comment warnings stay visible in Insert mode until the next edit", function()
        open()
        mark("src/one.lua")
        key("c")
        write_comment({ "" })

        local editor = api.nvim_get_current_buf()
        local namespace = api.nvim_get_namespaces()["plastic.checkin"]

        local function marks()
            return api.nvim_buf_get_extmarks(editor, namespace, 0, -1, { details = true })
        end

        key("<Esc>i<C-s><C-s>")
        api.nvim_exec_autocmds("TextChangedI", { buffer = editor })
        eq("plastic-checkin", vim.bo.filetype)
        eq({ "" }, lines())
        eq(2, #marks())

        local warning = vim.tbl_filter(function(mark)
            return mark[4].virt_text ~= nil
        end, marks())

        eq(1, #warning)
        eq({ { "  Enter a checkin comment.", "DiagnosticWarn" } }, warning[1][4].virt_text)

        write_comment({ "Ready" })
        api.nvim_exec_autocmds("TextChangedI", { buffer = editor })
        eq(1, #marks())
        assert(marks()[1][4].virt_lines)

        key("<C-s>")
        eq("plastic-review", vim.bo.filetype)
        assert(find("Ready") and not find("Enter a checkin comment."))
        plastic.close()
    end)

    test("review shows the folded selection and cancelling preserves the draft without writes", function()
        open()
        local before = reads
        local submitted = #writes
        mark("Changed (0/2)")
        key("<Tab>")
        mark("old.lua")
        mark("Private (0/1)")
        key("c")

        local editor = api.nvim_get_current_buf()
        eq(editor, plastic.checkin())
        write_comment(comment)
        key("<C-s>")

        eq("plastic-review", vim.bo.filetype)
        eq(false, vim.bo.modifiable)
        eq(false, vim.bo[editor].modifiable)
        assert(find("4 selected"))
        assert(find("demo/repo@team@cloud"))
        assert(find("/main/dev branch"))
        assert(find("src/one.lua"))
        assert(find("src/два файла.cpp"))
        assert(find("src/old.lua -> src/new.lua"))
        assert(find("PR    ") and find("private & #1.txt"))
        assert(not find("DE    ") and not find("map.umap") and not find("folder"))
        assert(find(comment[1]) and find(comment[3]))

        key("q")
        eq(editor, api.nvim_get_current_buf())
        eq(comment, lines())
        key("q")

        eq(submitted, #writes)
        eq(before, reads)
        vim.cmd("Plastic checkin")
        eq(comment, lines())
        plastic.close()
    end)

    test("confirmation submits only marked files and the UTF-8 comment, then refreshes once", function()
        open({ cm_path = "tools/uvcs cm" })
        local before = reads
        local submitted = #writes
        mark("Changed (0/2)")
        mark("old.lua")
        mark("Private (0/1)")
        key("c")
        write_comment(comment)
        key("<C-s>")
        eq(submitted, #writes)

        key("y")
        key("y")
        plastic.cancel()
        eq(submitted + 1, #writes)
        assert(find("Checking in"))
        eq(true, plastic.get_workspace().checking_in)

        local call = writes[#writes]
        eq({
            "tools/uvcs cm",
            "checkin",
            "--machinereadable",
            "--fieldseparator=\31",
            "--commentsfile=-",
            "--private",
            "--applychanged",
            "./src/one.lua",
            "./src/два файла.cpp",
            "./src/new.lua",
            "./private & #1.txt",
        }, call.args)
        eq(root, call.opts.cwd)
        eq(table.concat(comment, "\n"), call.opts.stdin)

        call.exit({
            code = 0,
            signal = 0,
            stdout = "CI_START\r\nSTAGE\31\r\nCO\31some path\r\n"
                .. "CHANGESET\31cs:43@br:/main/dev branch@demo/repo@team@cloud (mount:'/')\r\n",
        })

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        eq(before + 1, reads)
        assert(notices[#notices]:find("cs:43", 1, true))
        assert(find("Pending Changes (0/5)"))
        plastic.close()
    end)

    test("a failed checkin can leave private files added, so refresh and keep the draft", function()
        open()
        mark("Private (0/1)")
        key("c")
        write_comment(comment)
        key("<C-s>")
        key("y")

        local before = reads
        records[#records] = fixture.record("AD", "/private & #1.txt")
        writes[#writes].exit({ code = 1, signal = 0, stdout = "CI_START\nSTAGE\31\n", stderr = "Rejected\n" })

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        eq(before + 1, reads)
        eq("Plastic: Rejected", notices[#notices])
        assert(find("[ ] private & #1.txt"))
        assert(not find("Private ("))
        mark("private & #1.txt")
        key("c")
        eq(comment, lines())
        plastic.close()
    end)

    test("local changes pass only the move destination and the exact deleted and changed paths", function()
        open(nil, {
            fixture.record("LM", "/src/new.lua", "Default", root .. "/src/old.lua"),
            fixture.record("LD", "/--deleted.txt"),
            fixture.record("CH", "/src/one.lua"),
            fixture.record("PR", "/private & #1.txt"),
        })

        mark("Default (0/3)")
        key("c")
        write_comment(comment)
        key("<C-s>")
        key("y")

        local call = writes[#writes]
        eq({
            "cm",
            "checkin",
            "--machinereadable",
            "--fieldseparator=\31",
            "--commentsfile=-",
            "--all",
            "./src/new.lua",
            "./--deleted.txt",
            "./src/one.lua",
        }, call.args)

        call.exit({ code = 1, signal = 0, stdout = "Missing dependency\n", stderr = "" })

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        eq("Plastic: Missing dependency", notices[#notices])
        plastic.close()
    end)

    test("only reviewed private parents are added, without recursing into siblings", function()
        support.file(root, "dir/sub/one.txt", { "first" })
        support.file(root, "dir/sub/two.txt", { "second" })

        open({ sections = { private = { folded = false } } }, {
            fixture.record("PR", "/dir/sub", "", "", "directory"),
            fixture.record("PR", "/dir/sub/one.txt"),
            fixture.record("PR", "/dir/sub/two.txt"),
            fixture.record("PR", "/dir", "", "", "directory"),
            fixture.record("PR", "/other", "", "", "directory"),
        })

        local before = #writes
        mark("one.txt")
        key("c")
        write_comment(comment)
        key("<C-s>")
        assert(find("Required directories") and find("dir/sub/"))
        assert(not find("two.txt") and not find("other"))
        eq(before, #writes)

        key("y")
        local add = writes[#writes]
        eq({ "cm", "add", "--noinfo", "./dir", "./dir/sub" }, add.args)
        eq(root, add.opts.cwd)
        add.exit({ code = 0, signal = 0 })

        wait_for(function()
            return #writes == before + 2
        end)

        local call = writes[#writes]
        eq("checkin", call.args[2])
        eq("--private", call.args[#call.args - 1])
        eq("./dir/sub/one.txt", call.args[#call.args])
        eq(7, #call.args)
        call.exit({ code = 0, signal = 0, stdout = "CHANGESET\31cs:44@br:/main@demo/repo@team@cloud\n" })

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        plastic.close()
    end)

    test("an edit during cm add stops submission and keeps the draft", function()
        support.file(root, "extra/file.txt", { "first" })

        open(nil, {
            fixture.record("PR", "/extra", "", "", "directory"),
            fixture.record("PR", "/extra/file.txt"),
        })

        local before = #writes
        mark("Private (0/1)")
        key("c")
        write_comment(comment)
        key("<C-s>")
        key("y")
        eq("add", writes[#writes].args[2])

        support.file(root, "extra/file.txt", { "edited after confirmation" })
        writes[#writes].exit({ code = 0, signal = 0 })

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        eq(before + 1, #writes)
        assert(notices[#notices]:find("changed on disk", 1, true))
        key("c")
        eq(comment, lines())
        plastic.close()
    end)

    test("ambiguous paths and recursive or wildcard targets never reach cm checkin", function()
        local before = #writes
        support.file(root, "replaced/child.txt", { "private" })

        local cases = {
            { fixture.record("PR", "/gone.txt"), "gone.txt", "Multiple pending changes" },
            { fixture.record("CH", "/replaced"), "replaced", "File type changed" },
            { fixture.record("LD", "/src/*"), "src/*", "literally" },
            { fixture.record("LD", "/."), "Deleted (0/2)", "literally" },
            { fixture.record("CH", "/missing.txt"), "missing.txt", "File presence" },
        }

        for _, case in ipairs(cases) do
            local changes = vim.list_slice(defaults)
            table.insert(changes, case[1])
            open(nil, changes)
            mark(case[2])
            key("c")
            eq("plastic", vim.bo.filetype)
            assert(notices[#notices]:find(case[3], 1, true), notices[#notices])
            plastic.close()
        end

        eq(before, #writes)
    end)

    test("hidden modified buffers block only affected paths, including the old path of a move", function()
        open()
        local old = vim.fn.bufadd(root .. "/src/old.lua")
        vim.fn.bufload(old)
        api.nvim_buf_set_lines(old, 0, -1, false, { "unsaved" })

        mark("src/old.lua")
        key("c")
        eq("plastic", vim.bo.filetype)
        assert(notices[#notices]:find("Unsaved changes in src/old.lua", 1, true))

        mark("src/old.lua")
        mark("src/one.lua")
        key("c")
        write_comment(comment)
        key("<C-s>")

        local source_buf = vim.fn.bufnr(source)
        api.nvim_buf_set_lines(source_buf, 0, -1, false, { "another unsaved change" })
        key("y")

        eq("plastic-checkin", vim.bo.filetype)
        assert(notices[#notices]:find("Unsaved changes in src/one.lua", 1, true))
        eq(comment, lines())
        eq(true, vim.bo[old].modified)
        api.nvim_buf_delete(old, { force = true })
        vim.bo[source_buf].modified = false
        plastic.close()
    end)

    test("refresh, changed selection, external edits and selector changes invalidate review", function()
        open()
        local status_win = api.nvim_get_current_win()
        mark("src/one.lua")
        key("c")
        write_comment(comment)
        key("<C-s>")

        local review_win = api.nvim_get_current_win()
        api.nvim_set_current_win(status_win)
        mark("src/два")
        api.nvim_set_current_win(review_win)
        key("y")
        assert(notices[#notices]:find("selection changed", 1, true))

        plastic.refresh()
        key("<C-s>")
        assert(notices[#notices]:find("refresh", 1, true))
        idle()
        key("<C-s>")
        assert(notices[#notices]:find("new snapshot", 1, true))

        key("q")
        key("c")
        eq(comment, lines())
        key("<C-s>")
        support.file(root, "src/one.lua", { "a longer saved document" })
        key("y")
        assert(notices[#notices]:find("changed on disk", 1, true))

        support.file(root, ".plastic/plastic.selector", { 'br "/other"' })
        key("<C-s>")
        assert(notices[#notices]:find("workspace changed", 1, true))
        eq(comment, lines())
        support.file(root, ".plastic/plastic.selector", { 'br "/main/dev branch"' })
        plastic.close()
    end)

    test("one in-flight request accepts one reply and preserves the comment on failure", function()
        open()
        mark("src/one.lua")
        key("c")
        write_comment(comment)
        key("<C-s>")

        local calls = {}
        cm.checkin = function(request, done)
            table.insert(calls, { request = request, done = done })
        end

        key("y")
        key("y")
        eq(1, #calls)
        eq(true, plastic.get_workspace().checking_in)
        eq(table.concat(comment, "\n"), calls[1].request.comment)
        eq(1, #calls[1].request.items)
        eq("src/one.lua", calls[1].request.items[1].path)
        eq(root, calls[1].request.workspace.root)

        local before = reads
        calls[1].done("mock server error")
        calls[1].done(nil, 101)

        wait_for(function()
            return vim.bo.filetype == "plastic-checkin"
        end)

        eq(false, plastic.get_workspace().checking_in)
        eq(comment, lines())
        eq(before, reads)
        assert(notices[#notices]:find("mock server error"))

        key("<C-s>")
        key("y")
        eq(2, #calls)
        calls[2].done(nil, 102)

        wait_for(function()
            return vim.bo.filetype == "plastic" and not plastic.get_workspace().loading
        end)

        eq(before + 1, reads)
        assert(notices[#notices]:find("cs:102", 1, true))
        assert(find("Pending Changes (0/5)"))
        mark("src/one.lua")
        key("c")
        eq({ "" }, lines())
        cm.checkin = original_checkin
        plastic.close()
    end)

    test("incomplete, interrupted or ambiguous replies block retries until refresh", function()
        local marker = "CHANGESET\31cs:43@br:/main@demo/repo@team@cloud\n"
        local replies = {
            { code = 0, signal = 0, stdout = "CI_START\nSTAGE\31cs:45\n" },
            { code = 0, signal = 0, stdout = marker .. marker },
            { code = 1, signal = 0, stdout = marker },
            { code = 0, signal = 15, stdout = marker },
            { code = 124, signal = 0, stdout = "" },
        }

        for _, reply in ipairs(replies) do
            open()
            local before = #writes
            mark("src/one.lua")
            key("c")
            write_comment(comment)
            key("<C-s>")
            key("y")
            writes[#writes].exit(reply)

            wait_for(function()
                return not plastic.get_workspace().checking_in
            end)

            eq(true, plastic.get_workspace().stale)
            eq(comment, lines())
            key("<C-s>")
            eq(before + 1, #writes)
            eq("plastic-checkin", vim.bo.filetype)
            plastic.close()
        end
    end)

    test("layouts and key overrides return to the original status", function()
        for _, layout in ipairs({ "tab", "current", "vsplit", "split" }) do
            open({
                checkin = { layout = layout, spell_check = false },
                keymaps = {
                    status = { checkin = "C" },
                    checkin = { review = "R", cancel = "Q", back = "B" },
                },
            })

            local status = api.nvim_get_current_buf()
            mark("src/one.lua")
            key("C")
            eq(false, vim.wo.spell)
            eq("", vim.fn.maparg("R", "i"))
            write_comment(comment)
            key("R")
            eq("plastic-review", vim.bo.filetype)
            key("B")
            key("Q")
            eq(status, api.nvim_get_current_buf())
            eq("plastic", vim.bo.filetype)
            plastic.close()
            eq(1, #api.nvim_list_wins())
        end
    end)

    test("insert-mode review and native window close preserve typed text", function()
        open()
        mark("src/one.lua")
        key("c")
        local editor = api.nvim_get_current_buf()

        key("<Esc>ggVGcFirst line<CR>Second line<C-s>")
        eq("plastic-review", vim.bo.filetype)
        assert(find("First line") and find("Second line"))
        vim.cmd.quit()

        wait_for(function()
            return not api.nvim_buf_is_valid(editor)
        end)

        eq("plastic", vim.bo.filetype)
        key("c")
        eq({ "First line", "Second line" }, lines())
        key("q")
        plastic.close()
    end)

    test("workspace tree changes invalidate a loaded status even on the same branch", function()
        open()
        mark("src/one.lua")
        support.file(root, ".plastic/plastic.wktree", { "new tree" })
        key("c")

        eq("plastic", vim.bo.filetype)
        assert(notices[#notices]:find("workspace changed", 1, true))

        key("r")
        idle()
        key("c")
        eq("plastic-checkin", vim.bo.filetype)
        plastic.close()
    end)

    test("a thrown backend error unlocks the workspace without dropping the draft", function()
        open()
        mark("src/one.lua")
        key("c")
        write_comment(comment)
        key("<C-s>")

        cm.checkin = function()
            error("disconnected")
        end

        key("y")

        wait_for(function()
            return not plastic.get_workspace().checking_in
        end)

        eq("plastic-checkin", vim.bo.filetype)
        eq(comment, lines())
        eq(true, plastic.get_workspace().stale)
        cm.checkin = original_checkin
        plastic.close()
    end)

    vim.notify, vim.system, cm.checkin = original_notify, original_system, original_checkin
end
