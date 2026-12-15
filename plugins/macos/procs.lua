-- Parse C-locale ps snapshots, rank by CPU use and search by process name or PID.
local function parse(input)
    local rows = {}
    for line in input.raw:gmatch("[^\r\n]+") do
        local pid, cpu, rss, identity = line:match("^%s*(%+?%d+)%s+(%S+)%s+(%+?%d+)%s+(.+)$")
        if identity then
            pid, cpu, rss = tonumber(pid), tonumber(cpu), tonumber(rss)
            identity = identity:gsub("%s+$", "")
            local command = identity:match("^%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+(.+)$")
            local name = command and command:match("([^/]+)/*$")
            if name and pid > 0 and pid <= 2147483647 and cpu and cpu >= 0 and cpu < math.huge
                and math.type(rss) == "integer" then
                rows[#rows + 1] = {pid = pid, cpu = cpu, residentKiB = rss, identity = identity, name = name}
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.cpu == b.cpu then return a.pid < b.pid end
        return a.cpu > b.cpu
    end)
    return rows
end

local function filter(input)
    local indices = {}
    for i, row in ipairs(input.rows) do
        if row.name:find(input.query, 1, true) or tostring(row.pid):find(input.query, 1, true) then
            indices[#indices + 1] = i
        end
    end
    return indices
end

return {parse = parse, filter = filter}
