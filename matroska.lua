-- Reads every line of a subtitle track from a local Matroska file, in milliseconds.
--
-- The index of the file (Cues) tells where each line is stored, so nothing around them is read.
-- Files come from anywhere: all that is damaged or unusual raises an error in here, and read()
-- then returns nil. Half a list would be worse than none.

local ID = {
    EBML = 0x1A45DFA3,
    Segment = 0x18538067,
    SeekHead = 0x114D9B74, Seek = 0x4DBB, SeekID = 0x53AB, SeekPosition = 0x53AC,
    Info = 0x1549A966, TimestampScale = 0x2AD7B1,
    Tracks = 0x1654AE6B, TrackEntry = 0xAE, TrackNumber = 0xD7, CodecID = 0x86, ContentEncodings = 0x6D80,
    Cues = 0x1C53BB6B, CuePoint = 0xBB, CueTime = 0xB3, CueTrackPositions = 0xB7,
    CueTrack = 0xF7, CueClusterPosition = 0xF1, CueRelativePosition = 0xF0, CueDuration = 0xB2,
    Cluster = 0x1F43B675, SimpleBlock = 0xA3, BlockGroup = 0xA0, Block = 0xA1, BlockDuration = 0x9B,
}
local FORMATS = {
    ["S_TEXT/UTF8"] = "srt",
    ["S_TEXT/ASS"] = "ass", ["S_TEXT/SSA"] = "ass", ["S_ASS"] = "ass", ["S_SSA"] = "ass",
}

local MB = 1024 * 1024
local MAX_HEADER, MAX_CUES, MAX_TEXT = 2 * MB, 16 * MB, 16 * MB
local MAX_LINE, MAX_LINES = 64 * 1024, 50000
local DEFAULT_SCALE = 1000000 -- nanoseconds per tick
local FIRST_READ = 512 -- bytes, enough for most lines

-- Numbers and elements in a string ------------------------------------------

local function uint(data, first, last)
    local value = 0
    for i = first, last do value = value * 256 + data:byte(i) end
    return value
end

-- A number that starts with its own length, and the position after it.
-- Ids keep the bit that marks the length, sizes and track numbers do not.
local function vint(data, pos, keep_marker)
    local first = data:byte(pos)
    assert(first > 0)
    local length, marker = 1, 128
    while first < marker do length, marker = length + 1, marker / 2 end
    local value = keep_marker and first or first - marker
    for i = pos + 1, pos + length - 1 do value = value * 256 + data:byte(i) end
    return value, pos + length
end

-- Id of the element at `pos`, first and last position of its content.
local function element(data, pos)
    local id, size_pos = vint(data, pos, true)
    local size, first = vint(data, size_pos)
    return id, first, first + size - 1
end

-- Iterates over the elements between two positions.
local function children(data, first, last)
    local pos = first or 1
    last = last or #data
    return function()
        if pos > last then return end
        local id, from, to = element(data, pos)
        assert(to <= last)
        pos = to + 1
        return id, from, to
    end
end

-- The values of all numbers between two positions, by id.
local function numbers(data, first, last)
    local values = {}
    for id, from, to in children(data, first, last) do
        if to - from < 8 then values[id] = uint(data, from, to) end
    end
    return values
end

-- Elements in the file ------------------------------------------------------

local function read_at(file, pos, size)
    assert(pos < 2 ^ 53 and file:seek("set", pos))
    return assert(file:read(size))
end

-- Id of the element at `pos`, where its content starts and its size.
local function locate(file, pos)
    local id, first, last = element(read_at(file, pos, 12), 1)
    return id, pos + first - 1, last - first + 1
end

