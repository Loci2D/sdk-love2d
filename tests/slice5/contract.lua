math.random = function() error("host RNG consumed") end
math.randomseed = math.random
local ext = ...
local sdk = require("loci")
local context = require("loci.netcode.context")
local clock = require("loci.clock")
local ok,codec = require("loci.network.schema").prepare("lib")
assert(ok and codec.path=="lib/game_packets."..ext)
local time,a,wire,observations,revision
local function near(x,y) assert(math.abs(x-y)<1e-8,tostring(x).." expected "..tostring(y)) end
local function last() return wire[#wire] end
local function player() return assert(sdk.get_my_entity()) end
require("loci.network.transport").create_udp = function()
    return {receive=function() end, close=function() end, send=function(self,data)
        if self.fail then return nil end
        wire[#wire+1]=codec.decode("loci2d.GamePacket",data)
        return #data
    end}
end
local function deliver(p)
    p.room_id,p.session_epoch=a.room,a.epoch
    sdk._dispatch_raw_packet(codec.encode("loci2d.ServerPacket",p))
end
local function world(t,ack,x,v,version,obstacles)
    deliver({sequence_id=t,ack_movement_sequence_id=ack,world_state={tick=t,
        timestamp=t*33,obstacles_version=version,obstacles=obstacles,entities={{id=1,name="Test",
        position={x_bits=(x or 0)*65536},velocity={x_bits=(v or 0)*65536}}}}})
end
local function reset(rate,profile,model,obs)
    sdk.disconnect()
    time,wire,observations=0,{},{}
    sdk._clock=clock.new(function() return time end)
    sdk._observe=function(_,kind,row)
        observations[kind]=(observations[kind] or 0)+1
    end
    sdk._capabilities=0
    sdk.netcode.prediction_enabled=true
    sdk.netcode.adaptive_interpolation=false
    sdk.netcode.simulate_latency=0
    sdk.set_movement_policy(nil)
    assert(sdk.set_prediction_model(model))
    sdk.on_intent_rejected=nil
    assert(sdk.connect_with({host="peer",port=1,player_name="Test",compatibility=profile and "legacy" or "strict",tick_rate=rate}))
    local seq=last().sequence_id
    a={room=profile=="old" and 0 or 4,epoch=profile=="old" and 0 or 9}
    deliver({sequence_id=seq,response={sequence_id=seq,status="joined",room_id=a.room,
        session_epoch=a.epoch,entity_id=not profile and 1 or 0,session_token="PRIVATE"}})
    a=assert(sdk._active)
    world(0,0,0,0,1,obs)
    revision=assert(sdk.get_input_revision())
end
local function update(dt) time=time+dt; sdk.update(dt) end
local function deny(seq)
    deliver({sequence_id=seq,response={sequence_id=seq,status="rejected:PRIVATE",room_id=a.room,session_epoch=a.epoch}})
end
for _,profile in ipairs({false,"name","old"}) do
    reset(30,profile)
    sdk.send_move(1,0)
    local first=last().sequence_id
    local decision=a.decision
    for _,x in ipairs({0/0,-math.huge,32768,-32769,"1"}) do
        assert(not sdk.send_move_to_position(x,1) and a.decision==decision)
    end
    a.udp.fail=true
    assert(not sdk.send_move_to_position(1,1) and a.decision==decision)
    a.udp.fail=false
    assert(sdk.send_move_to_position(-32768,2147483647/65536))
    local target=last().intent.move_to_pos.target_position
    assert(target.x_bits==-2147483648 and target.y_bits==2147483647)
    local dest=last().sequence_id
    update(.11)
    assert(last().sequence_id==dest and not a.physics.active)
    world(3,dest)
    if profile=="old" then
        assert(not a.movement.pending and not a.snapshot_movement_ack)
    else
        assert(a.movement.confirmed==dest and #a.movement.pending==0)
    end
    local n=#wire
    sdk.send_move(0,0)
    for i=1,4 do update(.031) end
    assert(#wire==n+3 and first<dest)
    sdk.netcode.simulate_latency=.01
    sdk.send_move(1,0)
    assert(sdk.send_move_to_position(.1,-.1))
    assert(#a.outbound==1)
    update(.011)
    assert(last().intent.move_to_pos.target_position.y_bits==-6554)
    local seq=sdk._sequence_id
    sdk.set_movement_policy(function() error("PRIVATE") end)
    assert(not sdk.send_move_to_position(1,2) and seq==sdk._sequence_id)
    sdk.set_movement_policy(function() return true end)
    sdk.send_move(0,1)
    sdk.set_movement_policy(function() return 1 end)
    update(.02)
    assert(last().intent.move_to_pos and not a.decision.sequence)
    assert(revision==sdk.get_input_revision())
end
print("PASS D4 PR-06 R-03 decision ownership, exact bounds, deferred policy and stop budget")

reset(30)
sdk.send_move(1,0)
local first=last().sequence_id
update(1/30)
player().x,player().server_x=500,999
update(1/30)
near(player().x,6)
world(1,first,3,3,1)
near(a.physics.state.x,6)
assert(a.physics.anchor.error==0)
world(2,first,0,0,1)
near(a.physics.ox,6)
near(player().x,6)
update(.05)
near(a.physics.state.x,0)
near(player().x,6*math.exp(-.75))
assert(player().vx==0 and observations.comparison==2)
sdk.send_move(1,0)
local refused=last().sequence_id
update(.01)
local calls=0
sdk.on_intent_rejected=function()
    if player().vx==0 and a.movement.confirmed==first then calls=calls+1 end
end
deny(refused)
deny(refused)
assert(calls==1 and revision==sdk.get_input_revision())
world(3,refused,0,0,1)
assert(a.movement.confirmed==refused)
print("PASS PR-01 PR-05 PRC-02 physical continuity, private state and selective rejection")

local function coast(s,dt)
    return {x=s.x+s.vx*dt,y=s.y+s.vy*dt,vx=s.vx,vy=s.vy}
end
local function simulate(s,input,dt,c)
    if input.kind=="direction" then s.vx=s.vx+(c.force or 100)*dt end
    if input.kind=="stop" then s.vx=0 end
    return coast(s,dt)
end
local captures,aligns,old_handle=0,0
local obs={{id=7,blueprint="wall",properties={{key="hp",value="5"}}}}
local custom={version=1,simulate=simulate,collision_mode="none",
    capture_context=function(view,input,dt)
        assert(view.tick_rate==60 and view.entity_id==1 and dt>0)
        captures=captures+1
        old_handle=view.geometry
        return {geometry=view.geometry,force=100}
    end,
    align=function(s,dt,c)
        local wall=c.geometry:get(1)
        wall.properties.hp=0
        assert(c.geometry:get(1).properties.hp==5 and c.geometry:count()==1)
        aligns=aligns+1
        return coast(s,dt)
    end}
reset(60,nil,custom,obs)
local generation=sdk._generation
assert(sdk.set_prediction_model(custom) and generation==sdk._generation)
assert(not sdk.set_prediction_model({version=1,simulate=simulate,can_move=true}))
custom.simulate=nil
sdk.send_move(1,0)
assert(player().vx==0)
update(.05)
update(.05)
near(player().x,.75)
assert(not old_handle:count())
time=.1
world(1,0,1,2,1,obs)
assert(captures==2 and aligns==1 and sdk.server_tick_rate==60)
near(a.physics.state.vx,125)
local before=sdk._replay_work
world(2,0,1,2,2,{{id=8}})
assert(not a.physics.active and a.physics.reason=="geometry_alignment_unavailable")
assert(sdk._replay_work==before and not a.movement.gap)
world(6,0,2,0,2,{{id=8}})
assert(a.physics.active and sdk.get_input_revision()==revision)
print("PASS PR-04 PRC-01/03 PRCC-01/02 aligned historical geometry, isolation and rate")

for _,n in ipairs({4095,4096,4097}) do
    local data,bytes=context.freeze({x=string.rep("x",n-17)})
    assert((data and bytes==n and n<=4096) or (not data and n>4096))
end
local cycle={}
cycle.x=cycle
for _,bad in ipairs({cycle,{x=function() end},{x=old_handle},{x=math.huge}}) do
    assert(not context.freeze(bad))
end
for _,fn in ipairs({function() error("PRIVATE") end,function(s) return s end,
    function() return nil,"unavailable" end,function() return {x=0,y=0,vx=0,vy=0,z=1} end}) do
    reset(30,nil,{version=1,simulate=fn})
    update(.01)
    assert(sdk._model.isolated and revision==sdk.get_input_revision())
    assert(sdk.set_prediction_model({version=1,simulate=fn}) and not sdk._model.isolated)
end
reset(30,nil,{version=1,simulate=simulate,capture_context=function() return nil,"unavailable" end})
sdk.send_move(1,0)
update(.01)
assert(not sdk._model.isolated and a.movement.gap==last().sequence_id)
reset(30,nil,{version=1,simulate=function(s,i,dt)
    sdk.set_prediction_model(nil)
    return coast(s,dt)
end})
update(.01)
assert(not a.physics.active and sdk._model.mode=="default")
reset(30,nil,{version=1,simulate=simulate})
for i=1,513 do update(.0005) end
assert(#a.physics.steps==512 and not a.physics.active and not a.movement.gap)
for i=1,257 do sdk.send_move(1,0) end
assert(#a.movement.pending==256 and a.movement.gap)
io.stderr:write(string.format("Slice 5 heap %.1f KiB\n",collectgarbage("count")))
print("PASS RF-01 PR-02 PR-03 R-08 isolation, reentry, sizing and eviction")

reset(30)
local function ping(elapsed,hold)
    sdk._send_intent({ping={}})
    local pkt=last()
    time=time+elapsed
    local p={sequence_id=pkt.sequence_id,pong={client_sequence_id=pkt.sequence_id,
        client_timestamp=pkt.timestamp,server_tick=1,server_hold_us=hold}}
    deliver(p)
    deliver(p)
    return pkt.intent.ping.client_rtt_us
end
assert(not sdk.get_network_stats().rtt_available)
ping(.080,10000)
near(sdk.get_rtt(),70)
assert(ping(.01,20000)==70000)
near(sdk.get_rtt(),70)
assert(ping(.12,20000)==70000 and observations.pong==3)
near(sdk.get_jitter(),30/16)
sdk.netcode.adaptive_interpolation=true
sdk.update(0)
assert(sdk._interpolation_delay>=.066 and sdk._interpolation_delay<=.120)
sdk.netcode.adaptive_interpolation=false
sdk.update(0)
assert(sdk._interpolation_delay==.05)
print("PASS G4 correlated Pong, invalid hold, jitter, interpolation")

-- One update gets a single replay allowance across every committed tick.
reset(30,nil,{version=1,simulate=simulate,align=coast})
for i=1,480 do update(.00058) end
assert(#a.physics.steps==480)
local queue={}
for t=1,3 do
    queue[t]=codec.encode("loci2d.ServerPacket",{sequence_id=t,room_id=4,session_epoch=9,
        world_state={tick=t,entities={{id=1,name="Test",position={x_bits=t*65536}}}}})
end
a.udp.receive=function() return table.remove(queue,1) end
sdk.update(0)
assert(sdk._replay_work==1024 and a.physics.reason=="work" and player().x==3)
assert(not a.movement.gap and sdk._last_state_tick==3)
sdk.update(0)
assert(sdk._replay_work>0 and sdk._replay_work<1024 and a.physics.active)
assert(observations.comparison==2)
local geometry=require("loci.network.geometry")
local ledger={bytes=0}
for _,bytes in ipairs({262143,262144,262145}) do
    local entry={}
    local r={refs=0,payload=string.rep("x",bytes-16)}
    assert(geometry.claim(ledger,entry,r,16)==(bytes<=262144))
    geometry.release(ledger,entry)
    assert(ledger.bytes==0 and r.refs==0)
end
print("PASS R-08 shared 1024 budget and retry, aggregate equality, last release")

reset(30)
sdk.send_move(1,0)
local original=last().sequence_id
update(1/30)
assert(sdk.set_prediction_model({version=1,simulate=simulate,align=coast}))
sdk.send_move(0,1)
local next_send=last().sequence_id
update(1/30)
assert(a.movement.gap==original and #a.physics.steps==1)
world(1,original,30,1,1)
assert(a.physics.active and not a.movement.gap and #a.movement.pending==1)
near(a.physics.state.x,30+(30+100/30)/30)
assert(a.movement.pending[1].sequence==next_send)
local called=0
reset(30,nil,{version=1,predict_destination=true,simulate=function(s,i,dt)
    if i.kind=="destination" then
        called=called+1
        near(i.x,-6554/65536)
        s.vx=90
    end
    return coast(s,dt)
end})
assert(sdk.send_move_to_position(-.1,3))
first=last().sequence_id
update(1/30)
world(1,first,2,0)
update(1/30)
assert(called==1 and player().vx==0)
reset(30,nil,{version=1,simulate=simulate,align=function() return nil,"unavailable" end})
update(.05)
world(1,0,1,1)
assert(a.physics.reason=="align_unavailable" and not sdk._model.isolated and not a.movement.gap)
reset(30,nil,{version=1,simulate=simulate,align=function(s) return s end})
update(.05)
world(1,0)
assert(sdk._model.isolated)
reset(30,nil,{version=1,simulate=function(s,i,dt)
    for t=1,3 do world(t,99999,t,0) end
    return coast(s,dt)
end})
update(.01)
assert(not sdk.get_input_revision() and a.unsafe and sdk.entities[1].x==3)
assert(not sdk.send_move_to_position(1,2))
print("PASS PR-02 RF-01 model switch, destination opt-in, alignment refusal and suspension in callback")

local stats=require("loci.telemetry.stats").new({clock=function() return 12 end})
stats:record_snapshot(1)
assert(stats.last_snapshot_time==12 and stats.max_csv_rows==18000 and #stats.csv_rows==0)
for i=1,20000 do
    stats:record_telemetry_row(i,i,60)
    if i==17999 or i==18000 or i==18001 or i==20000 then
        local path,count=stats:export_csv("ring.csv")
        assert(path and count==math.min(i,18000) and stats.csv_dropped==math.max(0,i-18000) and not stats.csv_dirty)
        local file=assert(io.open(path))
        file:read("*l")
        assert(file:read("*l"):match("^"..(i-count+1)..","..(i-count+1)..",,,"))
        file:close()
    end
end
local custom=require("loci.telemetry.stats").new({max_csv_rows=7200,clock=function() return 12 end})
for i=1,7500 do custom:record_telemetry_row(i,i,60) end
local cpath,ccount=custom:export_csv("ring_custom.csv")
assert(cpath and ccount==7200 and custom.csv_dropped==300)
local cfile=assert(io.open(cpath))
cfile:read("*l")
assert(cfile:read("*l"):match("^301,301,,,"))
cfile:close()
stats:record_telemetry_row(20001,20001,60)
assert(stats:has_unexported_csv())
assert(not stats:export_csv("/dev/full") and stats:has_unexported_csv())
local open=io.open
for _,method in ipairs({"write","flush","close"}) do
    io.open=function()
        local function good() return true end
        local file={write=good,flush=good,close=good}
        file[method]=function() return nil,"PRIVATE" end
        return file
    end
    assert(not stats:export_csv("failed") and stats:has_unexported_csv())
end
io.open=function() return nil end
love={filesystem={write=function() return false end}}
assert(not stats:export_csv("failed") and stats:has_unexported_csv())
love.filesystem.write=function(_,data) return #data>1 end
assert(stats:export_csv("success") and not stats:has_unexported_csv())
io.open,love=open,nil
print("PASS R-05 production ring, missing RTT, injected clock, write, flush, close and Love fallback")

local examples=arg[2] or "examples/slice5"
reset(30,nil,dofile(examples.."/geometry.lua"),obs)
local keyboard=dofile(examples.."/keyboard.lua")
local click=dofile(examples.."/click.lua")
local mixed=dofile(examples.."/mixed.lua")
love={keyboard={isDown=function(key) return key=="d" end}}
keyboard()
update(.01)
assert(player().x>0 and click(4,5))
assert(mixed(1,0,{x=6,y=7}))
local destination=last()
mixed(1,0)
assert(last()==destination and last().intent.move_to_pos)
mixed(0,0)
assert(last().intent.move)
print("PASS keyboard, click, mixed control and geometry model examples")

-- P1-01: headless NetworkStats.new() enforces explicit ADR 0009 monotonic clock.
do
    love = nil
    local stats_mod = require("loci.telemetry.stats")
    local no_clock = stats_mod.new()
    local ok, err = pcall(function() no_clock:record_snapshot(10) end)
    assert(not ok and tostring(err):find("monotonic clock source required", 1, true))
    no_clock:record_snapshot(10, 1.0)
    assert(no_clock.last_snapshot_time == 1.0)
    local t = 2.0
    local with_clock = stats_mod.new({clock = function() t = t + 0.5; return t end})
    with_clock:record_snapshot(10)
    with_clock:record_snapshot(11)
    assert(with_clock.last_snapshot_time == 3.0)
end

-- P2-01: Slice 5 modules support loadfile() without modname.
for _, path in ipairs({
    "loci/netcode/motion.lua",
    "loci/netcode/model.lua",
    "loci/netcode/context.lua",
    "loci/netcode/timeline.lua",
    "loci/network/sequence.lua",
}) do
    local fn = assert(loadfile(path))
    assert(type(fn()) == "table", path)
end

-- P2-03: motion.live initializes p.target before checking starved.
do
    reset(30)
    local a = sdk._active
    local me = player()
    a.received = 1.5
    a.physics.target = nil
    require("loci.netcode.motion").live(a, me, 0.02, true)
    assert(a.physics.target == 1.52 and a.physics.missing == 1.52 and me.vx == 0 and me.vy == 0)
end
print("PASS Slice 5 review regressions (P1-01, P2-01, P2-03)")
