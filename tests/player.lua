-- Runs main.lua in a player that only remembers what it was told.

local matroska = require "matroska"

-- `props` are properties of mpv, `file` the lines that the index of the video gives.
-- Set `slow` for a slow disk: M.wait() ends the reading.
return function(props, file)
    local M = { props = props or {}, events = {}, reads = 0 }
    local now = 0

    M.props.sid = 1
    M.props.path = "sample.mkv"
    M.props["current-tracks/sub"] = { id = 1, ["src-id"] = 3, codec = "ass" }

    mp = {
        get_property_native = function(name, default)
            local value = M.props[name]
            if value == nil then return default end
            return value
        end,
        get_time = function() return now end,
        get_script_name = function() return "test" end,
        osd_message = function(text) M.message = text end,
        get_script_directory = function() return "." end,
        set_property_native = function(name, value)
            assert(name == "user-data/mpv-subtitle-search/job")
            M.wait = function() M.job(name, value) end
            if not M.slow then M.wait() end
        end,
        commandv = function(...)
            local command = { ... }
            if command[1] == "load-script" then return dofile(command[2]) end
            if command[3] == "read" then
                now = now + 0.1
                return M.receive(unpack(command, 4))
            end
            M.command = command
            if M.command[3] == "message" then M.message = M.command[4] end
        end,
        add_key_binding = function(key, name, run)
            assert(key == nil and name == "search")
            M.search = run
        end,
        observe_property = function(name, _, run)
            if name == "sub-text" then M.next_line = run
            elseif name == "sub-speed" then M.speed_changed = run
            elseif name == "user-data/mpv-subtitle-search/job" then M.job = run end
        end,
        register_script_message = function(name, run)
            if name == "jump" then M.jump = run else M.receive = run end
        end,
        register_event = function(name, run) M.events[name] = run end,
    }
    package.loaded["mp.msg"] = { verbose = function(text) M.log = text end, error = error }
    package.loaded["mp.utils"] = {
        format_json = function(value) return value end,
        parse_json = function(value) return value end,
        join_path = function(folder, name) return folder .. "/" .. name end,
    }
    package.loaded["mp.input"] = {
        select = function(list) M.input = list end,
        terminate = function()
            local closed = M.input.closed
            M.input = nil
            closed(M.typed, M.cursor)
        end,
    }
    matroska.read = function(_, track)
        assert(track == 3)
        M.reads = M.reads + 1
        return file
    end

    dofile("main.lua")
    return M
end
