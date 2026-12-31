-- Builds a small Matroska file with one subtitle track, number 3. Times are milliseconds, unless `scale` says otherwise.

local ID = {
    EBML = "\x1A\x45\xDF\xA3", Segment = "\x18\x53\x80\x67",
    SeekHead = "\x11\x4D\x9B\x74", Seek = "\x4D\xBB", SeekID = "\x53\xAB", SeekPosition = "\x53\xAC",
    Info = "\x15\x49\xA9\x66", TimestampScale = "\x2A\xD7\xB1",
    Tracks = "\x16\x54\xAE\x6B", TrackEntry = "\xAE", TrackNumber = "\xD7", CodecID = "\x86",
    ContentEncodings = "\x6D\x80",
    Cues = "\x1C\x53\xBB\x6B", CuePoint = "\xBB", CueTime = "\xB3", CueTrackPositions = "\xB7",
    CueTrack = "\xF7", CueClusterPosition = "\xF1", CueRelativePosition = "\xF0", CueDuration = "\xB2",
    Cluster = "\x1F\x43\xB6\x75", SimpleBlock = "\xA3", BlockGroup = "\xA0", Block = "\xA1", BlockDuration = "\x9B",
}

-- Always four bytes, so that the length of an element never depends on its value.
local function uint(value)
    local bytes = {}
    for i = 4, 1, -1 do bytes[i], value = string.char(value % 256), math.floor(value / 256) end
    return table.concat(bytes)
end

-- An element that holds a number, a text or a list of other elements.
local function element(name, content)
    if type(content) == "table" then content = table.concat(content) end
    if type(content) == "number" then content = uint(content) end
    local size = uint(0x10000000 + #content) -- the first bits say: four bytes
    return ID[name] .. size .. content
end

local TRACK = 3

local function track_entry(codec, compressed)
    return element("TrackEntry", {
        element("TrackNumber", TRACK),
        element("CodecID", codec),
        compressed and element("ContentEncodings", "") or "",
    })
end

local function block(line)
    local content = string.char(0x80 + TRACK, 0, 0, 0) .. line.text -- track, time, flags
    if not line.duration then return element("SimpleBlock", content) end
    return element("BlockGroup", { element("Block", content), element("BlockDuration", line.duration) })
end

local function cue_point(line, cluster, offset)
    return element("CuePoint", {
        element("CueTime", line.time),
        element("CueTrackPositions", {
            element("CueTrack", TRACK),
            element("CueClusterPosition", cluster),
            element("CueRelativePosition", offset),
            line.cue_duration and element("CueDuration", line.cue_duration) or "",
        }),
    })
end

local function seek_head(cues)
    return element("SeekHead", {
        element("Seek", { element("SeekID", ID.Cues), element("SeekPosition", cues) }),
    })
end

-- `lines` are { time, text, duration, cue_duration }. A line with a duration is stored in a group.
-- `options`: scale in nanoseconds, compressed, no_index, and wrong_index for one that points beside the lines.
return function(codec, lines, options)
    options = options or {}
    local header = element("Info", element("TimestampScale", options.scale or 1000000))
        .. element("Tracks", track_entry(codec, options.compressed))
    local cluster_position = #header + #seek_head(0)

    local blocks, cues, offset = {}, {}, options.wrong_index and 1 or 0
    for i, line in ipairs(lines) do
        blocks[i] = block(line)
        cues[i] = cue_point(line, cluster_position, offset)
        offset = offset + #blocks[i]
    end

    local cluster = element("Cluster", blocks)
    local index = seek_head(cluster_position + #cluster)
    local parts = { header, index, cluster, element("Cues", cues) }
    if options.no_index then parts = { header, cluster } end
    return element("EBML", "") .. element("Segment", parts)
end
