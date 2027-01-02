-- D1–D3. Queue entries carry generation tokens, never expired owners.
-- Only the active binding owns a materialized world in the public facade.
local modname = ... or "loci.network.session"
local prefix = modname:match("^(.-)network%.session$") or "loci."
local ids = require(prefix .. "uint64")
local schema = require(prefix .. "network.schema")
local protocol = require(prefix .. "network.protocol")
local transport = require(prefix .. "network.transport")
local simulator = require(prefix .. "network.simulator")
local sequence = require(prefix .. "network.sequence")
local snapshots = require(prefix .. "network.snapshots")
local geometry = require(prefix .. "network.geometry")
local motion = require(prefix .. "netcode.motion")
local observe = require(prefix .. "telemetry.observe")
local session = {}
local exceptional = "SEQUENCE_RECOVERY"

-- Never forward a peer's free-form text, codec error or callback exception.
local failures = {
    obstacle_sync_failed = {"obstacles", "Obstacle synchronization failed"},
    incompatible_server = {"admission", "Server does not support the requested identity policy"},
    join_rejected = {"admission", "Admission rejected"},
    join_timeout = {"admission", "No admission response"},
    sync_timeout = {"synchronization", "World synchronization timed out"},
    ambiguous_identity = {"synchronization", "Multiple players match the requested name"},
    transport_timeout = {"transport", "Transport timed out before readiness"},
    server_disconnect = {"transport", "Server closed the session"},
    sequence_unavailable = {"movement", "Safe movement sequence unavailable"},
}

local function operation(owner)
    if owner.played then return "session" end
    if owner.operation == exceptional then return owner.lost and "auto_reconnect" or "session" end
    return owner.operation
end

local function event_operation(op)
    if op == exceptional then return "sequence_recovery" end
    return op or ""
end

local function deliver(ctx, event)
    local failure = failures[event.code]
    local context = {
        operation = event.operation, phase = failure and failure[1] or "transport",
        session_retained = ctx._active ~= nil,
        retrying = event.retry ~= nil and ctx._candidate == event.retry,
    }
    local owner = event.owner
    local explicit = ctx._explicit
    local handler = ctx.on_connection_lost
    if failure then handler=ctx.on_connection_failed end
    observe(owner,"notification",{code=event.code or "loss",operation=context.operation,
        actual_loss=not failure,eligible_at_loss=event.retry~=nil,
        retrying=context.retrying,retained=context.session_retained,logical=event.logical,phase=context.phase})
    local ok
    if handler then
        if failure then ok=pcall(handler,event.code,failure[2],context)
        else ok=pcall(handler,"heartbeat timeout",context) end
    end
    observe(owner,"delivered",{result=not handler and "absent" or ok and "ok" or "error",
        reentry=ctx._explicit~=explicit})
end

local function release(ctx, owner)
    observe(owner,"release")
    owner.inbound, owner.outbound, owner.pings = {}, {}, nil
    local other = ctx._active or ctx._candidate
    if not other or other.udp ~= owner.udp then transport.close_udp(owner.udp) end
end

local function cancel(ctx)
    local b = ctx._candidate
    if b then
        observe(b,"cancel",{restored=b.lost or false})
        ctx._candidate = nil
        release(ctx, b)
    end
end

local function discard_world(a)
    snapshots.discard(a)
    geometry.discard(a)
end

local function retire(ctx)
    local a, b = ctx._active, ctx._candidate
    if a then
        a.tick = ctx._last_state_tick
        motion.discard(a)
        discard_world(a)
    end
    if a and b and a.udp == b.udp then
        -- The shared socket was polled into A's queue. Keep only deliveries
        -- that were already eligible for the surviving borrower.
        b.inbound = simulator.filter(a.inbound, function(entry)
            return entry.candidate == b.generation
        end)
    end
    ctx._active = nil
    ctx._reset_world()
    if a then release(ctx, a) end
end