local function content(file, pos, expected, limit)
    local id, start, size = locate(file, pos)
    assert(id == expected and size <= limit)
    local data = size == 0 and "" or read_at(file, start, size)
    assert(#data == size)
    return data
end

-- Where the parts of the segment are, from the table at its start.
-- That table may only point to a second one at the end of the file.
local function read_seek_head(file, pos, segment, places)
    local data = content(file, pos, ID.SeekHead, MAX_HEADER)
    for id, first, last in children(data) do
        if id == ID.Seek then
            local seek = numbers(data, first, last)
            local target, place = seek[ID.SeekID], segment + seek[ID.SeekPosition]
            if target == ID.SeekHead and not places.second_table then
                places.second_table = true
                read_seek_head(file, place, segment, places)
            else
                places[target] = places[target] or place
            end
        end
    end
end

-- Start of the segment, and the places of Info, Tracks and Cues in the file.
local function find_parts(file)
    local id, start, size = locate(file, 0)
    assert(id == ID.EBML)
    id, start, size = locate(file, start + size)
    assert(id == ID.Segment and start + size <= file:seek("end"))

    local segment, places, pos = start, {}, start
    for _ = 1, 32 do
        if places[ID.Info] and places[ID.Tracks] and places[ID.Cues] then break end
        id, start, size = locate(file, pos)
        if id == ID.Cluster then break end
        places[id] = pos
        if id == ID.SeekHead then read_seek_head(file, pos, segment, places) end
        pos = start + size
    end
    return segment, places
end

-- The parts -----------------------------------------------------------------

-- "ass", "srt" or nil. Compressed tracks have no format we can read.
local function track_format(data, wanted)
    for id, first, last in children(data) do
        local number, codec, encoded
        if id == ID.TrackEntry then
            for key, from, to in children(data, first, last) do
                if key == ID.TrackNumber then number = uint(data, from, to)
                elseif key == ID.CodecID then codec = data:sub(from, to)
                elseif key == ID.ContentEncodings then encoded = true end
            end
        end
        if number == wanted then return not encoded and FORMATS[codec] end
    end
end

-- Time and place of every line of the track.
local function read_cues(data, track)
    local cues = {}
    for id, first, last in children(data) do
        if id == ID.CuePoint then
            local time
            for key, from, to in children(data, first, last) do
                if key == ID.CueTime then
                    time = uint(data, from, to)
                elseif key == ID.CueTrackPositions then
                    local cue = numbers(data, from, to)
                    if cue[ID.CueTrack] == track then
                        cues[#cues + 1] = {
                            time = time,
                            cluster = cue[ID.CueClusterPosition],
                            offset = cue[ID.CueRelativePosition],
                            duration = cue[ID.CueDuration],
                        }
                    end
                end
            end
        end
    end
    assert(#cues <= MAX_LINES)
    return cues
end

-- Text of the block at `pos`, and its duration if it has one.
local function read_block(file, pos, track)
    local data = read_at(file, pos, FIRST_READ)
    local id, first, last = element(data, 1)
    assert(last - first < MAX_LINE)
    if last > #data then data = read_at(file, pos, last) end
    assert(#data >= last)

    local duration
    if id == ID.BlockGroup then
        local block_first, block_last
        for key, from, to in children(data, first, last) do
            if key == ID.Block then block_first, block_last = from, to
            elseif key == ID.BlockDuration then duration = uint(data, from, to) end
        end
        first, last = block_first, block_last
    else
        assert(id == ID.SimpleBlock)
    end

    -- track number, two bytes of time, one of flags, text
    local number, time_pos = vint(data, first)
    local flags = data:byte(time_pos + 2)
    local several_lines = flags % 8 >= 2
    assert(number == track and time_pos + 2 <= last and not several_lines)
    return data:sub(time_pos + 3, last), duration
end

-- Of ReadOrder, Layer, Style, Name, three margins, Effect and Text.
local function split_ass(line)
    local style, text = line:match("^[^,]*,[^,]*,([^,]*),[^,]*,[^,]*,[^,]*,[^,]*,[^,]*,(.*)$")
    return assert(style), text
end

-- Returns a function that tells the system which parts of the file are needed. The disk then
-- fetches them together, seven times as fast as one after the other. Linux with LuaJIT only.
local function disk_hints(file)
    local has_ffi, ffi = pcall(require, "ffi")
    if not has_ffi or ffi.os ~= "Linux" or not ffi.abi("64bit") then return function() end end
    pcall(ffi.cdef, "int fileno(void *); int posix_fadvise(int, int64_t, int64_t, int);")
    local descriptor, WILL_NEED = ffi.C.fileno(file), 3
    return function(pos, size) ffi.C.posix_fadvise(descriptor, pos, size, WILL_NEED) end
end

local function read(file, track)
    local segment, places = find_parts(file)
    local format = track_format(content(file, places[ID.Tracks], ID.Tracks, MAX_HEADER), track)
    assert(format)
    local info = places[ID.Info] and numbers(content(file, places[ID.Info], ID.Info, MAX_HEADER)) or {}
    local ticks_per_second = 1e9 / (info[ID.TimestampScale] or DEFAULT_SCALE)

    local cues = read_cues(content(file, places[ID.Cues], ID.Cues, MAX_CUES), track)
    local events, total = {}, 0

    -- A cue counts from behind the head of its cluster. That has the same size in the whole file,
    -- nearly always, so one look is enough: another for each line would double the way of the disk.
    local function head_size(cue)
        local id, start = locate(file, segment + cue.cluster)
        assert(id == ID.Cluster)
        return start - segment - cue.cluster
    end
    local usual_head = #cues > 0 and head_size(cues[1])
    local function place(cue, head) return segment + cue.cluster + head + cue.offset end

    local expect = disk_hints(file)
    for _, cue in ipairs(cues) do expect(place(cue, usual_head), FIRST_READ) end

    for i, cue in ipairs(cues) do
        local found, text, duration = pcall(read_block, file, place(cue, usual_head), track)
        if not found then text, duration = read_block(file, place(cue, head_size(cue)), track) end
        total = total + #text
        assert(total <= MAX_TEXT)
        local style
        if format == "ass" then style, text = split_ass(text) end
        duration = duration or cue.duration
        events[i] = {
            start = cue.time / ticks_per_second,
            ["end"] = duration and (cue.time + duration) / ticks_per_second,
            style = style,
            text = text,
        }
    end
    return #events > 0 and events or nil
end

local matroska = {}

-- The lines of the track with this number as { start, end, style, text }, named like in mpv's
-- sub-lines, or nil.
function matroska.read(path, track)
    local file = io.open(path, "rb")
    if not file then return end
    local ok, events = pcall(read, file, track)
    file:close()
    return ok and events or nil
end

return matroska
