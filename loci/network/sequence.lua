-- R-02 and SL-03 only. No movement replay or ACK retirement here.
local name = ... or "loci.network.sequence"
local ids = require((name:match("^(.-)network%.sequence$") or "loci.") .. "uint64")
local less = ids.compare_ids
local sequence = {}

function sequence.sent(a, value)
    local m = a.movement
    if not m.last or less(m.last, value) then m.last = value end
end

local function actually_sent(a, ack)
    if a.movement.last == ack then return true end
    for _, item in ipairs(a.sent) do
        if item.kind == "move" and item.sequence == ack then return true end
    end
    return false
end

-- Called once per applicable complete commit, before publishing any events.
function sequence.observe(ctx, a, tick, ack, player)
    if ack == nil or not tick or a.unsafe then return end
    local m = a.movement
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
        -- A later local send catching up with a suspect value proves nothing.
        if ack ~= 0 and less(m.suspect or 0, ack) and actually_sent(a, ack)
            and less(m.confirmed or 0, ack) then
            m.confirmed, m.suspect, m.unarmed = ack, nil, nil
        end
    end
end

return sequence
