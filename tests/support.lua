local api = vim.api

local function file(root, name, content)
    local path = vim.fs.joinpath(root, name)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    assert(vim.fn.writefile(content, path) == 0)

    return path
end

local function make_workspace(name, branch)
    local root = vim.fs.normalize(vim.fn.tempname() .. " " .. name)
    file(root, ".plastic/plastic.workspace", { name, "guid-" .. name, "Standard" })

    file(root, ".plastic/plastic.selector", {
        'repository "demo/repo@team@cloud"',
        '  path "/"',
        '    smartbranch "' .. branch .. '"',
    })

    local source = file(root, "src/one.lua", { "return 42" })
    return root, source
end

local function edit(path)
    vim.cmd.edit(vim.fn.fnameescape(path))
end

local function key(lhs)
    local encoded = api.nvim_replace_termcodes(lhs, true, false, true)
    api.nvim_feedkeys(encoded, "mx", false)
end

local function find(text)
    for i, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
        if line:find(text, 1, true) then
            return i
        end
    end
end

local function go(text)
    api.nvim_win_set_cursor(0, { assert(find(text), "missing " .. text), 0 })
end

local function wait_for(predicate)
    assert(vim.wait(2000, predicate, 5), "timed out waiting for Neovim")
end

return {
    file = file,
    make_workspace = make_workspace,
    edit = edit,
    key = key,
    find = find,
    go = go,
    wait_for = wait_for,
}
