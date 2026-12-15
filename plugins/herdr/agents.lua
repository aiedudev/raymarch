-- Select and prioritize live Herdr agents and prepare hc and herdr-app commands.
local function rank(status)
    return ({blocked = 0, done = 1, working = 2})[status] or 3
end

local function stringValue(value)
    if type(value) == "string" then return value end
end

local function agents(list)
    local out = {}
    for _, t in ipairs(type(list.terminals) == "table" and list.terminals or {}) do
        if type(t) == "table" and stringValue(t.address) and (stringValue(t.state) or "live") == "live" then
            local status = stringValue(t.status) or (type(t.status) == "table" and stringValue(t.status.state))
            if status then
                out[#out+1] = {
                    address = t.address, app = stringValue(t.agent) or "agent", status = status,
                    place = stringValue(t.where) or "", cwd = stringValue(t.cwd),
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if rank(a.status) ~= rank(b.status) then return rank(a.status) < rank(b.status) end
        if a.place ~= b.place then return a.place < b.place end
        return a.address < b.address
    end)
    return out
end

return {
    agents = agents,
    rank = rank,
    list = function(_) return {"ls", "--json"} end,
    get = function(t) return {"get", t.address, "--json"} end,
    read = function(t) return {"read", t.address} end,
    send = function(t) return {"send", t.address, t.text} end,
    focus = function(t) return {"do", "agent.focus", "--terminal", t.address} end,
}
