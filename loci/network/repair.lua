-- Independent D3.5 / D3.6 budgets. Only a successful UDP handoff spends
-- a send. Keep at most one outstanding simulated request per repair.
local repair = {}

function repair.start(at, delay)
    return {started = at, deadline = at + 5, due = at + (delay or 0), sends = 0}
end

function repair.ready(r, now)
    return r and now >= r.due and now < r.deadline and r.sends < 6
end

function repair.sent(r, now)
    r.queued = nil
    r.sends = r.sends + 1
    r.due = now + (r.sends == 1 and .25 or r.sends == 2 and .5 or 1)
end

-- Recompute missing indices at handoff. New chunks may have arrived while
-- this request was in the simulator. An empty list requests the entire push.
function repair.intent(a, r)
    if r == a.keyframe then return {ping = {}} end
    local pending = a.geometry.pending
    if not pending or r ~= pending.repair then return end
    local missing = {}
    for index = 0, (pending.count or 0) - 1 do
        if not pending.parts[index] then missing[#missing+1] = index end
    end
    return {obstacle_sync = {expected_version = pending.version, missing_chunks = missing}}
end

return repair
