-- D1/D2. The table identity of each operation is its local generation.
-- Only the active binding owns a materialized world in the public facade.
local modname = ... or "loci.network.session"
local prefix = modname:match("^(.-)network%.session$") or "loci."
local ids = require(prefix .. "uint64")
local schema = require(prefix .. "network.schema")
local protocol = require(prefix .. "network.protocol")
local transport = require(prefix .. "network.transport")
local session = {}

-- Never forward a peer's free-form text, codec error or callback exception.
local failures = {
    incompatible_server = {"admission", "Server does not support the requested identity policy"},
    join_rejected = {"admission", "Admission rejected"},
    join_timeout = {"admission", "No admission response"},
    ambiguous_identity = {"synchronization", "Multiple players match the requested name"},
    transport_timeout = {"transport", "Transport timed out before readiness"},
    server_disconnect = {"transport", "Server closed the session"},
    sequence_unavailable = {"movement", "Safe movement sequence unavailable"},
}

local function report(ctx, owner, code)
    local failure = failures[code]
    if ctx.on_connection_failed then
        pcall(ctx.on_connection_failed, code, failure[2], {
            operation = owner.played and "session" or owner.operation,
            phase = failure[1], session_retained = ctx._active ~= nil, retrying = false,
        })
    end
end

local function release(ctx, owner)
    local other = ctx._active or ctx._candidate
    if not other or other.udp ~= owner.udp then transport.close_udp(owner.udp) end
end

local function cancel(ctx)
    local b = ctx._candidate
    if b then
        ctx._candidate = nil
        release(ctx, b)
    end
end

