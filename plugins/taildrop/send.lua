-- Parse Taildrop destinations in online-first order and prepare Tailscale file transfers.
local function trim(s)
    return s:match("^%s*(.-)%s*$")
end

local function targets(raw)
    local online, offline = {}, {}
    for line in raw:gmatch("[^\r\n]+") do
        local address, name, note = line:match("^([^\t]*)\t([^\t]*)\t?([^\t]*)")
        if address then
            address, name, note = trim(address), trim(name), trim(note)
            if address ~= "" and not address:find(" ") and name ~= "" then
                local available = not note:match("^offline")
                local group = available and online or offline
                group[#group+1] = {address = address, name = name, note = note, online = available}
            end
        end
    end
    for _, device in ipairs(offline) do online[#online+1] = device end
    return online
end

local function send(input)
    if #input.paths == 0 or input.name == "" or input.name:match("^%-") then return {} end
    local args = {"file", "cp", "--update-interval=0"}
    for _, path in ipairs(input.paths) do args[#args+1] = path end
    args[#args+1] = input.name .. ":"
    return args
end

local function reason(input)
    local last
    for line in (input.stderr .. "\n" .. input.stdout):gmatch("[^\r\n]+") do
        local text = trim(line)
        if text ~= "" and not text:match("^Warning: client version") then last = text end
    end
    return last or "tailscale exited with " .. input.code
end

return {
    targets = targets, send = send, reason = reason,
    listing = function(_) return {"file", "cp", "--targets"} end,
}
