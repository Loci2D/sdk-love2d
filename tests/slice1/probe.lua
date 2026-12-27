-- One process per runtime, format and location. Never skip an unavailable codec.
local root, runtime, ext, fixtures = ...
local dir = root .. "/lib/"
local path = dir .. "game_packets." .. ext
local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end
assert(_VERSION == "Lua 5.1" and (runtime == "luajit") == (jit ~= nil))
assert(not jit or jit.status())
assert(2^53 - 1 ~= 2^53 and 2^53 + 1 == 2^53)
assert(not io.open(dir .. "game_packets." .. (ext == "pb" and "proto" or "pb")))
assert(not package.loaded.pb)
package.path = root .. "/?.lua;" .. package.path
package.cpath = dir .. "?.so;" .. package.cpath
local origins = {}
local search = package.loaders[2]
package.loaders[2] = function(name)
    local loader = search(name)
    if type(loader) == "function" and (name:match("^loci") or name == "lib.protoc") then
        local file = debug.getinfo(loader, "S").source:sub(2)
        assert(file == root .. "/" .. name:gsub("%.", "/") .. ".lua", file)
        origins[#origins + 1] = file
    end
    return loader
end
math.random = function() error("unexpected global RNG use") end
math.randomseed = math.random

local loci = require("loci_client")
loci._capabilities = 0 -- Preserve the full-state control.
local schema = require("loci.network.schema")
local contract = require("loci.network.contract")
local ids = require("loci.uint64")
local clock = require("loci.clock")
local transport = require("loci.network.transport")
local protocol = require("loci.network.protocol")
local pb = require("pb")
assert(read("/proc/self/maps"):find(dir .. "pb.so", 1, true), "foreign native pb")
local host = pb.state()
assert(pb.load(read(fixtures .. "/other.pb")))
pb.option("int64_as_hexstring")
pb.option("no_default_values")
local function host_unchanged()
    assert(pb.state() == host and not pb.type("loci2d.ServerPacket"))
    assert(not package.loaded["lib.protoc"] and not pb.type("google.protobuf.FileDescriptorSet"))
    assert(pb.decode("Other", "").id == nil)
    assert(pb.decode("Other", "\008\128\128\128\128\016").id == "#0x100000000")
end

local function load(base, policy, mode)
    local ok, codec, info = schema.load(base, policy, mode)
    assert(ok, tostring(info))
    assert(codec.path == path and (codec.parser ~= nil) == (ext == "proto"))
    assert(schema.get_pb() == codec and schema.is_loaded())
    host_unchanged()
    return codec
end
local codec = load(nil, "strict")
assert(#origins >= 10)
print(("runtime=%s jit=%s native=%s descriptor=%s modules=%s"):format(
    jit and jit.version or _VERSION, tostring(jit ~= nil), dir .. "pb.so", codec.path, table.concat(origins, ",")))
local function field(message, name, number, kind, oneof)
    local key, tag, ty, _, label, group = codec.field("loci2d." .. message, number)
    assert(key == name and tag == number and ty == kind and label == "optional" and group == oneof)
end
field("ServerResponse", "entity_id", 6, "uint64")
field("ServerPacket", "ack_movement_sequence_id", 4, "uint64")
field("ServerPacket", "response", 3, ".loci2d.ServerResponse", "payload")
field("ServerPacket", "world_state_fragment", 6, ".loci2d.WorldStateFragment", "payload")
field("ClientIntent", "obstacle_sync", 7, ".loci2d.ObstacleSyncRequest", "intent")

local function bytes(hex)
    return (hex:gsub("..", function(pair) return string.char(tonumber(pair, 16)) end))
end
local server, response, game = "loci2d.ServerPacket", "loci2d.ServerResponse", "loci2d.GamePacket"
local first, second, third = "9007199254740992", "9007199254740993", "9007199254740994"
local max = "18446744073709551615"
-- Frozen unsigned varints, independent of both Lua codecs. A missing tag 6 is zero.
local vectors = {
    {0, ""}, {1, "01"}, {17, "11"}, {300, "ac02"},
    {4294967295, "ffffffff0f"}, {4294967296, "8080808010"}, {4294967297, "8180808010"},
    {9007199254740991, "ffffffffffffff0f"}, {first, "8080808080808010"},
    {second, "8180808080808010"}, {third, "8280808080808010"},
    {"9223372036854775807", "ffffffffffffffff7f"}, {"9223372036854775808", "80808080808080808001"},
    {"9223372036854775809", "81808080808080808001"}, {"9999999999999999999", "ffff9fcfc8e0c8e38a01"},
    {"10000000000000000000", "8080a0cfc8e0c8e38a01"},
    {"18446744073709551614", "feffffffffffffffff01"}, {max, "ffffffffffffffffff01"},
}
local ordered = {}
for i, row in ipairs(vectors) do
    local id, hex = unpack(row)
    local wire = id == 0 and "" or bytes("30" .. hex)
    assert(codec.encode(response, {entity_id = id}) == wire)
    local decoded = codec.decode(response, wire)
    assert(decoded.entity_id == id and codec.encode(response, decoded) == wire)
    assert(ids.equal(id, ids.decimal(id)) and not ids.compare_ids(id, id))
    if i > 1 then
        local previous = vectors[i-1][1]
        assert(ids.compare_ids(previous, id) and not ids.compare_ids(id, previous))
        if ids.delta(id, previous) == 1 then assert(ids.increment(previous) == id) end
    end
    table.insert(ordered, 1, id)
end
table.sort(ordered, ids.compare_ids)
for i, row in ipairs(vectors) do assert(ordered[i] == row[1]) end
assert(ids.delta(first, 9007199254740991) == 1 and ids.delta(second, first) == 1)
assert(ids.increment(9007199254740991) == first and ids.increment(first) == second)
assert(ids.increment("18446744073709551614") == max and not ids.increment(max))
assert(ids.decimal(9007199254740991) == "9007199254740991")
for _, bad in ipairs({-1, 1.5, 2^53, math.huge, 0/0, true, {}, "", "-1", "+1", "01",
    "1.0", "1e3", "#42", " 1", "1 ", "0x10", "18446744073709551616", max .. "0"}) do
    assert(not ids.normalize(bad) and not ids.increment(bad))
    assert(not pcall(codec.encode, game, {room_id = bad}))
end
assert(not ids.normalize(nil))
-- Historical ServerResponse with only the original sequence/status/token fields.
local old = bytes("1a0d080112066a6f696e65641a0178")
local legacy = codec.decode(server, old)
assert(legacy.response.status == "joined" and legacy.response.entity_id == 0)
assert(codec.encode(server, legacy) == old)
assert(codec.decode(response, bytes("3000")).entity_id == 0)
assert(codec.decode(server, bytes("1a0330ac02")).response.entity_id == 300)
print("PASS D4.1 compare_ids, increment, overflow, invalid input, K1/K7 wire: omitted=empty 300=30ac02, 18 ID vectors")

-- SL-05 cases 01-06: raw key presence is not ACK availability.
for _, mode in ipairs({"use_default_values", "use_default_metatable", "no_default_values"}) do
    codec = load(dir, "legacy", mode)
    for _, payload in ipairs({"1200", "3200"}) do
        for _, row in ipairs(vectors) do
            local value, hex = unpack(row)
            local packet = codec.decode(server, bytes(payload .. (value == 0 and "" or "20" .. hex)))
            if value == 0 then
                assert((rawget(packet, "ack_movement_sequence_id") == nil) == (mode ~= "use_default_values"))
                assert((packet.ack_movement_sequence_id == nil) == (mode == "no_default_values"))
                local explicit = codec.decode(server, bytes(payload .. "2000"))
                assert(rawget(explicit, "ack_movement_sequence_id") == 0)
                assert(contract.movement_ack(explicit, "SCOPED_ID") == 0)
            end
            assert(contract.movement_ack(packet, "SCOPED_ID") == value)
            assert(contract.movement_ack(packet, "SCOPED_NAME") == value)
            assert(contract.movement_ack(packet, "LEGACY_UNSCOPED") == nil)
            local encoded = codec.encode(server, packet)
            assert(contract.movement_ack(codec.decode(server, encoded), "SCOPED_ID") == value)
        end
    end
    print("PASS SL-05 snapshots/fragments " .. mode .. " SCOPED_ID/SCOPED_NAME/LEGACY_UNSCOPED mask=0 (fixtures)")
end
assert(not pcall(contract.movement_ack, {world_state={}, ack_movement_sequence_id=false}, "SCOPED_ID"))
assert(not pcall(codec.decode, server, bytes("1a80")))
assert(not pcall(codec.encode, response, {status={}}))
host_unchanged()

-- SL-05.1/2/4: replace only the selected file in this disposable SDK copy.
-- A rejected candidate cannot borrow definitions from an existing registry.
local function write(file, contents)
    local f = assert(io.open(file, "wb"))
    assert(f:write(contents))
    assert(f:close())
end
local original = read(path)
local sent, opened, closed, callbacks = {}, 0, 0, 0
transport.create_udp = function()
    opened = opened + 1
    return {
        send = function(_, bytes) sent[#sent+1] = bytes return #bytes end,
        close = function() closed = closed + 1 end,
    }
end
loci.on_connection_failed = function() callbacks = callbacks + 1 end
loci._mock_time = 10
write(path, read(fixtures .. "/stale/game_packets." .. ext))
assert(not loci.connect("localhost", 1, "bad", nil, nil, "discard"))
assert(not loci.get_session_token() and opened == 0 and #sent == 0)
write(path, original)
assert(loci.connect("localhost", 1, "A", dir, 30, "retained"))
local function confirm(status)
    local b = assert(loci._candidate)
    local seq = assert(b.pending)
    loci._dispatch_raw_packet(b.codec.encode(server, {sequence_id=seq, room_id=1, session_epoch=1,
        response={sequence_id=seq, room_id=1, session_epoch=1, status=status, entity_id=second,
            session_token="retained"}}), b.udp)
    assert(loci._active and not loci._candidate)
end
confirm("joined")
codec = schema.get_pb()
local join = codec.decode(game, sent[1]).intent.join
assert(join.client_capabilities == 0 and join.schema_version == 1)
local udp, entities = loci._active.udp, loci.entities
local good = codec.encode(response, {entity_id = max})
for _, fault in ipairs({"stale", "broken", "number", "name", "type", "cardinality",
    "identity", "payload", "intent", "fragment", "pong", "recovery", "enum"}) do
    write(path, read(fixtures .. "/" .. fault .. "/game_packets." .. ext))
    for _, policy in ipairs({"strict", "legacy"}) do
        assert(not schema.load(nil, policy), fault)
        assert(not schema.load(dir, policy), fault)
    end
    assert(not loci.resume("localhost", 2, "B", "discard", dir, 60))
    assert(loci._active.udp == udp and loci.entities == entities and loci._active.codec == codec)
    assert(loci.get_session_token() == "retained" and loci.server_tick_rate == 30)
    assert(opened == 1 and closed == 0 and #sent == 1 and callbacks == 0)
    assert(schema.get_pb() == codec and codec.decode(response, good).entity_id == max)
    assert(codec.encode(response, codec.decode(response, good)) == good)
    host_unchanged()
end
write(path, original)
assert(not schema.load("missing-path", "legacy"))
for _, bad_path in ipairs({false, 123, {}}) do
    local ok, _, err = schema.load(bad_path)
    assert(not ok and err == "invalid base_path")
end
assert(loci.resume("localhost", 1, "A", "retained", dir))
assert(opened == 1 and closed == 0 and #sent == 2)
confirm("resumed")
codec = schema.get_pb()
print("PASS SL-05 stale/malformed + 10 structural faults, strict/legacy, retry and D4.2 isolation")

-- D4.3: all nested uint64 paths, independent uint32 values and public keys.
local function roundtrip(name, input)
    local encoded = codec.encode(name, input)
    local decoded = codec.decode(name, encoded)
    assert(codec.encode(name, decoded) == encoded)
    return decoded
end
local request = roundtrip(game, {sequence_id=first, timestamp=second, room_id=max,
    ack_snapshot_tick=third, session_epoch=4294967295})
assert(request.sequence_id == first and request.timestamp == second and request.room_id == max)
assert(request.ack_snapshot_tick == third and request.session_epoch == 4294967295)
local reply = roundtrip(server, {sequence_id=second, room_id=max, session_epoch=4294967295,
    response={sequence_id=second, room_id=max, session_epoch=4294967295, entity_id=first}})
assert(reply.sequence_id == second and reply.room_id == max and reply.session_epoch == 4294967295)
assert(reply.response.room_id == max and reply.response.sequence_id == second and reply.response.entity_id == first)
local pong = roundtrip(server, {pong={client_sequence_id=first, client_timestamp=second, server_tick=max}}).pong
assert(pong.client_sequence_id == first and pong.client_timestamp == second and pong.server_tick == max)
assert(roundtrip(server, {world_state_fragment={tick=max}}).world_state_fragment.tick == max)
local chunk = roundtrip(server, {obstacle_sync={obstacles_version=4294967295, obstacles={{id=max}}}})
assert(chunk.obstacle_sync.obstacles_version == 4294967295 and chunk.obstacle_sync.obstacles[1].id == max)

loci._sequence_id = 9007199254740991
loci._send_intent({ping={}})
loci._send_intent({ping={}})
assert(codec.decode(game, sent[3]).sequence_id == first and codec.decode(game, sent[4]).sequence_id == second)
loci._dispatch_raw_packet(codec.encode(server, {response={sequence_id=second}}))
assert(loci._sequence_id == second and loci.get_ping() == 0)
loci._sequence_id = max
assert(protocol.send_intent(loci, loci._active, {ping={}}) == false and #sent == 4 and loci._sequence_id == max)

local spawned, removed, action = {}, {}, nil
loci.on_entity_spawned = function(e) spawned[e.id] = e end
loci.on_entity_despawned = function(id, e) removed[id] = e end
loci.on_action_cast = function(e) action = e end
local world = {
    tick=first, timestamp=second, baseline_tick="9223372036854775808",
    entities={{id=third, name="same"}, {id=first, name="same"}, {id=second, name="same",
        properties={{key="owner_id", value=third}, {key="stunned_until", value=second}}}, {id=2, name="same"}},
    obstacles={{id=max}, {id=2}, {id=first}}, actions={{entity_id=second}},
}
assert(roundtrip(server, {world_state=world}).world_state.baseline_tick == world.baseline_tick)
local function dispatch()
    loci._dispatch_raw_packet(codec.encode(server, {sequence_id=world.tick, room_id=1, session_epoch=1, world_state=world}))
end
dispatch()
assert(world.entities[1].id == third and world.tick == first)
assert(action == spawned[second] and action:get("owner_id") == third)
local prediction = require("loci.netcode.prediction")
assert(prediction.is_incapacitated(action, first) and not prediction.is_incapacitated(action, second))
local list = loci.get_entities_by_type("PLAYER")
for i, id in ipairs({2, first, second, third}) do
    assert(list[i].id == id and spawned[id] == loci.entities[id])
    assert(loci.get_snapshot_buffer()[1].entities[id])
end
assert(loci.get_obstacles()[3].id == max and loci.get_obstacle(max).id == max)
assert(loci.get_obstacle("2") == loci.get_obstacle(2) and not loci.get_obstacle(2^53))
world.entities = {world.entities[3], world.entities[2]}
world.tick, world.timestamp = second, "9007199254741010"
dispatch()
assert(loci.entities[second] == action and removed[third] == spawned[third] and not loci.entities[third])
assert(loci._last_state_tick == second and loci.server_tick_rate == 59)
assert(loci.network_stats.last_server_tick == second and loci.network_stats.total_packets_expected == 2)
world.tick, world.entities = first, {}
dispatch()
assert(loci._last_state_tick == second and loci.entities[first])
loci.network_stats:record_telemetry_row(10001, max, 60)
assert(loci.network_stats:export_csv("ticks.csv"))
local csv = read("ticks.csv")
assert(csv:find("," .. second .. ",", 1, true) and csv:find("," .. max .. ",", 1, true))
loci.network_stats:record_snapshot("0", 2.0)
assert(loci.network_stats.last_server_tick == second)
loci.network_stats:record_telemetry_row(10002, "42", 60)
local last_row_idx = ((loci.network_stats.csv_index - 2) % loci.network_stats.max_csv_rows) + 1
assert(loci.network_stats.csv_rows[last_row_idx].server_tick == 42)
loci._last_state_tick, loci._last_state_timestamp = nil, nil
loci._handle_world_state({tick = "10", timestamp = "100", entities = {}})
assert(loci._last_state_tick == 10 and loci._last_state_timestamp == 100)
host_unchanged()
print("PASS D4.3 sequences, scope, ticks, Pong, nested IDs, callbacks, lookups, buffer and CSV")

-- ADR 0009: independent sources, exact virtual trace, no wall/CPU fallback.
local function trace()
    local t = 0
    local now = clock.new(function() return t end)
    local results = {}
    for _, instant in ipairs({0, 0, 1, 1.000000001, 600}) do
        t = instant
        assert(now() == instant)
        results[#results+1] = now() > 1 and "later" or "early"
    end
    t = 599
    assert(not pcall(now))
    return table.concat(results, ",")
end
assert(trace() == "early,early,early,later,later" and trace() == trace())
assert(not pcall(clock.new))
for _, invalid in ipairs({0/0, math.huge, -math.huge, "1"}) do
    assert(not pcall(clock.new(function() return invalid end)))
end
love = {timer = {getTime = function() return 42.25 end}}
assert(clock.new()() == 42.25)
love = nil
print("PASS ADR 0009 injected monotonic seconds and LÖVE source")
