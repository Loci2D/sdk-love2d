-- D4 send evidence is independent of the shorter-lived response correlations.
local name = ... or "loci.network.sequence"
local prefix = name:match("^(.-)network%.sequence$") or "loci."
local ids = require(prefix .. "uint64")
local less = ids.compare_ids
local observe = require(prefix .. "telemetry.observe")
local sequence = {}

function sequence.loss(a, value, reason)
    local m = a.movement
    if value and less(m.confirmed or 0, value) and less(m.gap or 0, value) then
        m.gap = value
        observe(a,"gap",{sequence=value, cause=reason})
    end
end

function sequence.prune(a, now, adding)
    local m = a.movement
    if not m.pending then return end
    local q = m.pending
    while q[1] and (now > q[1].time + 2 or (adding and #q >= 256)) do
        local item = table.remove(q,1)
        sequence.loss(a,item.sequence,"movement_eviction")
    end
    local age = q[1] and now-q[1].time or 0
    m.age = age
    m.peak_age = math.max(m.peak_age or 0, age)
end

function sequence.sent(a, item)
    local m, d = a.movement, item.decision
    if d then
        d.sequence = d.sequence or item.sequence
        d.last_time = item.time
        d.sent = (d.sent or 0)+1
        if item.stop_reconcile then
            d.reconcile_sent = (d.reconcile_sent or 0)+1
        end
    end
    if a.profile == "LEGACY_UNSCOPED" then return end
    m.pending = m.pending or {}
    sequence.prune(a,item.time,true)
    m.pending[#m.pending+1] = item
    m.peak = math.max(m.peak or 0,#m.pending)
    if not m.last or less(m.last,item.sequence) then m.last = item.sequence end
    if d and d.lost and d.sequence == item.sequence then sequence.loss(a,item.sequence,"lost_interval") end
end

local function actually_sent(m, ack)
    if m.last == ack or m.gap == ack then return true end
    for _, item in ipairs(m.pending or {}) do
        if item.sequence == ack then return true end
    end
end

local function retire(a, ack)
    local m = a.movement
    m.confirmed, m.suspect, m.unarmed = ack, nil, nil
    if m.gap and not less(ack,m.gap) then m.gap = nil end
    local q = m.pending or {}
    for i=#q,1,-1 do
        if not less(ack,q[i].sequence) then table.remove(q,i) end
    end
    observe(a,"retire",{ack=ack, pending=#q, gap=m.gap})
    a.incident = nil
end

function sequence.observe(ctx, a, tick, ack, player)
    if ack == nil or not tick or a.unsafe then return end
    local m = a.movement
    sequence.prune(a,a.committed)
    if a.needs_floor then
        if not player or not a.pong_tick or not less(a.pong_tick, tick) then return end
        if less(ctx._sequence_id, ack) then ctx._sequence_id = ack end
        if not ids.increment(ctx._sequence_id) then return "exhausted" end
        a.needs_floor, m.floor = false, ack
        return
    end
    local bound = m.last or m.floor or 0
    if less(bound, ack) then
        if not m.previous or less(ack, m.previous) then
            m.first_tick, m.first_ack, m.first_bound, m.count = tick, ack, bound, 0
        end
        m.previous, m.count = ack, m.count + 1
        if not m.suspect or less(m.suspect, ack) then m.suspect = ack end
        if m.count == 3 then return "contradiction" end
    else
        m.previous, m.count = nil, 0
        if ack ~= 0 and less(m.suspect or 0, ack) and actually_sent(m, ack)
            and less(m.confirmed or 0, ack) then retire(a, ack) end
    end
end
return sequence
