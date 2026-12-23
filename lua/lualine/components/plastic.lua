local component = require("lualine.component"):extend()
local statusline = require("plastic.statusline")

function component:init(options)
    component.super.init(self, options)
    require("plastic.workspace").setup()
end

function component:update_status()
    local label = statusline.render(self.options)
    return (label:gsub("%%", "%%%%"))
end

return component
