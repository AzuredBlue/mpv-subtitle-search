-- luajit tests/run.lua, from the folder of the script. Needs no player.

local matroska = require "matroska"
local lines = require "lines"
local mkv = require "tests.mkv"
local player = require "tests.player"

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

-- main.lua ------------------------------------------------------------------

local SKIN = "user-data/expressive-osc/ui"

local function start(props)
    return player(props, {
        event(1, 3, "Hello", "Default"), event(2, 4, "Shop", "Sign"),
        event(6, 7, "Again", "Default"), event(3700, 3701, "Late", "Default"),
    })
end

test("player: says why there is no list", function()
    local M = start()
    M.props["current-tracks/sub"] = nil
    M.search()
    has(M.message, "No subtitle track")
    M.props["current-tracks/sub"] = { id = 1, codec = "dvd_subtitle" }
    M.search()
    has(M.message, "Picture")
    M.props["current-tracks/sub"] = { id = 1, codec = "subrip", external = true }
    M.search()
    has(M.message, "No subtitle lines")
    package.loaded["mp.input"].select = nil
    M.search()
    has(M.message, "mp.input")
end)

test("player: the menu of expressive-osc", function()
    local M = start({ [SKIN] = {}, ["time-pos"] = 4.75, ["sub-delay"] = 0.25 })
    M.search()
    same(M.command[2], "expressive_osc")
    same(M.command[3], "open-menu")
    local items = M.command[4].items
    same(items[1].active, true)
    same(items[1].hint, "00:01")
    same(items[2].hint, "Sign  00:02")
    same(items[4].hint, "1:01:40")
    same(items[2].value[4], "2.000")
    has(M.log, "whole: 4 events, 4 entries in ")
end)

test("player: the open menu follows, until a line is chosen", function()
    local M = start({ [SKIN] = {}, ["time-pos"] = 2 })
    M.search()
    M.command = nil
    M.next_line()
    same(M.command, nil)
    M.props["time-pos"] = 6.5
    M.next_line()
    same(M.command[3], "update-menu")
    same(M.command[4].items[1].active, false)
    same(M.command[4].items[3].active, true)
    M.jump("1.000")
    M.command = nil
    M.props["time-pos"] = 1
    M.next_line()
    same(M.command, nil)
end)

test("player: the list of mpv", function()
    local M = start({ ["time-pos"] = 6.5 })
    M.search()
    same(M.input.default_item, 3)
    same(M.input.items[2], "Sign  00:02  Shop")
    M.search()
    same(M.input, nil)
end)

test("player: seeks to the line, and on when it lands a frame early", function()
    local M = start({ [SKIN] = {}, ["sub-delay"] = 0.25 })
    M.search()
    M.jump("2.000")
    same(M.command[1], "seek")
    same(M.command[2], 2.25)
    same(M.command[3], "absolute+exact")
    M.props["time-pos"] = 2.248
    M.events["playback-restart"]()
    assert(M.command[2] > 2.25 and M.command[2] < 2.254)
end)

test("player: speed scales subtitle time before delay, in both directions", function()
    for _, speed in ipairs({ 0.5, 2 }) do
        local M = start({ [SKIN] = {}, ["sub-speed"] = speed, ["sub-delay"] = 0.25,
            ["time-pos"] = 6 * speed + 0.25 })
        M.search()
        same(M.command[4].items[3].active, true)
        M.props["time-pos"] = 1 * speed + 0.25
        M.next_line()
        same(M.command[4].items[1].active, true)
        M.jump("6.000")
        same(M.command[2], 6 * speed + 0.25)
    end
end)

test("player: a speed change updates timestamps even on the same line", function()
    local M = start({ [SKIN] = {}, ["time-pos"] = 0 })
    M.search()
    M.props["sub-speed"] = 2
    M.speed_changed()
    same(M.command[3], "update-menu")
    same(M.command[4].items[3].hint, "00:12")
end)

test("player: an old track finishing cannot open or refill a menu", function()
    for _, props in ipairs({ {}, { [SKIN] = {} }, { [SKIN] = {}, ["sub-lines"] = { event(1, 2, "Old") } } }) do
        local M = start(props)
        M.slow = true
        M.search()
        M.command = nil
        M.props.sid = 2
        M.props["current-tracks/sub"] = { id = 2, external = true }
        M.wait()
        same(M.input, nil)
        same(M.command, nil)
    end
end)

test("player: reads a file once", function()
    local M = start({ [SKIN] = {} })
    M.search()
    M.search()
    same(M.reads, 1)
    M.events["start-file"]()
    M.search()
    same(M.reads, 2)
end)

local function loaded() return { ["time-pos"] = 6.5, ["sub-lines"] = { event(6, 7, "Again") } } end

test("player: opens at once with what mpv has, the rest comes later", function()
    local props = loaded()
    props[SKIN] = {}
    local M = start(props)
    M.slow = true
    M.search()
    same(M.command[3], "open-menu")
    same(#M.command[4].items, 1)
    M.wait()
    same(M.command[3], "update-menu")
    same(#M.command[4].items, 4)
    same(M.command[4].items[3].active, true)
end)

test("player: reads ahead once the video plays", function()
    local M = start(loaded())
    M.events["playback-restart"]()
    same(M.reads, 1)
    same(M.input, nil)
    M.search()
    same(#M.input.items, 4)
    M.events["playback-restart"]()
    same(M.reads, 1)
end)

test("player: opens when there is something to show", function()
    local M = start({ [SKIN] = {} })
    M.slow = true
    M.events["playback-restart"]()
    M.search()
    same(M.command, nil)
    M.wait()
    same(M.command[3], "open-menu")
    same(#M.command[4].items, 4)
end)

test("player: the list of mpv keeps what was typed when the rest comes", function()
    local M = start(loaded())
    M.slow = true
    M.search()
    same(#M.input.items, 1)
    M.typed, M.cursor = "aga", 4
    M.wait()
    same(#M.input.items, 4)
    same(M.input.default_text, "aga")
    same(M.input.cursor_position, 4)
    M.input.submit(1)
    same(M.command[2], 1)
end)

test("player: a closed list stays closed when the rest comes", function()
    local M = start(loaded())
    M.slow = true
    M.search()
    M.search()
    M.wait()
    same(M.input, nil)
    M.search()
    same(#M.input.items, 4)
    same(M.reads, 1)
end)

test("player: stops reading when another file starts", function()
    local M = start(loaded())
    M.slow = true
    M.search()
    M.events["start-file"]()
    M.wait()
    same(M.input, nil)
    M.slow = false
    M.search()
    same(M.reads, 2)
end)

test("player: what mpv has, when the file cannot be read", function()
    local props = loaded()
    props[SKIN] = {}
    local M = start(props)
    M.props.path = "https://example.com/video.mkv"
    M.search()
    same(M.command[4].items[1].title, "Again")
    same(M.reads, 0)
    M.props["sub-lines"][2] = event(8, 9, "New")
    M.next_line()
    same(M.command[3], "update-menu")
    same(#M.command[4].items, 2)

    M.events["start-file"]()
    M.props.path = "sample.mkv"
    M.props["current-tracks/sub"].metadata = { NUMBER_OF_FRAMES = "999" } -- lines are missing in the index
    M.search()
    same(M.reads, 1)
    same(M.command[3], "open-menu")
    same(#M.command[4].items, 2)
    M.events["playback-restart"]()
    same(M.reads, 1) -- once is enough
end)

print(("%d tests, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
