-- Static geometry has its own revision and repair clock. Chunk envelope
-- sequences date transmission only. A world commit alone selects an anchor.
local name = ... or "loci.network.geometry"
local prefix = name:match("^(.-)network%.geometry$") or "loci."
local ids = require(prefix .. "uint64")
local repair = require(prefix .. "network.repair")
local geometry = {}

-- v0.7.1 is_u32_version_newer excludes zero from the ring.
local function newer(v, current)
    return v ~= 0 and v ~= current and
        (current == 0 or (v-current) % 4294967295 < 2147483647)
end

local function valid_properties(props)
    local keys = {}
    for _, prop in ipairs(props or {}) do
        if type(prop) ~= "table" then return false end
        local key = prop.key == nil and "" or prop.key
        if type(key) ~= "string" or keys[key] then return false end
        keys[key] = true
    end
    return true
end

function geometry.reset(a, previous, now)
    local old = previous and previous.geometry
    local g = {history={}, bytes=0, continuity=old and old.continuity or {}}
    a.geometry = g
    if old and a.versioned and previous.versioned then
        g.live = old.live
        if old.pending then
            local seen = {}
            for k, v in pairs(old.pending.seen) do seen[k] = v end
            g.pending = {
                version = old.pending.version, parts = {}, size = 0, bytes = 0,
                ids = {}, seen = seen, repair = repair.start(now or 0, 0),
            }
        end
    end
end

function geometry.claim(g, entry, resource, bytes)
    local extra = 0
    if resource and resource.refs == 0 then
        extra = type(resource.payload) == "string" and #resource.payload or math.huge
    end
    if g.bytes + bytes + extra > 262144 then return false end
    g.bytes = g.bytes + bytes + extra
    if resource then resource.refs = resource.refs + 1 end
    entry.resource, entry.bytes = resource, bytes
    return true
end

function geometry.release(g, entry)
    local old = entry.resource
    g.bytes = g.bytes - (entry.bytes or 0)
    if old then
        old.refs = old.refs - 1
        if old.refs == 0 then g.bytes = g.bytes - #old.payload end
    end
    entry.resource, entry.bytes = nil, nil
end

-- A pending resume may still reference the retired owner. Release claims
-- and partial bytes now, preserving only same-epoch evidence and live data.
function geometry.discard(a)
    local g = a.geometry
    for _, anchor in ipairs(g.history) do geometry.release(g, anchor) end
    g.history, g.anchor, g.applicable = {}, nil, nil
    local p = g.pending
    if p then
        p.repair.queued = nil
        g.pending = {version=p.version, repair=p.repair, seen=p.seen, parts={}, size=0, bytes=0, ids={}}
    end
end

local function begin(g, version, now, delay)
    local p = {version=version, parts={}, size=0, bytes=0, ids={}, seen={}, repair=repair.start(now, delay)}
    g.pending = p
    return p
end

local function canonical(list)
    table.sort(list, function(x,y) return ids.compare_ids(x.id or 0, y.id or 0) end)
    return list
end

-- Encoded bytes are immutable, isolated from public tables and shared by
-- anchors. Do not retain decoded Lua graphs as historical resources.
local function complete(a, version, list)
    local g = a.geometry
    local payload = a.codec.encode("loci2d.WorldState", {obstacles=canonical(list)})
    if not g.live or version ~= g.live.version or payload ~= g.live.payload then
        g.live = {version=version, payload=payload, identity={}, continuity=g.continuity, refs=0}
    end
    g.pending = nil
    return g.live
end

local function remember(g, anchor, resource)
    -- One slot per buffered world. Charge 16 bytes per retained reference
    -- and the encoded bytes once per resource. Saturation affects history
    -- only. Keep the anchor metadata even when the payload cannot be held.
    anchor.identity = resource.identity
    geometry.claim(g, anchor, resource, 16)
end

function geometry.anchor(a, state, now)
    local g, version = a.geometry, state.obstacles_version or 0
    if #g.history >= a.ctx._max_snapshot_history then
        geometry.release(g, table.remove(g.history, 1))
    end
    local anchor = {tick=state.tick, version=version, continuity=g.continuity}
    g.history[#g.history+1], g.anchor = anchor, anchor
    if not a.versioned or (version == 0 and not g.live and not g.pending) then
        complete(a, version, state.obstacles or {})
    elseif newer(version, (g.pending or g.live or {}).version or 0) then
        begin(g, version, now, 0)
    end
    if g.live and g.live.version == version then
        remember(g, anchor, g.live)
        g.applicable = g.live
    else
        g.applicable = nil
    end
end

function geometry.blocked(a)
    local g = a.geometry
    return a.versioned and a.netcode.obstacle_collision_prediction ~= false
        and (g.pending or (g.live and g.live ~= g.applicable))
end

-- Caller has already validated scope, datagram length and zero movement ACK.
function geometry.chunk(a, chunk, bytes, now)
    local g = a.geometry
    local v, i, count = chunk.obstacles_version or 0, chunk.chunk_index or 0, chunk.chunk_count or 0
    local list = chunk.obstacles or {}
    if not a.versioned or v == 0 or i >= count or (#list == 0 and count ~= 1) then return end
    local p = g.pending
    if not p or p.version ~= v then
        if not newer(v, (p or g.live or {}).version or 0) then return end
        p = nil
    end
    if p and ((p.count and p.count ~= count) or p.parts[i]) then return end
    if count > 256 or (p and p.bytes or 0) + bytes > 300*1024 then return "overflow" end
    local seen = {}
    for _, raw in ipairs(list) do
        if type(raw) ~= "table" then return end
        local id = ids.normalize(raw.id or 0)
        if not id or seen[id] or (p and p.ids[id]) then return end
        if not valid_properties(raw.properties) then return end
        seen[id] = true
    end
    p = p or begin(g, v, now, .25)
    for id in pairs(seen) do p.ids[id] = true end
    local credit = not p.seen[i]
    p.count, p.parts[i], p.seen[i] = count, list, true
    p.size, p.bytes = p.size+1, p.bytes+bytes
    if p.size < count then return credit end

    local all = {}
    for index = 0, count-1 do
        for _, raw in ipairs(p.parts[index]) do all[#all+1] = raw end
    end
    local resource = complete(a, v, all)
    -- Resolve only the current matching anchor. Never backfill missed
    -- captures or assign an activation time from the last arriving chunk.
    if g.anchor and g.anchor.version == v then
        g.applicable = resource
        remember(g, g.anchor, resource)
    else
        g.applicable = nil
    end
    return credit, all
end

return geometry
