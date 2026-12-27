-- One fresh SDK per process. The parent supplies monotonic elapsed seconds.
local port, name, descriptor = ...
local loci = require("loci")
loci._capabilities = 0 -- Preserve the full-state control.
local restored, rejected, failed = 0, 0, "-"
loci.netcode.auto_reconnect = false
loci.netcode.prediction_enabled = false
loci.on_connection_failed = function(code) failed = code end
loci.on_intent_rejected = function() rejected = rejected + 1 end
loci.on_reconnected = function(id)
    local me = loci.get_my_entity()
    if me and me.id == id and me.hp == 100 then restored = restored + 1 end
end

for line in io.lines() do
    local now, cmd = line:match("^(%S+) (%S+)$")
    loci._mock_time = assert(tonumber(now))
    if cmd == "strict" or cmd == "legacy" then
        assert(loci.connect_with({host = "127.0.0.1", port = tonumber(port),
            player_name = name, base_path = descriptor, compatibility = cmd}))
    elseif cmd == "join" or cmd == "replace" or cmd == "wrong" or cmd == "unknown" then
        failed = "-"
        assert(loci.connect_with({
            host = "127.0.0.1", port = tonumber(port), player_name = name,
            room_id = cmd == "unknown" and 999 or loci.get_room_id(), base_path = descriptor,
            access_token = cmd == "wrong" and "invalid" or "fixture-invite",
        }))
    elseif cmd == "resume" then
        assert(loci.resume("127.0.0.1", tonumber(port), name))
    elseif cmd == "move" then loci.send_move(1, 0)
    elseif cmd == "stop" then loci.send_move(0, 0)
    elseif cmd == "action" then loci.send_action(1, 1, 0)
    elseif cmd == "quit" then loci.disconnect() return
    else assert(cmd == "poll") end
    loci.update(0)
    local me = loci.get_my_entity()
    print(me and me.id or 0, loci.get_room_id() or 0, restored, rejected, failed)
    io.flush()
end
