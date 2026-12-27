-- v0.7.1 wire contract, independent of either distributed descriptor.
-- Each array index is the field number. The same map drives the uint64 audit.
local modname = ... or "loci.network.contract"
local prefix = modname:match("^(.-)network%.contract$") or "loci."
local ids = require(prefix .. "uint64")
local contract = {}

local messages = {
    Vector2 = { {"x_bits","sint32"}, {"y_bits","sint32"} },
    JoinIntent = {
        {"player_name","string"}, {"schema_version","uint32"}, {"session_token","string"},
        {"client_capabilities","uint32"}, {"access_token","string"},
    },
    DisconnectIntent = { {"reason","string"} },
    MoveIntent = { {"direction","Vector2"} },
    MoveToPositionIntent = { {"target_position","Vector2"} },
    ActionIntent = { {"ability_id","uint32"}, {"target_direction","Vector2"} },
    PingIntent = { {"client_rtt_us","uint32"} },
    ObstacleSyncRequest = { {"expected_version","uint32"}, {"missing_chunks","uint32","packed"} },
    ClientIntent = {
        {"move","MoveIntent",nil,"intent"}, {"move_to_pos","MoveToPositionIntent",nil,"intent"},
        {"action","ActionIntent",nil,"intent"}, {"ping","PingIntent",nil,"intent"},
        {"join","JoinIntent",nil,"intent"}, {"disconnect","DisconnectIntent",nil,"intent"},
        {"obstacle_sync","ObstacleSyncRequest",nil,"intent"},
    },
    GamePacket = {
        {"sequence_id","uint64"}, {"timestamp","uint64"}, {"intent","ClientIntent"},
        {"room_id","uint64"}, {"session_epoch","uint32"}, {"ack_snapshot_tick","uint64"},
        {"request_keyframe","bool"},
    },
    Property = { {"key","string"}, {"value","string"} },
    EntityState = {
        {"id","uint64"}, {"name","string"}, {"position","Vector2"}, {"velocity","Vector2"},
        {"entity_type","EntityType"}, {"properties","Property","repeated"}, {"radius_bits","sint32"},
    },
    ActionBroadcast = { {"entity_id","uint64"}, {"ability_id","uint32"}, {"target_direction","Vector2"} },
    StaticObstacleState = {
        {"id","uint64"}, {"blueprint","string"}, {"shape","ObstacleShape"}, {"position","Vector2"},
        {"width_bits","sint32"}, {"height_bits","sint32"}, {"radius_bits","sint32"},
        {"is_solid","bool"}, {"collision_type","string"}, {"properties","Property","repeated"},
    },
    WorldState = {
        {"tick","uint64"}, {"timestamp","uint64"}, {"entities","EntityState","repeated"},
        {"globals","Property","repeated"}, {"actions","ActionBroadcast","repeated"},
        {"match_state","MatchLifecycleState"}, {"match_winner","string"},
        {"obstacles","StaticObstacleState","repeated"}, {"obstacles_version","uint32"},
        {"is_delta","bool"}, {"baseline_tick","uint64"},
    },
    ObstacleSyncChunk = {
        {"obstacles_version","uint32"}, {"chunk_index","uint32"}, {"chunk_count","uint32"},
        {"obstacles","StaticObstacleState","repeated"},
    },
    WorldStateFragment = {
        {"tick","uint64"}, {"fragment_index","uint32"}, {"fragment_count","uint32"}, {"payload","bytes"},
    },
    Pong = {
        {"client_sequence_id","uint64"}, {"client_timestamp","uint64"},
        {"server_tick","uint64"}, {"server_hold_us","uint32"},
    },
    ServerResponse = {
        {"sequence_id","uint64"}, {"status","string"}, {"session_token","string"},
        {"room_id","uint64"}, {"session_epoch","uint32"}, {"entity_id","uint64"},
    },
    ServerPacket = {
        {"sequence_id","uint64"}, {"world_state","WorldState",nil,"payload"},
        {"response","ServerResponse",nil,"payload"}, {"ack_movement_sequence_id","uint64"},
        {"obstacle_sync","ObstacleSyncChunk",nil,"payload"},
        {"world_state_fragment","WorldStateFragment",nil,"payload"}, {"pong","Pong",nil,"payload"},
        {"room_id","uint64"}, {"session_epoch","uint32"},
    },
}

local enums = {
    EntityType = {"PLAYER", "NPC", "PROP", "PROJECTILE"},
    MatchLifecycleState = {"MATCH_RUNNING", "MATCH_PAUSED", "MATCH_ENDED"},
    ObstacleShape = {"OBSTACLE_AABB", "OBSTACLE_CIRCLE"},
}

-- The native decoder accepts a valid prefix followed by a truncated tag.
-- Check framing through each known nested message before allowing effects.
-- Read tags and lengths as uint32. Skip uint64 values without converting
-- them to Lua numbers (the private codec handles their exact values).
local function varint(data, pos, limit, wide)
    local value, factor = 0, 1
    for n = 1, (wide and 10 or 5) do
        if pos > limit then return end
        local byte = data:byte(pos)
        if (n == 10 and byte > 1) or (not wide and n == 5 and byte > 15) then return end
        if not wide then value = value + (byte % 128) * factor end
        pos, factor = pos + 1, factor * 128
        if byte < 128 then return pos, value end
    end
