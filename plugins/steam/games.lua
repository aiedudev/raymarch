-- Read Valve library and game metadata and construct Steam launch URLs.
local function values(input)
    local key, out = input.key:lower(), {}
    for line in input.raw:gmatch("[^\r\n]+") do
        local field, value = line:match('^[^"]*"([^"]*)"[^"]*"([^"]*)"')
        if field and field:lower() == key then out[#out+1] = value:gsub("\\\\", "\\") end
    end
    return out
end

local function game(input)
    local function first(key)
        return values({raw = input.raw, key = key})[1]
    end
    local id, name = first("appid"), first("name")
    -- Steamworks Common Redistributables is installed alongside games.
    if not id or not id:match("^%d+$") or id == "228980" or not name or name == "" then return nil end
    return {appID = id, name = name, folder = input.library .. "/steamapps/common/" .. (first("installdir") or name)}
end

return {
    values = values,
    game = game,
    launch = function(id)
        return id:match("^%d+$") and "steam://rungameid/" .. id or ""
    end,
}
