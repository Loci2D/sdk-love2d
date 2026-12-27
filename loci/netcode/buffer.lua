-- ============================================================================
-- Loci2D - Snapshot Buffer Module
-- Circular buffer recording authoritative world snapshots for interpolation.
-- ============================================================================

local buffer_module = {}

function buffer_module.record_snapshot(snapshot_buffer, tick, receive_time, entities, max_history, version)
    max_history = max_history or 20
    local snap_entities = {}
    for id, ent in pairs(entities) do
        snap_entities[id] = {
            x = ent.server_x or 0,
            y = ent.server_y or 0,
            vx = ent.server_vx or 0,
            vy = ent.server_vy or 0
        }
    end

    table.insert(snapshot_buffer, {
        tick = tick or 0,
        receive_time = receive_time,
        obstacles_version = version,
        entities = snap_entities
    })

    while #snapshot_buffer > max_history do
        table.remove(snapshot_buffer, 1)
    end
end

-- Callers may edit their copy without changing authoritative interpolation.
function buffer_module.copy(buffer)
    local result = {}
    for i, snapshot in ipairs(buffer) do
        local entities = {}
        for id, e in pairs(snapshot.entities) do
            entities[id] = {x=e.x, y=e.y, vx=e.vx, vy=e.vy}
        end
        result[i] = {tick=snapshot.tick, receive_time=snapshot.receive_time,
            obstacles_version=snapshot.obstacles_version, entities=entities}
    end
    return result
end

function buffer_module.clear(snapshot_buffer)
    for i = 1, #snapshot_buffer do
        snapshot_buffer[i] = nil
    end
end

return buffer_module
