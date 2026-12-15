-- Select the strongest access point per SSID and order networks for the join panel.
local function list(networks)
    local best, order = {}, {}
    for i, network in ipairs(networks) do
        local name = network.ssid
        if name ~= "" then
            local previous = best[name]
            if not previous or network.rssi > networks[previous].rssi then
                best[name] = i
            end
        end
    end
    for _, i in pairs(best) do
        order[#order + 1] = i
    end
    table.sort(order, function(i, j)
        local a, b = networks[i], networks[j]
        if a.current ~= b.current then return a.current end
        if a.known ~= b.known then return a.known end
        -- Group by 10 dBm so small signal fluctuations don't shuffle the rows.
        local x, y = a.rssi // 10, b.rssi // 10
        if x ~= y then return x > y end
        return a.nameOrder < b.nameOrder
    end)
    return order
end

return { list = list }
