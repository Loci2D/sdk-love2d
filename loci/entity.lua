-- ============================================================================
-- Loci2D - Entity Management & Property Casting Module
-- Defines Entity metatable, property casting, helpers, and spatial queries.
-- ============================================================================

local modname = ... or "loci.entity"
local prefix = modname:match("^(.-)entity$") or "loci."
local ids = require(prefix .. "uint64")
local entity_module = {}

local loci_ctx = nil

function entity_module.bind_context(ctx)
    loci_ctx = ctx
end

function entity_module.bits_to_float(bits)
    if not bits then return 0.0 end
    return bits / 65536.0
end

function entity_module.float_to_bits(f)
    if not f then return 0 end
    return math.floor(f * 65536)
end

function entity_module.cast_property_value(val)
    if type(val) ~= "string" then return val end
    if val == "true" or val == "True" then return true end
    if val == "false" or val == "False" then return false end
    -- Decimal owner IDs and tick properties may exceed binary64 precision.
    if #val >= 16 and val:match("^[0-9]+$") then return ids.normalize(val) or val end
    local num = tonumber(val)
    if num ~= nil then return num end
    return val
end

function entity_module.normalize_entity_type(raw_type)
    if raw_type == 0 or raw_type == "PLAYER" or raw_type == "player" then
        return "player"
    elseif raw_type == 1 or raw_type == "NPC" or raw_type == "npc" then
        return "npc"
    elseif raw_type == 3 or raw_type == "PROJECTILE" or raw_type == "projectile" then
        return "projectile"
    elseif raw_type == 2 or raw_type == "PROP" or raw_type == "prop" then
        return "prop"
    end
    return nil
end

-- ============================================================================
-- High-Level Entity Abstraction
-- ============================================================================
local Entity = {}
Entity.__index = function(t, k)
    local method = Entity[k]
    if method ~= nil then return method end
    if k == "radius" then return entity_module.get_radius(t) end
    local props = rawget(t, "properties")
    if props ~= nil then
        return props[k]
    end
    return nil
end

function Entity:is_local_player()
    return loci_ctx ~= nil and self.id == loci_ctx.my_entity_id and loci_ctx.entities[self.id] == self
end

function Entity:is_projectile()
    return self.entity_type == "projectile"
end

function Entity:is_player()
    return self.entity_type == "player"
end

function Entity:is_npc()
    return self.entity_type == "npc"
end

function Entity:is_prop()
    return self.entity_type == "prop"
end

function Entity:distance_to(other_or_pos)
    if not other_or_pos then return 0 end
    local ox = other_or_pos.x or 0
    local oy = other_or_pos.y or 0
    local dx = self.x - ox
    local dy = self.y - oy
    return math.sqrt(dx * dx + dy * dy)
end

function Entity:get(prop_name, default_value)
    local props = rawget(self, "properties")
    if props and props[prop_name] ~= nil then
        return props[prop_name]
    end
    return default_value
end

function entity_module.get_radius(entity, default_radius)
    local radius = rawget(entity, "radius") or (entity.get and tonumber(entity:get("radius")))
    local netcode = loci_ctx and loci_ctx.netcode
    return radius or default_radius or (netcode and netcode.default_entity_radius) or 2.0
end

Entity.get_radius = entity_module.get_radius
entity_module.Entity = Entity

function entity_module.new_entity(id, blueprint, entity_type)
    local ent = {
        id = assert(ids.normalize(id)),
        name = blueprint,
        blueprint = blueprint,
        entity_type = entity_module.normalize_entity_type(entity_type) or (entity_type == nil and "prop" or "unknown"),
        x = 0,
        y = 0,
        vx = 0,
        vy = 0,
        server_x = nil,
        server_y = nil,
        server_vx = 0,
        server_vy = 0,
        _error_x = 0,
        _error_y = 0,
        properties = {}
    }
    setmetatable(ent, Entity)
    return ent
end

local function sorted_entities(ctx)
    if not ctx._entities_list_cache then
        local list = {}
        for _, e in pairs(ctx.entities) do
            table.insert(list, e)
        end
        table.sort(list, function(a,b) return ids.compare_ids(a.id, b.id) end)
        ctx._entities_list_cache = list
    end

    return ctx._entities_list_cache
end

-- Return a pooled shallow copy to prevent internal cache mutation.
function entity_module.get_entities(ctx)
    ctx = ctx or loci_ctx
    if not ctx then return {} end
    local cache = sorted_entities(ctx)
    if not ctx._public_entities_list then
        ctx._public_entities_list = {}
    end

    local public_list = ctx._public_entities_list
    for i = 1, #public_list do
        public_list[i] = nil
    end
    for i = 1, #cache do
        public_list[i] = cache[i]
    end

    return public_list
end

function entity_module.get_entities_by_blueprint(ctx, blueprint_name)
    ctx = ctx or loci_ctx
    if not ctx then return {} end
    local list = {}
    for _, e in ipairs(sorted_entities(ctx)) do
        if e.blueprint == blueprint_name then
            table.insert(list, e)
        end
    end
    return list
end

function entity_module.get_entities_by_type(ctx, type_name)
    ctx = ctx or loci_ctx
    if not ctx then return {} end
    local target = entity_module.normalize_entity_type(type_name)
    if not target then return {} end
    local list = {}
    for _, e in ipairs(sorted_entities(ctx)) do
        if e.entity_type == target then
            table.insert(list, e)
        end
    end
    return list
end

function entity_module.get_projectiles(ctx)
    return entity_module.get_entities_by_type(ctx, "projectile")
end

function entity_module.get_entities_in_radius(ctx, center_x, center_y, radius)
    ctx = ctx or loci_ctx
    if not ctx then return {} end
    local list = {}
    local r2 = radius * radius
    for _, e in ipairs(sorted_entities(ctx)) do
        local dx = e.x - center_x
        local dy = e.y - center_y
        if (dx * dx + dy * dy) <= r2 then
            table.insert(list, e)
        end
    end
    return list
end

function entity_module.get_my_entity(ctx)
    ctx = ctx or loci_ctx
    if ctx and ctx.my_entity_id then
        return ctx.entities[ctx.my_entity_id]
    end
    return nil
end

function entity_module.get_globals(ctx)
    ctx = ctx or loci_ctx
    return ctx and ctx.globals or {}
end

function entity_module.sync_properties(owner, raw_props, is_new, on_changed)
    local seen = {}
    if raw_props then
        for _, prop in ipairs(raw_props) do
            local key = prop.key == nil and "" or prop.key
            local val = prop.value == nil and "" or prop.value
            seen[key] = true
            local casted_val = entity_module.cast_property_value(val)
            local old_val = owner.properties[key]
            if old_val ~= casted_val then
                owner.properties[key] = casted_val
                if not is_new and on_changed then
                    on_changed(owner, key, old_val, casted_val)
                end
            end
        end
    end

    local to_remove = {}
    for k in pairs(owner.properties) do
        if not seen[k] then
            table.insert(to_remove, k)
        end
    end
    table.sort(to_remove)
    for _, k in ipairs(to_remove) do
        if not is_new and on_changed then on_changed(owner, k, owner.properties[k], nil) end
        owner.properties[k] = nil
    end
end

return entity_module
