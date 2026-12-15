-- Select regular images and movies once across overlapping roots using native file type facts.
local function isMedia(file)
    return file.image or file.movie
end

local function media(files)
    local seen, indices = {}, {}
    for i, file in ipairs(files) do
        if file.regular and isMedia(file) and not seen[file.path] then
            seen[file.path] = true
            indices[#indices + 1] = i
        end
    end
    return indices
end

return {isMedia = isMedia, media = media}
