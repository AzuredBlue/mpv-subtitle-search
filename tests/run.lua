-- luajit tests/run.lua, from the folder of the script. Needs no player.

local matroska = require "matroska"
local lines = require "lines"
local mkv = require "tests.mkv"

local count, failed = 0, 0
local function test(name, run)
    count = count + 1
    local ok, problem = xpcall(run, debug.traceback)
    if not ok then
        failed = failed + 1
        print("FAIL  " .. name .. "\n" .. problem)
    end
end

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

local function has(text, part)
    if not text or not text:find(part, 1, true) then
        error(("no %q in %s"):format(part, tostring(text)), 2)
    end
end

-- matroska.lua --------------------------------------------------------------

local function read(file)
    local path = os.tmpname()
    local handle = assert(io.open(path, "wb"))
    handle:write(file)
    handle:close()
    local events = matroska.read(path, 3)
    os.remove(path)
    return events
end

test("file: SRT, with the time from the block, the index or nowhere", function()
    local events = read(mkv("S_TEXT/UTF8", {
        { time = 1000, text = "First, line", duration = 200, cue_duration = 1 },
        { time = 1200, text = ("a"):rep(600), cue_duration = 200 }, -- more than is read at once
        { time = 1400, text = "Last" },
    }))
    same(#events, 3)
    same(events[1].text, "First, line")
    same(events[1].style, nil)
    same(events[1].start, 1)
    same(events[1]["end"], 1.2)
    same(events[2].text, ("a"):rep(600))
    same(events[2]["end"], 1.4)
    same(events[3].start, 1.4)
    same(events[3]["end"], nil)
end)

test("file: ASS and SSA, with their style", function()
    for _, codec in ipairs({ "S_TEXT/ASS", "S_TEXT/SSA" }) do
        local events = read(mkv(codec, { { time = 1000, text = "0,0,Top,,0,0,0,,Well, hello" } }))
        same(events[1].style, "Top")
        same(events[1].text, "Well, hello")
    end
end)

test("file: times in another unit", function()
    local events = read(mkv("S_TEXT/UTF8", { { time = 1000, text = "Hello", duration = 500 } }, { scale = 2000000 }))
    same(events[1].start, 2)
    same(events[1]["end"], 3)
end)

test("file: all lines or none", function()
    local lines = { { time = 1000, text = "First" }, { time = 2000, text = "Second" } }
    local whole = mkv("S_TEXT/UTF8", lines)
    same(#read(whole), 2)
    same(read(whole:sub(1, -3)), nil)
    same(read(mkv("S_TEXT/UTF8", lines, { compressed = true })), nil)
    same(read(mkv("S_TEXT/UTF8", lines, { no_index = true })), nil)
    same(read(mkv("S_TEXT/UTF8", lines, { wrong_index = true })), nil)
    same(read(mkv("S_HDMV/PGS", lines)), nil)
    same(matroska.read("/does/not/exist", 3), nil)
end)

-- lines.lua -----------------------------------------------------------------

local function event(start, stop, text, style)
    return { start = start, ["end"] = stop, text = text, style = style }
end

test("list: plain text", function()
    local function text(raw)
        local line = lines.build({ event(1, 2, raw) })[1]
        return line and line.text
    end
    same(text("{\\i1}One\\Ntwo\\nthree\\h<i>four</i>\n\1five"), "One two three four five")
    same(text("<font color=red>Red</font><br>line"), "Red line")
    same(text("Hello <sighs>"), "Hello <sighs>")
    same(text("{\\p1}m 1 1{\\p0}Voice"), "Voice")
    same(text("{\\p10}m 0 0"), nil)
    same(text("  {\\an1} "), nil)
end)

test("list: tells signs and songs from dialogue", function()
    local function kind(style, text)
        return lines.build({ event(1, 2, text or "Text", style) })[1].kind
    end
    same(kind("sign_generic"), "Sign")
    same(kind("OP-Romaji"), "Song")
    same(kind("Default"), nil)
    same(kind("Top"), nil)
    same(kind(nil), nil)
    same(kind("Default", "{\\blur0.2\\move(1,2,3,4)}Shop"), "Sign")
    same(kind("Default", "{\\an2\\pos(1,2)}Hello"), nil) -- people talk there too
end)

test("list: a sign that moves is one line, also next to another", function()
    local events = {}
    for i = 0, 49 do
        for _, name in ipairs({ "North", "South" }) do
            events[#events + 1] = event(i * 0.4, (i + 1) * 0.4, name, "Signs")
        end
    end
    local list = lines.build(events)
    same(#list, 2)
    same(list[1].text, "North")
    same(list[1].start, 0)
    same(list[1].stop, 20)
end)

test("list: words that are said again stay", function()
    same(#lines.build({ event(6, 7, "Again"), event(7.5, 8, "Again") }), 2)
end)

test("list: karaoke by syllable is one line", function()
    local events = {}
    for letter in ("abbcde"):gmatch(".") do events[#events + 1] = event(12, 14, letter, "OP") end
    local list = lines.build(events)
    same(#list, 1)
    same(list[1].text, "abbcde")
    same(#lines.build({ event(1, 2, "No", "Top"), event(1, 2, "Yes", "Top") }), 2)
end)

test("list: the active line is the one spoken last", function()
    local list = lines.build({
        event(1, 9, "Shop", "Sign"), event(2, 3, "First"), event(4, 5, "Second"), event(4.5, 8, "Door", "Sign"),
    })
    same(lines.active(list, 0), 1)
    same(lines.active(list, 1.5), 1) -- nobody has spoken yet
    same(lines.active(list, 2.5), 2)
    same(lines.active(list, 3.5), 2)
    same(lines.active(list, 7), 3)
end)

print(("%d tests, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
