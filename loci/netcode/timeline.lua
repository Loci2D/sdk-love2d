-- PR-01. Only exact differences cross from tick space into seconds.
local name = ... or "loci.netcode.timeline"
local prefix = name:match("^(.-)netcode%.timeline$") or "loci."
local ids = require(prefix .. "uint64")
local timeline = {}

function timeline.epsilon(t)
    return 8 * 2^-52 * math.max(1,math.abs(t))
end

function timeline.estimate(a,tick,rate,receipt)
    local ref = a.mapping
    local observed = receipt - (a.rtt_us or 0)/2000000
    if not ref or ref.rate ~= rate then
        a.mapping = {tick=tick,time=observed,rate=rate}
        return observed, ref and "rate_change" or "seed"
    end
    local delta = ids.delta(tick,ref.tick)
    if not delta then a.mapping=nil return nil,"tick_range" end
    local t = ref.time + delta/rate
    local error = observed-t
    if math.abs(error) > .25 then
        ref.outliers = (ref.outliers or 0)+1
        if ref.outliers >= 2 then a.mapping=nil end
        return nil,"discontinuity"
    end
    ref.outliers = 0
    local pong = a.valid_pong
    if pong and pong ~= ref.pong then
        ref.pong = pong
        local difference = ids.delta(tick,pong.tick)
        if difference then
            local sample = pong.received-pong.rtt_us/2000000+difference/rate
            if math.abs(sample-t) <= 1/rate then error = (error+sample-t)/2 end
        end
    end
    -- No accumulated integer-millisecond timestamp drift. Late arrivals
    -- alone cannot advance the estimate beyond the local receipt.
    if math.abs(error) <= .005 and math.abs(error) > timeline.epsilon(t) then
        t = t + math.max(-.001,math.min(.001,error/16))
    end
    ref.tick,ref.time = tick,t
    return t,"tracked"
end

function timeline.select(p)
    local t,target = p.anchor.time,p.target
    if not t or not target then return nil,"timing" end
    local eps = timeline.epsilon(target)
    if t > target+eps or target-t > .5+eps then return nil,"timing" end
    if p.missing and t < p.missing-eps then return nil,"history_lost" end
    if math.abs(target-t) <= eps then return #p.steps+1,0 end
    for i,s in ipairs(p.steps) do
        if s.finish > t+eps then
            if s.start > t+eps then return nil,"history_lost" end
            local offset = math.abs(t-s.start) <= eps and 0 or s.finish-t
            if offset > .05+eps then return nil,"alignment_limit" end
            return i,offset
        end
    end
    return nil,"history_lost"
end
return timeline
