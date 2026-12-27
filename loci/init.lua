-- ============================================================================
-- Loci2D - Love2D Client SDK Facade (Phase 6.5.3 / ADR 0001 & ADR 0002)
-- High-level abstraction layer over UDP sockets, Protobuf, and Netcode.
-- ============================================================================

local socket = require("socket")

-- Dynamic submodule loading with package prefix preservation
local modname = ... or "loci"
local prefix = (modname:match("^(.-)init$") or (modname .. ".")):gsub("%.+$", ".")

local ids = require(prefix .. "uint64")
local entity_mod = require(prefix .. "entity")
local obstacle_mod = require(prefix .. "obstacle")
local schema_mod = require(prefix .. "network.schema")
local protocol_mod = require(prefix .. "network.protocol")
local transport_mod = require(prefix .. "network.transport")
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
    on_connection_lost = function(reason) end,
    on_reconnected = function(entity_id) end,

    -- Internal
    _udp = nil,
    _schema_loaded = false,
    _sequence_id = 0,
    _last_heartbeat_time = 0,
    _last_join_attempt_time = 0,
    _last_move_sent_time = nil,
    _last_stop_send_time = 0,
    _stop_redundancy_remaining = 0,
    _was_incapacitated_with_move = false,
    _active_move_cleared_by_timeout = false,
    _last_state_tick = nil,
    _last_state_timestamp = nil,
    _last_state_received_time = nil,
    _last_packet_received_time = nil,
    _is_reconnecting = false,
    _delayed_packet_queue = {},
    _delayed_outbound_queue = {},
    _player_name = nil,
    _session_token = nil,
    _base_path = nil,
    _entities_list_cache = nil,
    _obstacles_list_cache = nil,
    _public_obstacles_list = nil,
    _snapshot_buffer = {},
    _max_snapshot_history = 20,
    _prediction_handler = nil,
    _active_move_dx = 0,
    _active_move_dy = 0,
    _inflight_intents = {},
}

-- Bind context so Entity and Obstacle metatables can inspect loci state
entity_mod.bind_context(loci)
obstacle_mod.bind_context(loci)

local function reset_session_state()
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
    loci._is_reconnecting = false
    loci._delayed_packet_queue = {}
    loci._delayed_outbound_queue = {}
    loci._last_heartbeat_time = 0
    loci._last_join_attempt_time = 0
    loci._inflight_intents = {}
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
    return loci._snapshot_buffer
end

function loci.get_session_token()
    return loci._session_token
end

function loci.set_session_token(token)
    if token and token ~= "" then
        loci._session_token = token
    else
        loci._session_token = nil
    end
end

function loci._send_join_intent()
    local join_payload = {
        player_name = loci._player_name,
        schema_version = loci.SCHEMA_VERSION,
    }
    if loci._session_token and loci._session_token ~= "" then
        join_payload.session_token = loci._session_token
    end
    loci._send_intent({ join = join_payload })
end

function loci.connect(host, port, player_name, base_path, tick_rate, session_token)
    -- A local schema error must not change credentials, socket or live state.
    if not schema_mod.load(base_path or loci._base_path) then
        return false, "invalid_local_schema"
    end
    loci._schema_loaded = true
    reset_session_state()
    loci.my_entity_id = nil
    loci.entities = {}
    loci._entities_list_cache = nil

    if session_token and session_token ~= "" then
        loci._session_token = session_token
        loci._is_reconnecting = true
    else
        loci._session_token = nil
    end

    if base_path then
        loci._base_path = base_path
    end
    if tick_rate and tonumber(tick_rate) and tonumber(tick_rate) > 0 then
        loci.server_tick_rate = tonumber(tick_rate)
    end

    if loci._udp then
        transport_mod.close_udp(loci._udp)
    end
    loci._udp = transport_mod.create_udp(host, port)
    loci._player_name = player_name

    loci._send_join_intent()
    return true
end

function loci.resume(host, port, player_name, session_token, base_path, tick_rate)
    local token = (session_token and session_token ~= "") and session_token or loci._session_token
    return loci.connect(host, port, player_name or loci._player_name, base_path, tick_rate, token)
end

function loci.disconnect(reason)
    reset_session_state()
    if loci._udp then
        loci._send_intent({ disconnect = { reason = reason or "client closing" } })
        transport_mod.close_udp(loci._udp)
        loci._udp = nil
    end
    loci._session_token = nil
end

function loci._send_intent(intent_table)
    protocol_mod.send_intent(loci, schema_mod, intent_table)
end

function loci._send_move_packet(dx, dy)
    loci._send_intent({ move = { direction = { x_bits = entity_mod.float_to_bits(dx), y_bits = entity_mod.float_to_bits(dy) } } })
