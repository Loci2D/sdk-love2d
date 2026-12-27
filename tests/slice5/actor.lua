-- Private pipe to the observing adapter. No payload, properties or user text.
local path,rate,port,capture,examples=...
local sdk=require("loci")
local now,wire,rejections,rows=0,{},0,0
local ids=require("loci.uint64")
rate=tonumber(rate)
sdk._clock=function() return now end
sdk.netcode.adaptive_interpolation=true
sdk.on_intent_rejected=function() rejections=rejections+1 end
if rate==60 then assert(sdk.set_prediction_model(dofile(examples.."/acceleration.lua"))) end
if capture=="on" then
    sdk._observe=function(series,kind,fields)
        rows=rows+1
        local values={}
        for k,v in pairs(fields) do
            local value=type(v)=="number" and string.format("%.17g",v) or tostring(v)
            assert(value:match("^[%w_.:%+%-]+$"))
            values[#values+1]=k.."="..value
        end
        table.sort(values)
        print(series,kind,table.concat(values," "))
    end
end
local codec
local epoch,opened,loss,restores=9,0,0,0
sdk.on_connection_lost=function(_,c)
    assert(c.retrying and not sdk.get_input_revision())
    loss=loss+1
end
sdk.on_reconnected=function()
    assert(sdk.get_input_revision())
    restores=restores+1
end
if port=="virtual" then
    local ok
    ok,codec=require("loci.network.schema").prepare(path)
    assert(ok)
    require("loci.network.transport").create_udp=function()
        opened=opened+1
        if opened==2 then now=now+.1 end
        return {send=function(_,data) wire[#wire+1]=data return #data end,
            receive=function() end,close=function() end}
    end
end
local function deliver(p)
    p.room_id,p.session_epoch=7,epoch
    sdk._dispatch_raw_packet(codec.encode("loci2d.ServerPacket",p))
end
local function world(t,x,y,vx,vy,ack,version)
    local bits=function(n) return math.floor(n*65536) end
    deliver({sequence_id=t,ack_movement_sequence_id=ack,world_state={tick=t,
        obstacles_version=version,entities={{id=1,name="Probe",
        position={x_bits=bits(x),y_bits=bits(y)},velocity={x_bits=bits(vx),y_bits=bits(vy)}}}}})
end
local function geometry(v)
    deliver({obstacle_sync={obstacles_version=v,chunk_count=1,obstacles={{id=10,is_solid=true,
        position={x_bits=(500+v)*65536},width_bits=65536,height_bits=65536}}}})
end
for line in io.lines() do
    local t,cmd,rest=line:match("^(%S+) (%S+) ?(.*)$")
    now=tonumber(t)
    if cmd=="exit" then return end
    if cmd=="join" then
        assert(sdk.connect("127.0.0.1",tonumber(port) or 1234,"Probe",path,rate))
        if codec then
            deliver({sequence_id=1,response={sequence_id=1,room_id=7,session_epoch=9,
                status="joined",session_token="PRIVATE",entity_id=1}})
            geometry(1)
            world(0,0,0,0,0,0,1)
        end
    elseif cmd=="world" then
        local args={}
        for n in rest:gmatch("%S+") do args[#args+1]=tonumber(n) end
        if args[7]~=sdk._active.geometry.live.version then geometry(args[7]) end
        world(unpack(args))
    elseif cmd=="restore" then
        local b=assert(sdk._candidate)
        epoch=10
        local function encode(packet)
            packet.room_id,packet.session_epoch=7,epoch
            return codec.encode("loci2d.ServerPacket",packet)
        end
        local queue={
            encode({sequence_id=b.pending,response={sequence_id=b.pending,status="resumed",
                room_id=7,session_epoch=epoch,entity_id=1,session_token="PRIVATE"}}),
            encode({sequence_id=1,world_state={tick=1,entities={{id=1,name="Probe"}}}}),
        }
        b.udp.receive=function() return table.remove(queue,1) end
        sdk.update(0)
        assert(loss==1 and restores==1 and sdk.get_input_revision())
    elseif cmd=="turn" then sdk.send_move(0,1)
    elseif cmd=="move" then sdk.send_move(1,0)
    elseif cmd=="stop" then sdk.send_move(0,0)
    elseif cmd=="refuse" then sdk.send_move(1,1)
    elseif cmd=="dest" then assert(sdk.send_move_to_position(90,80))
    elseif cmd=="deny" then assert(sdk.send_move_to_position(-1,-1))
    elseif cmd=="ping" then sdk._send_intent({ping={}})
    else assert(cmd=="step") end
    if cmd=="step" then sdk.update(tonumber(rest)) end
    assert(not sdk._capture_failed)
    local me=sdk.get_my_entity()
    print("reply",rows,me and 1 or 0,rejections,ids.decimal(sdk._last_state_tick or 0),
        sdk._active and sdk._active.rtt_us or -1,me and me.x or 0,me and me.y or 0,
        sdk._active and sdk._active.movement.confirmed or 0,loss,restores)
    for _,data in ipairs(wire) do print("wire",data:gsub(".",function(c) return string.format("%02x",c:byte()) end):sub(1)) end
    wire={}
    print("done")
    io.flush()
end
