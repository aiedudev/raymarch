-- Build install arguments and interpret the searches and progress shared by all brew jobs.
local function command(words)
    if #words < 2 or words[1]:lower() ~= "brew" then return nil end
    local action = words[2]:lower()
    if action == "rm" or action == "remove" then action = "uninstall" end
    if action ~= "upgrade" and (#words < 3 or (action ~= "install" and action ~= "uninstall")) then
        return nil
    end
    local args = {}
    for i = 3, #words do args[#args+1] = words[i] end
    return {action = action, args = args}
end

local function shorten(s)
    if utf8.len(s) > 60 then return s:sub(1, utf8.offset(s, 60)-1) .. "…" end
    return s
end

local function download(url)
    local path = url:gsub("[?#].*$", ""):gsub("^[%w+.-]+://[^/]*", "")
    local name = path:match("([^/]+)/blobs/") or path:match("([^/]+)/*$") or url
    local decoded = name:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
    return utf8.len(decoded) and decoded or name
end

local function package(path)
    local name, version = path:match("Cellar/([^/]+)/([^/]+)")
    if not name then name, version = path:match("Caskroom/([^/]+)/([^/]+)") end
    if name then return name .. " " .. version end
end

local function status(line)
    local rest = line:match("^==> (.*)")
    if rest then
        local url = rest:match("^Downloading (.*)")
        if url then return "Downloading " .. download(url) end
        local file = rest:match("^Pouring (.*)")
        if file then return "Pouring " .. (file:match("^(.-)%-%-") or file) end
        return shorten(rest)
    end
    rest = line:match("^🍺%s*(.*)")
    if rest then
        local path, detail = rest:match("^(.-): (.*)")
        local pkg = package(path or rest)
        return pkg and "Installed " .. pkg .. (detail and " (" .. detail .. ")" or "") or shorten(rest)
    end
    rest = line:match("^Uninstalling (/.*)")
    if rest then
        local pkg = package(rest:match("^(.-)%.%.%.") or rest)
        local detail = rest:match("(%(.*)")
        return pkg and "Removed " .. pkg .. (detail and " " .. detail or "") or shorten(line)
    end
    rest = line:match("^Warning: (.*)") or line:match("^Error: (.*)")
    if rest then return shorten(rest) end
end

local function symbols(lines)
    local result = {}
    for i, line in ipairs(lines) do
        if line:match("^Error: ") or line:match("^%[exited with") then
            result[i] = "xmark.octagon"
        elseif line:match("^Warning: ") then
            result[i] = "exclamationmark.triangle"
        elseif line:match("^==> ") or line:match("^🍺") then
            result[i] = "arrow.right.circle"
        else
            result[i] = "text.alignleft"
        end
    end
    return result
end

local function progress(lines)
    local result = {error = false}
    for _, line in ipairs(lines) do
        local summary = status(line)
        if summary then result.latest = summary end
        if line:match("^Error: ") then
            result.error = true
            result.reason = summary
        end
    end
    return result
end

return {
    command = command,
    progress = progress,
    symbols = symbols,
    arguments = function(args)
        if #args == 0 then return {} end
        local out = {"install"}
        for _, arg in ipairs(args) do out[#out+1] = arg end
        return out
    end,
    completion = function(job)
        if job.last:match("^Installed") or job.last:find("already installed", 1, true) or job.last:match("^Removed") then
            return job.last
        end
        return "Installed " .. table.concat(job.args, " ")
    end,
}
