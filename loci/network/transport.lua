-- One connected UDP peer per socket. A borrowed socket is polled only once.
local socket = require("socket")
local modname = ... or "loci.network.transport"
local prefix = modname:match("^(.-)network%.transport$") or "loci."
local protocol = require(prefix .. "network.protocol")
local transport = {}

local function pop_ready_packets(queue, now)
    local ready = {}
    local remaining = {}
    for i, delayed in ipairs(queue) do
        if now >= delayed.deliver_at then
            table.insert(ready, { order = i, entry = delayed })
        else
            table.insert(remaining, delayed)
        end
    end
    if #ready > 1 then
        table.sort(ready, function(a, b)
            if a.entry.deliver_at == b.entry.deliver_at then
                return a.order < b.order
            end
            return a.entry.deliver_at < b.entry.deliver_at
        end)
    end
    return ready, remaining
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

local function on_socket(owner, udp)
    if owner and owner.udp == udp then return owner end
end

function transport.poll(ctx, owner, now, budget)
    local udp = owner.udp
    local function current()
        return owner == ctx._active or owner == ctx._candidate
    end
    local ready
    ready, owner.inbound = pop_ready_packets(owner.inbound, now)
    for _, item in ipairs(ready) do
        if not current() then return end
        local entry = item.entry
        ctx._dispatch_raw_packet(entry.data, udp, entry)
    end
    for _ = 1, budget do
        if not current() then return end
        local data = udp:receive(65536)
        if not data then break end
        if not protocol.drop(ctx.netcode) then
            local delay = protocol.compute_simulated_delay(ctx.netcode)
            if delay > 0 then
                owner.inbound[#owner.inbound+1] = {
                    deliver_at = now + delay, data = data,
                    active = on_socket(ctx._active, udp), candidate = on_socket(ctx._candidate, udp),
                }
            else
                ctx._dispatch_raw_packet(data, udp)
            end
        end
    end
end

function transport.flush(owner, now)
    local ready
    ready, owner.outbound = pop_ready_packets(owner.outbound, now)
    for _, item in ipairs(ready) do
        protocol.handoff(owner, item.entry, now)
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
            if stop_age < 0 or stop_age > 0.5 then
                ctx._stop_redundancy_remaining = 0
            elseif stop_age >= 0.030 then
                ctx._stop_redundancy_remaining = ctx._stop_redundancy_remaining - 1
                ctx._last_stop_send_time = now
                ctx._last_move_sent_time = now
                if ctx._send_move_packet then
                    ctx._send_move_packet(0, 0)
                end
            end
        end
    end
end

return transport
