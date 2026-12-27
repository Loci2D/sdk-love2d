-- Wire boundary. Every request has a distinct sequence, but only a successful
-- handoff can create a response correlation. Responses never measure RTT.
local modname = ... or "loci.network.protocol"
local prefix = modname:match("^(.-)network%.protocol$") or "loci."
local ids = require(prefix .. "uint64")
local contract = require(prefix .. "network.contract")
local simulator = require(prefix .. "network.simulator")
local movement = require(prefix .. "network.sequence")
local protocol = {}

function protocol.encode_game_packet(codec, sequence, now, intent, room, epoch)
    return codec.encode("loci2d.GamePacket", {
        sequence_id = sequence, timestamp = math.floor(now * 1000),
        intent = intent, room_id = room, session_epoch = epoch,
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
        or (owner.sync_deadline and now >= owner.sync_deadline)) then return false end
    if item.gameplay and (not protocol.playable(owner) or item.revision ~= owner.revision
        or (item.kind == "move" and item.decision ~= owner.decision)) then return false end
    if item.stall_stop and (owner ~= ctx._active or owner.unsafe
        or owner.stall_stop ~= item.stall_stop) then return false end
    if item.join and (item.sequence ~= owner.latest or now >= owner.deadline) then return false end
    if not owner.udp:send(item.data) then return false end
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
            decision = item.decision, udp = owner.udp}
        if item.kind == "move" then movement.sent(owner, item.sequence) end
    end
    return true
end

function protocol.deliver_encoded_packet(owner, data, now, item)
    item = item or {}
    item.data = data
    if simulator.drop(owner.netcode) then return end
    local delay = simulator.delay(owner.netcode)
    if delay == 0 then return protocol.handoff(owner, item, now) end
    item.deliver_at = now + delay
    return simulator.enqueue(owner.ctx, owner, "outbound", item)
end

function protocol.send_intent(ctx, owner, intent, meta)
    local stall_stop = meta and meta.stall_stop or nil
    local gameplay = (not stall_stop) and (intent.move ~= nil or intent.action ~= nil)
    if gameplay and not protocol.playable(owner) then return false end
    if stall_stop and (owner ~= ctx._active or owner.unsafe or owner.stall_stop ~= stall_stop) then return false end
    local sequence = ids.increment(ctx._sequence_id)
    if not sequence then return false, "sequence_unavailable" end
    local now = ctx._now()
    local ok, data = pcall(protocol.encode_game_packet, owner.codec, sequence, now,
        intent, owner.room, owner.epoch)
    if not ok or not data then return false, "encode_failed" end

    ctx._sequence_id = sequence
    if intent.disconnect then
        -- Best effort, bypass the simulator because the socket closes now.
        owner.udp:send(data)
    else
        if intent.join then owner.latest = sequence end
        protocol.deliver_encoded_packet(owner, data, now, {
            sequence = sequence, join = intent.join ~= nil, gameplay = gameplay,
            stall_stop = stall_stop,
            ping = intent.ping ~= nil, timestamp = math.floor(now * 1000),
            revision = gameplay and owner.revision, decision = intent.move and owner.decision,
            kind = intent.move and "move" or intent.action and "action",
        })
    end
    return true
end

-- All scalar uint64 values have already crossed the checked codec adapter.
-- A connected UDP socket filters the remote peer. The caller also supplies
-- the owners that were eligible when this datagram entered the local queue.
function protocol.decode_server_packet(codec, data)
    local ok, packet = pcall(codec.decode, "loci2d.ServerPacket", data)
    if not ok or not packet then return end
    if packet.world_state then
        local world = packet.world_state
        if world.is_delta or (packet.sequence_id or 0) ~= (world.tick or 0) then return end
        world.tick = world.tick or 0
        return packet
    end
    if packet.world_state_fragment or (packet.ack_movement_sequence_id or 0) ~= 0 then return end
    if packet.pong then
        if packet.sequence_id and packet.sequence_id == packet.pong.client_sequence_id then return packet end
        return
    end
    local response = packet.response
    if not response then return end
    if (packet.sequence_id or 0) ~= (response.sequence_id or 0)
        or (packet.room_id or 0) ~= (response.room_id or 0)
        or (packet.session_epoch or 0) ~= (response.session_epoch or 0) then return end
    return packet
end

function protocol.in_scope(owner, packet)
    return owner.room == (packet.room_id or 0) and owner.epoch == (packet.session_epoch or 0)
end

function protocol.classify(candidate, response)
    if not candidate.pending or candidate.pending ~= response.sequence_id then return end
    local room, epoch = response.room_id or 0, response.session_epoch or 0
    local id, token = response.entity_id or 0, response.session_token or ""
    local status = response.status or ""
    if (room == 0) ~= (epoch == 0) then return end
    if status:sub(1,9) == "rejected:" then
        if room == 0 and id == 0 and token == "" then return nil, "join_rejected" end
        return
    end
    if (status ~= "joined" and status ~= "resumed") or token == "" then return end
    if candidate.room ~= 0 and room ~= candidate.room then return end
    if room == 0 and (id ~= 0 or candidate.invite ~= "") then return end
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
            return {sequence = ping.sequence, sent = ping.time, received = received,
                processed = processed, tick = pong.server_tick or 0, hold_us = pong.server_hold_us or 0}
        end
    end
end

protocol.movement_ack = contract.movement_ack
return protocol