local function failure(ctx, owner, code)
    local pre_snap_time = ctx._last_state_received_time
    local pre_snap_tick = ctx._last_state_tick
    local fail_room, fail_epoch, fail_entity = owner.room, owner.epoch, owner.id
    if owner == ctx._candidate then
        cancel(ctx)
        if owner.operation == exceptional then
            owner.cause = code
            code = "sequence_unavailable"
            if ctx._active == owner.known then retire(ctx) end
        end
    elseif owner == ctx._active then
        local b = ctx._candidate
        if code == "server_disconnect" and b and b.operation == exceptional and b.known == owner then
            cancel(ctx)
        end
        retire(ctx)
    else
        return
    end
    local op = operation(owner)
    if ctx.network_stats and ctx.network_stats.record_terminal_failure then
        ctx.network_stats:record_terminal_failure({
            now = ctx._now(),
            operation = op,
            code = code,
            room_id = fail_room,
            session_epoch = fail_epoch,
            entity_id = fail_entity,
            last_snapshot_time = pre_snap_time,
            last_server_tick = pre_snap_tick,
        })
    end
    return {owner=owner,operation = op, code = code}
end

function session.fail(ctx, owner, code)
    local event = failure(ctx, owner, code)
    if event then
        deliver(ctx, event)
        session.settle(ctx)
    end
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
    ctx._ordinal = (ctx._ordinal or 0)+1
    return {
        ordinal=ctx._ordinal,host = host, port = port, name = name, path = path, rate = rate,
        explicit_rate = options.tick_rate ~= nil,
        -- Internal selection, captured once for all retries. Legacy never opts in.
        mask = policy == "legacy" and 0 or (ctx._capabilities or 3),
        room = room, epoch = 0, invite = invite or "", token = token, policy = policy,
        operation = token == "" and "initial" or "explicit_resume", known = known,
        ctx = ctx, generation = {}, netcode = ctx.netcode, inbound = {}, outbound = {}, state = "JOIN_PENDING",
    }
end

