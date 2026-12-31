-- Lists every subtitle line of the video, to find a quote or to hear a line again.
-- input.conf: Ctrl+f script-binding mpv_subtitle_search/search
-- How long it took: mpv --msg-level=mpv_subtitle_search=v

local msg = require "mp.msg"
local utils = require "mp.utils"
local has_input, input = pcall(require, "mp.input")
local lines = require "lines"

local get = mp.get_property_native

local EARLY = 0.0051 -- an exact seek may stop this much before its target
local PICTURES = {
    hdmv_pgs_subtitle = true, dvd_subtitle = true, dvb_subtitle = true,
    xsub = true, pgs = true, vobsub = true,
}

local complete = {} -- lists of whole tracks in this file, by track id. False: cannot be read
local reading -- what reader.lua works on: number, id of the track, expected count of lines, start
local jobs = 0 -- given to reader.lua so far
local waiting -- the track whose list opens as soon as there is one: id
local menu -- the list shown last: track, list, active, open
local target -- time of the seek under way

-- Skins ---------------------------------------------------------------------

local function has_expressive()
    return get("user-data/expressive-osc/ui")
end

local function tell_expressive(...)
    mp.commandv("script-message-to", "expressive_osc", ...)
end

local function message(text)
    if has_expressive() then
        tell_expressive("message", text, "", "2")
    else
        mp.osd_message(text, 2)
    end
end

-- Where the lines come from -------------------------------------------------

