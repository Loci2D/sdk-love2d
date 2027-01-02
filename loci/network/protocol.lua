-- Wire boundary. Every request has a distinct sequence, but only a successful
-- handoff can create a response correlation. Responses never measure RTT.
local modname = ... or "loci.network.protocol"
local prefix = modname:match("^(.-)network%.protocol$") or "loci."
local ids = require(prefix .. "uint64")
local contract = require(prefix .. "network.contract")
local simulator = require(prefix .. "network.simulator")
local movement = require(prefix .. "network.sequence")
local repair = require(prefix .. "network.repair")
local model = require(prefix .. "netcode.model")
local observe = require(prefix .. "telemetry.observe")
local protocol = {}

local STOP_RECONCILE_SPEED_EPS = 0.05
local STOP_RECONCILE_MAX_RETRIES = 12
local STOP_RECONCILE_MAX_RTT = 0.500

function protocol.stop_reconcile_cooldown(ctx, owner)
    local interval = ctx.netcode and ctx.netcode.stop_reconcile_interval
    if type(interval) ~= "number" or not (interval > 0 and interval < math.huge) then return nil end
    local rtt_s
    if owner and owner.rtt_us ~= nil then
        rtt_s = owner.rtt_us / 1000000
    elseif ctx.network_stats and ctx.network_stats.last_rtt and type(ctx.network_stats.rtt) == "number" then
        rtt_s = ctx.network_stats.rtt / 1000
    end
    if rtt_s and rtt_s > 0 and rtt_s < math.huge then
        return math.max(interval, math.min(STOP_RECONCILE_MAX_RTT, rtt_s))
    end
    return interval
end

local function stop_confirmed(owner, d)
    return owner.profile ~= "LEGACY_UNSCOPED"
        and d.sequence ~= nil
        and owner.movement ~= nil
        and owner.movement.confirmed ~= nil
        and not ids.compare_ids(owner.movement.confirmed, d.sequence)
end

local function is_dashing(ctx, ent)
    local cur_tick = ctx._last_state_tick or 0
    local dashing_until = ids.normalize(ent:get("dashing_until")) or 0
    return ids.compare_ids(cur_tick, dashing_until)
end

function protocol.can_reconcile_stop(ctx, owner, d, is_incapacitated)
    if not protocol.stop_reconcile_cooldown(ctx, owner) then return false end
    if not protocol.playable(owner) then return false end
    if not d or d ~= owner.decision or d.input.kind ~= "stop" or d.refused then return false end
    if (ctx._active_move_dx or 0) ~= 0 or (ctx._active_move_dy or 0) ~= 0 then return false end
    if (d.reconcile_sent or 0) >= STOP_RECONCILE_MAX_RETRIES then return false end
    if is_incapacitated == nil then is_incapacitated = ctx._incapacitated() end
    if is_incapacitated then return false end
    if stop_confirmed(owner, d) then return false end
    if owner.committed == nil or owner.committed < d.started then return false end
    local ent = ctx.entities[owner.id]
    if not ent or is_dashing(ctx, ent) then return false end
    local vx = ent.server_vx or 0
    local vy = ent.server_vy or 0
    return (vx * vx + vy * vy) > (STOP_RECONCILE_SPEED_EPS * STOP_RECONCILE_SPEED_EPS)
end

function protocol.encode_game_packet(codec, sequence, now, intent, room, epoch, ack, request)
    return codec.encode("loci2d.GamePacket", {
        sequence_id = sequence, timestamp = math.floor(now * 1000),
        intent = intent, room_id = room, session_epoch = epoch,
        ack_snapshot_tick = ack, request_keyframe = request,
    })
end

function protocol.prune(a, now)
    while a.sent[1] and now >= a.sent[1].time + 2 do table.remove(a.sent, 1) end
end

function protocol.playable(a)
    return a and a.ctx._active == a and a.state == "READY" and not a.unsafe
        and not a.needs_floor and a.revision and a.ctx.my_entity_id == a.id
        and a.ctx.entities[a.id] ~= nil
end

