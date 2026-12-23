local pending = require("plastic.pending")
local lpeg = vim.lpeg
local M = {}

local field = "\31"
local record = "\30"
local utf8 = (lpeg.utfR(1, 0xD7FF) + lpeg.utfR(0xE000, 0x10FFFF)) ^ 0 * -lpeg.P(1)

local columns = {
    "{status}",
    "{itemtype}",
    "{filetype}",
    "{relativepath}",
    "{oldpath}",
    "{similarity}",
    "{size}",
    "{revid}",
    "{changelist}",
}

local commands = {
    identity = 'gwp . --format="{wkname}' .. field .. '{guid}"',
    header = "status --header --machinereadable --compact --fieldseparator=" .. field,
    selector = "wi",
    xml = "status --header --xml --encoding=utf-8",
    pending = 'status --all --iscochanged --changelists --format="' .. table.concat(columns, field) .. record .. '"',
}

local function set_selector(info, kind, spec)
    local suffix = "@" .. info.repository .. "@" .. info.server

    if not spec or #spec <= #suffix or spec:sub(-#suffix) ~= suffix then
        return "Invalid workspace selector"
    end

    local name = spec:sub(1, -#suffix - 1)

    info.selector = { kind = kind:lower(), name = name }
    info.branch = info.selector.kind == "branch" and name or nil
end

local function xml_value(xml, tag)
    local value = xml:match("<" .. tag .. ">(.-)</" .. tag .. ">")

    if value then
        local entities = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }
        return (value:gsub("&(%a+);", entities))
    end
end

local function read_metadata(command, info, output)
    if command == "identity" then
        local fields = vim.split(output, field, { plain = true })

        if #fields ~= 2 or fields[1] == "" or fields[2] == "" then
            return "Invalid workspace identity"
        end

        info.name, info.guid = fields[1], fields[2]
    elseif command == "header" then
        local fields = vim.split(output, field, { plain = true })

        if fields[1] ~= "STATUS" or #fields ~= 4 or not tonumber(fields[2]) or fields[3] == "" or fields[4] == "" then
            return "Invalid workspace header"
        end

        info.changeset, info.repository, info.server = tonumber(fields[2]), fields[3], fields[4]
    elseif command == "selector" then
        local kind, spec = output:match("^(%S+)%s+(.+)$")
        return set_selector(info, kind, spec)
    elseif command == "xml" then
        local spec = output:match("<RepSpec>(.-)</RepSpec>") or ""
        local kind = xml_value(output, "WkConfigType")

        info.repository = xml_value(spec, "Name")
        info.server = xml_value(spec, "Server")
        info.changeset = tonumber(xml_value(output, "Changeset") or "")

        if not (info.repository and info.server and info.changeset and kind) then
            return "Invalid XML workspace header"
        end

        return set_selector(info, kind, xml_value(output, "WkConfigName"))
    end
end

local Decoder = {}
Decoder.__index = Decoder

function M.new(info, on_header)
    local steps = {}

    if not info.name or not info.guid then
        table.insert(steps, "identity")
    end

    if info.branch then
        table.insert(steps, "header")
        table.insert(steps, "selector")
    else
        table.insert(steps, "xml")
    end

    table.insert(steps, "pending")

    local input = {}

    for _, step in ipairs(steps) do
        table.insert(input, commands[step])
    end

    table.insert(input, "exit\n")

    return setmetatable({
        info = vim.deepcopy(info),
        on_header = on_header,
        stdin = table.concat(input, "\n"),
        steps = steps,
        index = 1,
        fragment = "",
        lines = {},
        items = {},
    }, Decoder)
end

function Decoder:line(line)
    local step = self.steps[self.index]

    if not step then
        return line ~= "" and "Unexpected output after status" or nil
    end

    if not utf8:match(line) then
        return "Invalid UTF-8 in cm output"
    end

    local code = line:match("^CommandResult (%-?%d+)$")

    if code then
        local output = table.concat(self.lines, "\n")

        if code ~= "0" then
            return ("cm %s failed (%s) %s"):format(step, code, output:sub(1, 512))
        end

        if step == "pending" and output ~= "" then
            return "Incomplete Pending Changes record"
        end

        local err = read_metadata(step, self.info, output)

        if err then
            return err
        end

        self.lines = {}
        self.index = self.index + 1

        if self.steps[self.index] == "pending" and self.on_header then
            self.on_header(self.info)
        end
    elseif step == "pending" and line:sub(-1) == record then
        -- A filename may contain line breaks. Only RS ends a pending record.
        table.insert(self.lines, line:sub(1, -2))

        local data = table.concat(self.lines, "\n")
        local fields = vim.split(data, field, { plain = true })
        local item, err = pending.parse(fields, self.info.root)

        if not item then
            return err
        end

        table.insert(self.items, item)
        self.lines = {}
    elseif line ~= "" or #self.lines > 0 then
        table.insert(self.lines, line)
    end
end

function Decoder:feed(chunk)
    if self.error then
        return
    end

    local data = self.fragment .. chunk
    local start = 1

    while true do
        local stop = data:find("\n", start, true)

        if not stop then
            self.fragment = data:sub(start)
            return
        end

        local line = data:sub(start, stop - 1):gsub("\r$", "")
        self.error = self:line(line:gsub("^\239\187\191", ""))

        if self.error then
            return
        end

        start = stop + 1
    end
end

function Decoder:finish()
    if self.fragment ~= "" then
        self:feed("\n")
    end

    if self.error then
        return nil, self.error
    end

    if self.steps[self.index] then
        return nil, "Missing CommandResult for " .. self.steps[self.index]
    end

    return { info = self.info, items = self.items }
end

return M