end

local function framed(fields, data, pos, limit)
    while pos <= limit do
        local tag
        pos, tag = varint(data, pos, limit)
        if not pos or tag < 8 then return false end
        local spec = fields[math.floor(tag / 8)]
        local kind = spec and spec[2]
        local wire = tag % 8
        if kind then
            local nested = messages[kind] or kind == "string" or kind == "bytes"
            if wire ~= (nested and 2 or 0) then return false end
        end
        if wire == 0 then
            local value
            pos, value = varint(data, pos, limit, not kind or kind == "uint64")
            if not pos or (enums[kind] and not enums[kind][value+1]) then return false end
        elseif wire == 2 then
            local size
            pos, size = varint(data, pos, limit)
            if not pos or size > limit - pos + 1 then return false end
            if messages[kind] and not framed(messages[kind], data, pos, pos+size-1) then return false end
            pos = pos + size
        elseif wire == 1 or wire == 5 then
            pos = pos + (wire == 1 and 8 or 4)
        else
            return false
        end
    end
    return pos == limit + 1
end

function contract.framed(name, data)
    return framed(messages[name], data, 1, #data)
end

function contract.validate(pb)
    for name, entries in pairs(enums) do
        local full = ".loci2d." .. name
        assert(select(3, pb.type(full)) == "enum", full)
        for i, label in ipairs(entries) do
            assert(pb.field(full, i - 1) == label, full .. "." .. label)
        end
        for label, value in pb.fields(full) do
            assert(entries[value + 1] == label, full .. "." .. label)
        end
    end
    for name, fields in pairs(messages) do
        local full = ".loci2d." .. name
        assert(select(3, pb.type(full)) == "message", full)
        for number, spec in ipairs(fields) do
            local key, kind, label, group = unpack(spec, 1, 4)
            if messages[kind] or enums[kind] then kind = ".loci2d." .. kind end
            local actual, tag, ty, default, cardinality, oneof, index = pb.field(full, key)
            assert(actual == key and tag == number and pb.field(full, number) == key
                and ty == kind and default == nil and cardinality == (label or "optional")
                and oneof == group and (not group or index == 0), full .. "." .. key)
        end
        for key, tag in pb.fields(full) do
            assert(fields[tag] and fields[tag][1] == key, full .. "." .. key)
        end
    end
    -- Verify proto3 scalar omission on the actual loaded types as well.
    assert(pb.encode("loci2d.ServerResponse", {entity_id = 0}) == "", "entity_id default")
    assert(pb.encode("loci2d.ServerPacket", {ack_movement_sequence_id = 0}) == "", "ACK default")
end

-- Build only the paths that can contain uint64 values. Property strings,
-- binary fragments, uint32 epochs and obstacle versions pass through untouched.
local paths = {}
local function collect(name)
    if paths[name] then return paths[name] end
    local fields = {}
    for _, spec in ipairs(messages[name]) do
        local kind = spec[2]
        if kind == "uint64" or (messages[kind] and next(collect(kind))) then
            fields[#fields + 1] = spec
        end
    end
    paths[name] = fields
    return fields
end
for name in pairs(messages) do collect(name) end

local function convert(name, input, encoding)
    local output = input
    if encoding then
        output = {}
        for k, v in pairs(input) do output[k] = v end
    end
    for _, spec in ipairs(paths[name]) do
        local key, kind, label = spec[1], spec[2], spec[3]
        local value = rawget(input, key)
        if value ~= nil then
            if kind == "uint64" then
                if not encoding and type(value) == "string" and value:sub(1, 1) == "#" then
                    value = value:sub(2)
                end
                value = assert(ids.normalize(value))
                output[key] = encoding and type(value) == "string" and "#" .. value or value
            elseif label == "repeated" then
                local list = encoding and {} or value
                for i, item in ipairs(value) do list[i] = convert(kind, item, encoding) end
                output[key] = list
            else
                output[key] = convert(kind, value, encoding)
            end
        end
    end
    return output
end

function contract.convert(full, message, encoding)
    local name = full:match("^%.?loci2d%.(%w+)$")
    assert(paths[name], "unknown SDK message")
    return convert(name, message, encoding)
end

-- Only for a decoded snapshot/fragment with an already established profile.
-- nil means unavailable, never a zero inferred from a peer's capabilities.
function contract.movement_ack(packet, profile)
    if profile == "LEGACY_UNSCOPED" then return nil end
    assert(profile == "SCOPED_ID" or profile == "SCOPED_NAME", "unknown profile")
    assert(packet.world_state or packet.world_state_fragment, "expected snapshot")
    local ack = packet.ack_movement_sequence_id
    if ack == nil then return 0 end
    return assert(ids.normalize(ack))
end

return contract
