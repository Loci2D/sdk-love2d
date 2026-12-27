-- ============================================================================
-- Loci2D - Love2D Client SDK Facade (ADR 0001–0006)
-- High-level abstraction layer over UDP sockets, Protobuf, and Netcode.
-- ============================================================================

-- Dynamic submodule loading with package prefix preservation
local modname = ... or "loci"
local prefix = (modname:match("^(.-)init$") or (modname .. ".")):gsub("%.+$", ".")

local ids = require(prefix .. "uint64")
local entity_mod = require(prefix .. "entity")
local obstacle_mod = require(prefix .. "obstacle")
local clock = require(prefix .. "clock")
local protocol_mod = require(prefix .. "network.protocol")
local session = require(prefix .. "network.session")
local snapshots = require(prefix .. "network.snapshots")
local geometry = require(prefix .. "network.geometry")
local buffer_mod = require(prefix .. "netcode.buffer")
local interp_mod = require(prefix .. "netcode.interpolation")
local pred_mod = require(prefix .. "netcode.prediction")
local recon_mod = require(prefix .. "netcode.reconciler")
local stats_mod = require(prefix .. "telemetry.stats")
local overlay_mod = require(prefix .. "telemetry.overlay")
local exporter_mod = require(prefix .. "telemetry.exporter")