local function log(source, events, list, start)
    local ms = (mp.get_time() - start) * 1000
    msg.verbose(("%s: %d events, %d entries in %.1f ms"):format(source, events, #list, ms))
end

-- What mpv has in memory: there at once, but only from where the video was started.
local function loaded_lines()
    local start = mp.get_time()
    local events = get("sub-lines") or {}
    local list = lines.build(events)
    log("loaded", #events, list, start)
    return list
end

-- Has every line of the track read from the file itself. That takes milliseconds, or seconds on a
-- hard disk. `complete` has the list afterwards.
local function read_whole(track)
    if complete[track.id] ~= nil or reading and reading.id == track.id then return end

    local path, number = get("path"), track["src-id"]
    local is_local = path and not path:find("://", 1, true) and not get("demuxer-via-network")
    if not is_local or track.external or not number then
        complete[track.id] = false
        return
    end

    if jobs == 0 then mp.commandv("load-script", utils.join_path(mp.get_script_directory(), "reader.lua")) end
    jobs = jobs + 1
    local expected = track.metadata and tonumber(track.metadata.NUMBER_OF_FRAMES)
    reading = { number = jobs, id = track.id, expected = expected, start = mp.get_time() }
    mp.set_property_native("user-data/mpv-subtitle-search/job",
        { number = jobs, path = path, track = number, owner = mp.get_script_name() })
end

-- Seeking -------------------------------------------------------------------

local function seek(time)
    target = time
    mp.commandv("seek", time, "absolute+exact")
end

-- The frame before the line has no text yet, so go on to the next one.
local function correct_seek()
    local wanted, position = target, get("time-pos")
    target = nil
    if not wanted or not position then return end
    local early = wanted - position
    if early > 0.00001 and early <= EARLY then
        mp.commandv("seek", position + EARLY, "absolute+exact")
    end
end

local function choose(start)
    if not menu or menu.track ~= get("sid") then return end
    menu.open = false
    seek(math.max(0, tonumber(start) * get("sub-speed", 1) + get("sub-delay", 0)))
end

-- The list ------------------------------------------------------------------

local function current_line(list)
    local time = get("time-pos", 0) - get("sub-delay", 0)
    return lines.active(list, (time + 0.01) / get("sub-speed", 1)) -- a frame may come a little before its line
end

local function hint(line, speed)
    local seconds = math.floor(line.start * speed)
    local time = ("%02d:%02d"):format(math.floor(seconds / 60) % 60, seconds % 60)
    if seconds >= 3600 then time = math.floor(seconds / 3600) .. ":" .. time end
    return line.kind and line.kind .. "  " .. time or time
end

-- `command` is open-menu or update-menu.
local function show_in_expressive(command)
    local items = {}
    menu.speed = get("sub-speed", 1)
    for i, line in ipairs(menu.list) do
        items[i] = {
            title = line.text,
            hint = hint(line, menu.speed),
            active = i == menu.active,
            value = { "script-message-to", mp.get_script_name(), "jump", ("%.3f"):format(line.start) },
        }
    end
    tell_expressive(command, utils.format_json({ title = "subtitles", items = items }))
end

-- `typed` and `cursor`: what stood in the list before, when it is opened again.
local function show_in_mpv(typed, cursor)
    local shown, items = menu, {}
    local speed = get("sub-speed", 1)
    for i, line in ipairs(shown.list) do items[i] = hint(line, speed) .. "  " .. line.text end
    input.select({
        prompt = "Search subtitles",
        items = items,
        default_item = shown.active,
        default_text = typed,
        cursor_position = cursor,
        submit = function(i) choose(shown.list[i].start) end,
        closed = function(...)
            shown.open = false
            if shown.on_closed then shown.on_closed(...) end
        end,
    })
end

local function open_menu(id, list)
    menu = { track = id, list = list, active = current_line(list), open = true, expressive = has_expressive() }
    if menu.expressive then show_in_expressive("open-menu") else show_in_mpv() end
end

-- Replaces the lines of the open list. What was typed stays.
local function refill(list)
    if menu.expressive then
        menu.list, menu.active = list, current_line(list)
        show_in_expressive("update-menu") -- ignored if it was closed
    else
        -- mpv can only open its list again, and tells what was typed when it closes
        menu.on_closed = function(typed, cursor)
            menu = { track = menu.track, list = list, active = current_line(list), open = true }
            show_in_mpv(typed, cursor)
        end
        input.terminate()
    end
end

-- Keeps the open list at the line that is spoken. Not in mpv's own: opening it for every line
-- would lose the selected one.
local function follow()
    if not menu or not menu.open or not menu.expressive or menu.track ~= get("sid") then return end
    local list = complete[menu.track] or lines.build(get("sub-lines") or {}) -- grows while mpv loads
    if current_line(list) ~= menu.active or #list ~= #menu.list or menu.speed ~= get("sub-speed", 1) then refill(list) end
end

-- The track is read, or cannot be.
local function show_whole(id)
    -- A slow read may finish after the user switched or disabled subtitles.
    if id ~= get("sid") then
        if waiting == id then waiting = nil end
        return
    end
    local list = complete[id]
    if waiting == id then
        waiting = nil
        if not list then return message("No subtitle lines available") end
        open_menu(id, list)
    elseif list and menu and menu.open and menu.track == id then
        refill(list)
    end
end

local function receive(number, count, json)
    local job = reading
    if not job or job.number ~= tonumber(number) then return end -- of the file before
    reading = nil
    count = tonumber(count)
    local list = utils.parse_json(json)
    log("whole", count, list, job.start)
    local lacks_some = job.expected and job.expected ~= count
    complete[job.id] = #list > 0 and not lacks_some and list
    show_whole(job.id)
end

-- Reads ahead as soon as the video plays, so that the list is there before anyone asks for it.
local function prepare()
    local track = get("current-tracks/sub")
    if track and not PICTURES[track.codec] then read_whole(track) end
end

local function search()
    waiting = nil
    if menu and menu.open and not menu.expressive then return input.terminate() end

    local track = get("current-tracks/sub")
    if not track then return message("No subtitle track selected") end
    if PICTURES[track.codec] then return message("Picture subtitles cannot be searched") end
    if not has_expressive() and not (has_input and input.select) then
        return message("Subtitle search requires mp.input")
    end

    local list = complete[track.id] or loaded_lines()
    if #list > 0 then
        open_menu(track.id, list)
    else
        waiting = track.id
    end
    read_whole(track)
    if waiting and complete[track.id] == false then show_whole(track.id) end
end

local function reset()
    if menu and menu.open and not menu.expressive then input.terminate() end
    complete, reading, waiting, menu, target = {}, nil, nil, nil, nil
end

mp.add_key_binding(nil, "search", search)
mp.register_script_message("jump", choose)
mp.register_script_message("read", receive)
mp.register_event("start-file", reset)
mp.register_event("playback-restart", function()
    correct_seek()
    follow()
    prepare()
end)
mp.observe_property("sub-text", "native", follow)
mp.observe_property("sub-speed", "native", follow)
mp.observe_property("sub-delay", "native", follow)
