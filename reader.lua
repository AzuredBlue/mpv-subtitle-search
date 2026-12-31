-- The part that waits for the disk. main.lua loads this as a script of its own: that gives it a
-- thread of its own, so a slow disk never holds up a key.

local folder = debug.getinfo(1, "S").source:match("^@(.*)[/\\]")
package.path = folder .. "/?.lua;" .. package.path

local utils = require "mp.utils"
local lines = require "lines"
local matroska = require "matroska"

-- The job is { number, path, track, owner }. Only the latest counts, so a property is enough.
mp.observe_property("user-data/mpv-subtitle-search/job", "native", function(_, job)
    if not job then return end
    local events = matroska.read(job.path, job.track) or {}
    local list = utils.format_json(lines.build(events))
    mp.commandv("script-message-to", job.owner, "read", tostring(job.number), tostring(#events), list)
end)
