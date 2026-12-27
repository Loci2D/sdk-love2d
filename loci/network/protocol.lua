-- Wire boundary. Every request has a distinct sequence, but only a successful
-- handoff can create a response correlation. Responses never measure RTT.
local modname = ... or "loci.network.protocol"
local prefix = modname:match("^(.-)network%.protocol$") or "loci."
local ids = require(prefix .. "uint64")
local contract = require(prefix .. "network.contract")
local protocol = {}

function protocol.encode_game_packet(codec, sequence, now, intent, room, epoch)
    return codec.encode("loci2d.GamePacket", {
        sequence_id = sequence, timestamp = math.floor(now * 1000),
        intent = intent, room_id = room, session_epoch = epoch,
    })
end

function protocol.compute_simulated_delay(netcode)
    local latency = math.max(0, netcode.simulate_latency or 0)
    local jitter = math.max(0, netcode.simulate_jitter or 0)
    if jitter == 0 then return latency end
    return math.max(0, latency + (math.random() * 2 - 1) * jitter)
end

function protocol.drop(netcode)
    local loss = netcode.simulate_packet_loss or 0
    return loss >= 1 or (loss > 0 and math.random() < loss)
end

function protocol.handoff(owner, item, now)
    if item.gameplay and owner.state ~= "READY" then return false end
    if item.join and item.sequence ~= owner.latest then return false end
    if not owner.udp:send(item.data) then return false end
    if item.join then
        owner.pending = item.sequence
    elseif item.gameplay then
        local sent = owner.sent
        if #sent == 256 then table.remove(sent, 1) end
        sent[#sent+1] = { sequence = item.sequence, time = now }
    end
    return true
end

function protocol.deliver_encoded_packet(owner, data, now, item)
    item = item or {}
    item.data = data
    if protocol.drop(owner.netcode) then return end
    local delay = protocol.compute_simulated_delay(owner.netcode)
    if delay == 0 then return protocol.handoff(owner, item, now) end
    item.deliver_at = now + delay
    table.insert(owner.outbound, item)
end

function protocol.send_intent(ctx, owner, intent)
    local gameplay = intent.move or intent.action
    if gameplay and owner.state ~= "READY" then return false end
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
            sequence = sequence, join = intent.join ~= nil, gameplay = gameplay ~= nil,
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
    local response = packet.response
    if not response then return end -- No fragments, geometry or Pong effects in this slice.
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
    for i, sent in ipairs(active.sent) do
        if sent.sequence == sequence then
            table.remove(active.sent, i)
            return now - sent.time < 2
        end
    end
    return false
end

protocol.movement_ack = contract.movement_ack
return protocol
