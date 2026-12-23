local M = {}

local defaults = {
    cm_path = "cm",
    status = {
        layout = "tab",
        show_private = true,
        show_hints = true,
        icons = true,
    },
    checkin = {
        layout = "split",
        spell_check = true,
    },
    sections = {
        changed = { folded = false },
        added = { folded = false },
        deleted = { folded = false },
        moved = { folded = false },
        checked_out = { folded = true },
        private = { folded = true },
        other = { folded = false },
    },
    keymaps = {
        use_defaults = true,
        status = {},
        checkin = {},
    },
}

M.options = vim.deepcopy(defaults)

function M.setup(opts)
    vim.validate("opts", opts, "table", true)

    local options = vim.tbl_deep_extend("force", defaults, opts or {})
    local layouts = { tab = true, split = true, vsplit = true, current = true }

    assert(layouts[options.status.layout], "plastic: invalid status.layout")
    assert(layouts[options.checkin.layout], "plastic: invalid checkin.layout")
    vim.validate("checkin.spell_check", options.checkin.spell_check, "boolean")
    assert(type(options.cm_path) == "string" and options.cm_path ~= "", "plastic: expected an executable in cm_path")

    for name, section in pairs(options.sections) do
        assert(defaults.sections[name], "plastic: unknown section " .. name)
        vim.validate("sections." .. name .. ".folded", section.folded, "boolean")
    end

    for _, field in ipairs({ "show_private", "show_hints", "icons" }) do
        vim.validate("status." .. field, options.status[field], "boolean")
    end

    vim.validate("keymaps.use_defaults", options.keymaps.use_defaults, "boolean")

    for _, scope in ipairs({ "status", "checkin" }) do
        local mappings = options.keymaps[scope]
        vim.validate("keymaps." .. scope, mappings, "table")

        for action, key in pairs(mappings) do
            assert(key == false or type(key) == "string", "plastic: expected key or false for " .. action)
        end
    end

    M.options = options
end

function M.key(scope, name, default)
    local key = M.options.keymaps[scope][name]

    if key == nil and M.options.keymaps.use_defaults then
        key = default
    end

    if key and key ~= "" then
        return key
    end
end

return M
