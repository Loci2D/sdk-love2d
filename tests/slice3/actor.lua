-- One fresh Lua process per restart. Credentials travel only via the private pipe.
local port, path = ...
local sdk = require("loci")
sdk._capabilities = 0 -- Preserve the full-state control.
local now, restored, lost, failure = 0, 0, 0, "-"
sdk._clock = require("loci.clock").new(function() return now end)
sdk.on_connection_failed = function(code) failure = code end
sdk.on_connection_lost = function(_, c) if c.retrying then lost = lost + 1 end end
sdk.on_reconnected = function(id)
    local me = sdk.get_my_entity()
    if sdk.get_input_revision() and me and me.id == id and me.hp == 100 then restored = restored + 1 end
end
local revision, changes = nil, 0
for line in io.lines() do
    local t, command, token = line:match("^(%S+) (%S+) ?(.*)$")
    now = tonumber(t)
    if command == "join" or command == "resume" then
        assert(sdk.connect_with({host="127.0.0.1", port=tonumber(port), player_name="Restart",
            base_path=path, session_token=token, access_token="fixture-invite"}))
    elseif command == "seed" or command == "hold" then
        sdk._sequence_id = command == "seed" and 8499 or 8599
        sdk.send_move(1, 0)
    elseif command == "move" then sdk.send_move(-1, 0)
    elseif command == "stop" then sdk.send_move(0, 0)
    elseif command == "exit" then return -- no disconnect on process death
    else assert(command == "poll") end
    sdk.update(0)
    local me, current = sdk.get_my_entity(), sdk.get_input_revision()
    assert((me == nil) == (current == nil))
    if current and current ~= revision then revision, changes = current, changes + 1 end
    print(me and me.id or 0, restored, lost, changes, failure)
    io.flush()
end
