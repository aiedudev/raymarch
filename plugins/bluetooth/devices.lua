-- Group paired devices by connection and collect battery readings from system_profiler.
local function list(devices)
    local order = {}
    for i in ipairs(devices) do order[i] = i end
    table.sort(order, function(i, j)
        local a, b = devices[i], devices[j]
        if a.connected ~= b.connected then return a.connected end
        if a.nameOrder ~= b.nameOrder then return a.nameOrder < b.nameOrder end
        return a.address < b.address
    end)
    return order
end

local function percent(value)
    if type(value) == "string" then
        value = tonumber(value:match("^%s*([+-]?%d+)%%?%s*$"))
    end
    if type(value) == "number" and value >= 0 and value <= 100 then
        return math.tointeger(value)
    end
end

local components = {{"Main", ""}, {"Left", "L "}, {"Right", "R "}, {"Case", "Case "}}

local function reading(info)
    if type(info) ~= "table" or type(info.device_address) ~= "string" then return nil end
    local parts = {}
    for _, component in ipairs(components) do
        local level = percent(info["device_batteryLevel" .. component[1]])
        if level then parts[#parts + 1] = component[2] .. level .. "%" end
    end
    if #parts == 0 then return nil end
    return {address = info.device_address, label = table.concat(parts, " · ")}
end

local function batteries(controllers)
    local readings = {}
    for _, controller in ipairs(controllers) do
        local connected = controller.device_connected
        if type(connected) == "table" then
            for _, entry in ipairs(connected) do
                if type(entry) == "table" then
                    -- Display names can repeat, so return the address with each reading.
                    for _, info in pairs(entry) do
                        local value = reading(info)
                        if value then readings[#readings + 1] = value end
                    end
                end
            end
        end
    end
    return readings
end

return { list = list, batteries = batteries }