local function join(ctx, b, now)
    b.attempts = (b.attempts or 0) + 1
    b.next_join = now + (b.attempts == 1 and .25 or b.attempts == 2 and .5 or 1)
    return protocol.send_intent(ctx, b, {join = {
        player_name = b.name, schema_version = ctx.SCHEMA_VERSION,
        session_token = b.token, access_token = b.invite, client_capabilities = b.mask,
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
    b.started, b.deadline = started, started + 4
    ctx._explicit = {}
    -- Retire B before opening C to keep even the transient peak at two.
    cancel(ctx)
    if b.known and not b.known.unsafe then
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
    if b.operation == "explicit_resume" and ctx.network_stats and ctx.network_stats.record_recovery_started then
        ctx.network_stats:record_recovery_started({
            now = b.started,
            operation = "explicit_resume",
            room_id = b.room,
            session_epoch = b.known and b.known.epoch or 0,
            entity_id = b.known and b.known.id or nil,
            last_snapshot_time = ctx._last_state_received_time,
            last_server_tick = ctx._last_state_tick,
        })
    end
    ctx._staged_token = nil
    return true
end

local function disconnect(ctx, owner, reason)
    protocol.send_intent(ctx, owner, {disconnect = {reason = reason or "client closing"}})
end

function session.disconnect(ctx, reason)
    ctx._explicit = {}
    cancel(ctx)
    if ctx._active then disconnect(ctx, ctx._active, reason) end
    retire(ctx)
    ctx._staged_token = nil
end

-- SL-01. Only validated events for the current binding reach this point.
local function activity(ctx, a, category, now)
    if ctx._active ~= a then return end
    ctx._last_packet_received_time = now
    a.activity, a.watchdog = category, now + ctx.netcode.connection_timeout
end

local function promote(ctx, b, response, profile, now)
    local old, known = ctx._active, b.known
    local resumed = response.status == "resumed"
    local room, epoch = response.room_id or 0, response.session_epoch or 0
    local token = response.session_token
    local id = (response.entity_id or 0) ~= 0 and response.entity_id or nil
    local continuity = resumed and token == b.token
    if b.operation == exceptional and (not continuity or not known or epoch == known.epoch
        or profile ~= known.profile or (id and id ~= known.id)) then
        return session.fail(ctx, b, "continuity_unproven")
    end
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
    if same and known.unsafe then return session.fail(ctx, b, "sequence_unavailable") end
    local a = {
        ctx = ctx, ordinal=b.ordinal,incident=b.incident,generation = {}, promoted_from = b.generation, pings = {}, lost = b.lost,
        wait = "INITIAL_SYNC", sync_deadline = now + 5,
        movement = same and known.movement or {
            unarmed = b.operation == exceptional or (continuity and known and known.movement.unarmed),
        },
        last_error = same and known.last_error or nil,
        state = "AWAITING_STATE", operation = b.operation, profile = profile, explicit_rate = b.explicit_rate,
        host = b.host, port = b.port, name = b.name, path = b.path, token = token,
        room = room, epoch = epoch, id = id,
        mask = b.mask, versioned = b.mask % 2 == 1, delta = b.mask >= 2,
        udp = b.udp, codec = b.codec, netcode = ctx.netcode,
        inbound = {}, outbound = {}, sent = same and known.sent or {},
        notify = b.operation == "auto_reconnect" or b.lost
            or (b.operation == "explicit_resume" and continuity),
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
    if old then
        if not same or known ~= old then motion.discard(old) end
        discard_world(old)
    end
    snapshots.reset(a, same and known)
    geometry.reset(a, same and known, now)
    motion.reset(a,same and known)
    if ctx.network_stats then
        local reset_csv = b.operation == "initial" and not continuity
        ctx.network_stats:begin_session(now - b.started, reset_csv)
    end
    observe(a,"promotion",{profile=profile,mask=a.mask,deadline=a.sync_deadline,
        restored=a.notify or false,previous=known and known.epoch})
    if a.geometry.live then
        local restored = a.codec.decode("loci2d.WorldState", a.geometry.live.payload)
        ctx._apply_obstacles(restored.obstacles or {})
    end
    ctx._active_move_cleared_by_timeout = b.operation == "auto_reconnect"
    activity(ctx, a, "confirmation", now)
    ctx._last_heartbeat_time = now
    if old and old.udp ~= a.udp then
        if not transferred then disconnect(ctx, old, "replaced") end
        release(ctx, old)
    end
    if a.needs_floor then
        if profile == "LEGACY_UNSCOPED" then
            session.fail(ctx, a, "sequence_unavailable")
        else
            ctx._send_intent({ping = {}})
        end
    end
end

local function suspend(ctx, a)
    local entity = ctx.entities[ctx.my_entity_id]
    if entity then
        entity._error_x, entity._error_y = 0, 0
        entity.vx, entity.vy = entity.server_vx or 0, entity.server_vy or 0
    end
    motion.suspend(a)
    observe(a,"suspend",{unsafe=a.unsafe or false})
    ctx.my_entity_id, a.revision, a.decision = nil, nil, nil
    ctx._active_move_dx, ctx._active_move_dy = 0, 0
    ctx._was_incapacitated_with_move, ctx._stop_redundancy_remaining = false, 0
    ctx._last_move_sent_time, ctx._last_stop_send_time = nil, 0
    a.outbound = simulator.filter(a.outbound, function(item) return not item.gameplay end)
end

local function wait_for_state(ctx, a, reason, at)
    if a.state ~= "READY" then return end
    observe(a,"wait",{cause=reason,logical=at,deadline=at+5,suppressed=a.unsafe or false})
    suspend(ctx, a)
    a.state, a.wait, a.sync_deadline = "AWAITING_STATE", reason, at + 5
end

local function recover(ctx, a, purpose, now)
    local b = capture(ctx, {
        host = a.host, port = a.port, session_token = a.token,
        compatibility = a.profile == "SCOPED_ID" and "strict" or "legacy",
    }, true)
    b.incident = a.incident
    b.explicit_rate = a.explicit_rate
    b.started, b.operation, b.codec, b.mask = now, purpose, a.codec, a.mask
    if purpose == exceptional then
        b.udp = transport.create_udp(b.host, b.port)
        if not b.udp then return end
        b.started = ctx._now()
        b.deadline = b.started + 4
    else
        b.udp, b.deadline = a.udp, now + 8
    end
    ctx._candidate = b
    observe(b,"recovery",{deadline=b.deadline,watchdog=a.watchdog,previous=a.epoch})
    if ctx.network_stats and ctx.network_stats.record_recovery_started then
        ctx.network_stats:record_recovery_started({
            now = b.started,
            operation = event_operation(purpose),
            room_id = a.room,
            session_epoch = a.epoch,
            entity_id = a.id,
            last_snapshot_time = ctx._last_state_received_time,
            last_server_tick = ctx._last_state_tick,
        })
    end
    return b
end

-- Called after full validation and before local reconciliation or game code.
function session.world(ctx, a, tick, player, ack, received, now)
    activity(ctx, a, "world", now)
    a.received, a.committed, a.snapshot_movement_ack = received, now, ack
    ctx._last_state_received_time = now
    local result = sequence.observe(ctx, a, tick, ack, player)
    local m = a.movement
    observe(a,"world",{tick=tick,ack=ack,confirmed=m.confirmed,streak=m.count,
        floor=m.floor,bound=m.last,receipt=received,processed=now,watchdog=a.watchdog,gap=m.gap})
    if result == "exhausted" then return session.fail(ctx, a, "sequence_unavailable") end
    if result == "contradiction" then
        a.unsafe,a.incident = true,a.ordinal
        observe(a,"contradiction",{tick=tick,first_tick=m.first_tick,ack=ack,bound=m.first_bound})
        a.stall_stop = nil
        suspend(ctx, a)
        a.outbound = simulator.filter(a.outbound, function(item) return not item.stall_stop end)
        if a.movement.unarmed or ctx._candidate or not nonempty(a.token) then
            return session.fail(ctx, a, "sequence_unavailable")
        end
        local b = recover(ctx, a, exceptional, now)
        if not b then return session.fail(ctx, a, "sequence_unavailable") end
        if not join(ctx, b, b.started) then return session.fail(ctx, b, "dispatch_failed") end
    end
    if not player then wait_for_state(ctx, a, "PLAYER_MISSING", now) end
    return true
end

function session.publish(ctx, a, player)
    if not player or a.needs_floor then return end
    a.state, a.wait, a.sync_deadline, a.stall_stop = "READY", nil, nil, nil
    if a.unsafe then return end
    local fresh = not a.revision
    if fresh then
        ctx._revision_ordinal = (ctx._revision_ordinal or 0)+1
        a.revision = setmetatable({}, {__metatable = false})
        a.fresh_input = a.played or a.operation ~= "initial"
    end
    ctx.my_entity_id, a.played = player, true
    if fresh then observe(a,"revision",{restored=a.notify or false}) end
    if (fresh or a.notify) and ctx.network_stats and ctx.network_stats.record_playable_restored then
        ctx.network_stats:record_playable_restored({
            now = a.committed or ctx._now(),
            force = a.notify == true,
            operation = event_operation(a.operation),
            room_id = a.room,
            session_epoch = a.epoch,
            entity_id = player,
            server_tick = ctx._last_state_tick,
        })
    end
    if a.notify then
        observe(a,"restoration_due",{consumed=true})
        a.notify = false
        return true
    end
end

local function lost(ctx, a, b, now, tied)
    if not a.played then
        if b and b.operation == exceptional and tied then cancel(ctx) end
        return failure(ctx, a, "transport_timeout")
    end
    local pre_snap_time = ctx._last_state_received_time
    local pre_snap_tick = ctx._last_state_tick
    local will_auto = not b and not a.unsafe and ctx.netcode.auto_reconnect
    local loss_op = ((b and b.operation == exceptional and not tied) or will_auto) and "auto_reconnect" or "session"
    if ctx.network_stats and ctx.network_stats.record_connection_loss then
        ctx.network_stats:record_connection_loss({
            now = now,
            operation = loss_op,
            room_id = a.room,
            session_epoch = a.epoch,
            entity_id = a.id,
            last_snapshot_time = pre_snap_time,
            last_server_tick = pre_snap_tick,
        })
    end
    local retry
    if b and b.operation == exceptional then
        if tied then
            cancel(ctx)
        else
            b.lost, retry = true, b
        end
    elseif will_auto then
        retry = recover(ctx, a, "auto_reconnect", now)
    end
    retire(ctx)
    ctx._active_move_cleared_by_timeout = true
    return {owner=a,logical=a.watchdog,operation = retry and "auto_reconnect" or "session", retry = retry}
end

-- RF-02. Drain expired transitions by absolute deadline, then deliver the
-- resulting notifications in order. A terminal tie is special only for an
-- exceptional candidate. Independent explicit attempts keep both outcomes.
local function expire(ctx, now, events)
    while true do
        local a, b = ctx._active, ctx._candidate
        local admission = b and b.deadline or math.huge
        local watchdog = a and a.watchdog or math.huge
        local sync = a and a.sync_deadline or math.huge
        local pending = a and a.geometry.pending
        local obstacles = pending and pending.repair.deadline or math.huge
        local earliest = math.min(watchdog, sync, obstacles, admission)
        local stall = (a and a.state == "READY" and a.committed) and (a.committed + .5) or math.huge
        local failed = false
        if now >= stall and stall < earliest then
            -- A pause can span terminal deadlines. Never replay a missed stop.
            if now < watchdog and now < obstacles and now < stall + 5 and protocol.playable(a)
                and (ctx._active_move_dx ~= 0 or ctx._active_move_dy ~= 0) then
                a.outbound = simulator.filter(a.outbound, function(item) return not item.gameplay end)
                local token = {}
                a.stall_stop = token
                local ok, err = protocol.send_intent(ctx, a, {move = {direction = {x_bits = 0, y_bits = 0}}}, {stall_stop = token})
                if not ok then
                    a.stall_stop = nil
                    if err == "sequence_unavailable" then
                        events[#events+1] = failure(ctx, a, err)
                        failed = true
                    end
                end
            end
            if not failed and ctx._active == a then
                wait_for_state(ctx, a, "STATE_STALLED", stall)
                sync = a.sync_deadline
                earliest = math.min(watchdog, sync, obstacles, admission)
            end
        end
        if not failed then
            if now < earliest then
                if a then snapshots.expire(a, now) end
                break
            end
            observe(a or b,"expiration",{logical=earliest,processed=now,
                watchdog=a and watchdog,deadline=b and admission,candidate=b and b.ordinal,
                cause=earliest==watchdog and "transport" or earliest==sync and "sync"
                    or earliest==obstacles and "obstacles" or "admission"})
            if earliest == watchdog then
                events[#events+1] = lost(ctx, a, b, now, watchdog == admission)
            elseif earliest == sync then
                events[#events+1] = failure(ctx, a, "sync_timeout")
            elseif earliest == obstacles then
                events[#events+1] = failure(ctx, a, "obstacle_sync_failed")
            else
                events[#events+1] = failure(ctx, b, "join_timeout")
            end
            events[#events].logical = earliest
        end
    end
end

function session.settle(ctx)
    local generation, events, index = ctx._explicit, {}, 1
    while true do
        local now = ctx._now()
        if generation ~= ctx._explicit then
            for i=index,#events do observe(events[i].owner,"suppressed",{cause="reentry"}) end
            return now
        end
        expire(ctx, now, events)
        if generation ~= ctx._explicit then return now end
        local b = ctx._candidate
        if b and not b.attempts and not join(ctx, b, now) then
            events[#events+1] = failure(ctx, b, "sequence_unavailable")
        end
        if not events[index] then return now end
        deliver(ctx, events[index])
        index = index + 1
    end
end

local function eligible(owner, udp, received)
    if owner and owner.udp == udp and (not received or received.active == owner.generation
        or received.candidate == owner.generation) then return owner end
end

function session.dispatch(ctx, data, udp, received)
    local before_a, before_b = ctx._active, ctx._candidate
    local now = session.settle(ctx)
    local a = eligible(ctx._active, udp, received)
    local b = eligible(ctx._candidate, udp, received)
    if a ~= before_a then a = nil end
    if b ~= before_b then b = nil end
    if not a and not b then return end
    local packet, invalid = protocol.decode_server_packet((a or b).codec, data)
    if not packet then
        if b and ctx._observe then observe(b,"admission_invalid",{cause=invalid}) end
        return
    end
    -- Include decode time in the processing boundary. A callback while
    -- draining expiry may have replaced either owner on the same socket.
    now = session.settle(ctx)
    if a ~= ctx._active then a = nil end
    if b ~= ctx._candidate then b = nil end
    local r = packet.response
    if b and r then
        local profile, code, ignored = protocol.classify(b, r)
        -- Only fixed local classifications and numeric IDs. Peer text can contain secrets.
        if ctx._observe then
            observe(b,"admission_response",{sequence=r.sequence_id,pending=b.pending,
                result=code or ignored or "matched"})
        end
        if code then return session.fail(ctx, b, code) end
        if profile then return promote(ctx, b, r, profile, now) end
    end
    if not a or not protocol.in_scope(a, packet) then return end
    local receipt = received and received.received or now
    observe(a,"receipt",{sequence=packet.sequence_id,receipt=receipt,processed=now})
    if packet.obstacle_sync then
        local pending = a.geometry.pending
        local credit, complete = geometry.chunk(a, packet.obstacle_sync, #data, now)
        if credit == "overflow" then return session.fail(ctx, a, "obstacle_sync_failed") end
        if credit then activity(ctx, a, "obstacle", now) end
        observe(a,"geometry",{version=packet.obstacle_sync.obstacles_version,complete=complete~=nil})
        if complete then
            if pending and pending.version==packet.obstacle_sync.obstacles_version then
                local elapsed = (now-pending.repair.started)*1000
                if ctx.network_stats then ctx.network_stats.geometry_recovery_ms=elapsed end
                observe(a,"repair_complete",{phase="geometry",elapsed_ms=elapsed})
            end
            ctx._publish_obstacles(a, complete)
        end
        return
    end
    if packet.world_state or packet.world_state_fragment then
        local ack = protocol.movement_ack(packet, a.profile)
        local world = packet.world_state
        if not world then
            local category, deadline
            world, category, deadline = snapshots.fragment(a, packet.world_state_fragment, ack, now)
            observe(a,"fragment",{tick=packet.sequence_id,ack=ack,complete=world~=nil,cause=category})
            if category then activity(ctx, a, category, now) end
            if not world then return end
            now = session.settle(ctx)
            if a ~= ctx._active or now >= deadline then return end
        elseif a.delta and #data > 1200 then
            return
        end
        local category = ctx._handle_world_state(world, ack, receipt, now)
        if category then
            activity(ctx, a, category, now)
            local ok, err = protocol.request(a, a.keyframe, now)
            if not ok and err == "sequence_unavailable" then session.fail(ctx, a, err) end
        end
        return
    end
    if packet.pong then
        local event = protocol.consume_pong(a, packet.pong, receipt, now)
        if event then
            a.last_pong = event
            if event.rtt_us then
                a.rtt_us,a.valid_pong = math.floor(event.rtt_us+.5),event
                if ctx.network_stats then ctx.network_stats:record_rtt(event.rtt_us/1000) end
            end
            observe(a,"pong",{sequence=event.sequence,tick=event.tick,sent=event.sent,
                receipt=receipt,processed=now,hold_us=event.hold_us,rtt_us=event.rtt_us},"telemetry")
            if a.needs_floor and not a.pong_tick then a.pong_tick = event.tick end
            activity(ctx, a, "pong", now)
        end
        return
    end
    if (r.entity_id or 0) ~= 0 or (r.session_token or "") ~= "" then return end
    local status = r.status or ""
    if status:sub(1,9) == "rejected:" then
        local item = protocol.consume_rejection(a,r.sequence_id,now)
        if item then
            observe(a,"rejected",{sequence=item.sequence,input=item.kind})
            activity(ctx, a, "rejection", now)
            motion.refuse(a,item)
            if ctx._active ~= a then return end
            local handler = ctx.on_intent_rejected
            local ok = handler and pcall(handler,"Intent rejected")
            observe(a,"delivered",{code="rejection",sequence=item.sequence,
                result=not handler and "absent" or ok and "ok" or "error"})
            session.settle(ctx)
        end
    elseif a.epoch ~= 0 and status:sub(1,11) == "Disconnect:" then
        session.fail(ctx, a, "server_disconnect")
    elseif a.epoch ~= 0 and status:sub(1,6) == "error:" then
        a.last_diagnostic = "server_error"
        local tick = r.sequence_id or 0
        if (not ctx._last_state_tick or ids.compare_ids(ctx._last_state_tick, tick))
            and (not a.last_error or ids.compare_ids(a.last_error, tick)) then
            a.last_error = tick
            activity(ctx, a, "error", now)
        end
    end
end

function session.update(ctx, now)
    local a, b = ctx._active, ctx._candidate
    local separate = b and (not a or b.udp ~= a.udp)
    if a then transport.poll(ctx, a, now, separate and 128 or 256) end
    if separate and b == ctx._candidate then transport.poll(ctx, b, now, a and 128 or 256) end
    now = session.settle(ctx)
    if a and a == ctx._active then
        protocol.prune(a, now)
        sequence.prune(a,now)
        motion.prune(a,now)
        local pending = a.geometry.pending
        local ok, err = protocol.request(a, a.keyframe, now)
        if ok and pending then ok, err = protocol.request(a, pending.repair, now) end
        if err == "sequence_unavailable" then return session.fail(ctx, a, err) end
        local interval = a.delta and .15 or ctx.netcode.heartbeat_interval
        if now >= ctx._last_heartbeat_time + interval then
            ctx._last_heartbeat_time = now
            ctx._send_intent({ping = {}})
        end
        if protocol.playable(a) then transport.keepalive(ctx, now, ctx._incapacitated()) end
        if a == ctx._active then transport.flush(a, now) end
    end
    if b and b == ctx._candidate then
        transport.flush(b, now)
        now = session.settle(ctx)
        local limit = b.operation == "auto_reconnect" and 9 or 5
        if b == ctx._candidate and b.attempts < limit and now >= b.next_join then
            if not join(ctx, b, now) then session.fail(ctx, b, "sequence_unavailable") end
        end
    end
end

return session
