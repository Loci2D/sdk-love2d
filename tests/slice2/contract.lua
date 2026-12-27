-- Deterministic connected UDP peers. A datagram in wire survives socket
-- retirement. Failed handoffs and canceled local queues have no ordinal.
local ext = ...
local loci = require("loci")
loci._capabilities = 0 -- Preserve the full-state control.
local transport = require("loci.network.transport")
local schema = require("loci.network.schema")
local ids = require("loci.uint64")
local ok, peer = schema.prepare("lib")
assert(ok and peer.path == "lib/game_packets." .. ext)
local now, live, peak, opened, closed = 0, 0, 0, 0, 0
local wire, failures, restored, losses, rejections = {}, {}, {}, {}, {}
local block_open, block_send
local big, other = "9007199254740993", "9007199254740992"
local secret, invite = "opaque:999/SENSITIVE", "invite:SENSITIVE"
local function clean(value) return not tostring(value):find("SENSITIVE", 1, true) end
math.random = function() error("unexpected global RNG") end
math.randomseed = math.random
loci._clock = require("loci.clock").new(function() return now end)
loci.netcode.auto_reconnect = false

transport.create_udp = function(host, port)
    if block_open then return end
    live, opened = live + 1, opened + 1
    peak = math.max(peak, live)
    assert(live <= 2)
    local udp = {host = host, port = port, queue = {}, reads = 0}
    function udp:send(bytes)
        assert(not self.closed)
        if block_send then return nil, "send failed" end
        local packet = peer.decode("loci2d.GamePacket", bytes)
        assert(not packet.request_keyframe and packet.ack_snapshot_tick == 0 and not packet.intent.obstacle_sync)
        local join = packet.intent.join
        if join then assert(join.client_capabilities == 0 and packet.session_epoch == 0) end
        wire[#wire+1] = {udp = self, packet = packet, at = now}
        return #bytes
    end
    function udp:receive()
        assert(not self.closed)
        self.reads = self.reads + 1
        return table.remove(self.queue, 1) or self.flood
    end
    function udp:close()
        self.closed = true
        live, closed = live - 1, closed + 1
    end
    return udp
end

local function failure(code, reason, context)
    failures[#failures+1] = {code, reason, context, loci.get_room_id(), loci.get_my_entity()}
end
loci.on_connection_failed = failure
loci.on_connection_lost = function(_, ctx) losses[#losses+1] = ctx end
loci.on_intent_rejected = function(reason) rejections[#rejections+1] = reason end
local function restored_player(id)
    restored[#restored+1] = {id, loci.get_my_entity().hp, loci.get_room_id()}
end
loci.on_reconnected = restored_player
local function check_failure(code, phase, retained, operation)
    local event = assert(failures[#failures])
    local c = event[3]
    assert(event[1] == code and clean(event[2]) and c.operation == (operation or "initial"))
    assert(c.phase == phase and c.session_retained == retained and c.retrying == false)
    local n = 0
    for k, v in pairs(c) do n = n + 1; assert(clean(k) and clean(v)) end
    assert(n == 4)
end
local function options(overrides)
    local o = {host="local", port=1000, player_name="Twin"}
    for k,v in pairs(overrides or {}) do o[k] = v end
    return o
end
local function start(o)
    assert(loci.connect_with(options(o)))
    return loci._candidate
end
local function advance(seconds)
    now = now + seconds
    loci.update(0)
end
local function last() return wire[#wire].packet end
local function bytes(p) return peer.encode("loci2d.ServerPacket", p) end
local function deliver(owner, packet)
    loci._dispatch_raw_packet(bytes(packet), owner.udp)
end
local function response(seq, room, epoch, id, token, status)
    return {sequence_id=seq, room_id=room, session_epoch=epoch, response={
        sequence_id=seq, room_id=room, session_epoch=epoch,
        entity_id=id, session_token=token, status=status or "joined"}}
end
local function accept(b, room, epoch, id, token, status)
    deliver(b, response(b.pending, room, epoch, id, token, status))
    assert(not loci._candidate and not loci.get_my_entity())
    return loci._active
end
local function player(id, name, kind)
    return {id=id, name=name or "Twin", entity_type=kind or "PLAYER",
        properties={{key="hp", value="83"}}, position={x_bits=65536}}
end
local function world(a, tick, entities, ack)
    return {sequence_id=tick, room_id=a.room, session_epoch=a.epoch,
        world_state={tick=tick, entities=entities}, ack_movement_sequence_id=ack}
end
local function apply(a, tick, entities, ack) deliver(a, world(a, tick, entities, ack)) end
local function blocked()
    local count, dx = #wire, loci._active_move_dx
    loci.send_move(1, 0)
    loci.send_action(1, 1, 0)
    loci.send_action_scaled(1, 1, 0)
    assert(not loci.get_my_entity() and #wire == count and loci._active_move_dx == dx)
end
local function reject(b, reason)
    deliver(b, response(b.pending, 0, 0, 0, "", "rejected:" .. reason))
end

-- Frozen v0.6.5-rev.9 and v0.7.0 bytes. First four joins deliberately
-- consume sequences 1..4 (no intervening control or cleanup sends).
for i = 1, 4 do
    local b = start({compatibility = i % 2 == 0 and "legacy" or "strict"})
    local file = assert(io.open("../" .. i .. ".bin", "rb"))
    local data = file:read("*a")
    file:close()
    loci._dispatch_raw_packet(data, b.udp)
    if i % 2 == 1 then
        check_failure("incompatible_server", "admission", i == 3)
    elseif i == 2 then
        assert(loci._active.profile == "LEGACY_UNSCOPED" and not loci.get_room_id())
        apply(loci._active, 0, {player(1, "twin"), player(2, nil, "NPC")}, 17)
        assert(not loci.get_my_entity() and loci._active.snapshot_movement_ack == nil)
        apply(loci._active, 1, {player(3), player(2, nil, "NPC")})
        assert(loci.get_my_entity().id == 3)
    else
        local a = loci._active
        assert(a.profile == "SCOPED_NAME" and loci.get_room_id() == 7)
        apply(a, 1, {player(4)}, 17)
        assert(loci.get_my_entity().id == 4 and a.snapshot_movement_ack == 17)
        apply(a, 2, {player(5)})
        blocked()
        apply(a, 3, {player(4, "renamed")})
        assert(loci.get_my_entity().id == 4)
    end
end
loci.disconnect()
for _,room in ipairs({0, 7}) do
    local a = accept(start({compatibility="legacy"}), room, room, 0, secret)
    apply(a, 1, {player(2), player(1)})
    check_failure("ambiguous_identity", "synchronization", false)
    assert(not loci._active and not loci.get_session_token())
end
print("PASS K1 K7 historical bytes, strict/legacy, scoped and unscoped names")

-- K4. No unvalidated packet has authority, including a candidate's own
-- sequence echoed in asynchronous traffic or a reply on a different peer.
for k,v in pairs({host="", port=0, player_name="", compatibility="auto", tick_rate=0,
    base_path=false, session_token=5, access_token={}, room_id=2^53}) do
    assert(not loci.connect_with(options({[k]=v})))
end
assert(not loci.resume_with(nil) and live == 0)
local opts = options({room_id=big, access_token=invite, tick_rate=60})
assert(loci.connect_with(opts))
local b, n = loci._candidate, #failures
local original = b.pending
opts.room_id, opts.access_token, opts.compatibility, opts.host = 2, "", "legacy", "other"
loci.set_session_token("staged")
assert(loci.get_session_token() == "staged")
blocked()
apply(b, 1, {player(big)})
assert(not next(loci.entities))
advance(2)
assert(b.pending ~= original and last().room_id == big and last().intent.join.access_token == invite)
assert(last().intent.join.session_token == "" and b.udp.host == "local" and b.policy == "strict")
local good = response(b.pending, big, 9, big, secret)
loci._dispatch_raw_packet(bytes(good), {})
for _,bad in ipairs({
    response(original, big, 9, big, secret), response(original, 0, 0, 0, "", "rejected:old"),
    response(b.pending, big, 0, big, secret), response(b.pending, 0, 9, 0, secret),
    response(b.pending, 0, 0, big, secret), response(b.pending, 0, 0, 0, secret),
    response(b.pending, other, 9, big, secret), response(b.pending, big, 9, big, ""),
    response(b.pending, big, 9, big, secret, "ok"), response(b.pending, 0, 0, 1, "", "rejected:"),
    response(b.pending, 0, 0, 0, secret, "rejected:"), response(b.pending, big, 9, 0, "", "error:"),
}) do deliver(b, bad) end
for k,v in pairs({sequence_id=0, room_id=other, session_epoch=8, ack_movement_sequence_id=17}) do
    local bad = response(b.pending, big, 9, big, secret)
    bad[k] = v
    deliver(b, bad)
end
assert(#failures == n and loci._candidate == b and not loci.get_room_id())
deliver(b, good)
local a = loci._active
assert(a.profile == "SCOPED_ID" and loci.get_room_id() == big and loci.get_session_token() == secret)
assert(loci.server_tick_rate == 60 and not next(loci.entities))
blocked()
advance(2.1)
assert(last().intent.ping and last().room_id == big and last().session_epoch == 9)
local activity = loci._last_packet_received_time
for _,p in ipairs({{pong={}}, {obstacle_sync={}}, {world_state_fragment={tick=1}},
    {world_state={tick=1,is_delta=true}}, {world_state={tick=2}}}) do
    p.sequence_id, p.room_id, p.session_epoch, p.ack_movement_sequence_id = 1, big, 9, 17
    deliver(a, p)
end
assert(loci._last_packet_received_time == activity and not loci._last_state_tick)
apply(a, 0, {player(other), player(big, nil, "NPC")}, big)
blocked()
apply(a, 30, {player(other), player(big)}, other)
local me = assert(loci.get_my_entity())
assert(me.id == big and me.hp == 83 and a.snapshot_movement_ack == other and #restored == 0)
apply(a, 0, {})
deliver(a, good)
assert(loci.get_my_entity() == me)
loci.send_move(1, 0)
assert(last().room_id == big and last().session_epoch == 9 and last().intent.move)
local move = last().sequence_id
local denied = response(move, big, 9, 0, "", "rejected:" .. secret)
denied.ack_movement_sequence_id = 17
deliver(a, denied)
assert(#rejections == 0)
denied.ack_movement_sequence_id = 0
deliver(a, denied)
deliver(a, denied)
assert(#rejections == 1 and clean(rejections[1]))
apply(a, 31, {player(other)})
blocked()
apply(a, 32, {player(big, "new name")})
assert(loci.get_my_entity().id == big and not me:is_local_player())
print("PASS K1 K2 K4 K6 alias/explicit scope, exact identity, ACK before effects, disappearance")

-- D1/D2: staged tokens, retries, supersession and codec ownership.
b = start({room_id=8})
assert(last().intent.join.session_token == "staged" and last().intent.join.access_token == "")
loci.set_session_token("later")
assert(loci.get_session_token() == secret and b.token == "staged")
loci.set_session_token(nil)
local old_udp = b.udp
local delayed = response(b.pending, 8, 8, 1, "late")
for _,change in ipairs({{port=1001},{host="remote"},{room_id=8}}) do
    assert(loci.resume_with(options(change)))
    b = loci._candidate
    assert(b.udp ~= a.udp and last().intent.join.session_token == "" and last().intent.join.access_token == "")
end
assert(old_udp.closed)
loci._dispatch_raw_packet(bytes(delayed), old_udp)
assert(loci._candidate == b and schema.get_pb() == a.codec)
local retained = loci.get_my_entity()
for _,reason in ipairs({"full", "invite", "occupied"}) do
    local count = #failures
    local t = loci._last_packet_received_time
    reject(b, reason .. invite)
    reject(b, reason)
    assert(#failures == count+1 and b.udp.closed and loci._active == a)
    check_failure("join_rejected", "admission", true)
    assert(failures[#failures][5] == retained and loci._last_packet_received_time == t)
    failures[#failures][3].operation = "mutated"
    b = start()
end
assert(b.udp ~= a.udp)
local count = #failures
deliver(b, response(b.pending, 7, 1, 0, secret))
check_failure("incompatible_server", "admission", true)
assert(#failures == count + 1 and loci._active == a)
for _,policy in ipairs({"strict", "legacy"}) do
    assert(not loci.connect_with(options({base_path="stale",compatibility=policy})))
end
block_open = true
assert(not loci.connect("local", 1000, "Twin"))
block_open = false
assert(#failures == count + 1 and live == 1 and schema.get_pb() == a.codec)
apply(a, 33, {player(big)})
loci.send_action(1,1,0)
assert(last().intent.action and last().room_id == big and last().session_epoch == 9)

-- Same address, then a proven epoch reset. The borrowed socket survives a
-- rejection, and continuation preserves the stale-tick guard and allocator.
assert(loci.resume("local",1000))
b = loci._candidate
assert(b.udp == a.udp and last().room_id == big and last().intent.join.session_token == secret)
deliver(a, response(b.pending,big,9,0,"","error:" .. secret))
assert(a.last_diagnostic == "server_error" and loci._candidate == b)
deliver(b, response(b.pending,big,9,other,secret,"resumed"))
assert(loci._candidate == b)
reject(b,"full")
assert(not a.udp.closed and loci.get_my_entity() == retained)
assert(loci.connect("local",1000,"Twin","lib",30,secret))
b = loci._candidate
local sequence = b.pending
a = accept(b,big,9,big,secret,"resumed")
assert(loci._last_state_tick == 33 and not next(loci.entities) and #loci.get_snapshot_buffer() == 0)
apply(a,0,{player(big)})
blocked()
apply(a,34,{player(big)})
assert(#restored == 1 and restored[1][1] == big and restored[1][2] == 83)
loci.send_move(1,0)
assert(ids.compare_ids(sequence, last().sequence_id))
assert(loci.resume("local",1000,"Renamed",secret,"lib",60))
loci.on_reconnected = function(id) restored_player(id); error(secret) end
a = accept(loci._candidate,big,10,big,secret,"resumed")
deliver(a,world({room=big,epoch=9},999,{player(big)}))
blocked()
apply(a,0,{player(big)})
apply(a,1,{player(big)})
assert(#restored == 2 and loci._last_state_tick == 1)
loci.on_reconnected = restored_player
print("PASS K3 K4 K5 K6 A/B retention, captured options, credentials, rejoin and new epoch")

-- Fair polling, per-owner timers and preservation of accepted traffic.
b = start()
local pending = b.pending
a.udp.flood, b.udp.flood = bytes(world(a, 2, {player(big)})), "invalid"
local reads = a.udp.reads
advance(2)
assert(a.udp.reads - reads == 128 and b.udp.reads == 128 and b.pending ~= pending)
assert(loci._last_state_tick == 2 and last().intent.join)
a.udp.flood, b.udp.flood = nil, nil
advance(2)
check_failure("join_timeout", "admission", true)
assert(loci._active == a and not loci._candidate)
loci.on_connection_failed = function(...)
    failure(...)
    start({room_id=8})
    error(secret)
end
b = start()
reject(b,"no")
local c = assert(loci._candidate)
assert(b.udp.closed and c.room == 8 and not c.udp.closed)
loci.on_connection_failed = failure
local before = #wire
local old = a
a = accept(c,8,1,big,"fresh")
assert(#wire == before+1 and last().intent.disconnect and last().room_id == big and last().session_epoch == 10)
assert(old.udp.closed and not next(loci.entities) and not loci._last_state_tick)
assert(loci._active_move_dx == 0 and not a.snapshot_movement_ack)
apply(old,99,{player(big)})
blocked()
advance(2.1)
assert(last().intent.ping and last().room_id == 8)
apply(a,0,{player(big)})
assert(loci.get_my_entity() ~= retained and #restored == 2)

-- A new candidate may time out independently, and can outlive A even on
-- the same socket. Only the current operation may consume a delayed reply.
advance(3)
assert(loci.resume("local",1000))
b = loci._candidate
loci.netcode.simulate_latency = .2
b.udp.queue[1] = bytes(response(b.pending,8,2,big,"fresh","resumed"))
advance(1.05)
assert(not loci._active and loci._candidate == b and not b.udp.closed)
assert(#losses == 1 and not losses[1].retrying and not losses[1].session_retained)
loci.netcode.simulate_latency = 0
advance(.25)
assert(loci._active and not loci._candidate)
a = loci._active
apply(a,0,{player(big)})
assert(#restored == 3)
loci.netcode.simulate_latency = .2
b = start()
assert(not b.pending)
local canceled = b.udp
local count_before = #wire
c = start()
assert(canceled.closed and not c.pending and #wire == count_before)
advance(.25)
assert(c.pending and wire[#wire].udp == c.udp)
local accepted = wire[#wire]
local late = response(c.pending,7,2,3,"late")
c.udp.queue[1] = bytes(late)
advance(.01)
loci.disconnect()
advance(.3)
deliver(c, late)
assert(not loci._active and not loci._candidate and live == 0 and accepted.udp.closed)
assert(wire[count_before+1] == accepted and accepted.packet.intent.join and last().intent.disconnect)
loci.netcode.simulate_latency = 0
block_send = true
b = start()
assert(not b.pending)
deliver(b,response(loci._sequence_id,1,1,1,secret))
assert(loci._candidate == b)
block_send = false
advance(2)
assert(b.pending)
loci.disconnect()
print("PASS D2 K3 K4 K5 fair polling, timeout, borrower survival, cancellation and actual handoffs")

-- R-02 readiness gates. No fake Pong completion. A lost fresh response,
-- unknown prior epoch or tokenless rejoin cannot inherit an allocator.
for _,case in ipairs({{"",secret}, {secret,secret}, {secret,"replacement"}}) do
    assert(loci.resume("local",1000,"Twin",case[1]))
    advance(2)
    b = loci._candidate
    a = accept(b,1,7,2,case[2],"resumed")
    assert(a.needs_floor and last().intent.ping and last().room_id == 1 and last().session_epoch == 7)
    local floor = loci._sequence_id
    apply(a,1,{player(2)},8500)
    apply(a,2,{player(2)},0)
    blocked()
    assert(loci._sequence_id == floor and #restored == 3)
    loci.disconnect()
end
assert(loci.resume_with(options({compatibility="legacy",session_token=secret})))
accept(loci._candidate,0,0,0,secret,"resumed")
check_failure("sequence_unavailable","movement",false,"explicit_resume")
a = accept(start({compatibility="legacy"}),0,0,0,secret)
apply(a,30,{player(10)})
for i = 1, 260 do
    loci.send_move(1,0)
    advance(.01)
    -- A live legacy peer must keep committing worlds under R-01.
    if i % 40 == 0 then apply(a,30+i,{player(10)}) end
end
assert(loci.get_my_entity().id == 10 and last().room_id == 0 and last().session_epoch == 0)
assert(loci.resume_with(options({compatibility="legacy"})))
a = accept(loci._candidate,0,0,0,secret,"resumed")
apply(a,30,{player(10)})
blocked()
apply(a,271,{player(10)})
assert(#restored == 4 and loci.get_my_entity().id == 10)
b = start({compatibility="legacy",access_token=invite})
deliver(b,response(b.pending,0,0,0,secret))
assert(loci._candidate == b and loci._active == a)
a = accept(b,1,42,2,"new")
apply(a,0,{player(10)})
blocked()
apply(a,1,{player(10),player(2)})
assert(loci.get_my_entity().id == 2 and a.profile == "SCOPED_ID")
assert(loci.resume("local",1000))
a = accept(loci._candidate,1,43,2,"expired-replacement","joined")
apply(a,0,{player(2)})
assert(#restored == 4 and not a.needs_floor)
local fatal = response(1,1,43,0,"","Disconnect:" .. secret)
fatal.ack_movement_sequence_id = 17
deliver(a,fatal)
assert(loci._active == a)
fatal.ack_movement_sequence_id = 0
deliver(a,fatal)
check_failure("server_disconnect","transport",false,"session")
assert(not loci._active)
a = accept(start(),1,1,2,secret)
advance(4.1)
check_failure("transport_timeout","transport",false)
assert(not loci._active and live == 0 and opened == closed and peak == 2)
assert(loci.network_stats:export_csv("trace.csv"))
local csv = assert(io.open("trace.csv"))
assert(clean(csv:read("*a")))
csv:close()
print("PASS R-02 R-03 R-04 K3 K5 K6 K7 readiness, expiry, terminal failures and sanitized output")

-- Explicit protobuf zero (normally omitted), then two adjacent exact
-- gameplay correlations above 2^53. A response must consume only its own.
b = start()
local function field(key, value) return string.char(key, #value) .. value end
local inner = peer.encode("loci2d.ServerResponse", response(b.pending,1,1,0,secret).response)
local envelope = bytes({sequence_id=b.pending,room_id=1,session_epoch=1})
loci._dispatch_raw_packet(envelope .. field(26,inner .. string.char(48,0)), b.udp)
check_failure("incompatible_server","admission",false)
loci._sequence_id = 9007199254740990
a = accept(start(),7,1,big,secret)
apply(a,1,{player(big)})
loci.send_move(1,0)
loci.send_action(1,1,0)
assert(a.sent[1].sequence == other and a.sent[2].sequence == big)
deliver(a,response(big,7,1,0,"","rejected:private"))
assert(#a.sent == 1 and a.sent[1].sequence == other and #rejections == 2)
assert(loci.resume("local",1000))
a = accept(loci._candidate,7,1,big,secret,"resumed")
loci.on_reconnected = function(id)
    restored_player(id)
    loci.disconnect()
    start()
    error(secret)
end
apply(a,2,{player(big)})
assert(#restored == 5 and not loci._active and loci._candidate and live == 1)
loci.disconnect()
assert(live == 0 and opened == closed)
print("PASS K1 K3 K4 explicit zero, adjacent correlations and reentrant restoration")

-- Review regressions: P1-01 disappearance cleanup, P1-02 no_default_values
-- tick 0 / obstacle id 0, P1-03 malformed snapshot stats isolation, P2-01
-- explicit empty session_token, P2-02 loadfile fallback, P2-03 SCOPED_NAME transfer.
loci.on_reconnected = restored_player
loci.netcode.simulate_latency = 0
loci.netcode.simulate_jitter = 0
loci.netcode.simulate_packet_loss = 0

-- P1-01: player disappearance clears movement state and queued gameplay.
a = accept(start(), 7, 1, big, secret)
apply(a, 1, {player(big)})
assert(loci.get_my_entity().id == big)
loci.netcode.simulate_latency = 0.2
loci.send_move(1, 0)
assert(loci._active_move_dx == 1 and #a.outbound == 1)
apply(a, 2, {player(other)})
assert(not loci.get_my_entity() and loci._active_move_dx == 0 and loci._active_move_dy == 0)
assert(loci._stop_redundancy_remaining == 0 and loci._was_incapacitated_with_move == false)
assert(#a.outbound == 0)
local wire_before_reappear = #wire
apply(a, 3, {player(big)})
advance(0.25)
for i = wire_before_reappear + 1, #wire do
    assert(not wire[i].packet.intent.move, "stale move leaked after disappearance")
end
loci.netcode.simulate_latency = 0
loci.disconnect()

-- P1-02: no_default_values preserves tick 0 stale guard and obstacle id 0.
local ok_nd, nd_codec = schema.prepare("lib", "strict", "no_default_values")
assert(ok_nd)
b = start()
b.codec = nd_codec
a = accept(b, 1, 1, big, secret)
apply(a, 30, {player(big)})
local stale_zero = world(a, 0, {{id=big, name="Twin", entity_type="PLAYER",
    properties={{key="hp", value="10"}}}})
deliver(a, stale_zero)
assert(loci.entities[big].hp == 83 and loci._last_state_tick == 30)
local with_zero_obs = world(a, 31, {player(big)})
with_zero_obs.world_state.obstacles = {{id=0, blueprint="zero_wall"}}
deliver(a, with_zero_obs)
assert(loci.obstacles[0] and loci.obstacles[0].blueprint == "zero_wall" and loci._last_state_tick == 31)

-- P1-03: malformed snapshots do not pollute network_stats.
local last_stat_tick = loci.network_stats.last_server_tick
local total_stat_pkts = loci.network_stats.total_packets_received
apply(a, 99, {player(big), player(big)})
local dup_obs = world(a, 100, {player(big)})
dup_obs.world_state.obstacles = {{id=5, blueprint="a"}, {id=5, blueprint="b"}}
deliver(a, dup_obs)
assert(loci.network_stats.last_server_tick == last_stat_tick)
assert(loci.network_stats.total_packets_received == total_stat_pkts)
assert(loci._last_state_tick == 31)

-- P2-01: explicit empty session_token="" is never replaced by active or staged token.
assert(loci.resume("local", 1000, "Twin", ""))
assert(loci._candidate.token == "" and loci._candidate.operation == "initial" and loci._candidate.udp ~= a.udp)
loci.disconnect()
loci.set_session_token("staged")
assert(loci.connect_with(options({session_token = ""})))
assert(loci._candidate.token == "" and loci._candidate.operation == "initial")
loci.set_session_token(nil)
loci.disconnect()

-- P1-04 / P2-03: cross-socket SCOPED_NAME transfer preserves identity, clears
-- needs_floor on proven epoch change, reaches READY, emits on_reconnected once,
-- and sends no spurious DisconnectIntent.
a = accept(start({host="127.0.0.1", compatibility="legacy"}), 7, 9, 0, secret)
assert(a.profile == "SCOPED_NAME")
apply(a, 1, {player(4)})
assert(a.id == 4)
local before_transfer, restored_before = #wire, #restored
b = start({host="localhost", room_id=7, session_token=secret, compatibility="legacy"})
a = accept(b, 7, 11, 0, secret, "resumed")
assert(a.id == 4 and not a.needs_floor)
for i = before_transfer + 1, #wire do
    assert(not wire[i].packet.intent.disconnect, "spurious disconnect on SCOPED_NAME transfer")
end
apply(a, 1, {player(4, "Renamed"), player(99, "Twin")})
assert(loci.get_my_entity().id == 4 and loci.get_my_entity():is_player() and a.state == "READY")
assert(#restored == restored_before + 1 and restored[#restored][1] == 4)
loci.disconnect()

-- Negative control: LEGACY_UNSCOPED cross-socket cannot prove an epoch change.
a = accept(start({host="127.0.0.1", compatibility="legacy"}), 0, 0, 0, secret)
assert(a.profile == "LEGACY_UNSCOPED")
apply(a, 1, {player(4)})
local before_legacy_transfer = #wire
b = start({host="localhost", session_token=secret, compatibility="legacy"})
accept(b, 0, 0, 0, secret, "resumed")
check_failure("sequence_unavailable", "movement", false, "explicit_resume")
for i = before_legacy_transfer + 1, #wire do
    assert(not wire[i].packet.intent.disconnect, "spurious disconnect on LEGACY_UNSCOPED transfer")
end
loci.disconnect()

-- P2-04: no_default_values updates NPC -> PLAYER when enum 0 is omitted on wire.
b = start()
b.codec = nd_codec
a = accept(b, 1, 1, 4, secret)
deliver(a, world(a, 1, {{id=4, name="Twin", entity_type="NPC", properties={{key="hp", value="83"}}}}))
assert(not loci.get_my_entity() and loci.entities[4]:is_npc())
deliver(a, world(a, 2, {{id=4, name="Twin", entity_type="PLAYER", properties={{key="hp", value="83"}}}}))
assert(loci.get_my_entity().id == 4 and loci.get_my_entity():is_player() and a.state == "READY")

-- P2-05: no_default_values handles omitted empty keys/values and rejects invalid keys atomically.
local p205 = world(a, 3, {
    {id=4, name="Twin", entity_type="PLAYER", properties={{key="", value="empty_key"}, {key="empty_val", value=""}}},
})
p205.world_state.obstacles = {{id=0, blueprint="zero_wall", properties={{key="", value="obs_empty"}}}}
p205.world_state.globals = {{key="", value="glob_empty"}, {key="blank", value=""}}
deliver(a, p205)
assert(loci.entities[4].properties[""] == "empty_key" and loci.entities[4].properties["empty_val"] == "")
assert(loci.obstacles[0].properties[""] == "obs_empty")
assert(loci.globals[""] == "glob_empty" and loci.globals["blank"] == "")
assert(loci._last_state_tick == 3)
local p205_stat_tick = loci.network_stats.last_server_tick
local p205_stat_pkts = loci.network_stats.total_packets_received
loci._handle_world_state({tick=120, entities={{id=4, name="Twin", entity_type="PLAYER", properties={{key=123, value="x"}}}}})
loci._handle_world_state({tick=121, entities={{id=4, name="Twin", entity_type="PLAYER"}}, obstacles={{id=0, properties={{key=123, value="x"}}}}})
loci._handle_world_state({tick=122, entities={{id=4, name="Twin", entity_type="PLAYER"}}, globals={{key=123, value="x"}}})
assert(loci.network_stats.last_server_tick == p205_stat_tick)
assert(loci.network_stats.total_packets_received == p205_stat_pkts)
assert(loci._last_state_tick == 3)
loci.disconnect()

-- P2-02: network modules load cleanly via loadfile without modname.
for _, path in ipairs({"loci/network/session.lua", "loci/network/protocol.lua", "loci/network/transport.lua"}) do
    assert(loadfile(path))()
end

assert(live == 0 and opened == closed)
print("PASS Slice 2 review regressions (P1-01..P1-04, P2-01..P2-05)")
