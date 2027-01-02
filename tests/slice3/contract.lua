-- Virtual connected peers. All times are monotonic seconds within a case.
local ext = ...
local sdk = require("loci")
sdk._capabilities = 0 -- Preserve the full-state control.
local transport = require("loci.network.transport")
local simulator = require("loci.network.simulator")
local ids = require("loci.uint64")
local ok, codec = require("loci.network.schema").prepare("lib")
assert(ok and codec.path == "lib/game_packets." .. ext)
local time, live, delay_open, unavailable = 0, 0
local wire, events, restored, rejected
local token = "opaque:PRIVATE"
local function encode(p) return codec.encode("loci2d.ServerPacket", p) end
local function deliver(owner, p) sdk._dispatch_raw_packet(encode(p), owner.udp) end
local function queue(owner, p) table.insert(owner.udp.inbox, encode(p)) end
local function step(at)
    time = at
    sdk.update(0)
end
local function revision() return sdk.get_input_revision() end
local function last() return wire[#wire] end
local function sends(kind)
    local result = {}
    for _, p in ipairs(wire) do
        if p.intent[kind] then result[#result+1] = p end
    end
    return result
end

transport.create_udp = function()
    if unavailable then return end
    time = time + (delay_open or 0)
    live = live + 1
    assert(live <= 2)
    local udp = {inbox = {}, reads = 0}
    function udp:send(bytes)
        assert(not self.closed)
        if self.block then return nil end
        local p = codec.decode("loci2d.GamePacket", bytes)
        assert(not p.request_keyframe and p.ack_snapshot_tick == 0 and not p.intent.obstacle_sync)
        if p.intent.join then assert(p.intent.join.client_capabilities == 0) end
        p.at, p.udp = time, self
        table.insert(wire, p)
        return #bytes
    end
    function udp:receive()
        assert(not self.closed)
        self.reads = self.reads + 1
        return table.remove(self.inbox, 1) or self.flood
    end
    function udp:close()
        live, self.closed = live - 1, true
        self.closes = (self.closes or 0) + 1
    end
    return udp
end

local function record(code, reason, c)
    local n = 0
    for _ in pairs(c) do n = n + 1 end
    events[#events+1] = {code, c, n, reason:find("PRIVATE", 1, true), revision()}
end
local function check(i, code, operation, retrying, retained)
    local e = assert(events[i], code)
    assert(e[1] == code and e[3] == 4 and not e[4], e[1])
    assert(e[2].operation == operation and e[2].retrying == (retrying or false))
    assert(e[2].session_retained == (retained or false))
    if code == "sequence_unavailable" then assert(e[2].phase == "movement") end
    if code == "sync_timeout" then assert(e[2].phase == "synchronization") end
    if code == "loss" or code == "transport_timeout" then assert(e[2].phase == "transport") end
end
local function reset()
    sdk.disconnect()
    assert(live == 0 and not revision())
    sdk._sequence_id = 0
    time, delay_open, unavailable = 0, nil, false
    sdk._clock = require("loci.clock").new(function() return time end)
    sdk.netcode.simulate_latency, sdk.netcode.simulate_jitter, sdk.netcode.simulate_packet_loss = 0, 0, 0
    sdk.netcode.auto_reconnect, sdk.netcode.prediction_enabled = true, true
    sdk.set_prediction_handler(nil)
    wire, events, restored, rejected = {}, {}, {}, 0
    sdk.on_connection_failed = record
    sdk.on_connection_lost = function(reason, c) record("loss", reason, c) end
    sdk.on_intent_rejected = function(reason)
        if not reason:find("PRIVATE") then rejected = rejected + 1 end
    end
    sdk.on_reconnected = function(id)
        local me = sdk.get_my_entity()
        restored[#restored+1] = {revision(), me and me.id == id and me.hp}
    end
    sdk.on_property_changed = nil
end
local function start(credential, legacy)
    assert(sdk.connect_with({host="peer", port=1234, player_name="Twin", session_token=credential,
        compatibility=legacy and "legacy" or "strict"}))
    return sdk._candidate
end
local function response(seq, status, epoch, credential, id)
    local room = epoch == 0 and 0 or 7
    return {sequence_id=seq, session_epoch=epoch, room_id=room, response={
        sequence_id=seq, session_epoch=epoch, room_id=room, status=status,
        session_token=credential, entity_id=id}}
end
local function confirm(b, status, epoch, credential, id)
    deliver(b, response(b.pending, status or "joined", epoch or 9, credential or token, id or 3))
    return sdk._active
end
local function reject(b)
    deliver(b, response(b.pending,"rejected:PRIVATE",0,"",0))
end
local function snapshot(a, tick, ack, missing)
    return {sequence_id=tick, room_id=a.room, session_epoch=a.epoch, ack_movement_sequence_id=ack,
        world_state={tick=tick, entities={{id=missing and 4 or 3, name="Twin",
            position={x_bits=tick == 0 and 0 or 65536}, properties={{key="hp",value=tostring(tick)}}}}}}
end
local function world(a, tick, ack, missing) deliver(a, snapshot(a,tick,ack,missing)) end
local function ready(legacy)
    reset()
    local a = confirm(start(nil,legacy),"joined",9,token,legacy and 0 or 3)
    assert(not revision())
    world(a,0)
    assert(revision() and revision() == revision())
    return a
end
local function pong(p, tick)
    return {room_id=p.room_id, session_epoch=p.session_epoch, sequence_id=p.sequence_id,
        pong={client_sequence_id=p.sequence_id, client_timestamp=p.timestamp, server_tick=tick or 0}}
end
local function ping()
    assert(sdk._send_intent({ping={}}) and last().intent.ping)
    return last()
end
local function blocked()
    local seq, total = sdk._sequence_id, #wire
    sdk.send_move(1, 0)
    sdk.send_move(0, 0)
    sdk.send_action(1,1,0)
    sdk.send_action_direction(1,1,0)
    sdk.send_action_at_position(1,1,1)
    sdk.send_action_scaled(1,1,0)
    assert(not revision() and not sdk.get_my_entity() and seq == sdk._sequence_id and total == #wire)
    assert(sdk._active_move_dx == 0 and sdk._stop_redundancy_remaining == 0)
end

-- Admission, strict processing boundaries and skipped sends. Hold the last
-- valid reply until the final window, even when the send budget is exhausted.
for _, credential in ipairs({"",token}) do
    for _, at in ipairs({3.999,4,4.001}) do
        reset()
        local b = start(credential)
        local first = b.pending
        for _, t in ipairs({.249,.25,.75,1.75,2.75,3.75}) do step(t) end
        assert(#wire == 5)
        for i, t in ipairs({0,.25,.75,1.75,2.75}) do
            assert(wire[i].sequence_id == i and wire[i].at == t and wire[i].udp == b.udp)
        end
        deliver(b,response(first,"rejected:late",0,"",0))
        queue(b,response(b.pending,"joined",9,"new",3))
        step(at)
        assert(not sdk._candidate and #wire == 5)
        if at < 4 then
            local a = assert(sdk._active)
            time = 7
            deliver(a,pong(ping()))
            time = 8.998
            world(a,0)
            assert(revision() and #restored == 0)
        else
            check(1,"join_timeout",credential == "" and "initial" or "explicit_resume")
            assert(not sdk._active and #events == 1)
        end
    end
end
reset()
local b = start()
step(3)
assert(#wire == 2)
step(4)
assert(#wire == 2 and #events == 1)
print("PASS D3 RF-02 K3 K4 admission 0 250 750 1750 2750 expiry 4000")

-- R-02 exact inherited floor, tokenless and changed-token retries, zero tick,
-- strict later PLAYER, one reference, one notification, checked successor.
for _, case in ipairs({{"",token,0}, {token,"replacement",0}, {token,token,1}}) do
    for _, legacy in ipairs({false,true}) do
        reset()
        b = start(case[1],legacy)
        step(.25)
        local a = confirm(b,"resumed",9,case[2],legacy and 0 or 3)
        local p = last()
        assert(p.intent.ping)
        world(a,1,9900)
        blocked()
        time = .3
        for _, key in ipairs({"room_id","session_epoch","sequence_id","ack_movement_sequence_id"}) do
            local bad = pong(p,2)
            bad[key] = 555
            deliver(a,bad)
        end
        local bad = pong(p,2)
        bad.pong.client_timestamp = 1
        deliver(a,bad)
        sdk._dispatch_raw_packet(encode(pong(p,2)), {})
        assert(not a.pong_tick and sdk._last_packet_received_time == .25)
        deliver(a,pong(p,3))
        time = .35
        deliver(a,pong(p,99))
        assert(a.pong_tick == 3 and sdk._last_packet_received_time == .3)
        deliver(a,pong(ping(),100))
        world(a,2,9000)
        world(a,3,9000)
        world(a,4,9000,true)
        blocked()
        world(a,5,8500)
        assert(revision() and #restored == case[3] and not a.movement.last and not a.movement.confirmed)
        if restored[1] then assert(restored[1][1] == revision() and restored[1][2] == 5) end
        sdk.send_move(1,0)
        assert(last().sequence_id == 8501)
        world(a,6,9999)
        world(a,7,8501)
        assert(sdk._sequence_id == 8501 and #restored == case[3] and not a.movement.confirmed)
    end
end
for _, floor in ipairs({0,"9007199254740993","18446744073709551614","18446744073709551615"}) do
    reset()
    local a = confirm(start(token),"resumed")
    deliver(a,pong(last(),0))
    world(a,0,floor)
    blocked()
    local allocated = ping().sequence_id
    world(a,1,floor)
    if ids.increment(floor) then
        sdk.send_move(1,0)
        assert(last().sequence_id == ids.increment(floor == 0 and allocated or floor))
        if not ids.increment(last().sequence_id) then
            sdk.send_move(1,0)
            check(1,"sequence_unavailable","session")
        end
    else
        check(1,"sequence_unavailable","explicit_resume")
        assert(not revision() and #restored == 0)
    end
end
print("PASS R-02 K1 K3 K5 K7 scoped ID/name Pong, exact floor, zero, overflow")

-- Server synchronization cases 1..9 restricted to mask 0. Unsupported
-- fragments/deltas cannot establish activity, publication or repair.
for _, kind in ipairs({"silence","pong","missing","tie","no_pong"}) do
    reset()
    local a = confirm(start(),kind == "no_pong" and "resumed" or "joined")
    step(.4)
    assert(last().intent.ping)
    deliver(a,{sequence_id=1,room_id=7,session_epoch=9,world_state_fragment={tick=1}})
    deliver(a,{sequence_id=2,room_id=7,session_epoch=9,world_state={tick=2,is_delta=true}})
    assert(not sdk._last_state_tick and sdk._last_packet_received_time == 0)
    for i=1,4 do
        step(i)
        if kind == "pong" or (i == 1 and kind == "tie") then deliver(a,pong(last(),i)) end
        if kind == "missing" or kind == "no_pong" then world(a,i,0,kind == "missing") end
        blocked()
    end
    step(5)
    step(20)
    check(1,(kind == "silence" or kind == "tie") and "transport_timeout" or "sync_timeout","initial")
    assert(#events == 1 and #sends("join") == 1 and #restored == 0 and live == 0)
end
for _, t in ipairs({1.499,1.5,1.501}) do
    local a = ready()
    sdk.netcode.auto_reconnect = false
    step(.5)
    blocked()
    step(t)
    deliver(a,pong(last()))
    step(6.2)
    check(1,t <= 1.5 and "loss" or "sync_timeout","session")
    assert(#events == 1 and live == 0)
end
for _, at in ipairs({3.999,4,4.001}) do
    local a = ready()
    sdk.netcode.auto_reconnect = false
    sdk.netcode.simulate_latency = .05
    queue(a,snapshot(a,1))
    step(3.9)
    step(at)
    if at < 4 then
        assert(a.received == 3.9 and sdk._last_state_received_time == at and revision())
    else
        check(1,"loss","session")
        assert(not revision())
    end
end
print("PASS R-01 SL-01 RF-02 K2 K3 K5 synchronization, activity, 5499/5500/5501 ms")

-- SL-04. Recovery clock starts at detection. Never charge synchronization
-- against the original admission deadline.
local schedule = {4,4.25,4.75,5.75,6.75,7.75,8.75,9.75,10.75}
for _, outage in ipairs({4.6,5.2,6.2}) do
    for _, outcome in ipairs({"first","last","expired","slow","silent"}) do
        ready()
        step(.5)
        for i,t in ipairs(schedule) do
            step(t)
            assert(last().intent.join and last().at == t and last().room_id == 7)
            if t >= outage and outcome == "first" then break end
        end
        local joins = sends("join")
        local remaining = outage == 4.6 and 7 or outage == 5.2 and 6 or 5
        assert(#joins == (outcome == "first" and 11-remaining or 10))
        check(1,"loss","auto_reconnect",true)
        b = sdk._candidate
        assert(b.deadline == 12)
        if outcome == "expired" then
            time = 12
            confirm(b,"resumed")
            check(2,"join_timeout","auto_reconnect")
            assert(#events == 2 and live == 0)
        else
            if outcome ~= "first" then time = 11.999 end
            local a = confirm(b,"joined",10,"new")
            local deadline = a.sync_deadline
            if outcome == "silent" then
                step(time+4)
                check(2,"transport_timeout","auto_reconnect")
            else
                step(time+3)
                deliver(a,pong(last()))
                time = deadline - (outcome == "slow" and 0 or .001)
                world(a,0)
                if outcome == "slow" then check(2,"sync_timeout","auto_reconnect")
                else assert(#restored == 1 and restored[1][1] == revision()) end
            end
        end
        assert(#sends("join") == #joins)
    end
end
local a = ready()
queue(a,snapshot(a,20))
step(6.2)
assert(#sends("join") == 2 and sdk._candidate.deadline == 14.2 and not revision())
step(12)
assert(#sends("join") == 3)
step(14.2)
check(2,"join_timeout","auto_reconnect")
print("PASS SL-04 K3 K5 opportunities 7/6/5, pause, late confirmation, independent sync")

-- D2/RF-02 simultaneous independent operations and borrowed ownership.
for _, action in ipairs({"none","disconnect","replace"}) do
    a = ready()
    b = start(token)
    assert(b.udp == a.udp)
    sdk.on_connection_lost = function(reason,c)
        record("loss",reason,c)
        if action == "disconnect" then sdk.disconnect()
        elseif action == "replace" then start() end
        error("consumer")
    end
    step(4)
    check(1,"loss","session")
    assert(not events[1][5] and b.udp.closes == 1)
    if action == "none" then
        check(2,"join_timeout","explicit_resume")
        assert(events[1][2] ~= events[2][2])
    else
        assert(#events == 1 and (sdk._candidate ~= nil) == (action == "replace"))
    end
end
for _, shared in ipairs({true,false}) do
    for _, outcome in ipairs({"reject","confirm","cancel"}) do
        a = ready()
        time = 1
        b = start(shared and token or "")
        step(4)
        check(1,"loss","session")
        assert(live == 1 and not b.udp.closed and b.deadline == 5)
        if outcome == "reject" then
            reject(b)
            check(2,"join_rejected",shared and "explicit_resume" or "initial")
        elseif outcome == "confirm" then
            local next_a = confirm(b,shared and "resumed" or "joined")
            world(next_a,0)
            assert((revision() == nil) == shared)
            world(next_a,1)
            assert(revision() and #restored == (shared and 1 or 0))
        end
        sdk.disconnect()
        assert(b.udp.closes == 1 and live == 0)
    end
end

-- A change-only consumer: both timings, held/reversed/released, safety
-- stop loss, fresh neutral redundancy and reentry during live prediction.
for _, single_update in ipairs({true,false}) do
    for _, direction in ipairs({1,0,-1}) do
        a = ready()
        local seen, samples = nil, 0
        local function observe(dx, restricted)
            local current = revision()
            if current and current ~= seen and not restricted then
                seen, samples = current, samples + 1
                sdk.send_move(dx,0)
            end
        end
        observe(1)
        sdk.send_action(1,1,0)
        step(.499)
        assert(revision() == seen)
        local before = #sends("move")
        if single_update then queue(a,snapshot(a,1)) end
        step(.5)
        local moves = sends("move")
        assert(#moves == before+1 and moves[#moves].intent.move.direction.x_bits == 0)
        if not single_update then
            blocked()
            step(1)
            world(a,1)
        end
        assert(revision() and revision() ~= seen and #restored == 0)
        observe(1,true)
        assert(samples == 1)
        observe(direction)
        observe(direction)
        assert(samples == 2 and last().intent.move.direction.x_bits == direction * 65536)
        local base = time
        for _, dt in ipairs({.031,.062,.095}) do step(base + dt) end
        assert(#sends("move") == before + (direction == 0 and 4 or 2) and #sends("action") == 1)
        sdk.netcode.prediction_enabled = false
        sdk.send_move(-1,0)
        assert(last().intent.move.direction.x_bits == -65536 and revision() == seen)
        world(a,2,nil,true)
        blocked()
        world(a,3)
        assert(revision() ~= seen and revision())
    end
end
a = ready()
local saved = revision()
b = start()
reject(b)
assert(events[1][5] == saved)
sdk.set_prediction_handler(function(entity)
    entity.x = 999
    world(a,1,nil,true)
    world(a,2)
end)
sdk.update(.02)
assert(revision() ~= saved and sdk.get_my_entity().x == 1)
saved = revision()
sdk.set_prediction_handler(function(entity) entity.x = 123; error("failed step") end)
sdk.update(.02)
assert(revision() == saved and sdk.get_my_entity().x == 1)
print("PASS D2 SL-02 RF-02 PR-02/03/04/06 K3 K5 callbacks, revision, input, fallback")

-- SL-01/PRC-02. Test deadlines independently of actual ACKs and ensure
-- failed handoffs, expired evidence and controls never create correlations.
a = ready()
local first = ping()
for i=1,32 do ping() end
assert(#a.pings == 32)
time = .1
deliver(a,pong(first))
assert(sdk._last_packet_received_time == 0)
deliver(a,pong(last()))
assert(#a.pings == 31 and a.last_pong.sent == 0 and a.last_pong.processed == .1)
local function deny(owner, seq)
    deliver(owner,response(seq,"rejected:PRIVATE",owner.epoch,"",0))
end
for i=1,257 do sdk.send_action(i,1,0) end
assert(#a.sent == 256)
time = .2
deny(a,a.sent[1].sequence-1)
assert(rejected == 0 and sdk._last_packet_received_time == .1)
a.udp.block = true
sdk.send_move(1,0)
a.udp.block = false
deny(a,sdk._sequence_id)
assert(rejected == 0 and not a.movement.last)
sdk.send_move(1,0)
local sent = last().sequence_id
world(a,1,sent)
b = start(token)
a = confirm(b,"resumed")
world(a,2,sent)
assert(a.movement.confirmed == sent)
time = .3
deny(a,sent)
assert(rejected == 1 and sdk._last_packet_received_time == .3)
time = .4
deny(a,sent)
assert(rejected == 1 and sdk._last_packet_received_time == .3)
sdk.send_action(1,1,0)
sent = last().sequence_id
time = 2.4
deny(a,sent)
assert(rejected == 1 and #a.sent == 0)
deliver(a,response(3,"error:PRIVATE",9,"",0))
assert(sdk._last_packet_received_time == 2.4)
time = 2.5
deliver(a,response(3,"error:again",9,"",0))
deliver(a,response(1,"error:old",9,"",0))
assert(sdk._last_packet_received_time == 2.4)
world(a,3)
assert(revision() and sdk._last_state_tick == 3)
sdk.netcode.simulate_latency = .2
sdk.send_move(1,0)
local obsolete = sdk._sequence_id
sdk.send_move(-1,0)
deny(a,obsolete)
step(2.71)
assert(#sends("move") == 2 and sends("move")[2].intent.move.direction.x_bits == -65536)
assert(rejected == 1)
print("PASS SL-01 PRC-02 K4 K6 32 Pings, 256 sends, ACK independence, one-use rejection")

-- SL-03: use real commits and actual sends. A contradiction never promotes
-- its own sequence to the allocator. Only a later proven movement rearms.
local function incident(lag, legacy)
    local owner = ready(legacy)
    local before = revision()
    sdk.send_move(1,0)
    world(owner,1,8600)
    world(owner,2,8600)
    assert(revision() == before and not sdk._candidate)
    delay_open = lag
    world(owner,3,8600)
    delay_open = nil
    blocked()
    local pending = assert(sdk._candidate)
    assert(owner.unsafe and pending.operation == "SEQUENCE_RECOVERY" and pending.udp ~= owner.udp)
    return owner, pending, before
end
for _, legacy in ipairs({false,true}) do
    a = ready(legacy)
    world(a,1,8600)
    world(a,2,8601)
    world(a,3,8599)
    assert(a.movement.count == 1 and a.movement.suspect == 8601)
    world(a,4,0)
    world(a,5,8600)
    world(a,6)
    assert(a.movement.count == 0 and a.movement.suspect == 8601)
    world(a,7,8600)
    world(a,7,0)
    world(a,1,0)
    deliver(a,pong(ping()))
    world(a,8,8601)
    assert(revision() and a.movement.count == 2)
    world(a,9,8602)
    assert(sdk._candidate and not revision())
    a,b,saved = incident(0,legacy)
    local next_a = confirm(b,"resumed",10,token,legacy and 0 or 3)
    assert(a.udp.closed and #sends("disconnect") == 0)
    blocked()
    world(next_a,0)
    assert(revision() and revision() ~= saved and #events == 0 and #restored == 0)
    sdk.send_move(0,0)
    step(.031)
    world(next_a,1,last().sequence_id)
    assert(not next_a.movement.unarmed)
    for i=2,4 do world(next_a,i,9900) end
    assert(sdk._candidate and not revision())
end
a = ready()
world(a,1,3)
ping()
sdk.send_move(1,0)
world(a,2,3)
assert(a.movement.suspect == 3 and not a.movement.confirmed)
sdk.send_move(-1,0)
world(a,3,4)
assert(not a.movement.suspect and a.movement.confirmed == 4)
a = ready()
for i=1,3 do ping(); world(a,i,2) end
assert(not revision() and sdk._candidate)
a = ready()
sdk._sequence_id = "9007199254740992"
sdk.send_move(1,0)
for i=1,3 do world(a,i,"9007199254740994") end
assert(sdk._candidate)
a,b = incident()
a = confirm(b,"resumed",10)
world(a,0)
sdk.send_move(1,0)
for i=1,3 do world(a,i,9900) end
check(1,"sequence_unavailable","session")
assert(live == 0 and #sends("join") == 2)
for _, reason in ipairs({"token","socket","explicit"}) do
    a = ready()
    if reason == "token" then a.token = "" elseif reason == "socket" then unavailable = true
    else b = start() end
    for i=1,3 do world(a,i,9900) end
    check(1,"sequence_unavailable","session")
    if reason == "explicit" then assert(sdk._candidate == b and live == 1) else assert(live == 0) end
end
print("PASS SL-03 K3 K5 consecutive evidence, regression, exact bounds, rearm, explicit priority")

-- SLC-01/02/03. Vary the gap between the triggering commit and dispatch
-- via socket creation. Expired causes must retain their logical ordering.
for _, pause in ipairs({false,true}) do
    for _, gap in ipairs({-.001,0,.001}) do
        a,b = incident(math.max(0,gap))
        if gap < 0 then time = -gap; deliver(a,pong(ping())) end
        step(pause and 6.2 or 4)
        if gap < 0 then
            check(1,"sequence_unavailable","session")
        elseif gap == 0 then
            check(1,"loss","session")
        else
            check(1,"loss","auto_reconnect",not pause)
            if not pause then
                assert(live == 1 and sdk._candidate == b)
                step(b.deadline)
            end
            check(2,"sequence_unavailable","auto_reconnect")
        end
        assert(#events == (gap > 0 and 2 or 1) and live == 0 and not sdk._candidate)
        assert(a.udp.closes == 1 and b.udp.closes == 1)
    end
end
for _, after_loss in ipairs({false,true}) do
    for _, outcome in ipairs({"success","silence","pong","reject","same","fresh","credential","identity"}) do
        a,b,saved = incident(.1)
        local operation = after_loss and "auto_reconnect" or "session"
        local index = after_loss and 2 or 1
        if after_loss then
            step(4)
            check(1,"loss","auto_reconnect",true)
            time = 4.05
        end
        if outcome == "reject" then reject(b)
        else
            a = confirm(b,outcome == "fresh" and "joined" or "resumed",outcome == "same" and 9 or 10,
                outcome == "credential" and "changed" or token,outcome == "identity" and 5 or 3)
        end
        if outcome == "success" then
            blocked()
            world(a,1)
            world(a,2)
            assert(revision() and revision() ~= saved and #restored == index-1)
            if after_loss then assert(restored[1][1] == revision() and restored[1][2] == 1) end
        elseif outcome == "silence" then
            step(time+4)
            check(index,"transport_timeout",operation)
        elseif outcome == "pong" then
            local deadline = a.sync_deadline
            step(time+2)
            deliver(a,pong(last()))
            step(deadline)
            check(index,"sync_timeout",operation)
        else
            check(index,"sequence_unavailable",operation)
            assert(live == 0)
        end
    end
end
for _, mode in ipairs({"disconnect","replace","delay","throw","absent"}) do
    a,b = incident(.1)
    local packet = response(b.pending,"resumed",10,token,3)
    queue(b,packet)
    sdk.on_connection_lost = function(reason,c)
        record("loss",reason,c)
        if mode == "disconnect" then sdk.disconnect()
        elseif mode == "replace" then start()
        elseif mode == "delay" then time = 4.1 end
        error("handler")
    end
    if mode == "absent" then sdk.on_connection_lost = nil end
    step((mode == "disconnect" or mode == "replace") and 6.2 or 4.05)
    if mode == "delay" then
        check(2,"sequence_unavailable","auto_reconnect")
        assert(live == 0)
    elseif mode == "throw" or mode == "absent" then
        sdk.on_reconnected = function() restored[#restored+1] = revision(); error("handler") end
        world(sdk._active,1)
        world(sdk._active,2)
        assert(#restored == 1 and restored[1] == revision())
    else
        assert(#events == 1 and not sdk._active and live == (mode == "replace" and 1 or 0))
    end
end
a,b = incident()
for _, t in ipairs({.25,.75,1.75,2.75,3.75}) do step(t) end
assert(#sends("join") == 6 and #sends("move") == 1)
deliver(a,pong(ping()))
queue(b,response(b.pending,"resumed",10,token,3))
step(4)
check(1,"sequence_unavailable","session")
assert(live == 0)
print("PASS SLC-01 SLC-03 K3 K4 K5 tie, +/-1 ms, pause, surviving B, restoration, reentry")

a = ready()
sdk.send_move(1,0)
local old_move = last().sequence_id
sdk.netcode.simulate_latency = .2
sdk.send_move(-1,0)
sdk.send_action(1,1,0)
assert(#a.outbound == 2)
sdk.netcode.simulate_latency = 0
local hidden
sdk.on_property_changed = function() hidden = not revision() and not sdk.get_my_entity() end
for i=1,3 do world(a,i,900) end
b = sdk._candidate
assert(hidden and #a.outbound == 0 and a.state == "READY" and not a.sync_deadline)
blocked()
deny(a,old_move)
assert(rejected == 1 and #sends("action") == 0)
step(.5)
assert(a.wait == "STATE_STALLED" and #sends("ping") == 1)
world(a,4,900,true)
world(a,5,900)
assert(a.state == "READY" and sdk.entities[3].hp == 5 and sdk.get_room_id() == 7)
blocked()
local c = start()
assert(b.udp.closed and live == 2)
reject(c)
check(1,"join_rejected","initial",false,true)
blocked()
step(5)
check(2,"loss","session")
assert(#sends("move") == 1)
print("PASS SLC-02 K3 K5 suspension, authoritative view, delayed work, no unsafe stop")

-- Lost fresh response after token expiry. Only automatic recovery restores
-- connectivity, even though both retries must initialize the new sequence.
for _, automatic in ipairs({false,true}) do
    a = ready()
    if automatic then step(4) else start(token) end
    b = sdk._candidate
    step(time+.25)
    a = confirm(b,"resumed",10,"fresh")
    assert(a.needs_floor)
    deliver(a,pong(last(),7))
    world(a,8,10)
    assert(revision() and #restored == (automatic and 1 or 0))
    saved = revision()
    for i=9,11 do world(a,i,8600) end
    a = confirm(sdk._candidate,"resumed",11,"fresh")
    world(a,0)
    assert(revision() and revision() ~= saved and #restored == (automatic and 1 or 0))
end
a = ready()
b = start(token)
a = confirm(b,"resumed")
world(a,1)
assert(#restored == 1)
for i=2,4 do world(a,i,8600) end
a = confirm(sdk._candidate,"resumed",10)
world(a,0)
assert(#restored == 1 and #events == 0)
print("PASS K3 R-04 SLC-03 original purpose, lost fresh reply and silent recovery")

-- A loss, valid surviving candidate, its first world and fresh input
-- publication can all occur within one update. No extra resample is due.
a,b,saved = incident(.1)
queue(b,response(b.pending,"resumed",10,token,3))
queue(b,snapshot({room=7,epoch=10},1))
step(4.05)
check(1,"loss","auto_reconnect",true)
assert(revision() and revision() ~= saved and #restored == 1 and restored[1][1] == revision())
assert(#sends("move") == 1 and #sends("join") == 2)
sdk.send_move(0,0)
assert(#sends("move") == 2)
print("PASS SLC-03 SL-02 same-update loss, promotion, state, restoration and neutral input")

-- Shared budgets at the exact boundary and one datagram/byte over.
local peak_heap = 0
for _, direction in ipairs({"inbound","outbound"}) do
    for _, bytes in ipairs({false,true}) do
        a = ready()
        b = start()
        local size = bytes and 65536 or 1
        local limit = direction == "inbound" and 1024 or 256
        local count = bytes and limit/32 or limit
        local payload = string.rep("X",size)
        for i=1,count do
            assert(simulator.enqueue(sdk,i%2 == 0 and a or b,direction,{data=payload,deliver_at=20}))
        end
        assert(not simulator.enqueue(sdk,b,direction,{data="X",deliver_at=20}))
        assert(#a[direction]+#b[direction] == count and a[direction].bytes+b[direction].bytes == count*size)
        peak_heap = math.max(peak_heap,collectgarbage("count"))
    end
end
a = ready()
b = start()
a.udp.flood, b.udp.flood = string.rep("X",65536), string.rep("Y",65536)
step(.25)
assert(a.udp.reads == 4 and b.udp.reads == 4 and b.attempts == 2)
step(4)
check(1,"loss","session")
check(2,"join_timeout","initial")
assert(live == 0)
io.stderr:write(string.format("Sampled Lua heap at queue limits %.1f KiB\n",peak_heap))
print("PASS D3.7 WAN-02 shared queue limits and 512 KiB receive ceiling")

-- ADR 0009. Run the actual simulator without consuming the game's stream.
-- Emit actual discrete observations for comparison across processes.
math.randomseed(932)
local expected = math.random()
math.randomseed(932)
a = ready()
sdk.netcode._random = simulator.generator(42)
sdk.netcode.simulate_latency, sdk.netcode.simulate_jitter = .02,.01
sdk.netcode.simulate_packet_loss = .25
for i=1,20 do sdk.send_action(i,1,0) end
assert(#a.outbound > 0 and #a.outbound < 20)
step(.04)
local trace = {}
for _, p in ipairs(sends("action")) do trace[#trace+1] = p.sequence_id end
assert(math.random() == expected)
print("TRACE handoffs " .. table.concat(trace,","))
a = ready()
local frame = snapshot(a,2)
frame.world_state.obstacles = {}
for _, id in ipairs({"9007199254740993",2,1}) do
    table.insert(frame.world_state.obstacles,{id=id, shape="OBSTACLE_CIRCLE",is_solid=true,
        radius_bits=65536,position={x_bits=65536*10}})
end
-- Seed the collision probe from a committed origin at the local target.
frame.world_state.entities[1].position.x_bits = 0
time=1/30
world(a,1)
deliver(a,snapshot(a,1))
time=2/30
sdk.update(time)
deliver(a,frame)
local obstacles = sdk.get_obstacles()
assert(obstacles[1].id == 1 and obstacles[2].id == 2 and obstacles[3].id == "9007199254740993")
sdk.send_move(1,1)
sdk.update(.02)
assert(math.abs(sdk.get_my_entity().x - 1.8/math.sqrt(2)) < 1e-9)
local body = {x=0,y=0}
obstacles[1].x, obstacles[2].x = 2,-2
require("loci.netcode.prediction").resolve_obstacle_collisions(body,obstacles,2)
assert(math.abs(body.x-1) < 1e-9) -- reverse traversal would yield -1
saved = revision()
queue(a,snapshot(a,3))
step(.5+2/30)
assert(revision() ~= saved and revision() and #sends("move") == 2)
step(4.5+2/30)
check(1,"loss","auto_reconnect",true)
a = confirm(sdk._candidate,"resumed")
world(a,4)
assert(restored[1][1] == revision())
print("TRACE order",obstacles[1].id,obstacles[2].id,obstacles[3].id,events[1][1],restored[1][2],last().sequence_id)
sdk.disconnect()
assert(live == 0)

-- P1-01: R-01.6 directional stop survives simulate_latency and purges obsolete moves.
a = ready()
sdk.netcode.simulate_latency = .050
sdk.send_move(1,0)
assert(#sends("move") == 0 and #a.outbound == 1 and a.outbound[1].gameplay)
step(.5)
assert(a.state == "AWAITING_STATE" and a.wait == "STATE_STALLED" and not revision())
assert(#sends("move") == 0)
local stall_stops, queued_gameplay = 0, 0
for _, item in ipairs(a.outbound) do
    if item.stall_stop then stall_stops = stall_stops + 1 end
    if item.gameplay then queued_gameplay = queued_gameplay + 1 end
end
assert(stall_stops == 1 and queued_gameplay == 0)
step(.55)
local moves = sends("move")
assert(#moves == 1)
assert(moves[1].intent.move.direction.x_bits == 0 and moves[1].intent.move.direction.y_bits == 0)
assert(a.movement.last == moves[1].sequence_id)

-- P1-01 control: early recovery cancels a delayed stall_stop before handoff.
a = ready()
sdk.netcode.simulate_latency = .050
sdk.send_move(1,0)
step(.5)
assert(a.stall_stop)
world(a,1)
assert(a.state == "READY" and not a.stall_stop)
step(.56)
assert(#sends("move") == 0)

-- P1-02: evaluate B's earlier deadline before A's stall at UINT64_MAX.
a = ready()
step(0)
local b = start()
assert(b.deadline == 4)
time = 3.6
world(a,1) -- a.committed = 3.6 => stall = 4.1 > b.deadline = 4.0
sdk._sequence_id = "18446744073709551615"
sdk._active_move_dx, sdk._active_move_dy = 1, 0
step(4.2)
check(1,"join_timeout","initial",false,false)
check(2,"sequence_unavailable","session",false,false)
assert(live == 0 and #events == 2)

-- P1-03: prediction handler causing stall must not skip session.update polling.
a = ready()
local stalled_once = false
sdk.set_prediction_handler(function()
    if not stalled_once then
        stalled_once = true
        time = .5
    end
    return true
end)
queue(a,snapshot(a,1))
sdk.update(.02)
assert(stalled_once and a.state == "READY" and revision() ~= nil and #a.udp.inbox == 0)
sdk.set_prediction_handler(nil)

-- P1-04: fatal server Disconnect on unsafe A cancels internal SEQUENCE_RECOVERY B.
a = ready()
for i=1,3 do world(a,i,99) end
assert(a.unsafe and sdk._candidate and sdk._candidate.operation == "SEQUENCE_RECOVERY")
local udp_a, udp_b = a.udp, sdk._candidate.udp
deliver(a,response(0,"Disconnect: Server Error",a.epoch,"",0))
assert(live == 0 and not sdk._active and not sdk._candidate)
assert(udp_a.closes == 1 and udp_b.closes == 1)
check(1,"server_disconnect","session",false,false)
assert(#events == 1)

-- P1-04 control: explicit candidate C survives fatal server Disconnect on A.
a = ready()
local c = start()
deliver(a,response(0,"Disconnect: Server Error",a.epoch,"",0))
assert(live == 1 and not sdk._active and sdk._candidate == c)
check(1,"server_disconnect","session",false,false)
sdk.disconnect()
assert(live == 0)

-- P2-01: non-finite move inputs at UINT64_MAX must not fail the session.
a = ready()
local saved_rev = revision()
sdk._sequence_id = "18446744073709551615"
sdk.send_move(0/0, 0)
sdk.send_move(math.huge, 0)
sdk.send_move(0, -math.huge)
assert(sdk._active == a and revision() == saved_rev and #events == 0)
sdk.disconnect()
assert(live == 0)

-- A malformed reply, stale correlation and socket errors must be observable
-- without changing the pending join or exposing peer text or credentials.
do
    reset()
    local trace = {}
    sdk._observe = function(_, kind, row)
        for _, value in pairs(row) do
            assert(not tostring(value):find("PRIVATE", 1, true))
        end
        if kind:match("^admission_") then
            trace[#trace+1] = row.result or row.cause or row.phase
        end
    end
    local candidate = start()
    local seq = candidate.pending
    sdk._dispatch_raw_packet(string.char(128), candidate.udp)
    deliver(candidate, response(seq+1, "joined", 9, token, 3))
    deliver(candidate, response(seq, "PRIVATE", 9, token, 3))
    candidate.udp.receive = function() return nil, "PRIVATE" end
    candidate.udp.block = true
    step(.26)
    assert(candidate.pending == seq and not sdk._active)
    confirm(candidate)
    assert(sdk._active and not sdk._capture_failed)
    assert(table.concat(trace, ",") == "framing,sequence,status,socket,send,matched")
    sdk._observe = nil
    sdk.disconnect()
end

print("PASS Slice 3 review regressions (P1-01..P1-04, P2-01)")
