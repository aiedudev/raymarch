-- Plan one stroke per Swift grapheme, omitting trailing line breaks to avoid submitting a form.
local function strokes(characters)
    local newline = {
        ["\r\n"] = true, ["\r"] = true, ["\n"] = true, ["\v"] = true, ["\f"] = true,
        ["\u{85}"] = true, ["\u{2028}"] = true, ["\u{2029}"] = true,
    }
    local last = #characters
    while newline[characters[last]] do last = last - 1 end
    local codes = {}
    for i = 1, last do
        local c = characters[i]
        -- Zero emits the original text, 36 is Return and 48 is Tab.
        codes[i] = newline[c] and 36 or c == "\t" and 48 or 0
    end
    return codes
end

return {strokes = strokes}