local function retire(ctx)
    local a, b = ctx._active, ctx._candidate
    if a and b and a.udp == b.udp then
        -- The shared socket was polled into A's queue. Keep only deliveries
        -- that were already eligible for the surviving borrower.
        a.tick = ctx._last_state_tick
        for _, entry in ipairs(a.inbound) do
            if entry.candidate == b then
                entry.active = nil
                b.inbound[#b.inbound+1] = entry
            end
        end
        a.inbound, a.outbound = {}, {}
    end
    ctx._active = nil
    ctx._reset_world()
    if a then release(ctx, a) end
end

function session.fail(ctx, owner, code)
    if owner == ctx._candidate then
        cancel(ctx)
    elseif owner == ctx._active then
        retire(ctx)
    else
        return
    end
    report(ctx, owner, code)
end

local function nonempty(value)
    return type(value) == "string" and value ~= ""
end

local function capture(ctx, options, resume)
    if type(options) ~= "table" then return end
    local a = ctx._active
    local host, port = options.host, tonumber(options.port)
    local name, path = options.player_name, options.base_path
    local rate, room = options.tick_rate, options.room_id
    local policy, token, invite = options.compatibility, options.session_token, options.access_token
    if policy == nil then policy = "strict" end
    if room == nil then room = 0 end
    room = ids.normalize(room)
    if not nonempty(host) or host:find("%z") or not port or port < 1 or port > 65535
        or port ~= math.floor(port) or not room or (policy ~= "strict" and policy ~= "legacy")
        or (path ~= nil and (type(path) ~= "string" or path:find("%z")))
        or (invite ~= nil and type(invite) ~= "string")
        or (token ~= nil and type(token) ~= "string") then return end
    local target = a and a.host == host and a.port == port and (room == 0 or room == a.room)
    if resume and target and name == nil then name = a.name end
    if not nonempty(name) then return end
    if rate == nil then rate = ctx.server_tick_rate end
    rate = tonumber(rate)
    if not rate or not (rate > 0 and rate < math.huge) then return end
    if token == nil then
        token = ctx._staged_token or (resume and target and a.token) or ""
    end
    local known = target and a.token == token and a or nil
    if known then
        room = known.room
        if path == nil then path = known.path end
    end
    return {
        host = host, port = port, name = name, path = path, rate = rate,
        room = room, epoch = 0, invite = invite or "", token = token, policy = policy,
        operation = token == "" and "initial" or "explicit_resume", known = known,
        netcode = ctx.netcode, inbound = {}, outbound = {}, state = "JOIN_PENDING",
    }
end

local function join(ctx, b, now)
    b.last_join = now
    return protocol.send_intent(ctx, b, {join = {
        player_name = b.name, schema_version = ctx.SCHEMA_VERSION,
        session_token = b.token, access_token = b.invite, client_capabilities = 0,
    }})
end

function session.start(ctx, options, resume)
    local b = capture(ctx, options, resume)
    if not b then return false, "invalid_options" end
    local ok, codec = schema.prepare(b.path, b.policy)
    if not ok then return false, "invalid_local_schema" end
    b.codec = codec
    local timed, started = pcall(ctx._now)
    if not timed then return false, "clock_unavailable" end
    b.started = started
    -- Retire B before opening C to keep even the transient peak at two.
    cancel(ctx)
    if b.known then
        b.udp = b.known.udp
    else
        b.udp = transport.create_udp(b.host, b.port)
        if not b.udp then return false, "socket_failed" end
    end
    ctx._candidate = b
    local sent, err = join(ctx, b, b.started)
    if not sent then
        cancel(ctx)
        return false, err
    end
    ctx._staged_token = nil
    return true
end

local function disconnect(ctx, owner, reason)
    protocol.send_intent(ctx, owner, {disconnect = {reason = reason or "client closing"}})
end

function session.disconnect(ctx, reason)
    cancel(ctx)
    if ctx._active then disconnect(ctx, ctx._active, reason) end
    retire(ctx)
    ctx._staged_token = nil
end

local function promote(ctx, b, response, profile)
    local old, known = ctx._active, b.known
    local resumed = response.status == "resumed"
    local room, epoch = response.room_id or 0, response.session_epoch or 0
    local token = response.session_token
    local id = (response.entity_id or 0) ~= 0 and response.entity_id or nil
    local continuity = resumed and token == b.token
    local transferred = old and old.udp ~= b.udp and continuity
        and old.profile == profile and old.token == token and old.room == room
        and (not id or not old.id or old.id == id)
    -- Cross-socket transfer on a scoped profile proves a fresh epoch reset;
    -- unscoped bindings cannot prove an epoch change from a socket change alone.
    if not known and transferred and epoch ~= 0 and old.epoch ~= 0 and epoch ~= old.epoch then
        known = old
    end
    if known then
        -- A new admission cannot inherit a live epoch. A confirmed resume
        -- cannot change an authoritative ID or downgrade its pinned profile.
        if continuity then
            if known.profile ~= profile or (id and known.id ~= id) then return end
            id = id or known.id
        elseif token == known.token or (epoch ~= 0 and epoch == known.epoch) then
            return
        end
    end
    local same = continuity and known and known.epoch == epoch
    local a = {
        state = "AWAITING_STATE", operation = b.operation, profile = profile,
        host = b.host, port = b.port, name = b.name, path = b.path, token = token,
        room = room, epoch = epoch, id = id,
        udp = b.udp, codec = b.codec, netcode = ctx.netcode,
        inbound = {}, outbound = {}, sent = same and known.sent or {},
        notify = b.operation == "auto_reconnect" or continuity,
        -- A previous unresolved resume is not a reliable local counter.
        needs_floor = resumed and (not continuity or not known or (same and known.needs_floor)),
    }
    local tick
    if same then
        if known == old then tick = ctx._last_state_tick else tick = known.tick end
    end
    ctx._candidate, ctx._active = nil, a
    schema.activate(a.codec)
    ctx._reset_world()
    ctx.server_tick_rate = b.rate
    ctx._last_state_tick = tick
    ctx._active_move_cleared_by_timeout = b.operation == "auto_reconnect"
    ctx._last_packet_received_time = ctx._now()
    ctx._last_heartbeat_time = ctx._last_packet_received_time
    if old and old.udp ~= a.udp then
        if not transferred then disconnect(ctx, old, "replaced") end
        release(ctx, old)
    end
    if a.needs_floor then
        if profile == "LEGACY_UNSCOPED" then
            session.fail(ctx, a, "sequence_unavailable")
        else
            -- Slice 3 will correlate the Pong. A snapshot alone is insufficient.
            ctx._send_intent({ping = {}})
        end
    end
end

local function eligible(owner, udp, received)
    if owner and owner.udp == udp and (not received or received.active == owner
        or received.candidate == owner) then return owner end
end

function session.dispatch(ctx, data, udp, received)
    local a = eligible(ctx._active, udp, received)
    local b = eligible(ctx._candidate, udp, received)
    if not a and not b then return end
    -- Both codecs on a borrowed socket have passed the same modern contract.
    local packet = protocol.decode_server_packet((a or b).codec, data)
    if not packet then return end
    local r = packet.response
    if b and r then
        local profile, failure = protocol.classify(b, r)
        if failure then return session.fail(ctx, b, failure) end
        if profile then return promote(ctx, b, r, profile) end
    end
    if not a or not protocol.in_scope(a, packet) then return end
    if packet.world_state then
        return ctx._handle_world_state(packet.world_state, protocol.movement_ack(packet, a.profile))
    end
    if (r.entity_id or 0) ~= 0 or (r.session_token or "") ~= "" then return end
    local status = r.status or ""
    if status:sub(1,9) == "rejected:" then
        if protocol.consume_rejection(a, r.sequence_id, ctx._now()) and ctx.on_intent_rejected then
            pcall(ctx.on_intent_rejected, "Intent rejected")
        end
    elseif a.epoch ~= 0 and status:sub(1,11) == "Disconnect:" then
        session.fail(ctx, a, "server_disconnect")
    elseif a.epoch ~= 0 and status:sub(1,6) == "error:" then
        a.last_diagnostic = "server_error"
    end
end

-- Retain the pre-existing watchdog and automatic join cadence. Full recovery
-- budgets, liveness evidence and deadline precedence belong to B2-03.
local function timeout(ctx, a, now)
    if not a.played then return session.fail(ctx, a, "transport_timeout") end
    local retry = not ctx._candidate and ctx.netcode.auto_reconnect
    if retry then
        local b = capture(ctx, {
            host = a.host, port = a.port, session_token = a.token,
            compatibility = a.profile == "SCOPED_ID" and "strict" or "legacy",
        }, true)
        b.started, b.operation = now, "auto_reconnect"
        b.udp, b.codec = a.udp, a.codec
        ctx._candidate = b
    end
    retire(ctx)
    ctx._active_move_cleared_by_timeout = true
    if retry then join(ctx, ctx._candidate, now) end
    if ctx.on_connection_lost then
        pcall(ctx.on_connection_lost, "heartbeat timeout", {
            operation = retry and "auto_reconnect" or "session", phase = "transport",
            session_retained = false, retrying = retry == true,
        })
    end
end

function session.update(ctx, now, incapacitated)
    local a, b = ctx._active, ctx._candidate
    if b and b.operation ~= "auto_reconnect" and now - b.started >= 4 then
        session.fail(ctx, b, "join_timeout")
    end
    local separate = b and (not a or b.udp ~= a.udp)
    if a and a == ctx._active then transport.poll(ctx, a, now, separate and 128 or 256) end
    if separate and b == ctx._candidate then transport.poll(ctx, b, now, a and 128 or 256) end
    if a and a == ctx._active then
        if now - ctx._last_packet_received_time > ctx.netcode.connection_timeout then
            timeout(ctx, a, now)
        else
            if now - ctx._last_heartbeat_time >= ctx.netcode.heartbeat_interval then
                ctx._last_heartbeat_time = now
                ctx._send_intent({ping = {}})
            end
            if a == ctx._active and a.state == "READY" then transport.keepalive(ctx, now, incapacitated) end
            if a == ctx._active then transport.flush(a, now) end
        end
    end
    if b and b == ctx._candidate then
        local interval = b.operation == "initial" and 2 or 1
        if now - b.last_join >= interval then
            local ok = join(ctx, b, now)
            if not ok then return session.fail(ctx, b, "sequence_unavailable") end
        end
        transport.flush(b, now)
    end
end

return session