local loci = {
    -- Metadata
    VERSION = "0.6.9",
    COMPATIBLE_ENGINE_VERSION = "0.6.x",
    SCHEMA_VERSION = 1,
    entities = {},
    obstacles = {},
    globals = {},
    my_entity_id = nil,
    match_state = "running",
    match_winner = "",
    server_tick_rate = tonumber(os.getenv and (os.getenv("LOCI_TICK_RATE") or os.getenv("TICK_RATE"))) or 30.0,

    -- Netcode & Latency Compensation Configuration (ADR 0001, ADR 0002 & ADR 0003)
    netcode = {
        prediction_enabled = true,
        obstacle_collision_prediction = true, -- Resolve predicted movement against solid obstacles
        default_entity_radius = 2.0,      -- Matches server default entity collider radius
        interpolation_delay = 0.050,      -- 50ms buffer (safe for 30Hz LAN Wi-Fi)
        reconciliation_threshold = 2.0,    -- 2px tolerance
        snap_threshold = 50.0,             -- 50px max error before hard snap
        error_decay_rate = 15.0,           -- Exponential error smoothing
        default_move_speed = 3.0,          -- Default units/tick

        -- Resilience & Reconnection (ADR 0002 & ADR 0003)
        prediction_timeout = 0.500,       -- 500ms max silence before pausing prediction (absorbs Wi-Fi micro-stalls, stops ghosting)
        intent_keepalive_interval = 0.100,-- 100ms MoveIntent retransmission cadence while moving (UDP uplink reliability)
        stop_redundancy_count = 3,        -- Redundant stop packets emitted on transition to (0, 0)
        heartbeat_interval = 0.400,       -- 400ms heartbeat cadence (~2.5 pings/sec)
        connection_timeout = 4.0,         -- 4.0s silence threshold before declaring disconnect
        auto_reconnect = true,            -- Automatically re-join session upon packet loss eviction
        auto_export_csv_on_quit = false,

        -- Diagnostic & synthetic testing
        simulate_packet_loss = 0.0,       -- 0.0 to 1.0 (e.g. 0.15 = 15% random drop)
        simulate_latency = 0.0,           -- Simulated delay in seconds (e.g. 0.050 = 50ms)
        simulate_jitter = 0.0,            -- Simulated +/- jitter range in seconds (e.g. 0.020 = +/-20ms)
    },

    -- Network Telemetry (PR #2)
    show_debug_overlay = false,
    network_stats = stats_mod and stats_mod.new({ capacity = 120 }) or nil,

    -- Callbacks
    on_entity_spawned = function(entity) end,
    on_entity_despawned = function(entity_id, last_entity) end,
    on_property_changed = function(entity, key, old_val, new_val) end,
    on_obstacle_spawned = function(obstacle) end,
    on_obstacle_destroyed = function(obstacle_id, obstacle) end,
    on_obstacle_property_changed = function(obstacle, key, old_val, new_val) end,
    on_match_state_changed = function(state, winner) end,
    on_action_cast = function(entity, ability_id, dir_x, dir_y) end,
    on_intent_rejected = function(reason) end,
    on_connection_lost = function(reason, context) end,
    on_connection_failed = function(code, reason, context) end,
    on_reconnected = function(entity_id) end,

    -- Internal
    _sequence_id = 0,
    _last_heartbeat_time = 0,
    _last_move_sent_time = nil,
    _last_stop_send_time = 0,
    _stop_redundancy_remaining = 0,
    _was_incapacitated_with_move = false,
    _active_move_cleared_by_timeout = false,
    _last_state_tick = nil,
    _last_state_timestamp = nil,
    _last_state_received_time = nil,
    _last_packet_received_time = nil,
    _entities_list_cache = nil,
    _obstacles_list_cache = nil,
    _public_obstacles_list = nil,
    _snapshot_buffer = {},
    _max_snapshot_history = 20,
    _prediction_handler = nil,
    _active_move_dx = 0,
    _active_move_dy = 0,
}

-- Bind context so Entity and Obstacle metatables can inspect loci state
entity_mod.bind_context(loci)
obstacle_mod.bind_context(loci)

function loci._now()
    if loci._mock_time then return loci._mock_time end
    if not loci._clock then loci._clock = clock.new() end
    return loci._clock()
end

function loci._reset_world()
    loci.my_entity_id = nil
    loci.entities, loci.globals = {}, {}
    loci._entities_list_cache = nil
    loci.match_state, loci.match_winner = "running", ""
    loci.obstacles = {}
    loci._obstacles_list_cache = nil
    loci._snapshot_buffer = {}
    loci._active_move_dx = 0
    loci._active_move_dy = 0
    loci._last_move_sent_time = nil
    loci._last_stop_send_time = 0
    loci._stop_redundancy_remaining = 0
    loci._was_incapacitated_with_move = false
    loci._active_move_cleared_by_timeout = false
    loci._last_state_tick = nil
    loci._last_state_timestamp = nil
    loci._last_state_received_time = nil
    loci._last_packet_received_time = nil
    loci._last_heartbeat_time = 0
end

function loci.get_server_tick_rate()
    return loci.server_tick_rate or 30.0
end

function loci.set_server_tick_rate(rate)
    local r = tonumber(rate)
    if r and r > 0 then
        loci.server_tick_rate = r
    end
end

function loci.set_prediction_handler(fn)
    loci._prediction_handler = fn
end

function loci.get_snapshot_buffer()
    return buffer_mod.copy(loci._snapshot_buffer)
end

function loci.get_session_token()
    return loci._active and loci._active.token or loci._staged_token
end

function loci.set_session_token(token)
    if token ~= nil and type(token) ~= "string" then return false end
    loci._staged_token = token ~= "" and token or nil
    return true
end

function loci.get_room_id()
    local a = loci._active
    return a and a.room ~= 0 and a.room or nil
end

function loci.connect_with(options)
    return session.start(loci, options, false)
end

function loci.resume_with(options)
    return session.start(loci, options, true)
end

function loci.connect(host, port, player_name, base_path, tick_rate, session_token)
    return loci.connect_with({host = host, port = port, player_name = player_name,
        base_path = base_path, tick_rate = tick_rate, session_token = session_token})
end

function loci.resume(host, port, player_name, session_token, base_path, tick_rate)
    return loci.resume_with({host = host, port = port, player_name = player_name,
        base_path = base_path, tick_rate = tick_rate, session_token = session_token})
end

function loci.disconnect(reason)
    session.disconnect(loci, reason)
end

function loci._settle()
    return session.settle(loci)
end

function loci._incapacitated()
    return pred_mod.is_incapacitated(loci.get_my_entity(), loci._last_state_tick)
end

local function command_owner()
    local a = loci._active
    if not protocol_mod.playable(a) then return end
    local revision = a.revision
    loci._settle()
    if not protocol_mod.playable(a) or revision ~= a.revision then return end
    if not ids.increment(loci._sequence_id) then
        session.fail(loci, a, "sequence_unavailable")
        return
    end
    return a
end

function loci._send_intent(intent)
    local a = loci._active
    if not a or not (intent.ping or intent.move or intent.action) then return false end
    local ok, err = protocol_mod.send_intent(loci, a, intent)
    if err == "sequence_unavailable" then session.fail(loci, a, err) end
    return ok, err
end

function loci._send_move_packet(dx, dy)
    loci._send_intent({ move = { direction = { x_bits = entity_mod.float_to_bits(dx), y_bits = entity_mod.float_to_bits(dy) } } })
end

function loci.send_move(dir_x, dir_y)
    local dx = tonumber(dir_x) or 0
    local dy = tonumber(dir_y) or 0
    if not (math.abs(dx) < math.huge and math.abs(dy) < math.huge) then return end
    local a = command_owner()
    if not a then return end
    a.decision = {}
    local prev_dx = loci._active_move_dx or 0
    local prev_dy = loci._active_move_dy or 0
    loci._active_move_dx = dx
    loci._active_move_dy = dy
    loci._active_move_cleared_by_timeout = false
    loci._was_incapacitated_with_move = false

    local now_sec = loci._now()
    loci._last_move_sent_time = now_sec

    if dx == 0 and dy == 0 then
        if a.fresh_input or prev_dx ~= 0 or prev_dy ~= 0 then
            local red_count = (loci.netcode and loci.netcode.stop_redundancy_count) or 3
            loci._stop_redundancy_remaining = math.max(0, red_count - 1)
            loci._last_stop_send_time = now_sec
        else
            loci._stop_redundancy_remaining = 0
        end
    else
        loci._stop_redundancy_remaining = 0
    end

    a.fresh_input = false

    -- Immediate local velocity update for client prediction (Phase 2 - ADR 0001)
    if loci.netcode and loci.netcode.prediction_enabled and loci.my_entity_id and not geometry.blocked(a) then
        local my_ent = loci.entities[loci.my_entity_id]
        if my_ent then
            pred_mod.update_immediate_velocity(my_ent, dx, dy, loci.netcode.default_move_speed)
        end
    end

    loci._send_move_packet(dx, dy)
end

function loci.send_action(ability_id, dir_x, dir_y, preserve_magnitude)
    if not command_owner() then return end
    local aid = tonumber(ability_id) or 0
    local dx = tonumber(dir_x) or 0
    local dy = tonumber(dir_y) or 0
    local len = math.sqrt(dx * dx + dy * dy)

    if dx ~= dx or dy ~= dy or len ~= len or len == math.huge or len <= 0 then
        dx = 0
        dy = 0
    elseif (not preserve_magnitude) or len > 1.0 then
        dx = dx / len
        dy = dy / len
    end

    loci._send_intent({ action = { ability_id = aid, target_direction = { x_bits = entity_mod.float_to_bits(dx), y_bits = entity_mod.float_to_bits(dy) } } })
end

function loci.send_action_scaled(ability_id, dir_x, dir_y)
    loci.send_action(ability_id, dir_x, dir_y, true)
end

function loci.send_action_at_position(ability_id, aim_x, aim_y)
    local my_ent = loci.get_my_entity()
    if not my_ent then return end

    local dx = (tonumber(aim_x) or 0) - (my_ent.x or 0)
    local dy = (tonumber(aim_y) or 0) - (my_ent.y or 0)
    loci.send_action(ability_id, dx, dy)
end

function loci.send_action_direction(ability_id, dir_x, dir_y)
    loci.send_action(ability_id, dir_x, dir_y)
end

function loci.get_entities()
    return entity_mod.get_entities(loci)
end

function loci.get_entities_by_blueprint(blueprint_name)
    return entity_mod.get_entities_by_blueprint(loci, blueprint_name)
end

function loci.get_entities_by_type(entity_type)
    return entity_mod.get_entities_by_type(loci, entity_type)
end

function loci.get_projectiles()
    return entity_mod.get_projectiles(loci)
end

function loci.get_entities_in_radius(center_x, center_y, radius)
    return entity_mod.get_entities_in_radius(loci, center_x, center_y, radius)
end

function loci.get_my_entity()
    if protocol_mod.playable(loci._active) then return entity_mod.get_my_entity(loci) end
    return nil
end

function loci.get_input_revision()
    local a = loci._active
    if protocol_mod.playable(a) then return a.revision end
    return nil
end

function loci.get_globals()
    return entity_mod.get_globals(loci)
end

function loci.get_obstacles()
    return obstacle_mod.get_obstacles(loci)
end

function loci.get_obstacle(id)
    return obstacle_mod.get_obstacle(loci, id)
end

function loci.get_obstacles_by_blueprint(blueprint_name)
    return obstacle_mod.get_obstacles_by_blueprint(loci, blueprint_name)
end

function loci.get_solid_obstacles()
    return obstacle_mod.get_solid_obstacles(loci)
end

function loci.get_obstacles_in_radius(center_x, center_y, radius)
    return obstacle_mod.get_obstacles_in_radius(loci, center_x, center_y, radius)
end

function loci._interpolate_remote_entity(entity, render_time, tick_rate, now)
    interp_mod.interpolate_remote_entity(entity, loci._snapshot_buffer, render_time, tick_rate, loci.netcode and loci.netcode.snap_threshold, now)
end

function loci._dispatch_raw_packet(data, udp, received)
    local owner = loci._active or loci._candidate
    if owner then session.dispatch(loci, data, udp or owner.udp, received) end
end

function loci.update(dt)
    if not loci._active and not loci._candidate then return end
    local now = loci._settle()
    local tick_rate = loci.server_tick_rate or 30.0
    local render_time = now - ((loci.netcode and loci.netcode.interpolation_delay) or 0.050)

    -- Check prediction starvation (ADR 0002 & ADR 0003 Prediction Horizon)
    local pred_timeout = (loci.netcode and loci.netcode.prediction_timeout) or 0.500
    local prediction_starved = pred_mod.is_prediction_starved(loci._last_state_received_time, now, pred_timeout)

    local owner = loci._active
    for _, entity in pairs(loci.entities) do
        if loci.my_entity_id and entity.id == loci.my_entity_id then
            if geometry.blocked(owner) then
                entity.x, entity.y = entity.server_x, entity.server_y
                entity.vx, entity.vy = entity.server_vx, entity.server_vy
                entity._error_x, entity._error_y = 0, 0
            elseif loci.netcode and loci.netcode.prediction_enabled then
                local revision = owner.revision
                local valid = pred_mod.predict_local_player(entity, loci, dt, tick_rate, prediction_starved)
                if owner ~= loci._active or revision ~= owner.revision then break end
                if valid ~= false then
                    recon_mod.decay_error(entity, dt, loci.netcode.error_decay_rate or 15.0)
                end
            else
                pred_mod.lerp_server_fallback(entity, dt, tick_rate, (loci.netcode and loci.netcode.snap_threshold) or 50.0, prediction_starved)
            end
        elseif not owner or entity.id ~= owner.id then
            interp_mod.interpolate_remote_entity(entity, loci._snapshot_buffer, render_time, tick_rate, (loci.netcode and loci.netcode.snap_threshold) or 50.0, now)
        end
    end

    if loci._active or loci._candidate then session.update(loci, loci._settle()) end
end

local function sorted_ids(map)
    local keys = {}
    for id in pairs(map) do keys[#keys+1] = id end
    table.sort(keys, ids.compare_ids)
    return keys
end

local function validate_properties(props)
    local keys = {}
    for _, prop in ipairs(props or {}) do
        if type(prop) ~= "table" then return false end
        local key = prop.key == nil and "" or prop.key
        if type(key) ~= "string" or keys[key] then return false end
        keys[key] = true
    end
    return true
end

local function validate_world(state)
    if not validate_properties(state.globals) then return false end
    local seen_entities = {}
    for _, raw in ipairs(state.entities or {}) do
        if type(raw) ~= "table" then return false end
        local id = ids.normalize(raw.id)
        if not id or id == 0 or seen_entities[id] then return false end
        if not entity_mod.normalize_entity_type(raw.entity_type or 0) then return false end
        if not validate_properties(raw.properties) then return false end
        seen_entities[id] = true
    end
    local seen_obstacles = {}
    for _, raw_obs in ipairs(state.obstacles or {}) do
        if type(raw_obs) ~= "table" then return false end
        local obs_id = ids.normalize(raw_obs.id or 0)
        if not obs_id or seen_obstacles[obs_id] then return false end
        if not validate_properties(raw_obs.properties) then return false end
        seen_obstacles[obs_id] = true
    end
    for _, act in ipairs(state.actions or {}) do
        if type(act) ~= "table" then return false end
    end
    return true
end

-- Resolve against this entire full state, never an old entity table. Once
-- resolved even a legacy name binding is pinned to its original player ID.
local function resolve_player(a, entities)
    local player
    for _, raw in ipairs(entities or {}) do
        local id = ids.normalize(raw.id)
        if entity_mod.normalize_entity_type(raw.entity_type or 0) == "player" then
            if a.id == id then
                player = id
            elseif not a.id and raw.name == a.name then
                if player then return false, "ambiguous_identity" end
                player = id
            end
        end
    end
    return true, player
end

local function notifications()
    local events = {}
    local function queue(fn, ...)
        if fn then events[#events+1] = {fn = fn, n = select("#", ...), ...} end
    end
    return events, queue
end

local function dispatch_events(a, revision, committed, live, events)
    for _, event in ipairs(events) do
        if loci._active ~= a or revision ~= a.revision or committed ~= loci._last_state_tick
            or live ~= a.geometry.live then break end
        local ok = pcall(event.fn, unpack(event, 1, event.n))
        loci._settle()
        if not ok and event.fn == loci.on_entity_despawned then
            print("[Warning] on_entity_despawned callback error")
        end
    end
end

function loci._apply_obstacles(list, queue)
    queue = queue or function() end
    local function obstacle_changed(...) queue(loci.on_obstacle_property_changed, ...) end
    -- Ingest and diff static obstacles
    local new_obstacles = {}
    for _, raw_obs in ipairs(list) do
        local obs_id = assert(ids.normalize(raw_obs.id or 0))
        local obs = loci.obstacles[obs_id]
        local is_new = false
        if not obs then
            is_new = true
            obs = obstacle_mod.new_obstacle(obs_id, raw_obs.blueprint)
        end

        obstacle_mod.apply_snapshot(obs, raw_obs)
        entity_mod.sync_properties(obs, raw_obs.properties, is_new, obstacle_changed)

        if is_new then
            loci.obstacles[obs_id] = obs
            loci._obstacles_list_cache = nil
            if loci.on_obstacle_spawned then
                queue(loci.on_obstacle_spawned, obs)
            end
        end

        new_obstacles[obs_id] = true
    end

    -- Destroy obstacles not in the new state
    for _, id in ipairs(sorted_ids(loci.obstacles)) do
        local obs = loci.obstacles[id]
        if not new_obstacles[id] then
            if loci.on_obstacle_destroyed then
                queue(loci.on_obstacle_destroyed, id, obs)
            end
            loci.obstacles[id] = nil
            loci._obstacles_list_cache = nil
        end
    end
end

function loci._publish_obstacles(a, list)
    local events, queue = notifications()
    loci._apply_obstacles(list, queue)
    dispatch_events(a, a.revision, loci._last_state_tick, a.geometry.live, events)
end

function loci._handle_world_state(state, ack, received, processed)
    local a = loci._active
    if not a or (state.is_delta and not a.delta) then return end
    if a.versioned and state.obstacles and #state.obstacles > 0 then return end
    local now = processed or state._receive_time or loci._now()
    local tick, timestamp
    if state.tick ~= nil then
        tick = ids.normalize(state.tick)
        if not tick then return end
    end
    if state.timestamp ~= nil then
        timestamp = ids.normalize(state.timestamp)
        if not timestamp then return end
    end
    if not validate_world(state) then return end
    if state.is_delta then
        local base = ids.normalize(state.baseline_tick or 0)
        if not tick or not base or base == 0 or not ids.compare_ids(base, tick) then return end
        state.baseline_tick = base
    end
    if not snapshots.consistent(a, tick, ack) then return end

    -- Feed NetworkStats telemetry (PR #2)
    if loci.network_stats then
        loci.network_stats:record_snapshot(tick, now)
        local fps = 60.0
        if love and love.timer and love.timer.getFPS then
            fps = love.timer.getFPS()
        end
        loci.network_stats:record_telemetry_row(math.floor(now * 1000), tick, fps)
    end

    -- Count stale packets in telemetry without applying their world state.
    if tick and loci._last_state_tick and not ids.compare_ids(loci._last_state_tick, tick) then
        return
    end
    local dynamic, category = snapshots.materialize(a, state, tick, now)
    if not dynamic then return category end
    local valid, player = resolve_player(a, state.entities)
    if not valid then
        if player then session.fail(loci, a, player) end
        return
    end
    a.id = a.id or player
    if not session.world(loci, a, tick, player, ack, received or now, now) then return end

    snapshots.commit(a, dynamic, tick)
    geometry.anchor(a, state, now)

    -- Collect notifications during ingestion so every handler observes the
    -- new world and a reentrant disconnect cannot resume a stale commit.
    local events, queue = notifications()
    local function changed(...) queue(loci.on_property_changed, ...) end

    -- Store globals with auto-type casting
    loci.globals = {}
    if state.globals then
        for _, prop in ipairs(state.globals) do
            local key = prop.key == nil and "" or prop.key
            local val = prop.value == nil and "" or prop.value
            loci.globals[key] = entity_mod.cast_property_value(val)
        end
        -- Auto-detect server tick rate if published in globals
        local pub_rate = tonumber(loci.globals["tick_rate"] or loci.globals["server_tick_rate"])
        if pub_rate and pub_rate > 0 then
            loci.server_tick_rate = pub_rate
        end
    end

    -- Auto-detect server tick rate from authoritative timestamp and tick delta
    if tick ~= nil then
        if timestamp and timestamp ~= 0 then
            if loci._last_state_tick and loci._last_state_timestamp then
                local dticks = ids.delta(tick, loci._last_state_tick)
                local dtime = ids.delta(timestamp, loci._last_state_timestamp)
                if dticks and dtime and dticks > 0 and dtime > 0 then
                    local estimated_rate = math.floor((dticks * 1000.0 / dtime) + 0.5)
                    if estimated_rate >= 10 and estimated_rate <= 240 then
                        loci.server_tick_rate = estimated_rate
                    end
                end
            end
            loci._last_state_timestamp = timestamp
        end
        loci._last_state_tick = tick
    end

    -- Match state synchronization
    if tick or state.match_state ~= nil then
        local state_map = { MATCH_PAUSED = "paused", MATCH_ENDED = "ended", [0] = "running", [1] = "paused", [2] = "ended" }
        local new_state = state_map[state.match_state] or "running"
        local new_winner = state.match_winner or ""
        if loci.match_state ~= new_state or (new_state == "ended" and loci.match_winner ~= new_winner) then
            loci.match_state = new_state
            loci.match_winner = new_winner
            if loci.on_match_state_changed then
                queue(loci.on_match_state_changed, new_state, new_winner)
            end
        end
    end

    -- Ingest and diff entities
    local new_entities = {}
    local continuing_player = player == loci.my_entity_id and player or nil
    local blocked = geometry.blocked(a)

    if state.entities then
        for _, raw_ent in ipairs(state.entities) do
            local entity_id = assert(ids.normalize(raw_ent.id))
            local name = raw_ent.name

            local ent = loci.entities[entity_id]
            local is_new = false
            if not ent then
                is_new = true
                ent = entity_mod.new_entity(entity_id, name, raw_ent.entity_type or 0)
            else
                if tick or (name and name ~= "") then
                    ent.name = name
                    ent.blueprint = name
                end
                ent.entity_type = entity_mod.normalize_entity_type(raw_ent.entity_type or 0) or "unknown"
            end

            local radius_bits = raw_ent.radius_bits or 0
            ent.radius = radius_bits > 0 and entity_mod.bits_to_float(radius_bits) or nil

            -- Reset all four authoritative components together. Never seed a
            -- delta from the presentation or from the live prediction hook.
            ent._presentation_x, ent._presentation_y = nil, nil
            if raw_ent.position or tick then
                raw_ent.position = raw_ent.position or {}
                local nx = entity_mod.bits_to_float(raw_ent.position.x_bits)
                local ny = entity_mod.bits_to_float(raw_ent.position.y_bits)
                ent.server_x = nx
                ent.server_y = ny
                if is_new or (entity_id == player and (not continuing_player or blocked)) then
                    ent.x = nx
                    ent.y = ny
                elseif entity_id == continuing_player and loci.netcode and loci.netcode.prediction_enabled then
                    recon_mod.reconcile_position(ent, nx, ny, loci.netcode.snap_threshold or 50.0, loci.netcode.reconciliation_threshold or 2.0)
                end
            else
                ent.x = ent.x or 0
                ent.y = ent.y or 0
            end

            -- Update Velocity (for interpolation, and timeout-cleared fallback until input resyncs)
            local is_local_predicted = entity_id == continuing_player and not blocked
                and loci.netcode and loci.netcode.prediction_enabled
            local mirror_server_vel = (not is_local_predicted) or (loci._active_move_cleared_by_timeout == true and (loci._active_move_dx or 0) == 0 and (loci._active_move_dy or 0) == 0)

            if raw_ent.velocity then
                local svx = entity_mod.bits_to_float(raw_ent.velocity.x_bits)
                local svy = entity_mod.bits_to_float(raw_ent.velocity.y_bits)
                ent.server_vx = svx
                ent.server_vy = svy
                if mirror_server_vel then
                    ent.vx = svx
                    ent.vy = svy
                end
            else
                ent.server_vx = 0
                ent.server_vy = 0
                if mirror_server_vel then
                    ent.vx = 0
                    ent.vy = 0
                end
            end

            -- Diff properties with auto-casting
            entity_mod.sync_properties(ent, raw_ent.properties, is_new, changed)

            if is_new then
                loci.entities[entity_id] = ent
                loci._entities_list_cache = nil
                if loci.on_entity_spawned then
                    queue(loci.on_entity_spawned, ent)
                end
            end

            new_entities[entity_id] = true
        end
    end

    -- Despawn entities not in the new state
    for _, id in ipairs(sorted_ids(loci.entities)) do
        local ent = loci.entities[id]
        if not new_entities[id] then
            if id ~= loci.my_entity_id then
                if ent.server_x ~= nil then ent.x = ent.server_x end
                if ent.server_y ~= nil then ent.y = ent.server_y end
            end
            queue(loci.on_entity_despawned, id, ent)
            loci.entities[id] = nil
            loci._entities_list_cache = nil
            if loci.my_entity_id == id then
                loci.my_entity_id = nil
            end
        end
    end

    if not a.versioned then loci._apply_obstacles(state.obstacles or {}, queue) end

    -- Process transient action broadcasts
    if state.actions then
        for _, act in ipairs(state.actions) do
            local dir_x, dir_y = 0.0, 0.0
            if act.target_direction then
                dir_x = entity_mod.bits_to_float(act.target_direction.x_bits)
                dir_y = entity_mod.bits_to_float(act.target_direction.y_bits)
            end
            local ent = loci.entities[ids.normalize(act.entity_id)]
            if ent and loci.on_action_cast then
                queue(loci.on_action_cast, ent, act.ability_id or 0, dir_x, dir_y)
            end
        end
    end

    -- Record snapshot in circular buffer for remote entity interpolation (Phase 1 - ADR 0001)
    buffer_mod.record_snapshot(loci._snapshot_buffer, tick, now, loci.entities, loci._max_snapshot_history or 20, state.obstacles_version or 0)

    local notify = session.publish(loci, a, player)
    local revision, committed, live = a.revision, loci._last_state_tick, a.geometry.live
    if notify and loci.on_reconnected then
        pcall(loci.on_reconnected, player)
        loci._settle()
    end
    dispatch_events(a, revision, committed, live, events)
end

-- ============================================================================
-- Network Telemetry & Debug APIs (RFC 3550, RTT, Loss & Overlay)
-- ============================================================================

function loci.get_ping()
    return loci.network_stats and loci.network_stats.rtt or 0
end

function loci.get_rtt()
    return loci.get_ping()
end

function loci.get_jitter()
    return loci.network_stats and loci.network_stats.jitter or 0
end

function loci.get_packet_loss()
    return loci.network_stats and loci.network_stats.loss_pct or 0
end

function loci.get_tick_hz()
    return loci.network_stats and loci.network_stats.tick_hz or 0
end

function loci.get_network_stats()
    if loci.network_stats then
        return loci.network_stats:get_stats()
    end
    return {}
end

function loci.record_rtt(rtt_ms)
    if loci.network_stats then
        loci.network_stats:record_rtt(rtt_ms)
    end
end

function loci.toggle_debug_overlay()
    loci.show_debug_overlay = not loci.show_debug_overlay
    return loci.show_debug_overlay
end

function loci.draw_debug_overlay(x, y)
    overlay_mod.draw_overlay(loci.network_stats, loci.show_debug_overlay, x, y)
end

function loci.draw()
    if loci.show_debug_overlay then
        loci.draw_debug_overlay(10, 10)
    end
end

function loci.export_network_stats_csv(filepath)
    if loci.network_stats then
        local path, count = loci.network_stats:export_csv(filepath)
        if path then
            print(string.format("[NetworkStats] Telemetry exported to: %s (%d snapshots)", path, count or 0))
            return path
        end
    end
    return nil
end

function loci.keypressed(key)
    if key == "f3" then
        loci.toggle_debug_overlay()
        return true
    elseif key == "f4" then
        loci.export_network_stats_csv()
        return true
    end
    return false
end

function loci.quit()
    if loci.netcode and loci.netcode.auto_export_csv_on_quit then
        loci.export_network_stats_csv()
    end
end

return loci
