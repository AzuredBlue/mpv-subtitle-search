-- Turns raw subtitle events into the list that is shown: plain text, each line once, signs and
-- songs marked. Knows nothing of files or the player.

local FRAME_GAP = 0.05 -- seconds without a line that nobody sees

local SIGN_WORDS = { sign = true, signs = true, title = true }
local SONG_WORDS = {
    song = true, songs = true, lyrics = true, karaoke = true,
    op = true, ed = true, opening = true, ending = true,
}

-- Signs often keep the style of the dialogue, but are placed and dressed by hand.
-- A place alone proves nothing: people talk there too.
local function is_dressed_sign(text)
    local placed = text:find("\\pos%(") or text:find("\\move%(")
    local dressed = text:find("\\blur") or text:find("\\bord0") or text:find("\\fn") or text:find("\\f[ar]")
    return placed and dressed
end

-- "Sign", "Song", or nil for dialogue and whatever is not certain.
local function kind_of(event)
    if not event.style then return end
    for word in event.style:lower():gmatch("%a+") do
        if SIGN_WORDS[word] then return "Sign" end
        if SONG_WORDS[word] then return "Song" end
    end
    if is_dressed_sign(event.text) then return "Sign" end
end

-- Drops override tags, and what stands between \p1 and \p0: drawings, not words.
local function without_tags(text)
    local parts, drawing, pos = {}, false, 1
    for first, tags, after in text:gmatch("(){([^{}]*)}()") do
        if not drawing then parts[#parts + 1] = text:sub(pos, first - 1) end
        for level in tags:gmatch("\\p%s*(%d+)") do drawing = tonumber(level) > 0 end
        pos = after
    end
    if not drawing then parts[#parts + 1] = text:sub(pos) end
    return table.concat(parts)
end

local function plain(text)
    text = without_tags(text)
        :gsub("\\[Nnh]", " ")
        :gsub("<[bB][rR]%s*/?>", " ")
        :gsub("</?[bBiIuUsS]>", "")
        :gsub("</?[fF][oO][nN][tT][^<>]*>", "")
        :gsub("[%s%c]+", " ")
    return text:match("^%s*(.-)%s*$")
end

local function by_time(a, b)
    if a.start ~= b.start then return a.start < b.start end
    return a.index < b.index
end

local function readable(events)
    local list = {}
    for i, event in ipairs(events) do
        local text = plain(event.text)
        if text ~= "" then
            list[#list + 1] = {
                index = i,
                start = event.start,
                stop = event["end"] or event.start,
                text = text,
                style = event.style,
                kind = kind_of(event),
            }
        end
    end
    table.sort(list, by_time)
    return list
end

local function is_fragment(line)
    local letters = #line.text:gsub("[\128-\191]", "")
    return line.style and line.style ~= "" and letters <= 3
end

-- Karaoke may come as one event per syllable. At least six short ones of a style that start
-- together, four of them different, become one line.
local function join_syllables(list)
    local groups, result = {}, {}
    for _, line in ipairs(list) do
        if is_fragment(line) then
            local key = line.style .. "\0" .. line.start
            local group = groups[key] or { seen = {}, different = 0 }
            groups[key], line.group = group, group
            group[#group + 1] = line
            if not group.seen[line.text] then
                group.seen[line.text], group.different = true, group.different + 1
            end
        end
    end
    for _, line in ipairs(list) do
        local group = line.group
        if not group or #group < 6 or group.different < 4 then
            result[#result + 1] = line
        elseif line == group[1] then
            local texts = {}
            for i, part in ipairs(group) do
                texts[i] = part.text
                line.stop = math.max(line.stop, part.stop)
            end
            line.text = table.concat(texts)
            result[#result + 1] = line
        end
    end
    return result
end

-- Signs that move, and effects in layers, repeat their text for every step. What follows
-- without a visible gap is one line on the screen. Someone who says it again leaves a gap.
local function merge_repeats(list)
    local latest, result = {}, {}
    for _, line in ipairs(list) do
        local same = latest[line.text]
        if same and line.start <= same.stop + FRAME_GAP then
            same.stop = math.max(same.stop, line.stop)
        else
            latest[line.text] = { start = line.start, stop = line.stop, text = line.text, kind = line.kind }
            result[#result + 1] = latest[line.text]
        end
    end
    return result
end

local lines = {}

-- Takes { start, end, text, style } and returns { start, stop, text, kind }, in order of time.
function lines.build(events)
    return merge_repeats(join_syllables(readable(events)))
end

-- Index of the line spoken last at `time`. A sign counts only when nobody has spoken yet.
function lines.active(list, time)
    local sign
    for i = #list, 1, -1 do
        if list[i].start <= time then
            if not list[i].kind then return i end
            sign = sign or i
        end
    end
    return sign or 1
end

return lines
