local M = {}

local selector_kinds = {
    br = "branch",
    branch = "branch",
    smartbranch = "branch",
    label = "label",
    lb = "label",
    changeset = "changeset",
    cs = "changeset",
    shelve = "shelve",
    sh = "shelve",
}

function M.root(path)
    local start = vim.fs.abspath(path)
    local stat = vim.uv.fs_stat(start)

    if not stat or stat.type ~= "directory" then
        start = vim.fs.dirname(start)
    end

    local marker = vim.fs.find(".plastic", { path = start, type = "directory", upward = true })[1]

    if marker then
        return vim.fs.dirname(marker)
    end
end

local function metadata(root, name)
    local path = vim.fs.joinpath(root, ".plastic", name)
    local stat = vim.uv.fs_stat(path)

    if not stat or stat.type ~= "file" or stat.size > 65536 then
        return {}
    end

    local ok, lines = pcall(vim.fn.readfile, path)
    return ok and lines or {}
end

function M.selector(lines)
    local selectors = {}
    local repository, server
    local in_root = true

    for _, line in ipairs(lines) do
        local key, value = line:match('^%s*([%a]+)%s+"(.-)"')

        if key == "repository" then
            if repository then
                break
            end

            repository, server = value:match("^([^@]+)@(.+)$")
        elseif key == "path" then
            in_root = value == "/"
        elseif in_root and selector_kinds[key] then
            selectors[selector_kinds[key]] = value
        end
    end

    -- A pinned revision can coexist with the branch it was loaded from.
    for _, kind in ipairs({ "changeset", "label", "shelve", "branch" }) do
        if selectors[kind] then
            return { kind = kind, name = selectors[kind] }, repository, server
        end
    end

    return nil, repository, server
end

function M.tree_version(root)
    -- Observe replacement of the workspace tree without reading its contents.
    local stat = vim.uv.fs_stat(vim.fs.joinpath(root, ".plastic", "plastic.wktree"))

    if stat then
        return { stat.ino, stat.size, stat.mtime }
    end
end

function M.read(root)
    local identity = metadata(root, "plastic.workspace")
    local selector, repository, server = M.selector(metadata(root, "plastic.selector"))

    return {
        root = root,
        name = identity[1],
        guid = identity[2],
        type = identity[3],
        repository = repository,
        server = server,
        selector = selector,
        branch = selector and selector.kind == "branch" and selector.name or nil,
    }
end

return M
