-- luajit tests/run.lua, from the folder of the script. Needs no player.

local matroska = require "matroska"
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

print(("%d tests, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
