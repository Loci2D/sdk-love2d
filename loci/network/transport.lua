-- One connected UDP peer per socket. A borrowed socket is polled only once.
local socket = require("socket")
local modname = ... or "loci.network.transport"
local prefix = modname:match("^(.-)network%.transport$") or "loci."
local protocol = require(prefix .. "network.protocol")
local simulator = require(prefix .. "network.simulator")
local observe = require(prefix .. "telemetry.observe")
local transport = {}
local STOP_RECONCILE_META = { stop_reconcile = true }

local function has_pending_stop_reconcile(owner, d)
    local q = owner.outbound
    if not q then return false end
    for i = 1, #q do
        local item = q[i]
        if item.stop_reconcile and item.decision == d then return true end
    end
    return false
end

function transport.create_udp(host, port)
    local udp = socket.udp()
    if not udp then return end
    if not udp:settimeout(0) or not udp:setpeername(host, port) then
        udp:close()
        return
    end
    return udp
end

function transport.close_udp(udp)
    pcall(udp.close, udp)
end

local function generation(owner, udp)
    if owner and owner.udp == udp then return owner.generation end
end

function transport.poll(ctx, owner, now, budget)
    local udp = owner.udp
    local bytes = budget * 2048
    simulator.sort(owner.inbound)
    for _ = 1, budget do
        if owner ~= ctx._active and owner ~= ctx._candidate then
            -- Continue with unread datagrams only after this socket's own
            -- promotion. Already queued pre-confirmation data stays retired.
            local active = ctx._active
            if not active or active.udp ~= udp or active.promoted_from ~= owner.generation then return end
            owner = active
        end
        local entry = owner.inbound[1]
        if entry and entry.deliver_at <= now then
            if #entry.data > bytes then return end
            simulator.pop(owner.inbound, now)
            bytes = bytes - #entry.data
            ctx._dispatch_raw_packet(entry.data, udp, entry)
        else
            -- Reserve a whole datagram. Truncating it could turn an invalid
            -- envelope into an apparently valid protobuf prefix.
            if bytes < 65536 then return end
            local data, err = udp:receive(65536)
            if not data then
                if ctx._observe and err and err ~= "timeout" and ctx._candidate
                    and ctx._candidate.udp == udp then
                    observe(ctx._candidate,"admission_io_error",{phase="receive",
                        cause=err=="refused" and "refused" or "socket"})
                end
                return
            end
            bytes = bytes - #data
            observe(owner,"datagram",{bytes=#data})
            if not simulator.drop(ctx.netcode) then
                local received = ctx._now()
                local delay = simulator.delay(ctx.netcode)
                local packet = {received = received, deliver_at = received + delay, data = data,
                    active = generation(ctx._active, udp), candidate = generation(ctx._candidate, udp)}
                if delay > 0 then
                    simulator.enqueue(ctx, owner, "inbound", packet)
                else
                    ctx._dispatch_raw_packet(data, udp, packet)
                end
            end
        end
    end
end

function transport.flush(owner, now)
    local ctx = owner.ctx
    simulator.sort(owner.outbound)
    while owner == ctx._active or owner == ctx._candidate do
        local item = simulator.pop(owner.outbound, now)
        if not item then break end
        local processed = ctx._settle()
        if not protocol.handoff(owner, item, processed) then
            observe(owner,"canceled",{sequence=item.sequence})
            if item.decision and not item.decision.sequence then
                item.decision.canceled = true
                ctx._cancel_prediction(owner,item.decision)
            end
        end
    end
end

function transport.keepalive(ctx, now, is_incapacitated)
    -- MoveIntent Uplink Reliability (ADR 0003: Keepalive, CC recovery & stop redundancy)
    local dx = ctx._active_move_dx or 0
    local dy = ctx._active_move_dy or 0
    if dx ~= 0 or dy ~= 0 then
        if is_incapacitated then
            -- Defer retransmission while dead/stunned/paralyzed to avoid rejection banner spam
            ctx._was_incapacitated_with_move = true
        else
            local keepalive_interval = (ctx.netcode and ctx.netcode.intent_keepalive_interval) or 0.100
            local should_resend = ctx._was_incapacitated_with_move == true
            if not should_resend and keepalive_interval > 0 then
                if ctx._last_move_sent_time == nil or (now - ctx._last_move_sent_time) >= keepalive_interval then
                    should_resend = true
                end
            end
            if should_resend then
                ctx._was_incapacitated_with_move = false
                ctx._last_move_sent_time = now
                if ctx._send_move_packet then
                    ctx._send_move_packet(dx, dy)
                end
            end
        end
    else
        ctx._was_incapacitated_with_move = false
        if (ctx._stop_redundancy_remaining or 0) > 0 then
            local stop_age = now - (ctx._last_stop_send_time or 0)
            if stop_age < 0 or stop_age > 0.5 or (ctx._active.decision and now > ctx._active.decision.started+.5) then
                ctx._stop_redundancy_remaining = 0
            elseif stop_age >= 0.030 then
                ctx._stop_redundancy_remaining = ctx._stop_redundancy_remaining - 1
                ctx._last_stop_send_time = now
                ctx._last_move_sent_time = now
                if ctx._send_move_packet then
                    ctx._send_move_packet(0, 0)
                end
            end
        elseif ctx._active then
            local owner = ctx._active
            local d = owner.decision
            if d and protocol.can_reconcile_stop(ctx, owner, d, is_incapacitated)
                and not has_pending_stop_reconcile(owner, d) then
                local cooldown = protocol.stop_reconcile_cooldown(ctx, owner)
                local last_send = d.last_time or ctx._last_stop_send_time or d.started or 0
                if cooldown and (now - last_send) >= cooldown then
                    ctx._last_stop_send_time = now
                    ctx._last_move_sent_time = now
                    if ctx._send_move_packet then
                        ctx._send_move_packet(STOP_RECONCILE_META)
                    end
                end
            end
        end
    end
end

return transport
