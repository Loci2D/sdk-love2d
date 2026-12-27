-- PRC-03. Logical sizes are specified in tests/slice5/README.md.
local name = ... or "loci.netcode.context"
local prefix = name:match("^(.-)netcode%.context$") or "loci."
local obstacle = require(prefix .. "obstacle")
local entity = require(prefix .. "entity")
local context = {}
local marker = {}

function context.finite(n)
    return type(n) == "number" and n > -math.huge and n < math.huge
end

local function before(a,b)
    if type(a) ~= type(b) then return type(a) < type(b) end
    if type(a) == "boolean" then return not a and b end
    return a < b
end

local function primitive(v)
    if context.finite(v) then return 8 end
    if type(v) == "string" then return 4 + #v end
    if type(v) == "boolean" then return 1 end
    error("invalid_context")
end

function context.freeze(value, handle, dependent)
    local size, references, seen = 0, 0, {}
    local function charge(n)
        size = size + n
        if size > 4096 then error("context_size") end
    end
    local function visit(v, depth)
        if type(v) ~= "table" then charge(primitive(v)) return v end
        if rawequal(v, handle) then
            references = references + 1
            charge(16)
            return marker
        end
        if depth > 32 or seen[v] or getmetatable(v) ~= nil then error("invalid_context") end
        seen[v] = true
        charge(8)
        local keys, out = {}, {}
        for k in next, v do
            charge(primitive(k))
            keys[#keys+1] = k
        end
        table.sort(keys, before)
        for _,k in ipairs(keys) do out[k] = visit(v[k], depth+1) end
        return out
    end
    if type(value) ~= "table" or rawequal(handle,value) then return nil, "invalid_context" end
    local ok, frozen = pcall(visit, value, 1)
    if not ok then
        return nil, size > 4096 and "context_size" or "invalid_context"
    end
    if dependent and references == 0 then size = size + 16 end
    if size > 4096 then return nil, "context_size" end
    return frozen, size, dependent or references > 0
end

function context.copy(value, handle)
    if type(value) ~= "table" then return value end
    if value == marker then return handle end
    local copy = {}
    for k,v in next,value do copy[k] = context.copy(v, handle) end
    return copy
end

local function descriptor(raw)
    local obs = obstacle.new_obstacle(raw.id or 0, raw.blueprint)
    obstacle.apply_snapshot(obs, raw)
    entity.sync_properties(obs, raw.properties, true, function() end)
    return setmetatable(obs, nil)
end

-- A retained method cannot keep a decoded world or its owner alive.
function context.scope(codec, resource)
    local scope = {}
    if not resource then
        function scope.close() scope.closed=true end
        return scope
    end
    local function list()
        scope.read = true
        if not resource then return end
        if not scope.raw then
            scope.raw = codec.decode("loci2d.WorldState",resource.payload).obstacles or {}
        end
        return scope.raw
    end
    local function count()
        local rows = list()
        if rows then return #rows end
    end
    local function get(_,i)
        local rows = list()
        if rows and context.finite(i) and rows[i] then return descriptor(rows[i]) end
    end
    scope.handle = setmetatable({}, {__metatable=false, __index={count=count,get=get}})
    function scope.close()
        resource, codec, scope.raw, scope.closed = nil, nil, nil, true
    end
    return scope
end

function context.obstacles(codec, resource)
    local rows = codec.decode("loci2d.WorldState",resource.payload).obstacles or {}
    local list = {}
    for i,raw in ipairs(rows) do list[i] = descriptor(raw) end
    return list
end

function context.view(a,scope)
    local anchor = a.physics.anchor
    local version = anchor.version
    local data = {tick=anchor.tick, tick_rate=anchor.rate, entity_id=a.id,
        properties=context.copy(anchor.properties)}
    return setmetatable({}, {
        __metatable=false,
        __newindex=function() error("read only") end,
        __index=function(_, key)
            if scope.closed then return end
            if key=="geometry" or key=="geometry_version" then
                scope.read = true
                if scope.closed then return end
            if key=="geometry" then return scope.handle end
                return version
            end
            return data[key]
        end,
    })
end

return context
