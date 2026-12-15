-- List each PDF once across overlapping roots, newest first with path as the tie-breaker.
local function list(files)
    local seen, order = {}, {}
    for i, path in ipairs(files.paths) do
        if not seen[path] then
            seen[path] = true
            order[#order + 1] = i
        end
    end
    table.sort(order, function(i, j)
        local a, b = files.modified[i], files.modified[j]
        if a ~= b then return a > b end
        return files.paths[i] < files.paths[j]
    end)
    return order
end

return { list = list }
