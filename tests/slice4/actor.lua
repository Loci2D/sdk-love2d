local port, path, mask = ...
local sdk = require("loci")
local now, failed, restores = 0, nil, 0
sdk._clock = require("loci.clock").new(function() return now end)
sdk._capabilities = tonumber(mask)
sdk.on_connection_failed = function(code) failed = code end
sdk.on_reconnected = function() restores = restores + 1 end
for line in io.lines() do
    local t, cmd = line:match("^(%S+) (%S+)$")
    now = tonumber(t)
    if cmd == "join" then
        assert(sdk.connect("127.0.0.1", tonumber(port), "Probe", path))
    elseif cmd == "resume" then
        assert(sdk.resume("127.0.0.1", tonumber(port)))
    elseif cmd == "exit" then
        sdk.disconnect()
        return
    end
    sdk.update(0)
    assert(not failed, failed)
    local me, n = sdk.get_my_entity(), #sdk.get_obstacles()
    if me then assert(me.hp == 100 and #me.payload == 2200 and me.name == "Probe") end
    assert(n == 0 or n == 48)
    print(me and me.id or 0, sdk._last_state_tick or -1, n, restores)
    io.flush()
end
