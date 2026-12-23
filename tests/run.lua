vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd("runtime plugin/plastic.lua")

local passed = 0

local function test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)

    if not ok then
        error(name .. "\n" .. err)
    end

    passed = passed + 1
    print("ok  " .. name)
end

local function eq(expected, actual)
    if not vim.deep_equal(expected, actual) then
        error(("expected %s, got %s"):format(vim.inspect(expected), vim.inspect(actual)), 2)
    end
end

local fixture = {}

function fixture.record(code, path, list, old, kind, content)
    return table.concat({
        code,
        kind or "file",
        content or "text",
        path,
        old or "",
        "",
        "128",
        "-1",
        list or "Default",
    }, "\31") .. "\30"
end

function fixture.output(records)
    local lines = {
        "STATUS\03142\31demo/repo\31team@cloud",
        "CommandResult 0",
        "Branch /main/dev branch@demo/repo@team@cloud",
        "CommandResult 0",
    }

    vim.list_extend(lines, records)
    table.insert(lines, "CommandResult 0")

    return table.concat(lines, "\r\n") .. "\r\n"
end

dofile("tests/protocol.lua")(test, eq, fixture)
dofile("tests/editor.lua")(test, eq, fixture)
dofile("tests/checkin.lua")(test, eq, fixture)

print(("%d tests passed"):format(passed))
