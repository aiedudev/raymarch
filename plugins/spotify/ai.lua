-- Only send our numbered mood descriptions to the model. The choice is
-- resolved here, never by executing a URI or script supplied by the model.
local playlists = {
    {"Ambient Relaxation", "37i9dQZF1DX3Ogo9pFvBkY", "ambient relaxation soft textures calm"},
    {"Peaceful Piano", "37i9dQZF1DX4sWSpwq3LiO", "peaceful piano gentle keys"},
    {"Jazz Vibes", "37i9dQZF1DX0SM0LYsmbMT", "jazzy lofi beats lo fi"},
    {"Rock Classics", "37i9dQZF1DWXRqgorJj26U", "classic rock guitar"},
    {"RapCaviar", "37i9dQZF1DX0XUsuxWHRQd", "rap hip hop hiphop"},
    {"Brain Food", "37i9dQZF1DWXLeA8Omikj7", "brain food background beats coding"},
    {"Dark Ambient", "37i9dQZF1DX7XfRr4cb6cr", "dark ambient ominous eerie"},
    {"TECHNO BUNKER", "37i9dQZF1DX6J5NfMJS675", "techno warehouse rave"},
    {"mint", "37i9dQZF1DX4dyzvuaRJ0n", "edm electronic festival"},
    {"Housewerk", "37i9dQZF1DXa8NOEUWPn9W", "house music club"},
    {"Indie Chillout", "37i9dQZF1DX9B1hu73DioC", "indie chill alternative"},
    {"Classical Essentials", "37i9dQZF1DWWEJlAGA9gs0", "classical orchestra symphony"},
    {"Jazz Classics", "37i9dQZF1DXbITWG1ZJKYt", "jazz classics trumpet saxophone"},
    {"All Out 70s", "37i9dQZF1DWTJ7xPn4vNaz", "70s seventies"},
    {"All Out 90s", "37i9dQZF1DXbTxeAdrVG2l", "90s nineties"},
    {"Today’s Top Hits", "37i9dQZF1DXcBWIGoYBM5M", "pop hits chart"},
    {"Beast Mode", "37i9dQZF1DX76Wlfdnj7AP", "workout gym running energetic motivation"},
    {"Metal Essentials", "37i9dQZF1DWWOaP4H0w5b0", "metal heavy"},
    {"Country Gold", "37i9dQZF1DWYnwbYQ5HnZU", "country americana"},
    {"Bossa Nova Classics", "37i9dQZF1DWWgccrbg3zbJ", "bossa nova brazil cafe"},
    {"70s Soul Classics", "37i9dQZF1DWULEW2RfoSCi", "soul motown funk"},
    {"Reggae Classics", "37i9dQZF1DXbSbnqxMTGx9", "reggae ska"},
    {"Viva Latino Presents: Best Latin Songs of 2026", "37i9dQZF1DX8L1VmOcEBjS", "latin latino reggaeton"},
    {"Blues Classics", "37i9dQZF1DXd9rSDyQguIk", "blues"},
    {"Alternative 90s", "37i9dQZF1DXaLI8a395lse", "grunge 90s alternative"},
    {"Dreamy Forest Music", "37i9dQZF1DXdzGIPNRTvyN", "nature forest rain birds"},
    {"Electronic Focus", "37i9dQZF1DX0wMD4IoQ5aJ", "electronic focus concentration"},
    {"Floating Through Space", "37i9dQZF1DX1n9whBbBKoL", "space ambient cosmic floating"},
    {"Chill Tracks", "37i9dQZF1DX6VdMW310YC7", "chill downtempo mellow"},
    {"K-Pop ON! (온)", "37i9dQZF1DX9tPFwDMOaN1", "kpop k pop korean"},
    {"This Is Brian Eno", "37i9dQZF1DZ06evO4C4Xm0", "brian eno"},
    {"All Out 2000s", "37i9dQZF1DX4o1oenSJRJd", "2000s y2k"},
    {"Dance Party", "37i9dQZF1DXaXB8fQg7xif", "dance party upbeat"},
    {"Deep Focus", "37i9dQZF1DWZeKCadgRdKQ", "deep focus study work reading"},
    {"Sleep", "37i9dQZF1DWZd79rJ6a7lp", "sleep bedtime sleeping"},
    {"Acoustic Covers", "37i9dQZF1DWXmlLSKkfdAk", "acoustic covers singer songwriter"},
    {"Classical Focus", "37i9dQZF1DXd5zUwdn6lPb", "classical focus study"},
}

local function prompt()
    local lines = {
        "Choose the musical mood that best matches the request. Reply with its number alone.",
        "For an exact song or artist not listed, or no reasonable match, reply 0."
    }
    for i, row in ipairs(playlists) do lines[#lines+1] = i .. ": " .. row[3] end
    return table.concat(lines, "\n")
end

local function keywords(text)
    local best, score = nil, 0
    local words = {}
    for word in text:lower():gmatch("%w+") do
        if #word > 1 and word ~= "music" then words[word] = true end
    end
    for i, row in ipairs(playlists) do
        local matches = 0
        for word in row[3]:gmatch("%w+") do
            if words[word] then matches = matches + 1 end
        end
        if matches > score then best, score = i, matches end
    end
    return best
end

local function selectPlaylist(input)
    local number = tonumber(input.answer:match("^%s*(%d+)%s*$") or "")
    if number == 0 then return nil end
    local row = playlists[number] or playlists[keywords(input.query)]
    if row then return {name = row[1], id = row[2]} end
end

return {prompt = prompt, select = selectPlaylist, count = function() return #playlists end}
