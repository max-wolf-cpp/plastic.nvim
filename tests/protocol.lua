local protocol = require("plastic.cm.protocol")
local discovery = require("plastic.workspace.discovery")
local pending = require("plastic.pending")

return function(test, eq, fixture)
    local info = { root = "D:/Game", name = "dev", guid = "abc", branch = "/main" }

    test("pinned selector takes precedence and nested mounts stay separate", function()
        local selector, repo, server = discovery.selector({
            'repository "demo/repo@team@cloud"',
            '  path "/"',
            '    br "/main/ветка с пробелом"',
            '    co "/main/ветка с пробелом"',
            '    changeset "27"',
            '  path "/lib"',
            '    smartbranch "/vendor"',
        })

        eq({ kind = "changeset", name = "27" }, selector)
        eq("demo/repo", repo)
        eq("team@cloud", server)
    end)

    test("cm shell survives byte boundaries in Unicode, paths, separators and CRLF", function()
        local output = fixture.output({
            fixture.record("CO+CH", "/Source/тест 🎮.cpp", "Gameplay"),
            fixture.record("LM", "/New name.cpp", "Default", "D:\\Game\\Old.cpp"),
            fixture.record("AD", "/Content", "Default", "", "directory"),
            fixture.record("PR", "/Content/map.umap", "", "", "file", "binary"),
        })

        for _, width in ipairs({ 1, 7, 53, #output }) do
            local decoder = protocol.new(info)

            for i = 1, #output, width do
                decoder:feed(output:sub(i, i + width - 1))
            end

            local snapshot = assert(decoder:finish())
            local items = snapshot.items

            eq(42, snapshot.info.changeset)
            eq("/main/dev branch", snapshot.info.branch)
            eq("team@cloud", snapshot.info.server)
            eq(4, #items)
            eq("Source/тест 🎮.cpp", items[1].path)
            eq("Gameplay", items[1].changelist)
            eq({ CO = true, CH = true }, items[1].flags)
            eq("Old.cpp", items[2].old_path)
            eq(false, items[3].selectable)
            eq("binary", items[4].file_type)
            eq({ added = 0, changed = 1, deleted = 0, private = 1 }, pending.count(items))
        end
    end)

    test("private replacement and recorded deletion have distinct identities", function()
        local decoder = protocol.new(info)
        local records = {}

        for _, code in ipairs({ "DE", "PR", "LD", "CO", "AD", "CP", "RP", "MV+CH", "CH", "XX" }) do
            table.insert(records, fixture.record(code, "/same"))
        end

        decoder:feed(fixture.output(records))
        local items = assert(decoder:finish()).items

        assert(items[1].id ~= items[2].id)
        eq("deleted", items[3].section)
        eq(false, items[4].selectable)
        eq("moved", items[8].section)
        eq("other", items[10].section)
        eq({ added = 2, changed = 3, deleted = 2, private = 1 }, pending.count(items))
    end)

    test("fallback identity and XML selector retain a label with special characters", function()
        local decoder = protocol.new({ root = "D:/Game" })
        decoder:feed(table.concat({
            "example\31test-guid",
            "CommandResult 0",
            '<?xml version="1.0" encoding="utf-8"?>',
            "<StatusOutput><WorkspaceStatus><Status>",
            "<RepSpec><Name>test</Name><Server>org@unity</Server></RepSpec>",
            "<Changeset>123</Changeset></Status></WorkspaceStatus>",
            "<WkConfigType>Label</WkConfigType>",
            "<WkConfigName>A &amp; B@test@org@unity</WkConfigName></StatusOutput>",
            "CommandResult 0",
            "CommandResult 0",
        }, "\n"))

        local snapshot = assert(decoder:finish())

        eq("example", snapshot.info.name)
        eq({ kind = "label", name = "A & B" }, snapshot.info.selector)
        eq(nil, snapshot.info.branch)
        eq({}, snapshot.items)
    end)

    test("reject malformed, truncated and unsuccessful sessions", function()
        local invalid = {
            "bad header\nCommandResult 0\n",
            "not authenticated\nCommandResult 1\n",
            fixture.output({ "malformed\30" }),
            fixture.output({ fixture.record("CH", "/../escape") }),
            fixture.output({ fixture.record("CH", "/\255") }),
            fixture.output({}):sub(1, -8),
            fixture.output({}) .. "trailing noise",
        }

        for _, output in ipairs(invalid) do
            local decoder = protocol.new(info)
            decoder:feed(output)

            local snapshot, err = decoder:finish()
            eq(nil, snapshot)
            assert(err and err ~= "")
        end
    end)
end
