-- Exclude incomplete downloads and select the newest entry, breaking ties by path.
local function isPartial(extension)
    local partial = {crdownload = true, download = true, part = true, partial = true, opdownload = true}
    return partial[extension:lower()] == true
end

local function complete(extensions)
    local indices = {}
    for i, extension in ipairs(extensions) do
        if not isPartial(extension) then indices[#indices + 1] = i end
    end
    return indices
end

local function last(entries)
    local best
    for i, entry in ipairs(entries) do
        local previous = entries[best]
        if not previous or entry.added > previous.added
            or (entry.added == previous.added and entry.path < previous.path) then
            best = i
        end
    end
    return best or 0
end

return {isPartial = isPartial, complete = complete, last = last}
