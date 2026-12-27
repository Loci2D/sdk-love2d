-- Deterministic, connected UDP doubles. Only the injected clock advances.
math.random = function() error("host RNG consumed") end
math.randomseed = math.random
local ext = ...
local sdk = require("loci")
local schema = require("loci.network.schema")
local geometry = require("loci.network.geometry")
local ok, codec = schema.prepare("lib")
assert(ok and codec.path == "lib/game_packets." .. ext)
local time, wire, failures, a
local big, next_big = "9007199254740992", "9007199254740993"
local maximum = 4294967295
local function step(t)
    time = t
    sdk.update(0)
end
local function last() return wire[#wire] end
local function requests(kind)
    local result = {}
    for _, p in ipairs(wire) do
        if kind == "key" and p.request_keyframe or p.intent[kind] then
            result[#result+1] = p
        end
    end
    return result
end
require("loci.network.transport").create_udp = function()
    local socket = {}
    function socket:send(data)
        if self.fail then return nil end
        local p = codec.decode("loci2d.GamePacket", data)
        assert(#data <= 1200)
        if not p.intent.join then assert(p.room_id == 7 and p.session_epoch > 0) end
        p.at = time
        wire[#wire+1] = p
        return #data
    end
    function socket:receive() end
    function socket:close() self.closed = true end
    return socket
end
local function send(p, suffix)
    p.room_id, p.session_epoch = p.room_id or 7, p.session_epoch or 9
    sdk._dispatch_raw_packet(codec.encode("loci2d.ServerPacket",p) .. (suffix or ""))
end
local function confirm(epoch)
    local b = sdk._candidate
    send({sequence_id=b.pending,session_epoch=epoch,response={sequence_id=b.pending,room_id=7,
        session_epoch=epoch,session_token="opaque",status=a and "resumed" or "joined",entity_id=1}})
    a = assert(sdk._active)
end
local function reset(mask, legacy, defaults)
    sdk.disconnect()
    time, wire, failures, a = 0, {}, {}, nil
    sdk._clock = require("loci.clock").new(function() return time end)
    sdk._capabilities = mask
    sdk._sequence_id = 0
    sdk.netcode.simulate_latency, sdk.netcode.auto_reconnect = 0, false
    sdk.netcode.prediction_enabled, sdk.netcode.obstacle_collision_prediction = true, true
    sdk.set_prediction_handler(nil)
    sdk.on_connection_lost = function() failures[#failures+1] = "lost" end
    sdk.on_connection_failed = function(code, _, c)
        failures[#failures+1] = code
        failures.phase, failures.retained = c.phase, c.session_retained
    end
    sdk.on_property_changed, sdk.on_entity_despawned, sdk.on_obstacle_destroyed = nil,nil,nil
    sdk.on_obstacle_spawned, sdk.on_entity_spawned, sdk.on_reconnected = nil,nil,nil
    assert(sdk.connect_with({host="peer",port=1,player_name="Twin",compatibility=legacy and "legacy" or nil}))
    if defaults then
        local loaded, other = schema.prepare("lib","strict",defaults)
        assert(loaded)
        sdk._candidate.codec = other
    end
    assert(last().intent.join.client_capabilities == (legacy and 0 or mask or 3))
    confirm(9)
end
local function player(id)
    return {id=id or 1,name="Twin",position={x_bits=65536,y_bits=131072},
        velocity={x_bits=3*65536,y_bits=-65536},properties={{key="hp",value="7"}}}
end
local function world(t, base, v, entities)
    return {tick=t,baseline_tick=base,is_delta=base~=nil,obstacles_version=v,
        entities=entities or {player()}}
end
local function apply(w, ack)
    send({sequence_id=w.tick,world_state=w,ack_movement_sequence_id=ack})
end
local function bytes(w) return codec.encode("loci2d.WorldState", w) end
local function frag(t,i,count,payload,ack,outer,suffix)
    send({sequence_id=outer or t,ack_movement_sequence_id=ack,
        world_state_fragment={tick=t,fragment_index=i,fragment_count=count,payload=payload}},suffix)
end
local function chunk(v,i,n,list,ack,seq)
    send({sequence_id=seq or 55,ack_movement_sequence_id=ack,
        obstacle_sync={obstacles_version=v,chunk_index=i,chunk_count=n,obstacles=list}})
end
local function current() return sdk._last_state_tick end
local function activity() return sdk._last_packet_received_time end

for _, mask in ipairs({0,1,2,3}) do
    reset(mask)
    time = .01
    frag(1,0,2,"a")
    assert(#a.fragments == (mask >= 2 and 1 or 0))
    chunk(1,0,1,{{id=2}})
    assert((sdk.get_obstacle(2) ~= nil) == (mask%2 == 1))
    apply(world(3,2))
    assert(#requests("key") == (mask >= 2 and 1 or 0))
    assert(not current())
    apply(world(4,nil,2))
    step(.16)
    assert(#requests("obstacle_sync") == mask%2)
    step(.42)
    assert(last().ack_snapshot_tick == (mask >= 2 and 4 or 0))
end
reset(3,true)
assert(not a.delta and not a.versioned)
reset(nil)
assert(a.delta and a.versioned)
print("PASS D1 R-03 independent masks and legacy")

-- Versioned obstacles alone. Duplicate, invalid and stale evidence grants no credit.
reset(1)
apply(world(1))
step(.4)
assert(#requests("obstacle_sync")==0)
chunk(1,0,1,{{id=1}},4)
chunk(1,2,2,{{id=1}})
chunk(1,0,1,{{id=1,blueprint=string.rep("x",1200)}})
assert(activity()==0 and not a.geometry.pending)
local order = {}
sdk.on_obstacle_spawned = function(o)
    order[#order+1] = o.id
    order.count = #sdk.get_obstacles()
end
chunk(maximum,2,3,{{id=next_big}})
time = .45
chunk(maximum,2,3,{{id=next_big}},0,56)
chunk(maximum,2,3,{{id=2}})
chunk(maximum,0,3,{{id=next_big}})
chunk(maximum,0,4,{{id=2}})
assert(activity()==.4 and not next(order) and not next(sdk.obstacles))
chunk(maximum,0,3,{{id=big}})
step(.65)
local req = requests("obstacle_sync")[1].intent.obstacle_sync
assert(req.expected_version==maximum and #req.missing_chunks==1 and req.missing_chunks[1]==1)
chunk(maximum,1,3,{{id=2,blueprint="wall"}})
assert(order.count==3 and order[1]==2 and order[2]==big and order[3]==next_big)
assert(a.committed==0 and current()==1 and activity()==.65)
assert(geometry.blocked(a))
apply(world(2,nil,maximum))
local resource = a.geometry.anchor.resource
assert(resource and not geometry.blocked(a))
sdk.obstacles[2].blueprint = "changed"
apply(world(3,nil,maximum))
assert(a.geometry.anchor.resource == resource and resource.refs==2)
local historical = codec.decode("loci2d.WorldState",resource.payload)
assert(historical.obstacles[1].blueprint=="wall")
local calls = 0
sdk.set_prediction_handler(function() calls=calls+1 end)
apply(world(4,nil,1))
step(.66)
assert(calls==0 and sdk.get_my_entity() and #sdk.get_obstacles()==3)
req = requests("obstacle_sync")[2].intent.obstacle_sync
assert(req.expected_version==1 and #(req.missing_chunks or {})==0)
time=.7
chunk(maximum,0,1,{})
chunk(0,0,1,{})
chunk(1,0,2,{})
assert(activity()==.65 and not a.geometry.anchor.resource)
local destroyed = {}
sdk.on_obstacle_destroyed=function(id)
    destroyed[#destroyed+1]=id
    destroyed.count=#sdk.get_obstacles()
end
chunk(1,0,1,{})
assert(destroyed.count==0 and destroyed[1]==2 and destroyed[2]==big and destroyed[3]==next_big)
assert(a.geometry.anchor.tick==4 and a.geometry.anchor.resource~=resource)
assert(a.committed==.65 and activity()==.7 and not geometry.blocked(a))
step(.72)
assert(calls==1)
chunk(2,0,2,{{id=3}})
sdk.netcode.obstacle_collision_prediction=false
step(.73)
assert(calls==2)
chunk(3,0,1,{{id=4}})
time=.75
chunk(2,1,2,{{id=5}})
assert(activity()==.73 and sdk.obstacles[4] and not sdk.obstacles[3])
print("PASS D3.6 SL-01 PRC-03 PRCC-01 wrap, clear, sparse repair, ownership and ordering")

-- Full snapshot vs cumulative delta, including consumer mutations and lost ticks.
reset(2)
local w = world(10,nil,1,{player(next_big),player(2),player(big),player()})
w.globals={{key="a",value="3"},{key="b",value="4"}}
w.obstacles={{id=4}}
apply(w)
for _, list in ipairs({sdk.get_entities(),sdk.get_entities_by_type("player"),
        sdk.get_entities_by_blueprint("Twin"),sdk.get_entities_in_radius(0,0,10)}) do
    assert(list[1].id==1 and list[2].id==2 and list[3].id==big and list[4].id==next_big)
end
local me = sdk.get_my_entity()
me.properties.hp,me.name,me.vx,me.server_x,sdk.globals.a = 77,"changed",99,888,900
local gone = {}
sdk.on_entity_despawned=function(id)
    gone[#gone+1]=id
    gone.hp=sdk.get_my_entity().hp
    gone.tick=current()
end
time=.35
apply(world(12,10,2,{{id=1, properties={{key="points",value="6"}}}}))
assert(gone[1]==2 and gone[2]==big and gone[3]==next_big and gone.hp==7 and gone.tick==12)
assert(me==sdk.get_my_entity() and me.name=="Twin" and me.points==6 and not sdk.obstacles[4])
assert(sdk.globals.a==3 and sdk.globals.b==4 and not a.keyframe)
local buf=sdk.get_snapshot_buffer()
local entry=buf[2].entities[1]
assert(entry.x==1 and entry.y==2 and entry.vx==3 and entry.vy==-1 and buf[2].obstacles_version==2)
entry.x=123
assert(sdk.get_snapshot_buffer()[2].entities[1].x==1)
w=world(15,10,nil,{{id=1},{id=2}})
w.globals={{key="a",value="42"}}
apply(w)
assert(me.points==6 and sdk.globals.a==42 and sdk.globals.b==4 and not sdk.entities[2].hp)
sdk.netcode.prediction_enabled=false
sdk.update(.01)
assert(me.server_x==1 and me.server_y==2)
apply(world(16,nil,nil,{{id=1}}))
assert(not next(sdk.globals) and not me.points and not me.hp and me.name~="Twin")
time=.36
apply(world(18,9))
assert(current()==16 and last().ack_snapshot_tick==16 and last().request_keyframe)
time=.37
apply(world(18,9))
apply(world(20,0))
apply(world(21,21))
apply(world(22,23))
apply(world(23,19,nil,{player(),player()}))
assert(activity()==.36 and current()==16 and #requests("key")==1)
apply(world(17,10,nil,{{id=1}}))
assert(not me.points and not me.hp)
assert(current()==17 and activity()==.37 and not a.keyframe)
step(.53)
assert(last().ack_snapshot_tick==17)
sdk.send_move(1,0)
assert(last().ack_snapshot_tick==17)
print("PASS R-01 PR-05 active set, cumulative merge, isolated transforms, reset, reordered commit")

-- K2, SL-05.6 including explicit zero on the wire (field 4).
for _,mode in ipairs({"use_default_values","no_default_values","use_default_metatable"}) do
    reset(2,false,mode)
    local b=bytes(world(1))
    time=.1
    frag(1,1,2,b:sub(3))
    time=.11
    frag(1,1,2,b:sub(3),nil,nil,"\032\000")
    assert(activity()==.1 and not current() and not a.snapshot_movement_ack)
    frag(1,0,2,b:sub(1,2),nil,nil,"\032\000")
    assert(current()==1 and a.snapshot_movement_ack==0 and #sdk.get_snapshot_buffer()==1)
    for t=2,5 do
        time=t*.1
        local raw=bytes(world(t))
        frag(t,0,2,raw:sub(1,2),t==4 and big or nil)
        time=time+.01
        if t==2 then frag(t,0,2,raw:sub(1,2),17)
        elseif t==3 then frag(t,0,2,"changed")
        elseif t==4 then frag(t,1,2,raw:sub(3),next_big)
        else frag(t,1,3,raw:sub(3)) end
        frag(t,1,2,raw:sub(3))
        frag(t,0,2,raw:sub(1,2))
        assert(activity()==t*.1 and #a.fragments==0 and current()==1)
    end
    frag(6,0,1,b)
    frag(7,0,1,b,nil,8)
    frag(8,0,1,"\026\127")
    frag(9,0,1,bytes(world(9)) .. "\128")
    frag(10,0,1,"\008\010\026\003\008\001\128")
    send({sequence_id=11,world_state=world(11)}, "\128")
    assert(current()==1 and activity()==.5)
    frag(big,0,1,bytes(world(big)),next_big)
    assert(current()==big and a.snapshot_movement_ack==next_big)
    step(.6)
    assert(last().ack_snapshot_tick==big)
end
print("PASS SL-05.6 omitted/explicit zero, duplicate, conflict, malformed completion, exact ACK")

-- Two assembling ticks, retirement after expiry, eviction and replay.
reset(2)
apply(world(1))
local function first(t) frag(t,0,2,bytes(world(t)):sub(1,2)) end
local function final(t) frag(t,1,2,bytes(world(t)):sub(3)) end
time=.1
first(2)
first(3)
first(4)
assert(#a.fragments==2 and a.fragments[1].tick==3)
time=.2
first(2)
assert(activity()==.1)
final(3)
assert(current()==3 and #a.fragments==1)
time=.6
final(4)
assert(current()==3 and activity()==.2 and #a.fragments==0)
for _=1,1000 do first(4) end
assert(#a.fragments==0 and a.watchdog==4.2)
step(.7)
assert(not sdk.get_my_entity() and not a.keyframe)
step(1.19)
assert(#requests("key")==0)
step(1.2)
assert(#requests("key")==1 and last().ack_snapshot_tick==3)
step(4.2)
assert(#failures==1 and failures[1]=="lost")

reset(2)
apply(world(1))
for i=1,54 do
    time=i/10
    first(i+1)
    step(time)
    assert(#a.fragments<=2)
end
assert(#requests("key")==6 and not sdk.get_my_entity() and a.ack_tick==1)
step(5.5)
assert(#failures==1 and failures[1]=="sync_timeout" and #requests("join")==1)
reset(2)
time=.1
apply(world(3,2))
for _,t in ipairs({.2,.35,.36,.85,1.85,2.85,3.85,4.85}) do
    time=t
    apply(world(10+#wire,2))
    step(t)
end
local retries=requests("key")
assert(#retries==6)
for i,r in ipairs(retries) do
    assert(r.ack_snapshot_tick==0 and (i==1 or r.at>=retries[i-1].at+.25))
end
apply(world(40))
step(5.1)
assert(last().ack_snapshot_tick==40 and not a.keyframe and sdk.get_my_entity())
print("PASS K2 D3.3 D3.5 SL-01 RF-02 eviction, expiry, replay, starvation, six sends")

-- Exact 72,192-byte boundary. All individual datagrams fit the MTU.
reset(2)
time=.1
frag(1,0,65,"a")
frag(1,2,2,"a")
frag(1,0,2,string.rep("x",1200))
assert(not next(a.fragments) and activity()==0)
local function huge(t,size)
    local w=world(t)
    w.entities[1].name=string.rep("p",size)
    w.entities[1].name=w.entities[1].name:sub(1,size-(#bytes(w)-size))
    local raw=bytes(w)
    assert(#raw==size)
    for i=63,0,-1 do
        frag(t,i,64,raw:sub(i*1128+1,i==63 and size or (i+1)*1128))
    end
end
huge(2,72192)
assert(current()==2 and a.ack_tick==2)
huge(3,72193)
assert(current()==2 and #a.fragments==0)
print("PASS D3.5 MTU, 64 fragments, 72192 bytes and one over")

reset(1)
for i=255,1,-1 do
    chunk(1,i,256,{{id=i,blueprint=string.rep("x",1080)}})
end
assert(not next(sdk.obstacles) and a.geometry.pending.size==255)
io.stderr:write(string.format("Pending %d bytes, Lua heap %.1f KiB\n",a.geometry.pending.bytes,collectgarbage("count")))
step(.25)
local sparse=last().intent.obstacle_sync.missing_chunks
assert(#sparse==1 and sparse[1]==0)
chunk(1,0,256,{{id=0}})
apply(world(1,nil,1))
assert(#sdk.get_obstacles()==256 and not a.geometry.pending and not a.geometry.anchor.resource)
assert(a.geometry.bytes==0 and a.geometry.applicable and not geometry.blocked(a))
chunk(2,0,257,{{id=1}})
assert(failures[1]=="obstacle_sync_failed" and failures.phase=="obstacles" and not failures.retained)
-- 256 * 1200 already bounds wire data. Exercise the separate byte guard
-- with exact projected occupancy at the internal admission boundary.
reset(1)
assert(geometry.chunk(a,{obstacles_version=1,chunk_count=3,obstacles={{id=1}}},300*1024-1,0))
assert(geometry.chunk(a,{obstacles_version=1,chunk_count=3,chunk_index=1,obstacles={{id=2}}},1,0))
assert(geometry.chunk(a,{obstacles_version=1,chunk_count=3,chunk_index=2,obstacles={{id=3}}},1,0)=="overflow")
assert(not next(sdk.obstacles))
reset(1)
apply(world(1,nil,1))
chunk(1,0,256,{{id=1}})
step(.25)
sparse=last().intent.obstacle_sync.missing_chunks
assert(#sparse==255 and sparse[1]==1 and sparse[255]==255)
for _,t in ipairs({.5,1,2,3,4,4.9}) do
    time=t
    apply(world(10+math.floor(t*10),nil,1))
    step(t)
end
assert(#requests("obstacle_sync")==6)
time=5
chunk(1,1,256,{{id=2}})
assert(failures[1]=="obstacle_sync_failed" and #failures==1 and not sdk._active)
for _,tie in ipairs({false,true}) do
    reset(1)
    chunk(1,0,3,{{id=1}})
    time=tie and 1 or 1.01
    chunk(1,1,3,{{id=2}})
    step(6.2)
    assert(#failures==1 and failures[1]==(tie and "transport_timeout" or "sync_timeout"))
end
print("PASS D3.6 RF-02 R-04 256 chunks, 300 KiB, history saturation, exhaustion and ties")

-- Delayed repair handoff, supersession, same-epoch continuity and new epoch.
reset(3)
sdk.netcode.simulate_latency=.2
apply(world(10,9))
apply(world(11,nil,4))
step(.01)
chunk(4,0,1,{{id=1}})
step(.22)
assert(#requests("key")==0 and #requests("obstacle_sync")==0)
sdk.netcode.simulate_latency=0
time=.23
first(12)
chunk(5,0,2,{{id=2}})
local old=a.geometry
assert(sdk.resume("peer",1,"Twin"))
assert(last().intent.join.client_capabilities==3)
confirm(9)
assert(a.geometry.continuity==old.continuity and sdk.obstacles[1])
assert(not a.ack_tick and not a.dynamic and current()==11 and not next(a.fragments))
time=.24
first(12)
chunk(5,0,2,{{id=2}})
assert(activity()==.23)
apply(world(13,11,5))
assert(not sdk.get_my_entity() and last().request_keyframe and last().ack_snapshot_tick==0)
apply(world(14,nil,5))
chunk(5,1,2,{{id=3}})
assert(sdk.obstacles[2] and sdk.obstacles[3] and not sdk.obstacles[1])
sdk._capabilities=1
assert(sdk.resume("peer",1,"Twin"))
assert(last().intent.join.client_capabilities==1)
confirm(10)
assert(not current() and not a.delta and not next(sdk.obstacles) and a.geometry.continuity~=old.continuity)
chunk(5,0,1,{{id=4}})
assert(not next(sdk.obstacles))
send({session_epoch=10,world_state=world(0,nil,5)})
assert(current()==0 and sdk.get_my_entity())
print("PASS K5 queued cancellation, same epoch, scope, mask change and zero tick")

-- A failed completion high in tick space cannot block another valid tick.
reset(3)
frag(25,0,1,bytes(world(24)))
frag(20,0,1,bytes(world(20)))
assert(current()==20 and a.ack_tick==20)
first(21)
time=.1
apply(world(21),17)
assert(current()==20 and activity()==0 and not next(a.fragments))
for t=30,100 do first(t) end
assert(#a.fragments==2 and #a.retired<=64)
time=.2
first(30)
assert(activity()==.1)
apply(world(22))
assert(current()==22 and activity()==.2)
-- Reordered initial state before promotion must never enter the new assembly.
local old=a
assert(sdk.connect("peer2",2,"Twin"))
local b=sdk._candidate
local function candidate(p)
    p.room_id,p.session_epoch=7,10
    sdk._dispatch_raw_packet(codec.encode("loci2d.ServerPacket",p), b.udp)
end
local raw=bytes(world(1))
local piece={sequence_id=1,world_state_fragment={tick=1,fragment_count=2,fragment_index=0,payload=raw:sub(1,2)}}
candidate(piece)
candidate({obstacle_sync={obstacles_version=1,chunk_count=1,obstacles={{id=3}}}})
candidate({sequence_id=b.pending,response={sequence_id=b.pending,room_id=7,session_epoch=10,
    session_token="different",status="joined",entity_id=1}})
a=sdk._active
assert(a~=old and not next(old.fragments) and not old.dynamic and not next(a.fragments))
assert(not next(sdk.obstacles) and not current())
candidate({sequence_id=1,world_state_fragment={tick=1,fragment_count=2,fragment_index=1,payload=raw:sub(3)}})
step(.36)
assert(last().ack_snapshot_tick==0 and not sdk.get_my_entity())
candidate(piece)
assert(current()==1 and sdk.get_my_entity() and a.ack_tick==1)
print("PASS K2 SL-01 pending socket, retirement bounds and reordered assemblies")

reset(3)
apply(world(1,nil,1))
chunk(1,0,1,{{id=5}})
local r=a.geometry.anchor.resource
for t=2,21 do apply(world(t,1,1)) end
assert(#a.geometry.history==20 and r.refs==20 and a.geometry.bytes==#r.payload+320)
apply(world(22,1,2))
assert(not a.geometry.anchor.identity and r.refs==19)
chunk(2,0,1,{})
local clear=a.geometry.anchor.resource
assert(r~=clear and clear.identity~=r.identity and r.refs==19)
for t=23,41 do apply(world(t,1,2)) end
assert(r.refs==0 and clear.refs==20 and a.geometry.bytes==#clear.payload+320)
sdk.disconnect()
assert(clear.refs==0 and a.geometry.bytes==0)
reset(2)
a.udp.fail=true
apply(world(5,4))
assert(a.keyframe.sends==0)
a.udp.fail=false
step(.25)
assert(a.keyframe.sends==1)
local request_time=last().at
apply(world(6,nil,nil,{}))
for i=1,8 do step(.25+i*.05) end
assert(#requests("key")==1 and last().ack_snapshot_tick==6 and not sdk.get_my_entity())
for _,p in ipairs(requests("ping")) do
    assert(p.at-request_time <= .200000001)
    request_time=p.at
end
print("PASS PRC-03 last release, failed handoff and idle ACK without a player")

-- P1-01 (part A): same-epoch auto_reconnect after old obstacle repair deadline elapsed.
reset(3)
sdk.netcode.auto_reconnect = true
apply(world(1,nil,0))
time = 1
apply(world(2,nil,2))
chunk(2,0,2,{{id=10}})
assert(a.geometry.pending and a.geometry.pending.repair.deadline == 6)
step(5.5) -- watchdog=5.0 < obstacle deadline=6.0 -> auto_reconnect
assert(not sdk._active and sdk._candidate and sdk._candidate.operation == "auto_reconnect")
local old_obs_requests = #requests("obstacle_sync")
time = 7 -- past old repair deadline 6.0
confirm(9)
assert(a.geometry.pending and a.geometry.pending.version == 2)
assert(a.geometry.pending.repair.deadline == 12 and a.geometry.pending.repair.sends == 0)
step(7) -- must survive and send a fresh ObstacleSyncRequest
assert(sdk._active == a and #failures == 1 and failures[1] == "lost")
assert(#requests("obstacle_sync") == old_obs_requests + 1 and a.geometry.pending.repair.sends == 1)
-- Re-delivered chunk 0/2 must not grant fresh transport activity credit (SL-01 novelty preserved).
time = 7.2
chunk(2,0,2,{{id=10}})
assert(activity() == 7)
-- Chunk 1/2 completes recovery.
time = 7.3
chunk(2,1,2,{{id=11}})
assert(not a.geometry.pending and sdk.obstacles[10] and sdk.obstacles[11] and activity() == 7.3)

-- P1-01 (part B): same-epoch resume after burning all 6 obstacle repair sends before loss.
reset(3)
sdk.netcode.auto_reconnect = true
apply(world(1,nil,0))
time = 1
apply(world(2,nil,3))
for _, t in ipairs({1, 1.25, 1.75, 2.75, 3.75, 4.75}) do
    step(t)
end
assert(a.geometry.pending.repair.sends == 6 and a.geometry.pending.repair.deadline == 6)
step(5.0) -- watchdog=5.0 -> auto_reconnect
assert(not sdk._active and sdk._candidate)
local req_before_resume = #requests("obstacle_sync")
time = 5.5
confirm(9)
assert(a.geometry.pending.repair.sends == 0 and a.geometry.pending.repair.deadline == 10.5)
step(5.5)
assert(sdk._active == a and a.geometry.pending.repair.sends == 1)
assert(#requests("obstacle_sync") == req_before_resume + 1)

-- P1-02: align ObstacleSyncChunk validation with validate_world (uint64 id, valid/unique properties).
reset(3)
apply(world(1,nil,0))
time = 1
chunk(1,0,1,{{id=10,blueprint="w",properties={{key="k",value="1"},{key="k",value="2"}}}})
chunk(1,0,1,{{id=10,blueprint="w",properties={{value="a"},{value="b"}}}})
assert(geometry.chunk(a,{obstacles_version=1,chunk_count=1,obstacles={{id=-1}}},64,1) == nil)
assert(geometry.chunk(a,{obstacles_version=1,chunk_count=1,obstacles={{id=10,properties={"bad"}}}},64,1) == nil)
assert(activity() == 0 and not a.geometry.pending and not next(sdk.obstacles))

-- P2-01: protocol.handoff rejects active-owner send after obstacle repair deadline.
reset(3)
apply(world(1,nil,0))
time = 1
apply(world(2,nil,2))
time = 3.5
apply(world(3,nil,2))
time = 5.98
apply(world(4,nil,2))
sdk.netcode.simulate_latency = .05
sdk.send_move(1,0)
local move_item
for _, it in ipairs(a.outbound) do if it.kind == "move" then move_item = it end end
assert(move_item and a.watchdog > 6 and a.geometry.pending.repair.deadline == 6)
local sent_moves = #requests("move")
time = 6.05
assert(require("loci.network.protocol").handoff(a, move_item, time) == false)
assert(#requests("move") == sent_moves)
print("PASS Slice 4 review regressions (P1-01, P1-02, P2-01)")