end

function loci.send_move(dir_x, dir_y)
    local dx = tonumber(dir_x) or 0
    local dy = tonumber(dir_y) or 0
    local prev_dx = loci._active_move_dx or 0
    local prev_dy = loci._active_move_dy or 0
    loci._active_move_dx = dx
    loci._active_move_dy = dy
    loci._active_move_cleared_by_timeout = false
    loci._was_incapacitated_with_move = false

    local now_sec = loci._mock_time or socket.gettime()
    loci._last_move_sent_time = now_sec

    if dx == 0 and dy == 0 then
        if loci._udp and (prev_dx ~= 0 or prev_dy ~= 0) then
            local red_count = (loci.netcode and loci.netcode.stop_redundancy_count) or 3
            loci._stop_redundancy_remaining = math.max(0, red_count - 1)
            loci._last_stop_send_time = now_sec
        else
            loci._stop_redundancy_remaining = 0
        end
    else
        loci._stop_redundancy_remaining = 0
    end

    -- Immediate local velocity update for client prediction (Phase 2 - ADR 0001)
    if loci.netcode and loci.netcode.prediction_enabled and loci.my_entity_id then
        local my_ent = loci.entities[loci.my_entity_id]
        if my_ent then
            pred_mod.update_immediate_velocity(my_ent, dx, dy, loci.netcode.default_move_speed)
        end
    end

    loci._send_move_packet(dx, dy)
end

function loci.send_action(ability_id, dir_x, dir_y, preserve_magnitude)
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
    return entity_mod.get_my_entity(loci)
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

function loci._dispatch_raw_packet(data)
    protocol_mod.dispatch_raw_packet(loci, schema_mod, data)
end

function loci.update(dt)
    local tick_rate = loci.server_tick_rate or 30.0
    local now = loci._mock_time or socket.gettime()
    local render_time = now - ((loci.netcode and loci.netcode.interpolation_delay) or 0.050)

    -- Check prediction starvation (ADR 0002 & ADR 0003 Prediction Horizon)
    local pred_timeout = (loci.netcode and loci.netcode.prediction_timeout) or 0.500
    local prediction_starved = pred_mod.is_prediction_starved(loci._last_state_received_time, now, pred_timeout)
    local my_incapacitated = false

    for _, entity in pairs(loci.entities) do
        if loci.my_entity_id and entity.id == loci.my_entity_id then
            my_incapacitated = pred_mod.is_incapacitated(entity, loci._last_state_tick or 0)
            if loci.netcode and loci.netcode.prediction_enabled then
                pred_mod.predict_local_player(entity, loci, dt, tick_rate, prediction_starved)
                recon_mod.decay_error(entity, dt, loci.netcode.error_decay_rate or 15.0)
            else
                pred_mod.lerp_server_fallback(entity, dt, tick_rate, (loci.netcode and loci.netcode.snap_threshold) or 50.0, prediction_starved)
            end
        else
            interp_mod.interpolate_remote_entity(entity, loci._snapshot_buffer, render_time, tick_rate, (loci.netcode and loci.netcode.snap_threshold) or 50.0, now)
        end
    end

    if not loci._udp then return end

    transport_mod.poll_network(loci, now, function(data)
        loci._dispatch_raw_packet(data)
    end, my_incapacitated)
end