function protocol.handoff(owner, item, now)
    local ctx = owner.ctx
    if owner ~= ctx._active and owner ~= ctx._candidate then return false end
    if owner == ctx._active and (now >= owner.watchdog
        or (owner.sync_deadline and now >= owner.sync_deadline)
        or (owner.geometry and owner.geometry.pending and now >= owner.geometry.pending.repair.deadline)) then return false end
    if item.gameplay and (not protocol.playable(owner) or item.revision ~= owner.revision
        or (item.kind == "move" and item.decision ~= owner.decision)) then return false end
    if item.stall_stop and (owner ~= ctx._active or owner.unsafe
        or owner.stall_stop ~= item.stall_stop) then return false end
    if item.join and (item.sequence ~= owner.latest or now >= owner.deadline) then return false end
    local d = item.decision
    if d and item.deliver_at then
        if not model.allowed(owner,d.input) or d ~= owner.decision or not protocol.playable(owner)
            or item.revision ~= owner.revision then return false end
        now = ctx._now()
        if d.input.kind=="direction" and ctx._incapacitated() then return false end
    end
    if d and d.input.kind=="stop" then
        if item.stop_reconcile then
            local cooldown = protocol.stop_reconcile_cooldown(ctx, owner)
            if not cooldown or not protocol.can_reconcile_stop(ctx, owner, d, ctx._incapacitated()) then return false end
            if d.last_time and now < d.last_time + cooldown then return false end
        elseif now > d.started+.5 or (d.last_time and now < d.last_time+.030) or (d.sent or 0)>=3 then
            return false
        end
    end
    local r, intent = item.repair, item.intent
    if r then
        if r.queued ~= item.sequence or not repair.ready(r, now) then return false end
        r.queued = nil
        intent = repair.intent(owner, r)
        if not intent then return false end
    end
    -- Stamp the latest applied ACK, including on delayed gameplay packets.
    if item.ping then intent.ping.client_rtt_us = owner.rtt_us end
    if item.deliver_at and (owner.delta or r or item.ping) then
        local ok, data = pcall(protocol.encode_game_packet, owner.codec, item.sequence,
            item.created, intent, owner.room, owner.epoch, owner.ack_tick, r and r == owner.keyframe)
        if not ok or not data then return false end
        item.data = data
    end
    if r and #item.data > 1200 then return false end
    if not owner.udp:send(item.data) then
        if item.join and ctx._observe then
            observe(owner,"admission_io_error",{phase="send",sequence=item.sequence})
        end
        if r then r.due = now + .25 end
        return false
    end
    observe(owner,"send",{sequence=item.sequence,decision=d and d.id,
        input=d and d.input.kind or item.kind,phase=item.join and "join" or item.ping and "ping"
        or item.stall_stop and "safety" or r and "repair" or "gameplay",sent=now,bytes=#item.data,
        reconcile=item.stop_reconcile and true or nil})
    if r then
        repair.sent(r, now)
        if item.ping then ctx._last_heartbeat_time = now end
    end
    if item.join then
        owner.pending, owner.dispatched = item.sequence, now
    elseif item.ping and owner.epoch ~= 0 then
        local pings = owner.pings
        if #pings == 32 then table.remove(pings, 1) end
        pings[#pings+1] = {sequence = item.sequence, timestamp = item.timestamp, time = now}
    elseif item.gameplay or item.stall_stop then
        protocol.prune(owner, now)
        local sent = owner.sent
        if #sent == 256 then table.remove(sent, 1) end
        sent[#sent+1] = {sequence = item.sequence, time = now, kind = item.kind,
            decision = item.decision, udp = owner.udp, stop_reconcile = item.stop_reconcile}
        if item.kind == "move" then movement.sent(owner, sent[#sent]) end
    end
    return true
end

function protocol.deliver_encoded_packet(owner, data, now, item)
    item = item or {}
    item.data = data
    if simulator.drop(owner.netcode) then
        if item.decision and not item.decision.sequence then item.decision.dropped=true end
        observe(owner,"drop",{sequence=item.sequence,cause="simulator"})
        return nil
    end
    local delay = simulator.delay(owner.netcode)
    if delay == 0 then return protocol.handoff(owner, item, now) end
    item.deliver_at = now + delay
    return simulator.enqueue(owner.ctx, owner, "outbound", item)
end

function protocol.send_intent(ctx, owner, intent, meta)
    local stall_stop = meta and meta.stall_stop or nil
    local stop_reconcile = meta and meta.stop_reconcile or nil
    local moving = intent.move or intent.move_to_pos
    local gameplay = not stall_stop and (moving ~= nil or intent.action ~= nil)
    if intent.ping then intent.ping.client_rtt_us = owner.rtt_us end
    if gameplay and not protocol.playable(owner) then return false end
    if stall_stop and (owner ~= ctx._active or owner.unsafe or owner.stall_stop ~= stall_stop) then return false end
    local sequence = ids.increment(ctx._sequence_id)
    if not sequence then return false, "sequence_unavailable" end
    local now = ctx._now()
    local r = meta and meta.repair
    local ok, data = pcall(protocol.encode_game_packet, owner.codec, sequence, now,
        intent, owner.room, owner.epoch, owner.ack_tick, r and r == owner.keyframe)
    if not ok or not data then return false, "encode_failed" end

    ctx._sequence_id = sequence
    if intent.disconnect then
        -- Best effort, bypass the simulator because the socket closes now.
        owner.udp:send(data)
    else
        if intent.join then owner.latest = sequence end
        if r then r.queued = sequence end
        local accepted = protocol.deliver_encoded_packet(owner, data, now, {
            repair = r, intent = intent, created = now,
            sequence = sequence, join = intent.join ~= nil, gameplay = gameplay,
            stall_stop = stall_stop, stop_reconcile = stop_reconcile,
            ping = intent.ping ~= nil, timestamp = math.floor(now * 1000),
            revision = gameplay and owner.revision, decision = gameplay and moving and owner.decision or nil,
            kind = moving and "move" or intent.action and "action",
        })
        if gameplay and accepted == false then return false,"dispatch_failed" end
        if r and not accepted then
            r.queued, r.due = nil, now + .25
        end
    end
    return true
end

function protocol.request(a, r, now)
    if not repair.ready(r, now) or r.queued then return true end
    return protocol.send_intent(a.ctx, a, repair.intent(a, r), {repair=r})
end

-- All scalar uint64 values have already crossed the checked codec adapter.
-- A connected UDP socket filters the remote peer. The caller also supplies
-- the owners that were eligible when this datagram entered the local queue.
function protocol.decode_server_packet(codec, data)
    if type(data) == "string" and not contract.framed("ServerPacket", data) then return nil,"framing" end
    local ok, packet = pcall(codec.decode, "loci2d.ServerPacket", data)
    if not ok or not packet then return nil,"decode" end
    local payloads = 0
    for _, key in ipairs({"world_state","world_state_fragment","obstacle_sync","pong","response"}) do
        if packet[key] then payloads = payloads + 1 end
    end
    if payloads ~= 1 then return nil,"payload" end
    if (packet.world_state_fragment or packet.obstacle_sync) and #data > 1200 then return nil,"oversize" end
    local world = packet.world_state or packet.world_state_fragment
    if world then
        if (packet.sequence_id or 0) ~= (world.tick or 0) then return nil,"tick" end
        world.tick = world.tick or 0
        return packet
    end
    if (packet.ack_movement_sequence_id or 0) ~= 0 then return nil,"ack" end
    if packet.obstacle_sync then return packet end
    if packet.pong then
        if packet.sequence_id and packet.sequence_id == packet.pong.client_sequence_id then return packet end
        return nil,"pong_sequence"
    end
    local response = packet.response
    if not response then return nil,"payload" end
    if (packet.sequence_id or 0) ~= (response.sequence_id or 0)
        or (packet.room_id or 0) ~= (response.room_id or 0)
        or (packet.session_epoch or 0) ~= (response.session_epoch or 0) then return nil,"envelope" end
    return packet
end

function protocol.in_scope(owner, packet)
    return owner.room == (packet.room_id or 0) and owner.epoch == (packet.session_epoch or 0)
end

function protocol.classify(candidate, response)
    if not candidate.pending or candidate.pending ~= response.sequence_id then return nil,nil,"sequence" end
    local room, epoch = response.room_id or 0, response.session_epoch or 0
    local id, token = response.entity_id or 0, response.session_token or ""
    local status = response.status or ""
    if (room == 0) ~= (epoch == 0) then return nil,nil,"scope" end
    if status:sub(1,9) == "rejected:" then
        if room == 0 and id == 0 and token == "" then return nil, "join_rejected" end
        return nil,nil,"invalid_rejection"
    end
    if status ~= "joined" and status ~= "resumed" then return nil,nil,"status" end
    if token == "" then return nil,nil,"missing_token" end
    if candidate.room ~= 0 and room ~= candidate.room then return nil,nil,"room" end
    if room == 0 and (id ~= 0 or candidate.invite ~= "") then return nil,nil,"unscoped" end
    if id == 0 and candidate.policy == "strict" then return nil, "incompatible_server" end
    if id ~= 0 then return "SCOPED_ID" end
    return room == 0 and "LEGACY_UNSCOPED" or "SCOPED_NAME"
end

function protocol.consume_rejection(active, sequence, now)
    protocol.prune(active, now)
    for i, sent in ipairs(active.sent) do
        if sent.sequence == sequence and sent.udp == active.udp then
            table.remove(active.sent, i)
            return sent
        end
    end
    return false
end

function protocol.consume_pong(a, pong, received, processed)
    for i, ping in ipairs(a.pings) do
        if ping.sequence == pong.client_sequence_id and ping.timestamp == (pong.client_timestamp or 0) then
            table.remove(a.pings, i)
            local hold = pong.server_hold_us or 0
            if type(hold)~="number" or hold~=math.floor(hold) then return end
            local us = (received-ping.time)*1000000-hold
            -- Allow only subtraction roundoff at the zero boundary.
            if us<0 and -us<=math.max(1,received)*2^-50*1000000 then us=0 end
            local valid = received >= ping.time and processed >= received and hold >= 0
                and hold <= 4294967295 and us >= 0 and us <= 4294967295
            return {rtt_us=valid and us or nil,sequence = ping.sequence, sent = ping.time, received = received,
                processed = processed, tick = pong.server_tick or 0, hold_us = pong.server_hold_us or 0}
        end
    end
end

protocol.movement_ack = contract.movement_ack
return protocol
