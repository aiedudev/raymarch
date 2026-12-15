-- Interleave thesaurus senses, stripping usage labels and keeping multi-word choices intact.
local labels = {
    "British English", "North American English", "US English", "Canadian English",
    "Australian and New Zealand English", "Australian English", "New Zealand English",
    "Scottish English", "Irish English", "South African English", "Indian English",
    "informal", "formal", "literary", "archaic", "dated", "rare", "humorous",
    "derogatory", "vulgar slang", "slang", "dialect", "technical"
}

local function clean(text)
    text = text:match("^%s*(.-)%s*$")
    while text:find("^%b[]") do
        text = text:gsub("^%b[]%s*", "")
    end
    return (text:gsub("[.;]+$", ""):gsub("%s+$", ""))
end

local function stripLabels(group)
    while true do
        local before = group
        for _, label in ipairs(labels) do
            if group:find("^" .. label .. ",? ") then
                group = group:sub(#label + 1):gsub("^[, ]+", ""):gsub("[, ]+$", "")
                break
            end
        end
        if group == before then return group end
    end
end

local function choices(senses)
    -- The first group of every sense precedes regional or less common variants.
    local groups, result = {}, {}
    for i, sense in ipairs(senses) do
        local depth = 0
        for group in sense:gmatch("[^;]+") do
            depth = depth + 1
            groups[depth] = groups[depth] or {}
            for item in stripLabels(clean(group)):gmatch("[^,]+") do
                local term = clean(item)
                if term ~= "" then
                    table.insert(groups[depth], {sense = i, text = term})
                end
            end
        end
    end
    for _, group in ipairs(groups) do
        for _, choice in ipairs(group) do result[#result + 1] = choice end
    end
    return result
end

return { choices = choices }