function loci._handle_world_state(state)
    local now = state._receive_time or loci._mock_time or socket.gettime()
    loci._last_packet_received_time = now

    local tick = state.tick ~= nil and assert(ids.normalize(state.tick)) or nil
    local timestamp = state.timestamp ~= nil and assert(ids.normalize(state.timestamp)) or nil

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
    loci._last_state_received_time = now

    -- Store globals with auto-type casting
    loci.globals = {}
    if state.globals then
        for _, prop in ipairs(state.globals) do
            loci.globals[prop.key] = entity_mod.cast_property_value(prop.value)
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
    if state.match_state ~= nil then
        local state_map = { [0] = "running", [1] = "paused", [2] = "ended" }
        local new_state = state_map[state.match_state] or "running"
        local new_winner = state.match_winner or ""
        if loci.match_state ~= new_state or (new_state == "ended" and loci.match_winner ~= new_winner) then
            loci.match_state = new_state
            loci.match_winner = new_winner
            if loci.on_match_state_changed then
                loci.on_match_state_changed(new_state, new_winner)
            end
        end
    end

    -- Ingest and diff entities
    local new_entities = {}
    local just_reconnected_id = nil

    if state.entities then
        for _, raw_ent in ipairs(state.entities) do
            local entity_id = assert(ids.normalize(raw_ent.id))
            local name = raw_ent.name

            -- Detect my_entity
            if loci.my_entity_id == nil and name == loci._player_name then
                loci.my_entity_id = entity_id
                if loci._is_reconnecting then
                    loci._is_reconnecting = false
                    just_reconnected_id = loci.my_entity_id
                end
            end

            local ent = loci.entities[entity_id]
            local is_new = false
            if not ent then
                is_new = true
                ent = entity_mod.new_entity(entity_id, name, raw_ent.entity_type)
            else
                if name and name ~= "" and (rawget(ent, "name") ~= name or rawget(ent, "blueprint") ~= name) then
                    ent.name = name
                    ent.blueprint = name
                end
                if raw_ent.entity_type ~= nil then
                    ent.entity_type = entity_mod.normalize_entity_type(raw_ent.entity_type) or "unknown"
                end
            end

            local radius_bits = raw_ent.radius_bits or 0
            ent.radius = radius_bits > 0 and entity_mod.bits_to_float(radius_bits) or nil

            -- Update Transform
            if raw_ent.position then
                local nx = entity_mod.bits_to_float(raw_ent.position.x_bits)
                local ny = entity_mod.bits_to_float(raw_ent.position.y_bits)
                ent.server_x = nx
                ent.server_y = ny
                if is_new then
                    ent.x = nx
                    ent.y = ny
                elseif loci.my_entity_id and entity_id == loci.my_entity_id and loci.netcode and loci.netcode.prediction_enabled then
                    recon_mod.reconcile_position(ent, nx, ny, loci.netcode.snap_threshold or 50.0, loci.netcode.reconciliation_threshold or 2.0)
                end
            else
                ent.x = ent.x or 0
                ent.y = ent.y or 0
            end

            -- Update Velocity (for interpolation, and timeout-cleared fallback until input resyncs)
            local is_local_predicted = loci.my_entity_id and entity_id == loci.my_entity_id and loci.netcode and loci.netcode.prediction_enabled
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
            entity_mod.sync_properties(ent, raw_ent.properties, is_new, loci.on_property_changed)

            if is_new then
                loci.entities[entity_id] = ent
                loci._entities_list_cache = nil
                if loci.on_entity_spawned then
                    loci.on_entity_spawned(ent)
                end
            end

            new_entities[entity_id] = true
        end
    end

    if just_reconnected_id and loci.on_reconnected then
        pcall(loci.on_reconnected, just_reconnected_id)
    end

    -- Despawn entities not in the new state
    for id, ent in pairs(loci.entities) do
        if not new_entities[id] then
            if id ~= loci.my_entity_id then
                if ent.server_x ~= nil then ent.x = ent.server_x end
                if ent.server_y ~= nil then ent.y = ent.server_y end
            end
            if loci.on_entity_despawned then
                local ok, err = pcall(loci.on_entity_despawned, id, ent)
                if not ok then
                    print("[Warning] on_entity_despawned callback error for entity " .. ids.decimal(id) .. ": " .. tostring(err))
                end
            end
            loci.entities[id] = nil
            loci._entities_list_cache = nil
            if loci.my_entity_id == id then
                loci.my_entity_id = nil
            end
        end
    end

    -- Ingest and diff static obstacles
    local new_obstacles = {}
    if state.obstacles then
        for _, raw_obs in ipairs(state.obstacles) do
            local obs_id = assert(ids.normalize(raw_obs.id))
            local obs = loci.obstacles[obs_id]
            local is_new = false
            if not obs then
                is_new = true
                obs = obstacle_mod.new_obstacle(obs_id, raw_obs.blueprint)
            end

            obstacle_mod.apply_snapshot(obs, raw_obs)
            entity_mod.sync_properties(obs, raw_obs.properties, is_new, loci.on_obstacle_property_changed)

            if is_new then
                loci.obstacles[obs_id] = obs
                loci._obstacles_list_cache = nil
                if loci.on_obstacle_spawned then
                    loci.on_obstacle_spawned(obs)
                end
            end

            new_obstacles[obs_id] = true
        end
    end

    -- Destroy obstacles not in the new state
    for id, obs in pairs(loci.obstacles) do
        if not new_obstacles[id] then
            if loci.on_obstacle_destroyed then
                loci.on_obstacle_destroyed(id, obs)
            end
            loci.obstacles[id] = nil
            loci._obstacles_list_cache = nil
        end
    end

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
                loci.on_action_cast(ent, act.ability_id, dir_x, dir_y)
            end
        end
    end

    -- Record snapshot in circular buffer for remote entity interpolation (Phase 1 - ADR 0001)
    buffer_mod.record_snapshot(loci._snapshot_buffer, tick, now, loci.entities, loci._max_snapshot_history or 20)
end

function loci._handle_response(resp)
    protocol_mod.handle_response(loci, resp)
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
