-- Atomic snapshot assembly and private dynamic baseline for one binding.
local name = ... or "loci.network.snapshots"
local prefix = name:match("^(.-)network%.snapshots$") or "loci."
local ids = require(prefix .. "uint64")
local repair = require(prefix .. "network.repair")
local contract = require(prefix .. "network.contract")
local less = ids.compare_ids
local snapshots = {}

-- A rejected future tick must not exclude an independent older assembly.
-- Keep a bounded window of retired ticks above a conservative replay floor.
-- Older live assemblies always retain their own independent index sets.
local function retire(a, index)
    local part = table.remove(a.fragments, index)
    local ticks = a.retired
    ticks[#ticks+1] = part.tick
    if #ticks > 64 then
        table.sort(ticks, less)
        local oldest = table.remove(ticks, 1)
        if not a.replay_floor or less(a.replay_floor, oldest) then a.replay_floor = oldest end
    end
end

local function retired(a, tick)
    if a.replay_floor and not less(a.replay_floor, tick) then return true end
    for _, t in ipairs(a.retired) do
        if t == tick then return true end
    end
end

function snapshots.discard(a)
    while #a.fragments > 0 do retire(a, 1) end
    a.dynamic, a.keyframe = nil, nil
end

function snapshots.expire(a, now)
    for i = #a.fragments, 1, -1 do
        if now >= a.fragments[i].deadline then retire(a, i) end
    end
    if a.delta and a.wait == "STATE_STALLED" and now >= a.committed + 1 then
        a.keyframe = a.keyframe or repair.start(a.committed + 1)
    end
end

function snapshots.reset(a, previous)
    a.fragments, a.retired = {}, {}
    if previous then
        a.retired, a.replay_floor = previous.retired, previous.replay_floor
        a.missing_tick = previous.missing_tick
    end
end

function snapshots.fragment(a, f, ack, now)
    local tick, index, count = f.tick or 0, f.fragment_index or 0, f.fragment_count or 0
    local payload = f.payload or ""
    local last = a.ctx._last_state_tick
    if not a.delta or (last and not less(last, tick)) then return end
    local parts, entry, slot = a.fragments
    for i, part in ipairs(parts) do
        if part.tick == tick then entry, slot = part, i end
    end
    if entry and (entry.count ~= count or entry.ack ~= ack
        or (entry[index] and entry[index] ~= payload)) then
        retire(a, slot)
        return
    end
    if count < 1 or count > 64 or index >= count or payload == "" then return end
    if not entry then
        if retired(a, tick) then return end
        if #parts == 2 then
            if less(tick, parts[1].tick) then return end
            retire(a, 1)
        end
        entry = {tick=tick, ack=ack, count=count, deadline=now+.5, bytes=0, size=0}
        slot = parts[1] and less(tick, parts[1].tick) and 1 or #parts+1
        table.insert(parts, slot, entry)
    end
    if entry[index] then return end
    entry.bytes = entry.bytes + #payload
    if entry.bytes > 72192 then
        retire(a, slot)
        return
    end
    entry[index], entry.size = payload, entry.size+1
    if entry.size < count then return nil, "fragment" end

    retire(a, slot)
    local data = table.concat(entry, "", 0, count-1)
    if not contract.framed("WorldState", data) then return end
    local ok, world = pcall(a.codec.decode, "loci2d.WorldState", data)
    if not ok or not world or (world.tick or 0) ~= tick then return end
    world.tick = tick
    return world, nil, entry.deadline
end

-- An unfragmented envelope must not contradict a live assembly.
function snapshots.consistent(a, tick, ack)
    for i, entry in ipairs(a.fragments) do
        if entry.tick == tick and entry.ack ~= ack then
            retire(a, i)
            return false
        end
    end
    return true
end

-- v0.7.1 sends all active IDs and current transforms. Only names, properties
-- and globals are compressed against a possibly older acknowledged tick.
local function merge(old, updates)
    local values, keys, result = {}, {}, {}
    local function put(list)
        for _, p in ipairs(list or {}) do
            local key = p.key or ""
            if not values[key] then keys[#keys+1] = key end
            values[key] = p
        end
    end
    put(old)
    put(updates)
    table.sort(keys)
    for i, key in ipairs(keys) do result[i] = values[key] end
    return result
end

function snapshots.materialize(a, state, tick, now)
    local base = state.baseline_tick or 0
    local previous = state.is_delta and a.dynamic
    if state.is_delta then
        if not previous or less(base, previous.floor) or less(a.ack_tick, base) then
            if a.missing_tick and not less(a.missing_tick, tick) then return end
            a.missing_tick = tick
            a.keyframe = a.keyframe or repair.start(now)
            return nil, "missing_baseline"
        end
    end
    -- A fresh full state supersedes every cached value. It still covers
    -- earlier ACKs in this continuous history (full frames can be in flight
    -- when the server processes our first ACK). Promotion resets coverage.
    local next_world = {floor=a.dynamic and a.dynamic.floor or tick, entities={}}
    state.globals = merge(previous and previous.globals, state.globals)
    next_world.globals = state.globals
    for _, raw in ipairs(state.entities or {}) do
        local old = previous and previous.entities[raw.id]
        if old then
            if not raw.name or raw.name == "" then raw.name = old.name end
            raw.position = raw.position or old.position
            raw.velocity = raw.velocity or old.velocity
        end
        raw.properties = merge(old and old.properties, raw.properties)
        next_world.entities[raw.id] = raw
    end
    table.sort(state.entities or {}, function(x,y) return less(x.id, y.id) end)
    return next_world
end

function snapshots.commit(a, dynamic, tick)
    if not a.delta or not tick then return end
    a.dynamic, a.ack_tick, a.keyframe = dynamic, tick, nil
    while a.fragments[1] and not less(tick, a.fragments[1].tick) do table.remove(a.fragments, 1) end
    for i = #a.retired, 1, -1 do
        if not less(tick, a.retired[i]) then table.remove(a.retired, i) end
    end
end

return snapshots
