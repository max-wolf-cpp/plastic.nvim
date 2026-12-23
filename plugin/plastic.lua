if vim.g.loaded_plastic then
    return
end

vim.g.loaded_plastic = true
require("plastic.workspace").setup()

local commands = {
    status = "open",
    checkin = "checkin",
    refresh = "refresh",
    close = "close",
    toggle = "toggle",
    cancel = "cancel",
}

vim.api.nvim_create_user_command("Plastic", function(opts)
    local command = opts.args == "" and "status" or opts.args
    local action = commands[command]

    if not action then
        error("Plastic: unknown command " .. command)
    end

    require("plastic")[action]()
end, {
    nargs = "?",
    desc = "Plastic SCM workspace status",
    complete = function(prefix)
        return vim.tbl_filter(function(name)
            return vim.startswith(name, prefix)
        end, vim.tbl_keys(commands))
    end,
})
