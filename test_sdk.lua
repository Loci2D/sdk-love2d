-- Test suite for loci_client.lua (Love2D Client SDK)
-- Validates Entity metatable, auto-casting, helpers, and packet handling.

package.path = package.path .. ";./?.lua;./lib/?.lua"
package.cpath = package.cpath .. ";./lib/?.so;./lib/?.dylib;./lib/?.dll;./?.so;./?.dylib;./?.dll;/usr/local/lib/lua/5.1/?.so"

local loci = require("loci_client")
loci._capabilities = 0 -- Preserve the full-state control.

-- Even the pure Lua pass drives the real admission router. Only replace the
-- binary codec when pb is unavailable, and keep the virtual peer connected.
local ok_pb, pb = pcall(require, "pb")
local schema = require("loci.network.schema")
local transport = require("loci.network.transport")
local wire = {}
loci._clock = require("loci.clock").new(function() return 2 end)
if not ok_pb then
    local geometry = {}
    local function encode(kind, packet)
        if kind ~= "loci2d.WorldState" then return packet end
        local key = tostring(packet)
        geometry[key] = packet
        return key
    end
    local function decode(kind, packet)
        if kind=="loci2d.WorldState" then return geometry[packet] end
        return packet
    end
    schema.prepare = function() return true, {encode = encode, decode = decode} end
end
transport.create_udp = function()
    return {
        receive = function() end, close = function() end,
        send = function(_, data)
            wire[#wire+1] = data
            return 1
        end,
    }
end
-- Baseline unit scenarios jump between independent virtual time origins.
local function seed_activity(at)
    loci._last_packet_received_time = at
    loci._active.watchdog = at + loci.netcode.connection_timeout
end
local function seed_world(at)
    seed_activity(at)
    loci._active.committed, loci._last_state_received_time = at, at
end
local function confirm(id, status, token, epoch)
    local b = assert(loci._candidate)
    local seq = assert(b.pending)
    local response = {sequence_id = seq, room_id = 1, session_epoch = epoch or 1,
        entity_id = id, status = status or "joined", session_token = token or "test-session"}
    local data = b.codec.encode("loci2d.ServerPacket", {sequence_id = seq,
        room_id = 1, session_epoch = response.session_epoch, response = response})
    loci._dispatch_raw_packet(data, b.udp)
    assert(loci._active and not loci._candidate and not loci.get_my_entity())
end
local function admit(id, name)
    loci.disconnect()
    assert(loci.connect("localhost", 8080, name or "Player_Hero", "lib", 30))
    confirm(id)
end

local action_cast_called = false
local match_state_called = false
local intent_rejected_called = false

loci.on_action_cast = function(ent, ability, dx, dy)
    assert(ent.id == 10, "entity id should be 10")
    assert(ability == 2, "ability should be 2")
    assert(math.abs(dx - 1.0) < 0.001, "dx should be ~1.0")
    action_cast_called = true
end

loci.on_match_state_changed = function(state, winner)
    assert(state == "ended", "state should be ended")
    assert(winner == "Team Blue", "winner should be Team Blue")
    match_state_called = true
end

loci.on_intent_rejected = function(reason)
    intent_rejected_called = reason == "Intent rejected"
end

-- Simulate WorldState
local mock_state = {
    tick = 1,
    timestamp = 1000,
    globals = {
        { key = "round", value = "3" },
        { key = "is_overtime", value = "true" },
        { key = "mode", value = "3v3_arena" }
    },
    match_state = 2,
    match_winner = "Team Blue",
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = 65536 * 5, y_bits = 65536 * 10 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {
                { key = "hp", value = "100" },
                { key = "is_alive", value = "true" },
                { key = "role", value = "tank" },
                { key = "team", value = "1" }
            }
        },
        {
            id = 11,
            name = "Enemy_Minion",
            position = { x_bits = 65536 * 8, y_bits = 65536 * 14 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {
                { key = "hp", value = "30" },
                { key = "team", value = "2" }
            }
        }
    },
    actions = {
        {
            entity_id = 10,
            ability_id = 2,
            target_direction = { x_bits = 65536, y_bits = 0 }
        }
    }
}

admit(10)
loci._handle_world_state(mock_state)

assert(action_cast_called, "on_action_cast must be triggered")
assert(match_state_called, "on_match_state_changed must be triggered")

local p10 = loci.entities[10]
assert(p10 ~= nil, "entity 10 should exist")
assert(p10.x == 5, "p10.x should be 5")
assert(p10.y == 10, "p10.y should be 10")
assert(p10.hp == 100, "p10.hp should be cast to number 100")
assert(type(p10.hp) == "number", "p10.hp should be number type")
assert(p10.team == 1, "p10.team should be cast to number 1")
assert(p10.is_alive == true, "p10.is_alive should be boolean true")
assert(p10.role == "tank", "p10.role should be string tank")
assert(p10:is_local_player() == true, "p10:is_local_player() must return true")
assert(p10:get("hp") == 100, "p10:get('hp') should return 100")
assert(p10:get("mana", 50) == 50, "p10:get with fallback should return default value")

local dist = p10:distance_to(loci.entities[11])
assert(math.abs(dist - 5.0) < 0.001, "distance (3,4,5 triangle) should be 5.0")

local in_radius = loci.get_entities_in_radius(5, 10, 6)
assert(#in_radius == 2, "both entities should be in radius 6")

local in_radius_small = loci.get_entities_in_radius(5, 10, 2)
assert(#in_radius_small == 1, "only p10 should be in radius 2")

local globals = loci.get_globals()
assert(globals["round"] == 3, "globals.round should be number 3")
assert(globals["is_overtime"] == true, "globals.is_overtime should be boolean true")
assert(globals["mode"] == "3v3_arena", "globals.mode should be string")

-- Test server response rejection feedback
loci.send_action(1, 1, 0)
loci._dispatch_raw_packet(loci._active.codec.encode("loci2d.ServerPacket", {
    sequence_id = loci._sequence_id, room_id = 1, session_epoch = 1,
    response = {sequence_id = loci._sequence_id, room_id = 1, session_epoch = 1, status = "rejected: Stunned"},
}))
assert(intent_rejected_called, "on_intent_rejected must be triggered")

-- Test version metadata
assert(loci.VERSION == "0.7.0", "loci.VERSION should be 0.7.0")
assert(loci.COMPATIBLE_ENGINE_VERSION == "0.7.x", "loci.COMPATIBLE_ENGINE_VERSION should be 0.7.x")

-- Test netcode configuration defaults (ADR 0001)
assert(loci.netcode ~= nil, "loci.netcode table must exist")
assert(loci.netcode.prediction_enabled == true, "prediction_enabled default must be true")
assert(loci.netcode.interpolation_delay == 0.050, "interpolation_delay default must be 50ms")
assert(loci.netcode.snap_threshold == 50.0, "snap_threshold default must be 50.0")
assert(loci.netcode.reconciliation_threshold == 2.0, "reconciliation_threshold default must be 2.0")
assert(loci.netcode.prediction_timeout == 0.500, "prediction_timeout default must be 0.500s")
assert(loci.netcode.intent_keepalive_interval == 0.100, "intent_keepalive_interval default must be 0.100s")
assert(loci.netcode.stop_redundancy_count == 3, "stop_redundancy_count default must be 3")
assert(loci.netcode.stop_reconcile_interval == 0.150, "stop_reconcile_interval default must be 0.150s")
assert(type(loci.get_snapshot_buffer()) == "table", "get_snapshot_buffer must return a table")

-- Test action helpers & position-to-direction conversion
local orig_send_intent = loci._send_intent
local last_sent_intent = nil
loci._send_intent = function(intent)
    last_sent_intent = intent
end

-- 1. send_action with numeric direction
loci.send_action(1, 10, 0)
assert(last_sent_intent and last_sent_intent.action, "action intent must be sent")
assert(last_sent_intent.action.ability_id == 1, "ability_id must be 1")
assert(last_sent_intent.action.target_direction.x_bits == 65536, "normalized dx should be 1.0 (65536 bits)")
assert(last_sent_intent.action.target_direction.y_bits == 0, "normalized dy should be 0")

-- 2. send_action with string coercion
loci.send_action("2", "0", "-5")
assert(last_sent_intent.action.ability_id == 2, "ability_id string must be accepted")
assert(last_sent_intent.action.target_direction.x_bits == 0, "dx should be 0")
assert(last_sent_intent.action.target_direction.y_bits == -65536, "dy should be -1.0 (-65536 bits)")

-- 3. send_action_at_position (p10 is at x=5, y=10; target is at x=15, y=10 -> delta is (+10, 0))
loci.send_action_at_position(3, 15, 10)
assert(last_sent_intent.action.ability_id == 3, "ability_id must be 3")
assert(last_sent_intent.action.target_direction.x_bits == 65536, "aiming (+10, 0) should normalize to (+1, 0)")
assert(last_sent_intent.action.target_direction.y_bits == 0, "y_bits should be 0")

-- 4. send_action_direction alias
loci.send_action_direction(4, 0, 1)
assert(last_sent_intent.action.ability_id == 4, "ability_id must be 4")
assert(last_sent_intent.action.target_direction.y_bits == 65536, "dy should be 1.0 (65536 bits)")

-- ============================================================================
-- Phase 1 Unit Tests: Snapshot Buffer & Remote Entity Interpolation
-- ============================================================================

-- Reset snapshot buffer
loci._snapshot_buffer = {}

-- Snapshot 1: Enemy Minion (entity 11) is at (10, 20) at t = 1.000
local state_snap1 = {
    tick = 10,
    _receive_time = 1.000,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = 65536 * 5, y_bits = 65536 * 10 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        },
        {
            id = 11,
            name = "Enemy_Minion",
            position = { x_bits = 65536 * 10, y_bits = 65536 * 20 },
            velocity = { x_bits = 65536 * 2, y_bits = 65536 * 2 },
            properties = {}
        }
    }
}
loci._handle_world_state(state_snap1)

-- Snapshot 2: Enemy Minion moved to (30, 40) at t = 1.100 (100ms later)
local state_snap2 = {
    tick = 13,
    _receive_time = 1.100,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = 65536 * 5, y_bits = 65536 * 10 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        },
        {
            id = 11,
            name = "Enemy_Minion",
            position = { x_bits = 65536 * 30, y_bits = 65536 * 40 },
            velocity = { x_bits = 65536 * 2, y_bits = 65536 * 2 },
            properties = {}
        }
    }
}
loci._handle_world_state(state_snap2)

assert(#loci.get_snapshot_buffer() == 2, "snapshot buffer should hold 2 snapshots")

-- Test midpoint interpolation:
-- If mock_time = 1.100 and interpolation_delay = 0.050 (50ms):
-- render_time = 1.100 - 0.050 = 1.050 (exactly midpoint between 1.000 and 1.100, alpha = 0.5)
loci.netcode.interpolation_delay = 0.050
loci._mock_time = 1.100
loci.update(0.016)

local minion = loci.entities[11]
assert(minion ~= nil, "minion should exist in loci.entities")
assert(math.abs(minion.x - 20.0) < 0.001, "remote entity x should interpolate to 20.0 at alpha=0.5, got " .. tostring(minion.x))
assert(math.abs(minion.y - 30.0) < 0.001, "remote entity y should interpolate to 30.0 at alpha=0.5, got " .. tostring(minion.y))

-- Test 25% interpolation (alpha = 0.25):
-- render_time = 1.025 -> x = 10 + 20 * 0.25 = 15.0; y = 20 + 20 * 0.25 = 25.0
loci._mock_time = 1.075
loci.update(0.016)
assert(math.abs(minion.x - 15.0) < 0.001, "remote entity x should interpolate to 15.0 at alpha=0.25, got " .. tostring(minion.x))
assert(math.abs(minion.y - 25.0) < 0.001, "remote entity y should interpolate to 25.0 at alpha=0.25, got " .. tostring(minion.y))

-- Test teleport/snap behavior when distance exceeds snap_threshold (>50px)
local state_snap3_teleport = {
    tick = 16,
    _receive_time = 1.200,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = 65536 * 5, y_bits = 65536 * 10 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        },
        {
            id = 11,
            name = "Enemy_Minion",
            position = { x_bits = 65536 * 200, y_bits = 65536 * 200 }, -- Teleported 170+ units away
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._handle_world_state(state_snap3_teleport)

-- Render between snap2 (30, 40 at t=1.100) and snap3 (200, 200 at t=1.200)
-- At alpha = 0.6 (render_time = 1.160), since dist > 50, it snaps directly to (200, 200) rather than sliding
loci._mock_time = 1.210 -- render_time = 1.160 (alpha = 0.60)
loci.update(0.016)
assert(minion.x == 200, "teleported entity should snap to 200 on alpha >= 0.5 without sliding, got " .. tostring(minion.x))
assert(minion.y == 200, "teleported entity should snap to 200 on alpha >= 0.5 without sliding, got " .. tostring(minion.y))

-- Reset mock time
loci._mock_time = nil

-- ============================================================================
-- Phase 2 Unit Tests: Client-Side Prediction for Local Player Avatar
-- ============================================================================

loci._send_intent = orig_send_intent
-- Seed private physics through a real commit. Public coordinates are visual only.
admit(10)
loci._handle_world_state({tick=37,entities={{id=10,name="Player_Hero",
    position={x_bits=100*65536,y_bits=100*65536}}}},0)
local hero = assert(loci.get_my_entity())
assert(hero:is_local_player())

-- 1. Test immediate velocity update on send_move
loci.send_move(1, 0)
assert(loci._active_move_dx == 1, "active_move_dx must be 1")
assert(loci._active_move_dy == 0, "active_move_dy must be 0")
assert(hero.vx == 3.0, "hero.vx should immediately update to default_move_speed 3.0, got " .. tostring(hero.vx))
assert(hero.vy == 0, "hero.vy should be 0")

-- 2. Test continuous prediction displacement in update(dt)
-- Speed: move_speed (3.0) * tick_rate (30) = 90 pixels/sec
-- For dt = 0.100s, displacement should be 9.0 pixels: x = 100 + 9 = 109.0
loci.update(0.100)
assert(math.abs(hero.x - 109.0) < 0.001, "hero.x should advance to 109.0, got " .. tostring(hero.x))
assert(hero.y == 100.0, "hero.y should remain at 100.0")

-- Advance again for another 0.100s: x = 109 + 9 = 118.0
loci.update(0.100)
assert(math.abs(hero.x - 118.0) < 0.001, "hero.x should advance to 118.0, got " .. tostring(hero.x))

-- 3. Test stop movement on send_move(0, 0)
loci.send_move(0, 0)
assert(hero.vx == 0, "hero.vx should be 0 on stop")
assert(hero.vy == 0, "hero.vy should be 0 on stop")
loci.update(0.100)
assert(math.abs(hero.x - 118.0) < 0.001, "hero.x should remain unchanged after stopping")

loci._mock_time = 2.3
loci._handle_world_state({tick=46,entities={{id=10,name="Player_Hero",
    position={x_bits=118*65536,y_bits=100*65536}}}},loci._active.movement.last)

-- 4. Test dynamic move_speed adaptation
hero.properties["move_speed"] = 5.0
loci.send_move(0, 1) -- moving down
assert(hero.vy == 5.0, "hero.vy should adapt to move_speed 5.0, got " .. tostring(hero.vy))
-- Speed: 5.0 * 30 = 150 px/s -> for dt = 0.1s: dy = 15.0 px -> y = 100 + 15 = 115.0
loci.update(0.100)
assert(math.abs(hero.y - 115.0) < 0.001, "hero.y should advance to 115.0 with speed 5.0, got " .. tostring(hero.y))
loci.send_move(0, 0)

-- 5. Test status effect crowd control gate (paralyzed / stunned / dead)
hero.properties["is_dead"] = "true"
loci.send_move(1, 0)
loci.update(0.100)
assert(math.abs(hero.x - 118.0) < 0.001, "dead hero must not advance via prediction")
hero.properties["is_dead"] = "false"

loci._last_state_tick = 50
hero.properties["stunned_until"] = "100"
loci.send_move(1, 0)
loci.update(0.100)
assert(math.abs(hero.x - 118.0) < 0.001, "stunned hero must not advance via prediction")
hero.properties["stunned_until"] = "0"
loci.send_move(0, 0)

-- 6. Test Authoritative Reconciliation:
-- Hero is at x = 118.0, y = 115.0
-- Server sends snapshot where hero is at (118.5, 115.0) -> delta = 0.5px (< reconciliation_threshold 2.0px)
local state_reconcile_small = {
    tick = 55,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = math.floor(118.5 * 65536), y_bits = math.floor(115.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._mock_time = 2.6
loci._handle_world_state(state_reconcile_small,0)
assert(math.abs(hero.x - 118.5) < 0.001, "small correction must publish immediately without an offset")
assert(hero._error_x == 0, "_error_x should be 0 on negligible error")

-- Server sends snapshot with moderate divergence: server says (125.0, 115.0) -> delta = 6.5px (>2px, <50px)
local state_reconcile_moderate = {
    tick = 56,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = math.floor(125.0 * 65536), y_bits = math.floor(115.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._mock_time = 2.6+1/30
loci.update(1/30)
loci._handle_world_state(state_reconcile_moderate,0)
assert(math.abs(loci._active.physics.ox + 6.5) < 0.01, "visual offset should rebase from the previous presentation")

-- Advance update(dt) to let error decay exponentially towards 125.0
loci.update(0.100)
assert(hero.x > 118.0 and hero.x < 125.0, "hero.x should smoothly decay towards server position, current: " .. tostring(hero.x))
-- After several frames, error decay converges completely
for _ = 1, 30 do
    loci.update(0.012)
end
assert(math.abs(hero.x - 125.0) < 0.05, "hero.x should converge to 125.0 after decay, got " .. tostring(hero.x))
assert(math.abs(loci._active.physics.ox)<0.01, "visual offset must decay")

-- Server sends critical rubberband/teleport (>50px, e.g. x = 300.0)
local state_reconcile_snap = {
    tick = 69,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = math.floor(300.0 * 65536), y_bits = math.floor(115.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._mock_time = 2.6+14/30
loci._handle_world_state(state_reconcile_snap,loci._active.movement.last)
assert(math.abs(hero.x - 300.0) < 0.001, "hero.x should hard snap to 300.0 on discrepancy > 50px")

-- 7. Test custom prediction handler hook
local custom_handler_called = false
loci.set_prediction_handler(function(ent, dx, dy, dt)
    custom_handler_called = true
    ent.x = ent.x + 99.0 * dt
end)
loci.send_move(1, 0)
loci.update(0.100)
assert(custom_handler_called == true, "custom prediction handler must be called when set")
assert(math.abs(hero.x - 309.9) < 0.001, "custom handler displacement should be applied")
loci.set_prediction_handler(nil)
loci.send_move(0, 0)

-- ============================================================================
-- ADR 0002 Unit Tests: Netcode Resilience, Prediction Horizon & Reconnection
-- ============================================================================

-- 1. Test Prediction Horizon Cap (Starvation timeout)
loci.netcode.prediction_timeout = 0.200
hero.x = 500.0
hero.y = 500.0
hero.server_x = 500.0
hero.server_y = 500.0
hero.vx = 0
hero.vy = 0
hero._error_x = 0
hero._error_y = 0

loci._mock_time = 100.000
local state_horizon_base = {
    tick = 100,
    _receive_time = 100.000,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = math.floor(500.0 * 65536), y_bits = math.floor(500.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
admit(10)
loci._handle_world_state(state_horizon_base,0)
hero = loci.get_my_entity()
assert(loci._last_state_received_time == 100.000, "state receive time should be 100.000")

-- Start moving right at speed = 3.0 * 30 = 90 px/s
loci.send_move(1, 0)

-- At mock_time = 100.100 (100ms silence <= 200ms timeout): prediction active
loci._mock_time = 100.100
loci.update(0.100)
-- 90 px/s * 0.1s = 9px -> x should advance to 509.0
assert(math.abs(hero.x - 509.0) < 0.001, "hero.x should advance to 509.0 within prediction horizon, got " .. tostring(hero.x))

-- At mock_time = 100.250 (250ms silence > 200ms timeout): prediction MUST starve to stop ghost walking
loci._mock_time = 100.250
loci.update(0.150)
assert(hero.vx == 0, "hero.vx should freeze to 0 when prediction is starved, got " .. tostring(hero.vx))
assert(hero.vy == 0, "hero.vy should be 0 when prediction is starved")
assert(math.abs(hero.x - 509.0) < 0.001, "hero.x must NOT advance when prediction is starved, got " .. tostring(hero.x))

-- At mock_time = 100.500 (500ms silence): still starved
loci._mock_time = 100.500
loci.update(0.250)
assert(hero.x==500 and not loci.get_my_entity(), "stall must clear speculative presentation")

-- Server communication recovers at t = 100.600
local state_horizon_recover = {
    tick = 118,
    _receive_time = 100.600,
    entities = {
        {
            id = 10,
            name = "Player_Hero",
            position = { x_bits = math.floor(509.0 * 65536), y_bits = math.floor(500.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._handle_world_state(state_horizon_recover)
assert(loci._last_state_received_time == 100.600, "state receive time updated to 100.600")

-- A stall invalidates the old direction. Resample held input on restoration.
loci.send_move(1, 0)
-- Move again at t = 100.650 (50ms after recovery): prediction resumes!
loci._mock_time = 100.650
loci.update(0.050)
-- 90 px/s * 0.05s = 4.5px -> x should advance to 513.5
assert(math.abs(hero.x - 513.5) < 0.001, "hero.x should resume prediction upon snapshot recovery, got " .. tostring(hero.x))
loci.send_move(0, 0)

-- 2. Test Connection Watchdog & Automated Reconnection
local connection_lost_event = nil
local reconnected_event = nil
loci.on_connection_lost = function(reason)
    connection_lost_event = reason
end
loci.on_reconnected = function(entity_id)
    reconnected_event = entity_id
end

seed_world(200.000)
loci.netcode.connection_timeout = 4.0
loci._mock_time = 201.000

-- Track intents sent by client
local sent_intents = {}
loci._send_intent = function(intent)
    table.insert(sent_intents, intent)
end
wire = {}

-- Update at 1.0s silence (< 4.0s timeout): no disconnect
loci.update(0.100)
assert(connection_lost_event == nil, "connection must not be lost at 1.0s silence")
assert(not loci.get_my_entity() and loci._active.id == 10, "stall hides control but retains identity")

-- Fast forward to 204.500 (4.5s silence > 4.0s timeout): Watchdog triggers disconnect & auto-reconnect
loci._mock_time = 204.500
loci.update(0.100)

assert(connection_lost_event == "heartbeat timeout", "on_connection_lost must fire with heartbeat timeout, got: " .. tostring(connection_lost_event))
assert(loci.my_entity_id == nil, "my_entity_id must be cleared on disconnect")
assert(loci._candidate.operation == "auto_reconnect" and #wire == 1)

-- Server accepts reconnection and sends WorldState with player restored (id = 77)
local state_reconnected = {
    tick = 300,
    _receive_time = 205.000,
    entities = {
        {
            id = 77,
            name = "Player_Hero",
            position = { x_bits = math.floor(100.0 * 65536), y_bits = math.floor(100.0 * 65536) },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {}
        }
    }
}
loci._handle_world_state(state_reconnected)
assert(not loci.get_my_entity() and not reconnected_event)
confirm(77, "joined", "replacement", 2)
loci._handle_world_state(state_reconnected)

assert(loci.my_entity_id == 77, "my_entity_id must be restored to 77")
assert(not loci._candidate)
assert(reconnected_event == 77, "on_reconnected callback must receive restored entity_id 77")

-- 3. Test Accelerated Heartbeat Cadence (400ms)
assert(loci.netcode.heartbeat_interval == 0.400, "heartbeat_interval must default to 0.400s")
sent_intents = {}
seed_world(300.000)
loci._last_heartbeat_time = 300.000
loci._mock_time = 300.350 -- 350ms elapsed (< 400ms)
loci.update(0.016)
assert(#sent_intents == 0, "heartbeat must not fire before 400ms elapsed")

loci._mock_time = 300.410 -- 410ms elapsed (> 400ms)
loci.update(0.016)
assert(#sent_intents > 0, "heartbeat must fire once 400ms interval elapses")
assert(loci._last_heartbeat_time == 300.410, "last_heartbeat_time must update to 300.410")

-- 4. Test Synthetic Network Simulator (Latency Delay Queue)
loci._active.inbound = {}
local dispatched_packets = 0
local orig_dispatch = loci._dispatch_raw_packet
loci._dispatch_raw_packet = function(data)
    dispatched_packets = dispatched_packets + 1
end

loci.netcode.simulate_latency = 0.050 -- 50ms delay
seed_world(400.000)
loci._mock_time = 400.000
-- Enqueue packet at t = 400.000
table.insert(loci._active.inbound, {
    deliver_at = 400.050,
    data = "mock_packet_bytes"
})

-- Update at t = 400.030 (30ms elapsed < 50ms): packet must stay queued
loci._mock_time = 400.030
loci.update(0.016)
assert(dispatched_packets == 0, "packet must not be dispatched before simulated latency expires")
assert(#loci._active.inbound == 1, "packet must remain in queue")

-- Update at t = 400.060 (60ms elapsed >= 50ms): packet must be delivered
loci._mock_time = 400.060
loci.update(0.016)
assert(dispatched_packets == 1, "packet must be delivered once simulated latency expires")
assert(#loci._active.inbound == 0, "queue must be drained")

loci._dispatch_raw_packet = orig_dispatch
loci._send_intent = orig_send_intent
loci.netcode.simulate_latency = 0.0
loci.netcode.simulate_packet_loss = 0.0
loci.netcode.prediction_timeout = 0.500
loci._active.outbound = {}
loci._mock_time = nil

-- ============================================================================
-- 5. Test Network Telemetry (NetworkStats, CircularBuffer, RFC 3550 & CSV)
-- ============================================================================
local NetworkStats = require("lib.network_stats")

-- 5.1 CircularBuffer verification
local cb = NetworkStats.CircularBuffer.new(4)
assert(cb.capacity == 4, "buffer capacity must be 4")
assert(cb.count == 0, "initial count must be 0")
assert(#cb.data == 4, "pre-allocated data array must have length 4")

cb:push(10)
cb:push(20)
local avg, min_v, max_v = cb:get_stats()
assert(avg == 15, "average should be 15")
assert(min_v == 10, "min should be 10")
assert(max_v == 20, "max should be 20")

-- Push beyond capacity to verify wrap-around
cb:push(30)
cb:push(40)
cb:push(50) -- Evicts 10 (contains 50, 20, 30, 40)
assert(cb.count == 4, "count must clamp to capacity 4")
avg, min_v, max_v = cb:get_stats()
assert(avg == (20 + 30 + 40 + 50) / 4, "average after wrap should be 35")
assert(min_v == 20, "min should be 20")
assert(max_v == 50, "max should be 50")

-- 5.2 NetworkStats: RFC 3550 EWMA Jitter Filter & RTT
local stats = NetworkStats.new({ capacity = 10, max_csv_rows = 50 })
assert(stats.rtt == 0, "initial rtt should be 0")
assert(stats.jitter == 0, "initial jitter should be 0")

-- Sample 1: 40ms
stats:record_rtt(40)
assert(stats.rtt == 40, "rtt should be 40")
assert(stats.jitter == 0, "first sample jitter must be 0")

-- Sample 2: 56ms (difference D = 16ms)
-- Formula: J_1 = J_0 + (16 - J_0)/16 = 0 + 16/16 = 1.0ms
stats:record_rtt(56)
assert(stats.rtt == 56, "rtt should be 56")
assert(math.abs(stats.jitter - 1.0) < 0.001, "jitter should be 1.0ms according to RFC 3550")

-- Sample 3: 56ms (difference D = 0ms)
-- Formula: J_2 = 1.0 + (0 - 1.0)/16 = 1.0 - 0.0625 = 0.9375ms
stats:record_rtt(56)
assert(math.abs(stats.jitter - 0.9375) < 0.001, "jitter should decay smoothly to 0.9375ms")

-- Verify RTT avg/min/max
assert(stats.rtt_min == 40, "rtt_min should be 40")
assert(stats.rtt_max == 56, "rtt_max should be 56")
assert(math.abs(stats.rtt_avg - ((40 + 56 + 56) / 3)) < 0.001, "rtt_avg should be 50.666...")

-- 5.3 Snapshot arrivals, Tick Delta, and Loss %
-- Tick 1 arriving at t=1.000s
stats:record_snapshot(1, 1.000)
assert(stats.total_packets_received == 1, "total received should be 1")
assert(stats.total_packets_expected == 1, "total expected should be 1")
assert(stats.loss_pct == 0.0, "loss should be 0%")

-- Tick 2 arriving at t=1.0333s (~33.3ms delta = 30 Hz)
stats:record_snapshot(2, 1.0333)
assert(stats.total_packets_received == 2, "total received should be 2")
assert(stats.total_packets_expected == 2, "total expected should be 2")
assert(stats.loss_pct == 0.0, "loss should still be 0%")
assert(math.abs(stats.tick_hz - 30.03) < 0.5, "tick_hz should be ~30Hz")

-- Tick 5 arriving at t=1.1333s (Ticks 3 and 4 were lost! delta = 3)
stats:record_snapshot(5, 1.1333)
-- received: 3, expected: 2 + 3 = 5 -> Loss = (1 - 3/5) * 100 = 40%
assert(stats.total_packets_received == 3, "total received should be 3")
assert(stats.total_packets_expected == 5, "total expected should be 5")
assert(math.abs(stats.loss_pct - 40.0) < 0.001, "loss_pct should be 40% (2 lost out of 5)")

-- Out-of-order packet arriving (tick 4 arrives after tick 5)
stats:record_snapshot(4, 1.1400)
assert(stats.out_of_order_count == 1, "out_of_order_count must increment to 1")

-- 5.4 Summary string format check
local summary = stats:get_summary_string()
assert(string.find(summary, "%[REDE%]") ~= nil, "summary must contain '[REDE]' tag")
assert(string.find(summary, "Ping:") ~= nil, "summary must contain 'Ping:'")
assert(string.find(summary, "Jitter:") ~= nil, "summary must contain 'Jitter:'")
assert(string.find(summary, "Loss: 40.0%%") ~= nil, "summary must contain 'Loss: 40.0%'")

-- 5.5 Static Zero-GC CSV Row Logging & Export
stats:record_telemetry_row(1000, 1, 60.0)
stats:record_telemetry_row(1033, 2, 60.0)
stats:record_telemetry_row(1133, 5, 59.5)
assert(stats.csv_count == 3, "csv_count should be 3")

local test_csv_path = "logs/test_network_stats.csv"
local exported_path, row_count = stats:export_csv(test_csv_path)
assert(exported_path == test_csv_path, "exported path should match")
assert(row_count == 3, "row count should be 3")

local f = io.open(test_csv_path, "r")
assert(f ~= nil, "exported CSV file must exist on disk")
local header = f:read("*line")
assert(header == "client_time_ms,server_tick,rtt_ms,jitter_ms,delta_snapshot_ms,loss_pct,fps", "CSV header mismatch")
local first_row = f:read("*line")
assert(string.find(first_row, "^1000,1,") ~= nil, "first CSV row must match recorded data")
f:close()
os.remove(test_csv_path)

-- 5.6 Integration with loci client facade
assert(type(loci.get_ping) == "function", "loci.get_ping must exist")
assert(type(loci.get_jitter) == "function", "loci.get_jitter must exist")
assert(type(loci.get_packet_loss) == "function", "loci.get_packet_loss must exist")
assert(type(loci.get_tick_hz) == "function", "loci.get_tick_hz must exist")
assert(type(loci.toggle_debug_overlay) == "function", "loci.toggle_debug_overlay must exist")
assert(type(loci.export_network_stats_csv) == "function", "loci.export_network_stats_csv must exist")

loci.disconnect() -- Manual samples are offline controls only.
loci.record_rtt(45.5)
assert(loci.get_ping() == 45.5, "loci.get_ping() should return 45.5")
assert(loci.get_rtt() == 45.5, "loci.get_rtt() should return 45.5")

-- Test F3 key toggle
assert(loci.show_debug_overlay == false, "overlay should be hidden initially")
local consumed = loci.keypressed("f3")
assert(consumed == true, "keypressed('f3') must consume the key event")
assert(loci.show_debug_overlay == true, "f3 must toggle overlay to true")
loci.keypressed("f3")
assert(loci.show_debug_overlay == false, "second f3 must toggle overlay back to false")

-- A response that happens to echo a sequence is never an RTT sample.
if ok_pb then
    local loaded, peer = schema.prepare("lib")
    assert(loaded)
    pb = peer
    loci._mock_time = 500
    admit(10)
    loci._handle_world_state({tick = 1, entities = {{id = 10}}})
    loci.send_move(1, 0)
    local seq, before = loci._sequence_id, loci.get_ping()
    loci._mock_time = 500.042
    loci._dispatch_raw_packet(pb.encode("loci2d.ServerPacket", {
        sequence_id = seq, room_id = 1, session_epoch = 1,
        response = {sequence_id = seq, room_id = 1, session_epoch = 1, status = "ok"},
    }))
    assert(loci.get_ping() == before and loci._active.sent[1].sequence == seq)
end
loci._mock_time = nil

-- ============================================================================
-- 6. Test Modular Submodules & Backward-Compatibility Shim (Issue #3)
-- ============================================================================
-- 6.1 Direct require("loci") parity check
local direct_loci = require("loci")
assert(direct_loci == loci, "require('loci') must return the exact same instance as require('loci_client')")
assert(direct_loci.VERSION == "0.7.0", "direct_loci.VERSION must be 0.7.0")

-- 6.2 Entity submodule direct test
local entity_mod = require("loci.entity")
assert(type(entity_mod.new_entity) == "function", "entity_mod.new_entity must be a function")
assert(type(entity_mod.cast_property_value) == "function", "entity_mod.cast_property_value must be a function")
assert(entity_mod.cast_property_value("true") == true, "cast_property_value should parse booleans")
assert(entity_mod.cast_property_value("42") == 42, "cast_property_value should parse numbers")
assert(entity_mod.bits_to_float(65536) == 1.0, "bits_to_float should convert 65536 to 1.0")
assert(entity_mod.float_to_bits(1.0) == 65536, "float_to_bits should convert 1.0 to 65536")

local test_ent = entity_mod.new_entity(99, "Warrior")
assert(test_ent.id == 99, "new entity id should match")
assert(test_ent.blueprint == "Warrior", "new entity blueprint should match")

-- 6.2b Fixed-Point Conversion Helpers (Issue #25)
do
    -- nil fallbacks & zero
    assert(entity_mod.bits_to_float(nil) == 0.0, "bits_to_float(nil) must return 0.0")
    assert(entity_mod.float_to_bits(nil) == 0, "float_to_bits(nil) must return 0")
    assert(entity_mod.bits_to_float(0) == 0.0, "bits_to_float(0) must return 0.0")
    assert(entity_mod.float_to_bits(0.0) == 0, "float_to_bits(0.0) must return 0")

    -- Positive & negative integers
    assert(entity_mod.bits_to_float(65536) == 1.0, "bits_to_float(65536) must be 1.0")
    assert(entity_mod.float_to_bits(1.0) == 65536, "float_to_bits(1.0) must be 65536")
    assert(entity_mod.bits_to_float(-65536) == -1.0, "bits_to_float(-65536) must be -1.0")
    assert(entity_mod.float_to_bits(-1.0) == -65536, "float_to_bits(-1.0) must be -65536")
    assert(entity_mod.bits_to_float(2752512) == 42.0, "bits_to_float(2752512) must be 42.0")
    assert(entity_mod.float_to_bits(42.0) == 2752512, "float_to_bits(42.0) must be 2752512")
    assert(entity_mod.bits_to_float(-6553600) == -100.0, "bits_to_float(-6553600) must be -100.0")
    assert(entity_mod.float_to_bits(-100.0) == -6553600, "float_to_bits(-100.0) must be -6553600")

    -- Exact dyadic I16F16 fractions
    local exact_cases = {
        { 0.5, 32768 },
        { -0.5, -32768 },
        { 0.25, 16384 },
        { -0.75, -49152 },
        { 12.375, 811008 },
        { -3.125, -204800 },
        { 1.0 / 65536.0, 1 },
        { -1.0 / 65536.0, -1 },
    }
    for _, case in ipairs(exact_cases) do
        local f_val, b_val = case[1], case[2]
        assert(entity_mod.bits_to_float(b_val) == f_val,
            "bits_to_float mismatch for bits " .. tostring(b_val))
        assert(entity_mod.float_to_bits(f_val) == b_val,
            "float_to_bits mismatch for float " .. tostring(f_val))
    end

    -- Non-dyadic fractions round-trip within 1 LSB (1/65536)
    local step = 1.0 / 65536.0
    for _, val in ipairs({ 0.1, -0.3 }) do
        local rt = entity_mod.bits_to_float(entity_mod.float_to_bits(val))
        assert(math.abs(rt - val) <= step,
            "I16F16 round-trip error exceeded 1 LSB for " .. tostring(val))
    end

    -- Large signed 32-bit I16F16 coordinate bounds
    assert(entity_mod.bits_to_float(2147418112) == 32767.0, "bits_to_float(2147418112) must be 32767.0")
    assert(entity_mod.float_to_bits(32767.0) == 2147418112, "float_to_bits(32767.0) must be 2147418112")
    assert(entity_mod.bits_to_float(-2147483648) == -32768.0, "bits_to_float(-2147483648) must be -32768.0")
    assert(entity_mod.float_to_bits(-32768.0) == -2147483648, "float_to_bits(-32768.0) must be -2147483648")

    local max_i16f16 = 32767 + 65535 / 65536.0
    assert(math.abs(entity_mod.bits_to_float(2147483647) - max_i16f16) < 1e-9,
        "bits_to_float(2147483647) must equal 32767 + 65535/65536")
    assert(entity_mod.float_to_bits(max_i16f16) == 2147483647,
        "float_to_bits(32767 + 65535/65536) must equal 2147483647")
end

-- 6.2c Entity Property Diffing (sync_properties & on_property_changed) (Issue #25)
do
    -- Direct sync_properties unit tests
    local diff_ent = entity_mod.new_entity(620, "DiffUnit")
    local direct_events = {}
    local function record_direct(ent, key, old_val, new_val)
        table.insert(direct_events, { ent = ent, key = key, old_val = old_val, new_val = new_val })
    end

    -- 1. Initial spawn (is_new == true): auto-casts values, must NOT fire callback
    entity_mod.sync_properties(diff_ent, {
        { key = "hp", value = "100" },
        { key = "alive", value = "true" },
        { key = "team", value = "red" },
    }, true, record_direct)
    assert(#direct_events == 0, "sync_properties must not fire callback when is_new == true")
    assert(diff_ent.hp == 100 and type(diff_ent.hp) == "number", "hp must be auto-casted to number")
    assert(diff_ent.alive == true and type(diff_ent.alive) == "boolean", "alive must be auto-casted to boolean")
    assert(diff_ent.team == "red" and type(diff_ent.team) == "string", "team must remain string")

    -- 2. Unchanged tick (is_new == false): must NOT fire duplicate callbacks
    entity_mod.sync_properties(diff_ent, {
        { key = "hp", value = "100" },
        { key = "alive", value = "true" },
        { key = "team", value = "red" },
    }, false, record_direct)
    assert(#direct_events == 0, "sync_properties must not fire callback when values are unchanged")

    -- 3. Transitions across number, boolean, string, and added key
    entity_mod.sync_properties(diff_ent, {
        { key = "hp", value = "75.5" },
        { key = "alive", value = "false" },
        { key = "team", value = "blue" },
        { key = "shield", value = "25" },
        { key = "status", value = "idle" },
    }, false, record_direct)
    assert(#direct_events == 5, "expected 5 property change events on transition tick, got " .. #direct_events)
    local by_key = {}
    for _, ev in ipairs(direct_events) do
        assert(ev.ent == diff_ent, "callback entity reference must match")
        by_key[ev.key] = ev
    end
    assert(by_key.hp.old_val == 100 and by_key.hp.new_val == 75.5, "hp transition 100 -> 75.5")
    assert(by_key.alive.old_val == true and by_key.alive.new_val == false, "alive transition true -> false")
    assert(by_key.team.old_val == "red" and by_key.team.new_val == "blue", "team transition red -> blue")
    assert(by_key.shield.old_val == nil and by_key.shield.new_val == 25, "shield addition nil -> 25")
    assert(by_key.status.old_val == nil and by_key.status.new_val == "idle", "status addition nil -> idle")

    -- 4. Cross-type transition (string -> number) and removed key (team omitted)
    direct_events = {}
    entity_mod.sync_properties(diff_ent, {
        { key = "hp", value = "75.5" },
        { key = "alive", value = "false" },
        { key = "shield", value = "25" },
        { key = "status", value = "0" },
    }, false, record_direct)
    assert(#direct_events == 2, "expected 2 events (status cross-type + team removal), got " .. #direct_events)
    by_key = {}
    for _, ev in ipairs(direct_events) do
        by_key[ev.key] = ev
    end
    assert(by_key.status.old_val == "idle" and by_key.status.new_val == 0 and type(by_key.status.new_val) == "number",
        "cross-type transition 'idle' -> 0")
    assert(by_key.team.old_val == "blue" and by_key.team.new_val == nil, "removed key must report old_val -> nil")
    assert(diff_ent.properties.team == nil, "removed key must be cleared from entity.properties")

    -- Integration test via loci._handle_world_state and loci.on_property_changed
    loci._mock_time = 620.0
    admit(10)
    local saved = {
        entities = loci.entities,
        entities_cache = loci._entities_list_cache,
        obstacles = loci.obstacles,
        obstacles_cache = loci._obstacles_list_cache,
        globals = loci.globals,
        server_tick_rate = loci.server_tick_rate,
        network_stats = loci.network_stats,
        my_entity_id = loci.my_entity_id,
        snapshot_buffer = loci._snapshot_buffer,
        last_tick = loci._last_state_tick,
        last_ts = loci._last_state_timestamp,
        last_state_t = loci._last_state_received_time,
        last_pkt_t = loci._last_packet_received_time,
        mock_time = loci._mock_time,
        on_prop = loci.on_property_changed,
        on_spawn = loci.on_entity_spawned,
        on_despawn = loci.on_entity_despawned,
    }

    loci.entities = {}
    loci._entities_list_cache = nil
    loci.obstacles = {}
    loci._obstacles_list_cache = nil
    loci.network_stats = nil
    loci.my_entity_id = nil
    loci._snapshot_buffer = {}
    loci._last_state_tick = nil
    loci._last_state_timestamp = nil
    loci.on_entity_spawned = function() end
    loci.on_entity_despawned = function() end

    local ws_events = {}
    local ws_event_count = 0
    loci.on_property_changed = function(entity, key, old_val, new_val)
        ws_event_count = ws_event_count + 1
        ws_events[key] = { entity = entity, old_val = old_val, new_val = new_val }
    end

    -- Tick 1: initial spawn of entity 621
    loci._mock_time = 620.0
    loci._handle_world_state({
        tick = 1,
        timestamp = 33,
        entities = {
            {
                id = 621,
                name = "Hero",
                entity_type = "PLAYER",
                position = { x_bits = 0, y_bits = 0 },
                velocity = { x_bits = 0, y_bits = 0 },
                properties = {
                    { key = "hp", value = "100" },
                    { key = "stunned", value = "false" },
                    { key = "role", value = "tank" },
                }
            }
        }
    })
    local ws_ent = loci.entities[621]
    assert(ws_ent ~= nil, "entity 621 must be spawned")
    assert(ws_event_count == 0, "on_property_changed must not fire on initial spawn")
    assert(ws_ent.hp == 100 and ws_ent.stunned == false and ws_ent.role == "tank", "initial properties must be auto-casted")

    -- Tick 2: same properties -> no callback firing
    loci._mock_time = 620.033
    loci._handle_world_state({
        tick = 2,
        timestamp = 66,
        entities = {
            {
                id = 621,
                name = "Hero",
                entity_type = "PLAYER",
                position = { x_bits = 0, y_bits = 0 },
                velocity = { x_bits = 0, y_bits = 0 },
                properties = {
                    { key = "hp", value = "100" },
                    { key = "stunned", value = "false" },
                    { key = "role", value = "tank" },
                }
            }
        }
    })
    assert(ws_event_count == 0, "on_property_changed must not fire when properties are unchanged")

    -- Tick 3: transitions + addition + removal
    loci._mock_time = 620.066
    loci._handle_world_state({
        tick = 3,
        timestamp = 99,
        entities = {
            {
                id = 621,
                name = "Hero",
                entity_type = "PLAYER",
                position = { x_bits = 0, y_bits = 0 },
                velocity = { x_bits = 0, y_bits = 0 },
                properties = {
                    { key = "hp", value = "80" },
                    { key = "stunned", value = "true" },
                    { key = "buff", value = "haste" },
                }
            }
        }
    })
    assert(ws_event_count == 4, "expected 4 on_property_changed events on tick 3, got " .. ws_event_count)
    assert(ws_events.hp and ws_events.hp.entity == ws_ent and ws_events.hp.old_val == 100 and ws_events.hp.new_val == 80,
        "hp transition 100 -> 80 via _handle_world_state")
    assert(ws_events.stunned and ws_events.stunned.entity == ws_ent and ws_events.stunned.old_val == false and ws_events.stunned.new_val == true,
        "stunned transition false -> true via _handle_world_state")
    assert(ws_events.buff and ws_events.buff.entity == ws_ent and ws_events.buff.old_val == nil and ws_events.buff.new_val == "haste",
        "buff addition nil -> 'haste' via _handle_world_state")
    assert(ws_events.role and ws_events.role.entity == ws_ent and ws_events.role.old_val == "tank" and ws_events.role.new_val == nil,
        "role removal 'tank' -> nil via _handle_world_state")

    -- Tick 4: unchanged again -> 0 additional firings
    ws_event_count = 0
    ws_events = {}
    loci._mock_time = 620.100
    loci._handle_world_state({
        tick = 4,
        timestamp = 132,
        entities = {
            {
                id = 621,
                name = "Hero",
                entity_type = "PLAYER",
                position = { x_bits = 0, y_bits = 0 },
                velocity = { x_bits = 0, y_bits = 0 },
                properties = {
                    { key = "hp", value = "80" },
                    { key = "stunned", value = "true" },
                    { key = "buff", value = "haste" },
                }
            }
        }
    })
    assert(ws_event_count == 0, "on_property_changed must not fire on subsequent unchanged tick")

    loci.entities = saved.entities
    loci._entities_list_cache = saved.entities_cache
    loci.obstacles = saved.obstacles
    loci._obstacles_list_cache = saved.obstacles_cache
    loci.globals = saved.globals
    loci.server_tick_rate = saved.server_tick_rate
    loci.network_stats = saved.network_stats
    loci.my_entity_id = saved.my_entity_id
    loci._snapshot_buffer = saved.snapshot_buffer
    loci._last_state_tick = saved.last_tick
    loci._last_state_timestamp = saved.last_ts
    loci._last_state_received_time = saved.last_state_t
    loci._last_packet_received_time = saved.last_pkt_t
    loci._mock_time = saved.mock_time
    loci.on_property_changed = saved.on_prop
    loci.on_entity_spawned = saved.on_spawn
    loci.on_entity_despawned = saved.on_despawn
end

-- 6.3 Netcode buffer submodule test
local buffer_mod = require("loci.netcode.buffer")
local test_buf = {}
buffer_mod.record_snapshot(test_buf, 1, 10.0, { [99] = test_ent }, 5)
assert(#test_buf == 1, "snapshot buffer must record 1 entry")
assert(test_buf[1].tick == 1, "snapshot tick must be 1")
assert(test_buf[1].entities[99] ~= nil, "snapshot must record entity 99")

-- 6.4 Netcode interpolation submodule test
local interp_mod = require("loci.netcode.interpolation")
assert(type(interp_mod.interpolate_remote_entity) == "function", "interpolate_remote_entity must be a function")

-- 6.5 Netcode prediction submodule test
local pred_mod = require("loci.netcode.prediction")
assert(type(pred_mod.update_immediate_velocity) == "function", "update_immediate_velocity must be a function")
assert(type(pred_mod.is_prediction_starved) == "function", "is_prediction_starved must be a function")
assert(pred_mod.is_prediction_starved(10.0, 10.3, 0.200) == true, "prediction should starve after timeout")
assert(pred_mod.is_prediction_starved(10.0, 10.1, 0.200) == false, "prediction should not starve within timeout")

-- 6.6 Netcode reconciler submodule test
local recon_mod = require("loci.netcode.reconciler")
local reconcile_ent = { x = 10, y = 10, _error_x = 0, _error_y = 0 }
recon_mod.reconcile_position(reconcile_ent, 15, 10, 50.0, 2.0)
assert(reconcile_ent._error_x == 5, "reconciler should record moderate delta for smoothing")
recon_mod.decay_error(reconcile_ent, 0.1, 15.0)
assert(reconcile_ent.x > 10, "entity x should advance during error decay")

-- 6.7 Network schema & transport & protocol submodules test
local schema_submod = require("loci.network.schema")
assert(type(schema_submod.load) == "function", "schema.load must be a function")

local proto_submod = require("loci.network.protocol")
assert(type(proto_submod.classify) == "function", "protocol.classify must be a function")

local transport_submod = require("loci.network.transport")
assert(type(transport_submod.create_udp) == "function", "transport.create_udp must be a function")

-- 6.8 Telemetry submodules test
local stats_submod = require("loci.telemetry.stats")
assert(type(stats_submod.new) == "function", "stats.new must be a function")

local overlay_submod = require("loci.telemetry.overlay")
assert(type(overlay_submod.draw_overlay) == "function", "overlay.draw_overlay must be a function")

local exporter_submod = require("loci.telemetry.exporter")
assert(type(exporter_submod.export_csv) == "function", "exporter.export_csv must be a function")

-- ============================================================================
-- 7. Test Uplink MoveIntent Resilience, Horizon Calibration & Symmetric Sim (Issue #6 / ADR 0003)
-- ============================================================================
assert(loci.netcode.prediction_timeout == 0.500, "prediction_timeout must default to 0.500s")
assert(loci.netcode.intent_keepalive_interval == 0.100, "intent_keepalive_interval must default to 0.100s")
assert(loci.netcode.stop_redundancy_count == 3, "stop_redundancy_count must default to 3")

local s7_intents = {}
local orig_s7_send = loci._send_intent
loci._send_intent = function(intent)
    table.insert(s7_intents, intent)
    return orig_s7_send(intent)
end
loci._mock_time = 1000.000
admit(700, "Player_S7")
loci._handle_world_state({tick = 100, entities = {{id = 700, name = "Player_S7"}}})
local s7_ent = loci.entities[700]
s7_ent.x = 0
s7_ent.y = 0
s7_ent.server_x = 0
s7_ent.server_y = 0
loci._last_state_tick = 100
loci._mock_time = 1000.000
seed_world(1000.000)
loci._last_heartbeat_time = 1000.000
loci._active_move_dx = 0
loci._active_move_dy = 0
loci._stop_redundancy_remaining = 0
loci._was_incapacitated_with_move = false
loci._active_move_cleared_by_timeout = false

-- 7.1 Active MoveIntent Keepalive (100ms) recovers from dropped initial UDP move packet
loci.send_move(1, 0)
assert(#s7_intents == 1 and s7_intents[1].move ~= nil, "initial send_move must emit move intent")

-- Before 100ms keepalive (at +50ms): no duplicate move resend
loci._mock_time = 1000.050
loci.update(0.016)
assert(#s7_intents == 1, "keepalive must not resend before 100ms interval")

-- At +110ms: keepalive resends active move intent
loci._mock_time = 1000.110
loci.update(0.016)
assert(#s7_intents == 2 and s7_intents[2].move ~= nil, "keepalive must resend active move after 100ms")

-- 7.2 CC-aware keepalive pause & immediate recovery flush upon stun/death clearing
s7_ent.properties["stunned_until"] = "150" -- active CC (> tick 100)
loci._mock_time = 1000.300
seed_activity(1000.300)
loci._last_heartbeat_time = 1000.300
loci.update(0.016)
assert(#s7_intents == 2, "keepalive must pause during CC to prevent rejection spam")
assert(loci._was_incapacitated_with_move == true, "must remember move intent was suppressed during CC")

-- CC expires on tick 155 -> immediate automatic move resend on next update!
loci._last_state_tick = 155
s7_ent.properties["stunned_until"] = "0"
loci._mock_time = 1000.320
loci.update(0.016)
assert(#s7_intents == 3 and s7_intents[3].move ~= nil, "must immediately flush active move intent once CC ends")
assert(loci._was_incapacitated_with_move == false, "_was_incapacitated_with_move must reset after flush")

-- 7.3 Stop redundancy burst emits extra (0, 0) packets and stops cleanly
s7_intents = {}
loci._mock_time = 1001.000
seed_world(1001.000)
loci._last_heartbeat_time = 1001.000
loci.send_move(0, 0)
assert(#s7_intents == 1, "transition to stop emits first (0,0) packet")
assert(s7_intents[1].move.direction.x_bits == 0 and s7_intents[1].move.direction.y_bits == 0, "stop direction must be (0,0)")

loci._mock_time = 1001.035
loci.update(0.016)
assert(#s7_intents == 2, "stop redundancy emits 2nd packet after ~35ms")

loci._mock_time = 1001.070
loci.update(0.016)
assert(#s7_intents == 3, "stop redundancy emits 3rd packet (total 3 = stop_redundancy_count)")

loci._mock_time = 1001.110
loci.update(0.016)
assert(#s7_intents == 3, "must NOT emit idle stop packets beyond stop_redundancy_count")

-- 7.4 500ms default prediction horizon absorbs 400ms Wi-Fi contention micro-stall
loci._mock_time = 1002.000
admit(700,"Player_S7")
loci._handle_world_state({tick=160,entities={{id=700,name="Player_S7",position={x_bits=100*65536}}}},0)
s7_ent = loci.get_my_entity()
loci.send_move(1, 0)
seed_world(1002.000)
loci._last_heartbeat_time = 1002.000
loci._mock_time = 1002.400 -- 400ms silence (< 500ms default horizon)
loci.update(0.016)
assert(s7_ent.vx > 0, "400ms micro-stall must NOT freeze prediction under 500ms default horizon")
loci._mock_time = 1002.600 -- 600ms silence (> 500ms horizon)
loci.update(0.016)
assert(s7_ent.vx == 0 and s7_ent.vy == 0, "prediction must still stop beyond 500ms horizon")

-- 7.5 Post-reconnect: entity populated inside on_reconnected & server_vx mirrored until resync
loci._mock_time = 1008.000 -- > 4.0s timeout triggers disconnect
loci.update(0.016)
assert(loci.my_entity_id == nil, "watchdog clears my_entity_id on timeout")
assert(loci._active_move_cleared_by_timeout == true, "_active_move_cleared_by_timeout must be true")

local entity_available_in_callback = false
local entity_name_in_callback = nil
local orig_reconnected_cb = loci.on_reconnected
loci.on_reconnected = function(id)
    local me = loci.get_my_entity()
    entity_available_in_callback = (me ~= nil and me.id == id and me.x == 250)
    entity_name_in_callback = me and me.name
end
confirm(700, "resumed")
loci._handle_world_state({
    tick = 200,
    _receive_time = 1008.200,
    entities = {
        {
            id = 700,
            name = "Player_S7",
            position = { x_bits = 250 * 65536, y_bits = 0 },
            velocity = { x_bits = 3 * 65536, y_bits = 0 },
            properties = {}
        }
    }
}, loci._active.movement.last)
s7_ent = loci.get_my_entity()
assert(entity_available_in_callback == true, "get_my_entity() must return populated entity inside on_reconnected")
assert(entity_name_in_callback == "Player_S7", "on_reconnected must see the authoritative entity name")
assert(math.abs(s7_ent.vx - 3.0) < 0.001, "timeout-cleared velocity must mirror server_vx (3.0) until send_move resyncs")
loci._mock_time = 1008.216
loci.update(0.016)
assert(math.abs(s7_ent.vx - 3.0) < 0.001, "update() must preserve mirrored server_vx while _active_move_cleared_by_timeout is active")

-- Once consumer calls send_move(0, 0), timeout flag clears and vx zeroes cleanly
loci.send_move(0, 0)
assert(loci._active_move_cleared_by_timeout == false, "send_move clears timeout-cleared flag")
assert(s7_ent.vx == 0, "explicit send_move(0, 0) sets vx = 0")

-- 7.6 Symmetric outbound simulator in protocol + transport
local udp_sent_packets = {}
loci._send_intent = orig_s7_send
loci._active.decision = nil
loci._active.udp = {
    send = function(self, data) table.insert(udp_sent_packets, data) end,
    receive = function() return nil, "timeout" end,
    close = function() end
}
loci._active.outbound = {}
loci.netcode.simulate_latency = 0.060
loci.netcode.simulate_packet_loss = 0.0
loci._mock_time = 1010.000
seed_world(1010.000)
loci._last_heartbeat_time = 1010.000

proto_submod.deliver_encoded_packet(loci._active, "outbound_move_bytes", 1010.000)
assert(#udp_sent_packets == 0, "outbound packet must wait in queue during simulate_latency")
assert(#loci._active.outbound == 1, "_delayed_outbound_queue must hold delayed outbound packet")

loci._mock_time = 1010.040
loci.update(0.016)
assert(#udp_sent_packets == 0, "outbound packet must not send before latency expires")

loci._mock_time = 1010.070
loci.update(0.016)
assert(#udp_sent_packets == 1 and udp_sent_packets[1] == "outbound_move_bytes", "outbound packet must flush via transport after simulate_latency")
assert(#loci._active.outbound == 0, "_delayed_outbound_queue must be empty after flush")

-- Outbound packet loss 100% drops packet cleanly
loci.netcode.simulate_latency = 0.0
loci.netcode.simulate_packet_loss = 1.0
proto_submod.deliver_encoded_packet(loci._active, "dropped_outbound_bytes", 1010.100)
assert(#udp_sent_packets == 1, "100% simulate_packet_loss must drop outbound packets symmetrically")

-- Cleanup Section 7 state
loci.netcode.simulate_packet_loss = 0.0
loci.netcode.simulate_latency = 0.0
loci._active.outbound = {}
loci._active.inbound = {}
loci.on_reconnected = orig_reconnected_cb
loci._mock_time = nil

-- ============================================================================
-- Section 8: Static Obstacles, Lifecycle Callbacks, Spatial Queries & Prediction
-- ============================================================================

local orig_obs_spawned = loci.on_obstacle_spawned
local orig_obs_destroyed = loci.on_obstacle_destroyed
local orig_obs_prop = loci.on_obstacle_property_changed

loci.obstacles = {}
loci._obstacles_list_cache = nil
loci.entities = {}
loci._entities_list_cache = nil
loci.my_entity_id = nil
admit(900, "ObsTester")

local spawned_obs_ids = {}
local destroyed_obs_records = {}
local prop_changes = {}

loci.on_obstacle_spawned = function(obs)
    table.insert(spawned_obs_ids, obs.id)
end

loci.on_obstacle_destroyed = function(obs_id, last_obs)
    destroyed_obs_records[obs_id] = last_obs
end

loci.on_obstacle_property_changed = function(obs, key, old_val, new_val)
    table.insert(prop_changes, { id = obs.id, key = key, old = old_val, new = new_val })
end

-- 8.1 Snapshot ingestion: AABB wall, destructible crate, and Circle trigger zone
loci._handle_world_state({
    tick = 300,
    _receive_time = 2000.0,
    entities = {
        {
            id = 900,
            name = "ObsTester",
            position = { x_bits = 0, y_bits = 0 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = { { key = "move_speed", value = "3" }, { key = "radius", value = "2" } }
        }
    },
    obstacles = {
        {
            id = 2,
            blueprint = "crate",
            shape = "OBSTACLE_AABB",
            position = { x_bits = 6 * 65536, y_bits = 0 },
            width_bits = 4 * 65536,
            height_bits = 4 * 65536,
            radius_bits = 0,
            is_solid = true,
            collision_type = "destructible",
            properties = {
                { key = "hp", value = "2" },
                { key = "state", value = "intact" }
            }
        },
        {
            id = 1,
            blueprint = "wall",
            shape = 0, -- Numeric enum value for OBSTACLE_AABB
            position = { x_bits = 20 * 65536, y_bits = 0 },
            width_bits = 4 * 65536,
            height_bits = 20 * 65536,
            radius_bits = 0,
            is_solid = true,
            collision_type = "solid",
            properties = { { key = "material", value = "stone" } }
        },
        {
            id = 3,
            blueprint = "heal_zone",
            shape = "OBSTACLE_CIRCLE",
            position = { x_bits = -10 * 65536, y_bits = 5 * 65536 },
            width_bits = 0,
            height_bits = 0,
            radius_bits = 5 * 65536,
            is_solid = false,
            collision_type = "trigger",
            properties = { { key = "heal_per_tick", value = "5" }, { key = "active", value = "true" } }
        }
    }
})

assert(#spawned_obs_ids == 3, "All 3 obstacles should trigger on_obstacle_spawned")
local all_obs = loci.get_obstacles()
assert(#all_obs == 3, "get_obstacles must return all 3 obstacles")
-- Sorted deterministically by ascending id
assert(all_obs[1].id == 1 and all_obs[2].id == 2 and all_obs[3].id == 3, "get_obstacles must be sorted by id ascending")

local wall = loci.get_obstacle(1)
assert(wall ~= nil and wall.blueprint == "wall" and wall.shape == "aabb", "wall metadata mismatch")
assert(wall.is_solid == true and wall.collision_type == "solid", "wall solidity mismatch")
assert(wall.width == 4 and wall.height == 20, "wall AABB dimensions mismatch")
assert(wall.material == "stone", "wall property metamethod lookup failed")
assert(wall:contains_point(21, -8) == true, "point inside wall bounds should return true")
assert(wall:contains_point(25, 0) == false, "point outside wall bounds should return false")
local w_min_x, w_min_y, w_max_x, w_max_y = wall:bounds()
assert(w_min_x == 18 and w_max_x == 22 and w_min_y == -10 and w_max_y == 10, "wall:bounds() mismatch")

local crate = loci.get_obstacle(2)
assert(crate.hp == 2 and type(crate.hp) == "number", "crate.hp must auto-cast to number")
assert(crate:get("missing", "fallback") == "fallback", "Obstacle:get fallback failed")

local zone = loci.get_obstacle(3)
assert(zone.shape == "circle" and zone.radius == 5, "circle obstacle shape/radius mismatch")
assert(zone.is_solid == false and zone.collision_type == "trigger", "trigger solidity mismatch")
assert(zone.heal_per_tick == 5 and zone.active == true, "trigger properties auto-cast failed")
assert(zone:contains_point(-10, 9) == true and zone:contains_point(-10, 11) == false, "circle contains_point mismatch")

assert(#loci.get_obstacles_by_blueprint("crate") == 1, "get_obstacles_by_blueprint mismatch")
assert(#loci.get_solid_obstacles() == 2, "get_solid_obstacles should exclude non-solid triggers")

local near_crate = loci.get_obstacles_in_radius(2, 0, 2.5)
assert(#near_crate == 1 and near_crate[1].id == 2, "get_obstacles_in_radius must detect AABB overlap at edge x=4")

-- Pooled copy mutation guard
all_obs[1] = nil
assert(#loci.get_obstacles() == 3, "Mutating returned get_obstacles() list must not corrupt internal cache")

-- 8.2 Property change diff + destruction callback
loci._handle_world_state({
    tick = 301,
    _receive_time = 2000.033,
    entities = {
        { id = 900, name = "ObsTester", position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    },
    obstacles = {
        {
            id = 2,
            blueprint = "crate",
            shape = "OBSTACLE_AABB",
            position = { x_bits = 6 * 65536, y_bits = 0 },
            width_bits = 4 * 65536,
            height_bits = 4 * 65536,
            is_solid = true,
            collision_type = "destructible",
            properties = { { key = "hp", value = "1" } }
        },
        {
            id = 1,
            blueprint = "wall",
            shape = "OBSTACLE_AABB",
            position = { x_bits = 20 * 65536, y_bits = 0 },
            width_bits = 4 * 65536,
            height_bits = 20 * 65536,
            is_solid = true,
            collision_type = "solid",
            properties = { { key = "material", value = "stone" } }
        }
        -- id 3 removed
    }
})

assert(destroyed_obs_records[3] ~= nil and destroyed_obs_records[3].blueprint == "heal_zone", "on_obstacle_destroyed must receive last known obstacle")
assert(loci.get_obstacle(3) == nil and #loci.get_obstacles() == 2, "destroyed obstacle must be removed")
assert(#prop_changes == 2, "hp changed (2->1) and state removed (intact->nil) must fire on_obstacle_property_changed")

-- Clearing all obstacles (empty/nil repeated field in proto3)
loci._handle_world_state({
    tick = 302,
    _receive_time = 2000.066,
    entities = {
        { id = 900, name = "ObsTester", position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    }
})
assert(destroyed_obs_records[2] ~= nil and destroyed_obs_records[1] ~= nil, "Remaining obstacles must destroy when obstacles list is nil/empty")
assert(#loci.get_obstacles() == 0, "get_obstacles should be empty after all obstacles removed")

-- 8.3 Client-side prediction obstacle collision + wall sliding
local pred_submod = require("loci.netcode.prediction")
loci.netcode.prediction_enabled = true
loci.netcode.obstacle_collision_prediction = true
loci.netcode.default_entity_radius = 2.0
loci.entities = {}
loci._entities_list_cache = nil
loci.my_entity_id = nil
loci.obstacles = {}
loci._obstacles_list_cache = nil

admit(900,"ObsTester")
loci._handle_world_state({
    tick = 310,
    _receive_time = 2001.000,
    entities = {
        {
            id = 900,
            name = "ObsTester",
            position = { x_bits = 7 * 65536, y_bits = 0 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = { { key = "move_speed", value = "3" }, { key = "radius", value = "2" } }
        }
    },
    obstacles = {
        {
            id = 10,
            blueprint = "wall",
            shape = "OBSTACLE_AABB",
            position = { x_bits = 12 * 65536, y_bits = 0 }, -- x in [10, 14]
            width_bits = 4 * 65536,
            height_bits = 20 * 65536,
            is_solid = true,
            collision_type = "solid"
        },
        {
            id = 11,
            blueprint = "trigger",
            shape = "OBSTACLE_CIRCLE",
            position = { x_bits = 8 * 65536, y_bits = 0 },
            radius_bits = 4 * 65536,
            is_solid = false,
            collision_type = "trigger"
        },
        {
            id = 12,
            blueprint = "pillar",
            shape = "OBSTACLE_CIRCLE",
            position = { x_bits = 0, y_bits = 12 * 65536 }, -- pillar center (0, 12), radius 2
            radius_bits = 2 * 65536,
            is_solid = true,
            collision_type = "solid"
        }
    }
})

local obs_tester = loci.get_my_entity()
loci._mock_time = 2001.050
loci.send_move(1, 1) -- diagonal SE against wall at min_x=10
loci.update(0.050)
-- Without obstacle collision, x = 7 + (0.707 * 90 * 0.05) = 10.18 -> penetrates wall boundary x=8 (10 - radius 2)
assert(obs_tester.x <= 8.001, "Predicted local player must stop at AABB wall edge x=8.0, got " .. tostring(obs_tester.x))
assert(obs_tester.y > 0.5, "Wall sliding along Y must preserve tangential movement, got y=" .. tostring(obs_tester.y))
assert(math.abs(obs_tester.vx) < 0.001 and obs_tester.vy > 0, "Normal velocity component into wall must be zeroed while tangent stays positive")

-- Circle pillar collision pushback check
obs_tester.x = 0
obs_tester.y = 9.0 -- overlapping pillar at (0, 12) radius 2 + player radius 2 => min dist 4 => y should push to 8.0
pred_submod.resolve_obstacle_collisions(obs_tester, loci.get_obstacles(), 2.0)
assert(math.abs(obs_tester.y - 8.0) < 0.001, "Circle pillar pushback should place entity at y=8.0, got " .. tostring(obs_tester.y))

-- 8.4 Per-entity collider radius and legacy fallback
do
    local wall = loci.get_obstacle(10)
    local prediction_ctx = { obstacles = { wall }, netcode = loci.netcode }
    loci._handle_world_state({ entities = {
        { id = 900, name = "ObsTester", radius_bits = 3.25 * 65536, properties = { { key = "radius", value = "2" } } },
        { id = 901, name = "SmallCollider", radius_bits = 1.5 * 65536 }
    } })
    local small_collider = loci.entities[901]
    assert(obs_tester.radius == 3.25 and obs_tester:get_radius() == 3.25, "snapshot radius must override the legacy property")
    assert(obs_tester:get("radius") == 2, "legacy property must still be available through Entity:get")
    assert(small_collider.radius == 1.5 and small_collider:get_radius() == 1.5, "new entities must expose the decoded radius")

    obs_tester.x, obs_tester.y = 9, 0
    small_collider.x, small_collider.y = 9, 0
    pred_submod.predict_local_player(obs_tester, prediction_ctx, 0, 30, false)
    pred_submod.predict_local_player(small_collider, prediction_ctx, 0, 30, false)
    assert(obs_tester.x == 6.75 and small_collider.x == 8.5, "prediction must stop each collider at its own wall edge")

    loci._handle_world_state({ entities = {
        { id = 900, name = "ObsTester", radius_bits = 0, properties = { { key = "radius", value = "2.5" } } },
        { id = 901, name = "SmallCollider", radius_bits = 2.75 * 65536 },
        { id = 902, name = "LegacyCollider" }
    } })
    assert(obs_tester.radius == 2.5 and obs_tester:get_radius() == 2.5, "zero radius_bits must restore legacy property fallback")
    assert(small_collider.radius == 2.75, "a later snapshot must update the radius on an existing entity")
    loci.netcode.default_entity_radius = 1.75
    local legacy_collider = loci.entities[902]
    assert(legacy_collider.radius == 1.75 and legacy_collider:get_radius() == 1.75, "missing radius must use the configured default")
    legacy_collider.x, legacy_collider.y = 9, 0
    pred_submod.predict_local_player(legacy_collider, prediction_ctx, 0, 30, false)
    assert(legacy_collider.x == 8.25, "prediction must use the configured default for legacy snapshots")
    loci.netcode.default_entity_radius = 2.0
end

-- 8.5 Full Protobuf binary roundtrip (schema.lua + pb) when lua-protobuf is loaded
local orig_match_cb = loci.on_match_state_changed
local orig_match_state = loci.match_state
local orig_match_winner = loci.match_winner
loci.on_match_state_changed = function() end

if ok_pb and pb then
    local loaded = schema_submod.load("lib/")
    assert(loaded, "schema.load('lib/') must succeed with updated game_packets.proto")
    loci.obstacles = {}
    loci._obstacles_list_cache = nil

    local raw_pkt = pb.encode("loci2d.ServerPacket", {
        sequence_id = 400, room_id = 1, session_epoch = 1,
        world_state = {
            tick = 400,
            timestamp = 2500,
            entities = {
                {
                    id = 900,
                    name = "ObsTester",
                    radius_bits = 2.5 * 65536,
                    position = { x_bits = 0, y_bits = 0 },
                    velocity = { x_bits = 0, y_bits = 0 }
                }
            },
            obstacles = {
                {
                    id = 55,
                    blueprint = "crate",
                    shape = "OBSTACLE_AABB",
                    position = { x_bits = 15 * 65536, y_bits = -3 * 65536 },
                    width_bits = 4 * 65536,
                    height_bits = 4 * 65536,
                    is_solid = true,
                    collision_type = "destructible",
                    properties = { { key = "hp", value = "3" } }
                },
                {
                    id = 56,
                    blueprint = "portal",
                    shape = "OBSTACLE_CIRCLE",
                    position = { x_bits = -8 * 65536, y_bits = 4 * 65536 },
                    radius_bits = 3 * 65536,
                    is_solid = false,
                    collision_type = "trigger",
                    properties = { { key = "active", value = "true" } }
                }
            }
        }
    })
    assert(raw_pkt ~= nil and #raw_pkt > 0, "Protobuf encode of ServerPacket with obstacles must succeed")
    loci._mock_time = 2002.000
    loci._dispatch_raw_packet(raw_pkt)

    assert(loci.get_my_entity():get_radius() == 2.5, "Protobuf entity collider radius roundtrip mismatch")
    local pb_crate = loci.get_obstacle(55)
    local pb_portal = loci.get_obstacle(56)
    assert(pb_crate ~= nil and pb_crate.x == 15 and pb_crate.y == -3 and pb_crate.width == 4 and pb_crate.is_solid == true and pb_crate.hp == 3, "Protobuf crate roundtrip mismatch")
    assert(pb_portal ~= nil and pb_portal.shape == "circle" and pb_portal.x == -8 and pb_portal.y == 4 and pb_portal.radius == 3 and pb_portal.is_solid == false and pb_portal.active == true, "Protobuf circle trigger roundtrip mismatch")
end

-- Cleanup Section 8 state
loci.on_match_state_changed = orig_match_cb
loci.match_state = orig_match_state
loci.match_winner = orig_match_winner
loci.on_obstacle_spawned = orig_obs_spawned
loci.on_obstacle_destroyed = orig_obs_destroyed
loci.on_obstacle_property_changed = orig_obs_prop
loci.obstacles = {}
loci._obstacles_list_cache = nil
loci._mock_time = nil

-- ============================================================================
-- Section 9: Session Resume (session_token Handshake, Watchdog & Socket Resume)
-- ============================================================================

loci.disconnect()
loci._mock_time = 3000
wire = {}
assert(loci.connect("localhost", 8080, "ResumeHero"))
local function sent_join(i)
    return loci._candidate.codec.decode("loci2d.GamePacket", wire[i]).intent.join
end
assert(not loci.get_session_token() and (sent_join(1).session_token or "") == "")
confirm(801, "joined", "tok_resume_999")
assert(loci.get_session_token() == "tok_resume_999")

loci._handle_world_state({
    tick = 500,
    _receive_time = 3000.0,
    entities = {
        {
            id = 801,
            name = "ResumeHero",
            position = { x_bits = 12 * 65536, y_bits = -4 * 65536 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = { { key = "team", value = "Red" }, { key = "score", value = "25" } }
        }
    }
})
assert(loci.my_entity_id == 801, "my_entity_id must bind to 801")

-- 9.2 Watchdog timeout & join retry automatically attach session_token
wire = {}
loci.netcode.auto_reconnect = true
loci.netcode.connection_timeout = 4.0
seed_activity(3000.0)
loci._mock_time = 3005.0 -- > 4.0s triggers watchdog

local s9_lost_called = false
local orig_s9_lost = loci.on_connection_lost
loci.on_connection_lost = function(reason) s9_lost_called = true end

loci.update(0.016)
assert(s9_lost_called == true, "on_connection_lost must fire on timeout")
assert(loci.my_entity_id == nil, "my_entity_id cleared during reconnect")
assert(not loci.get_session_token(), "pending credentials are private")
assert(#wire == 1 and sent_join(1).session_token == "tok_resume_999")

-- Retry cadence (1.0s while reconnecting) also sends session_token
loci._mock_time = 3006.1
loci.update(0.016)
assert(#wire == 2 and sent_join(2).session_token == "tok_resume_999", "retry JoinIntent must include stored session_token")

-- Server responds with status="resumed" and next WorldState fires on_reconnected
local s9_reconnected_id = nil
loci.on_reconnected = function(id) s9_reconnected_id = id end
confirm(801, "resumed", "tok_resume_999")
loci._handle_world_state({
    tick = 510,
    _receive_time = 3006.2,
    entities = {
        {
            id = 801,
            name = "ResumeHero",
            position = { x_bits = 12 * 65536, y_bits = -4 * 65536 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = { { key = "team", value = "Red" }, { key = "score", value = "25" } }
        }
    }
})
assert(s9_reconnected_id == 801, "on_reconnected must fire with original entity_id 801")
assert(loci.get_my_entity().team == "Red" and loci.get_my_entity().score == 25, "resumed entity properties must be preserved")

-- 9.3 Explicit disconnect clears session_token
loci.disconnect("quit match")
assert(loci.get_session_token() == nil, "explicit disconnect must clear session_token")

-- 9.4 Protobuf binary roundtrip for JoinIntent.session_token and ServerResponse.session_token
if ok_pb and pb then
    local loaded = schema_submod.load("lib/")
    assert(loaded, "schema.load('lib/') must succeed")
    loci.set_session_token(nil)

    local encoded_join = proto_submod.encode_game_packet(pb, 77, 3010.0, {
        join = {
            player_name = "ResumeHero",
            schema_version = 1,
            session_token = "pb_tok_12345"
        }
    })
    assert(encoded_join ~= nil and #encoded_join > 0, "GamePacket JoinIntent with session_token must encode")
    local decoded_join = pb.decode("loci2d.GamePacket", encoded_join)
    assert(decoded_join.intent.join.session_token == "pb_tok_12345", "JoinIntent.session_token protobuf roundtrip mismatch")

    loci._mock_time = 3010.05
    assert(loci.connect("localhost", 8080, "ResumeHero"))
    local seq = loci._candidate.pending
    local encoded_resp = pb.encode("loci2d.ServerPacket", {
        sequence_id = seq, room_id = 1, session_epoch = 1,
        response = {sequence_id = seq, room_id = 1, session_epoch = 1, status = "joined",
            session_token = "pb_tok_12345", entity_id = 801},
    })
    loci._dispatch_raw_packet(encoded_resp)
    assert(loci.get_session_token() == "pb_tok_12345")
end

loci.on_connection_lost = orig_s9_lost
loci.on_reconnected = orig_reconnected_cb
loci.set_session_token(nil)
loci._mock_time = nil

-- ============================================================================
-- 10. Physical Projectiles: EntityType, Queries, Smooth Motion & Despawn Entity
-- ============================================================================
print("Testing Physical Projectiles (EntityType, Queries, Interpolation & Despawn)...")
admit(10, "Hero")

loci.entities = {}
loci._entities_list_cache = nil
loci._snapshot_buffer = {}
loci.my_entity_id = nil
loci.server_tick_rate = 30.0
loci.netcode.interpolation_delay = 0.050
loci.netcode.snap_threshold = 50.0

local orig_spawned_10 = loci.on_entity_spawned
local orig_despawned_10 = loci.on_entity_despawned
local orig_match_state_10 = loci.on_match_state_changed
local spawned_10 = {}
local despawned_10 = {}

loci.match_state = "running"
loci.on_match_state_changed = function() end
loci.on_entity_spawned = function(ent)
    spawned_10[ent.id] = ent
end
loci.on_entity_despawned = function(id, ent)
    despawned_10[id] = ent
end

-- Seed two initial snapshots with only a player so render_time lags behind newest snapshot
loci._handle_world_state({
    tick = 600,
    _receive_time = 4000.000,
    entities = {
        { id = 10, name = "Hero", entity_type = 0, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    }
})
loci._handle_world_state({
    tick = 601,
    _receive_time = 4000.033,
    entities = {
        { id = 10, name = "Hero", entity_type = "PLAYER", position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    }
})

-- Tick 602: Two projectiles spawn (one with numeric enum 3, one with string "PROJECTILE")
loci._handle_world_state({
    tick = 602,
    _receive_time = 4000.066,
    entities = {
        { id = 10, name = "Hero", entity_type = 0, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } },
        { id = 906, name = "blade", entity_type = "PROJECTILE", position = { x_bits = 0, y_bits = 10 * 65536 }, velocity = { x_bits = 1 * 65536, y_bits = 0 } },
        { id = 905, name = "fireball", entity_type = 3, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 2 * 65536, y_bits = 0 }, properties = { { key = "damage", value = "80" } } }
    }
})

local hero = loci.entities[10]
local fireball = loci.entities[905]
local blade = loci.entities[906]

assert(hero:is_player() == true and hero:is_projectile() == false, "Hero must normalize to player")
assert(fireball ~= nil and fireball.entity_type == "projectile" and fireball:is_projectile() == true, "Numeric entity_type=3 must map to projectile")
assert(blade ~= nil and blade.entity_type == "projectile" and blade:is_projectile() == true, "String entity_type='PROJECTILE' must map to projectile")
assert(fireball.damage == 80, "Projectile properties must auto-cast")

local projs = loci.get_projectiles()
assert(#projs == 2 and projs[1].id == 905 and projs[2].id == 906, "get_projectiles must return projectiles sorted by ascending id")
assert(#loci.get_entities_by_type("PLAYER") == 1, "get_entities_by_type must normalize uppercase enum strings")
assert(#loci.get_entities_by_type("invalid_type") == 0, "get_entities_by_type with unknown type must return empty list")

local unknown_ent = entity_mod.new_entity(998, "mystery", 99)
assert(unknown_ent.entity_type == "unknown" and not unknown_ent:is_prop(), "Unrecognized entity_type must become 'unknown', not 'prop'")

-- Zero 50ms spawn freeze check: at t = 4000.082 (16ms after spawn), fireball must already move forward
local dt_since_snap1 = 4000.082 - 4000.066
local expected_x1 = 0 + 2 * loci.server_tick_rate * dt_since_snap1
loci._mock_time = 4000.082
loci.update(0.016)
assert(math.abs(fireball.x - expected_x1) < 0.001, "Newly spawned projectile must move immediately without 50ms freeze, got x=" .. tostring(fireball.x))

-- Tick 603 confirms fireball at x = 2.0; updating 16ms later moves smoothly forward without backward jump
loci._handle_world_state({
    tick = 603,
    _receive_time = 4000.099,
    entities = {
        { id = 10, name = "Hero", entity_type = 0, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } },
        { id = 905, name = "fireball", entity_type = 3, position = { x_bits = 2 * 65536, y_bits = 0 }, velocity = { x_bits = 2 * 65536, y_bits = 0 }, properties = { { key = "damage", value = "80" } } }
    }
})

-- Blade (906) despawned on tick 603; verify on_entity_despawned receives (id, ent) with final server coords
assert(despawned_10[906] ~= nil, "on_entity_despawned must fire for despawned projectile 906")
assert(despawned_10[906]:is_projectile() == true, "on_entity_despawned 2nd arg must be Entity object")
assert(despawned_10[906].x == 0 and despawned_10[906].y == 10, "on_entity_despawned entity must snap to final server coordinates")

local dt_since_snap2 = 4000.115 - 4000.099
local expected_x2 = 2.0 + 2 * loci.server_tick_rate * dt_since_snap2
loci._mock_time = 4000.115
loci.update(0.016)
assert(math.abs(fireball.x - expected_x2) < 0.001, "Projectile must continue moving smoothly on second snapshot, got x=" .. tostring(fireball.x))

-- Despawn fireball after advancing visually ahead; verify x snaps back to authoritative server_x (2.0)
loci._handle_world_state({
    tick = 604,
    _receive_time = 4000.132,
    entities = {
        { id = 10, name = "Hero", entity_type = 0, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    }
})
assert(despawned_10[905] ~= nil and despawned_10[905].x == 2.0 and despawned_10[905].y == 0.0, "Despawned projectile must report final server position (2.0, 0.0)")

-- 10.2 Fast projectile > snap_threshold under linear interpolation (now == nil) must not snap
local fast_proj = entity_mod.new_entity(999, "rail", 3)
local fast_buf = {
    { tick = 1, receive_time = 10.0, entities = { [999] = { x = 0, y = 0, vx = 80, vy = 0 } } },
    { tick = 2, receive_time = 10.1, entities = { [999] = { x = 80, y = 0, vx = 80, vy = 0 } } }
}
interp_mod.interpolate_remote_entity(fast_proj, fast_buf, 10.025, 30.0, 50.0)
assert(math.abs(fast_proj.x - 20.0) < 0.001, "Fast projectile > snap_threshold must linearly interpolate instead of snapping, got x=" .. tostring(fast_proj.x))

-- 10.3 Protobuf binary roundtrip for EntityType.PROJECTILE
if ok_pb and pb then
    local loaded = schema_submod.load("lib/")
    assert(loaded, "schema.load('lib/') must succeed")
    local encoded_ws = pb.encode("loci2d.ServerPacket", {
        sequence_id = 700, room_id = 1, session_epoch = 1,
        world_state = {
            tick = 700,
            timestamp = 23333,
            entities = {
                {
                    id = 950,
                    name = "pb_bolt",
                    entity_type = "PROJECTILE",
                    position = { x_bits = 12 * 65536, y_bits = -3 * 65536 },
                    velocity = { x_bits = 15 * 65536, y_bits = 0 }
                }
            }
        }
    })
    loci.entities = {}
    loci._mock_time = 4000.200
    loci._dispatch_raw_packet(encoded_ws)
    local pb_bolt = loci.entities[950]
    assert(pb_bolt ~= nil and pb_bolt:is_projectile() == true and pb_bolt.x == 12 and pb_bolt.y == -3, "Protobuf WorldState with EntityType.PROJECTILE must decode cleanly")
else
    print("[SKIPPED] Section 10.3 binary protobuf roundtrip (pb.so not loaded in pure-Lua fallback pass)")
end

-- 10.4 Defensive pcall around on_entity_despawned prevents snapshot ingestion from aborting
loci.entities = {}
loci._entities_list_cache = nil
loci.obstacles = {}
loci._obstacles_list_cache = nil
loci._snapshot_buffer = {}
admit(710, "LocalPlayer")

loci._handle_world_state({
    tick = 710,
    _receive_time = 6000.000,
    entities = {
        { id = 710, name = "LocalPlayer", entity_type = 0, position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } },
        { id = 960, name = "faulty_bolt", entity_type = 3, position = { x_bits = 1 * 65536, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } },
        { id = 961, name = "sibling_bolt", entity_type = 3, position = { x_bits = 2 * 65536, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
    }
})
assert(loci.my_entity_id == 710, "my_entity_id must be 710 before despawn regression check")

local despawn_calls_10_4 = {}
local captured_warnings_10_4 = {}
local orig_print_10_4 = _G.print
_G.print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring(select(i, ...))
    end
    table.insert(captured_warnings_10_4, table.concat(parts, "\t"))
end

loci.on_entity_despawned = function(id, ent)
    despawn_calls_10_4[id] = ent
    if id == 960 or id == 710 then
        error("simulated VFX callback failure")
    end
end

local ok_ingest_10_4, ingest_err_10_4 = pcall(loci._handle_world_state, {
    tick = 711,
    _receive_time = 6000.033,
    entities = {},
    obstacles = {
        {
            id = 501,
            blueprint = "wall",
            is_solid = true,
            collision_type = "solid",
            shape_type = 0,
            x_bits = 5 * 65536,
            y_bits = 5 * 65536,
            width_bits = 2 * 65536,
            height_bits = 2 * 65536
        }
    }
})
_G.print = orig_print_10_4

assert(ok_ingest_10_4, "on_entity_despawned error must not abort _handle_world_state: " .. tostring(ingest_err_10_4))
assert(despawn_calls_10_4[960] ~= nil and despawn_calls_10_4[961] ~= nil and despawn_calls_10_4[710] ~= nil,
    "All despawned entities must invoke on_entity_despawned even when an earlier callback throws")
assert(loci.entities[960] == nil and loci.entities[961] == nil and loci.entities[710] == nil,
    "All despawned entities must be removed from loci.entities despite callback errors")
assert(#loci.get_entities() == 0, "_entities_list_cache must be invalidated despite callback errors")
assert(loci.my_entity_id == nil, "my_entity_id must be cleared when local entity despawns even if callback throws")
assert(loci.get_obstacle(501) ~= nil, "Downstream obstacle ingestion must still execute after despawn callback errors")
assert(loci._snapshot_buffer[#loci._snapshot_buffer] and loci._snapshot_buffer[#loci._snapshot_buffer].tick == 711,
    "Downstream snapshot buffer recording must still execute after despawn callback errors")

local found_warning_10_4 = false
for _, msg in ipairs(captured_warnings_10_4) do
    if msg:find("%[Warning%] on_entity_despawned callback error", 1, false)
        and not msg:find("simulated VFX callback failure", 1, true) then
        found_warning_10_4 = true
        break
    end
end
assert(found_warning_10_4, "Expected [Warning] log for on_entity_despawned callback failure")

-- Cleanup Section 10
loci.on_entity_spawned = orig_spawned_10
loci.on_entity_despawned = orig_despawned_10
loci.on_match_state_changed = orig_match_state_10
loci.entities = {}
loci._entities_list_cache = nil
loci.obstacles = {}
loci._obstacles_list_cache = nil
loci.my_entity_id = nil
loci._snapshot_buffer = {}
loci._mock_time = nil

-- ============================================================================
-- 11. Scaled Action Direction & Magnitude Preservation (Card #126 / 3ODCPcLm)
-- ============================================================================
print("Testing Scaled Action Direction & Magnitude Preservation...")

loci._mock_time = 7000
admit(990, "Caster")
loci._handle_world_state({tick = 1, entities = {{id = 990}}})
local orig_send_intent_11 = loci._send_intent
local orig_action_cast_11 = loci.on_action_cast
local orig_match_state_11 = loci.on_match_state_changed
local last_intent_11 = nil

loci._send_intent = function(intent)
    last_intent_11 = intent
end
loci.on_match_state_changed = function() end

-- 11.1 Backward compatibility: loci.send_action normalizes by default
loci.send_action(1, 0.5, 0)
assert(last_intent_11 and last_intent_11.action, "send_action must emit action intent")
assert(last_intent_11.action.target_direction.x_bits == 65536, "default send_action must normalize partial (0.5, 0) to 1.0")
assert(last_intent_11.action.target_direction.y_bits == 0, "default send_action y_bits must be 0")

loci.send_action(1, 3, 4)
local norm_dx = entity_mod.bits_to_float(last_intent_11.action.target_direction.x_bits)
local norm_dy = entity_mod.bits_to_float(last_intent_11.action.target_direction.y_bits)
local norm_len = math.sqrt(norm_dx * norm_dx + norm_dy * norm_dy)
assert(math.abs(norm_dx - 0.6) < 0.001 and math.abs(norm_dy - 0.8) < 0.001, "default send_action(3, 4) must normalize to (0.6, 0.8)")
assert(math.abs(norm_len - 1.0) < 0.001, "default send_action length must be 1.0")

loci.send_action(1, 0, 0)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "default send_action(0, 0) must emit (0, 0)")

loci.send_action(1, nil, nil)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "default send_action(nil, nil) must emit (0, 0)")

-- 11.2 send_action_scaled preserves partial magnitude (0 < len < 1.0)
loci.send_action_scaled(2, 0.5, 0)
assert(last_intent_11.action.ability_id == 2, "ability_id must be 2")
assert(last_intent_11.action.target_direction.x_bits == 32768, "send_action_scaled(0.5, 0) must preserve x_bits=32768")
assert(last_intent_11.action.target_direction.y_bits == 0, "send_action_scaled(0.5, 0) y_bits must be 0")

loci.send_action_scaled(3, 0.3, -0.4)
local scaled_dx = entity_mod.bits_to_float(last_intent_11.action.target_direction.x_bits)
local scaled_dy = entity_mod.bits_to_float(last_intent_11.action.target_direction.y_bits)
local scaled_len = math.sqrt(scaled_dx * scaled_dx + scaled_dy * scaled_dy)
assert(math.abs(scaled_dx - 0.3) < 0.001 and math.abs(scaled_dy - (-0.4)) < 0.001,
    "send_action_scaled(0.3, -0.4) must preserve diagonal components")
assert(math.abs(scaled_len - 0.5) < 0.001, "send_action_scaled(0.3, -0.4) must preserve magnitude 0.5")

loci.send_action_scaled("7", "0.25", "-0.5")
assert(last_intent_11.action.ability_id == 7, "send_action_scaled must coerce string ability_id")
assert(last_intent_11.action.target_direction.x_bits == 16384, "send_action_scaled('0.25', '-0.5') x_bits must be 16384")
assert(last_intent_11.action.target_direction.y_bits == -32768, "send_action_scaled('0.25', '-0.5') y_bits must be -32768")

-- 11.3 send_action_scaled preserves unit vector (len == 1.0)
loci.send_action_scaled(4, 1, 0)
assert(last_intent_11.action.target_direction.x_bits == 65536 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(1, 0) must emit (1.0, 0)")

loci.send_action_scaled(4, 0.6, 0.8)
local unit_dx = entity_mod.bits_to_float(last_intent_11.action.target_direction.x_bits)
local unit_dy = entity_mod.bits_to_float(last_intent_11.action.target_direction.y_bits)
assert(math.abs(unit_dx - 0.6) < 0.001 and math.abs(unit_dy - 0.8) < 0.001,
    "send_action_scaled(0.6, 0.8) must preserve unit vector")

-- 11.4 send_action_scaled clamps vectors with len > 1.0 to unit length
loci.send_action_scaled(5, 3, 4)
local clamp_dx = entity_mod.bits_to_float(last_intent_11.action.target_direction.x_bits)
local clamp_dy = entity_mod.bits_to_float(last_intent_11.action.target_direction.y_bits)
local clamp_len = math.sqrt(clamp_dx * clamp_dx + clamp_dy * clamp_dy)
assert(math.abs(clamp_dx - 0.6) < 0.001 and math.abs(clamp_dy - 0.8) < 0.001,
    "send_action_scaled(3, 4) must clamp to (0.6, 0.8)")
assert(math.abs(clamp_len - 1.0) < 0.001, "clamped magnitude must be 1.0")

loci.send_action_scaled(5, -10, 0)
assert(last_intent_11.action.target_direction.x_bits == -65536 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(-10, 0) must clamp to (-1.0, 0)")

-- 11.5 send_action_scaled handles zero, nil, NaN, and Inf safely
loci.send_action_scaled(6, 0, 0)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(0, 0) must emit (0, 0)")

loci.send_action_scaled(6, nil, nil)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(nil, nil) must emit (0, 0)")

loci.send_action_scaled(6, 0 / 0, 1)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(NaN, 1) must safely emit (0, 0)")

loci.send_action_scaled(6, math.huge, 0)
assert(last_intent_11.action.target_direction.x_bits == 0 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action_scaled(Inf, 0) must safely emit (0, 0)")

-- 11.6 Optional preserve_magnitude flag on loci.send_action
loci.send_action(8, 0.25, 0, true)
assert(last_intent_11.action.target_direction.x_bits == 16384 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action with preserve_magnitude=true must preserve (0.25, 0)")

loci.send_action(8, 2, 0, true)
assert(last_intent_11.action.target_direction.x_bits == 65536 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action with preserve_magnitude=true must clamp len > 1.0 to 1.0")

loci.send_action(8, 0.25, 0, false)
assert(last_intent_11.action.target_direction.x_bits == 65536 and last_intent_11.action.target_direction.y_bits == 0,
    "send_action with preserve_magnitude=false must normalize (0.25, 0) to 1.0")

-- 11.7 Protobuf binary roundtrip + on_action_cast scaled magnitude preservation
if ok_pb and pb then
    local loaded = schema_submod.load("lib/")
    assert(loaded, "schema.load('lib/') must succeed for scaled action roundtrip")

    loci.send_action_scaled(9, 0.3, -0.4)
    local encoded_action_pkt = proto_submod.encode_game_packet(pb, 111, 7000.0, last_intent_11)
    assert(encoded_action_pkt ~= nil and #encoded_action_pkt > 0, "GamePacket with scaled ActionIntent must encode")

    local decoded_action_pkt = pb.decode("loci2d.GamePacket", encoded_action_pkt)
    assert(decoded_action_pkt and decoded_action_pkt.intent and decoded_action_pkt.intent.action,
        "Decoded GamePacket must contain ActionIntent")
    assert(decoded_action_pkt.intent.action.ability_id == 9, "Decoded ability_id must be 9")

    local dec_dx = entity_mod.bits_to_float(decoded_action_pkt.intent.action.target_direction.x_bits)
    local dec_dy = entity_mod.bits_to_float(decoded_action_pkt.intent.action.target_direction.y_bits)
    assert(math.abs(dec_dx - 0.3) < 0.001 and math.abs(dec_dy - (-0.4)) < 0.001,
        "Protobuf ActionIntent roundtrip must preserve partial magnitude (0.3, -0.4)")

    local cast_received = nil
    loci.on_action_cast = function(ent, ability_id, dir_x, dir_y)
        cast_received = { id = ent.id, ability_id = ability_id, dir_x = dir_x, dir_y = dir_y }
    end

    local encoded_broadcast = pb.encode("loci2d.ServerPacket", {
        sequence_id = 800, room_id = 1, session_epoch = 1,
        world_state = {
            tick = 800,
            timestamp = 26666,
            entities = {
                { id = 990, name = "Caster", entity_type = "PLAYER", position = { x_bits = 0, y_bits = 0 }, velocity = { x_bits = 0, y_bits = 0 } }
            },
            actions = {
                {
                    entity_id = 990,
                    ability_id = 9,
                    target_direction = {
                        x_bits = entity_mod.float_to_bits(0.3),
                        y_bits = entity_mod.float_to_bits(-0.4)
                    }
                }
            }
        }
    })
    loci.entities = {}
    loci._entities_list_cache = nil
    loci._mock_time = 7000.05
    loci._dispatch_raw_packet(encoded_broadcast)
    assert(cast_received ~= nil and cast_received.id == 990 and cast_received.ability_id == 9,
        "on_action_cast must fire for ActionBroadcast")
    assert(math.abs(cast_received.dir_x - 0.3) < 0.001 and math.abs(cast_received.dir_y - (-0.4)) < 0.001,
        "on_action_cast must preserve scaled magnitude (0.3, -0.4)")
else
    print("[SKIPPED] Section 11.7 binary protobuf roundtrip (pb.so not loaded in pure-Lua fallback pass)")
end

-- Cleanup Section 11
loci._send_intent = orig_send_intent_11
loci.on_action_cast = orig_action_cast_11
loci.on_match_state_changed = orig_match_state_11
loci.entities = {}
loci._entities_list_cache = nil
loci._snapshot_buffer = {}
loci._mock_time = nil

-- Entity names follow WorldState snapshots for an existing ID.
do
    local spawn_name
    local original_on_entity_spawned = loci.on_entity_spawned
    loci.on_entity_spawned = function(ent)
        spawn_name = ent.name
    end

    loci._handle_world_state({ entities = { { id = 1001, name = "Sentinel", entity_type = "NPC" } } })
    local ent = loci.entities[1001]
    assert(spawn_name == "Sentinel", "on_entity_spawned must see the authoritative entity name")
    assert(ent.name == "Sentinel" and ent.blueprint == "Sentinel", "creation must set name and blueprint")

    loci._handle_world_state({ entities = { { id = 1001, name = "Guardian", entity_type = "PROP" } } })
    assert(loci.entities[1001] == ent and spawn_name == "Sentinel", "rename must update the same entity without respawning")
    assert(ent.name == "Guardian" and ent.blueprint == "Guardian", "rename must synchronize name and blueprint")
    assert(ent.entity_type == "prop", "entity type must still update in the same snapshot as a rename")
    assert(#loci.get_entities_by_blueprint("Sentinel") == 0 and loci.get_entities_by_blueprint("Guardian")[1] == ent,
        "blueprint lookup must use the new name")

    loci._handle_world_state({ entities = { { id = 1001 } } })
    assert(ent.name == "Guardian" and ent.blueprint == "Guardian", "omitted name must preserve the last known name")
    loci._handle_world_state({ entities = { { id = 1001, name = "" } } })
    assert(ent.name == "Guardian" and ent.blueprint == "Guardian", "empty name must preserve the last known name")

    loci.on_entity_spawned = original_on_entity_spawned
end

-- ============================================================================
-- 12. Synthetic Jitter, Out-of-Order Delivery & Watchdog Loss Fix (Issue #24)
-- ============================================================================
do
    local proto_submod_12 = require("loci.network.protocol")
    local orig_random = loci.netcode._random

    local saved = {
        sim_latency = loci.netcode.simulate_latency,
        sim_jitter = loci.netcode.simulate_jitter,
        sim_loss = loci.netcode.simulate_packet_loss,
        conn_timeout = loci.netcode.connection_timeout,
        auto_reconnect = loci.netcode.auto_reconnect,
        active = loci._active,
        send_intent = loci._send_intent,
        dispatch_raw = loci._dispatch_raw_packet,
        on_lost = loci.on_connection_lost,
        my_entity_id = loci.my_entity_id,
        last_pkt_t = loci._last_packet_received_time,
        last_state_t = loci._last_state_received_time,
        last_state_tick = loci._last_state_tick,
        last_state_timestamp = loci._last_state_timestamp,
        snapshot_buffer = loci._snapshot_buffer,
        delayed_in = loci._active.inbound,
        delayed_out = loci._active.outbound,
        mock_time = loci._mock_time,
    }

    local function with_simulator_samples(seq, fn)
        local idx = 0
        loci.netcode._random = function(...)
            idx = idx + 1
            return seq[idx] or 0.5
        end
        local ok, err = pcall(fn)
        loci.netcode._random = orig_random
        if not ok then error(err) end
    end

    -- 12.1 Default simulate_jitter is 0.0
    assert(loci.netcode.simulate_jitter == 0.0, "simulate_jitter must default to 0.0")

    -- 12.2 Outbound simulate_jitter: variable delays, same-tick reordering, FIFO stability & clamp
    loci._mock_time = 8000
    admit(819)
    local sent_out = {}
    loci._active.udp = {
        send = function(self, data) table.insert(sent_out, data) end,
        receive = function() return nil, "timeout" end,
        close = function() end
    }
    loci._send_intent = function() end
    loci.my_entity_id = nil
    loci._active.outbound = {}
    loci._active.inbound = {}
    loci.netcode.simulate_packet_loss = 0.0
    loci.netcode.simulate_latency = 0.050
    loci.netcode.simulate_jitter = 0.030

    with_simulator_samples({ 0.95, 0.50, 0.05 }, function()
        proto_submod_12.deliver_encoded_packet(loci._active, "out_1", 8000.000)
        proto_submod_12.deliver_encoded_packet(loci._active, "out_2", 8000.000)
        proto_submod_12.deliver_encoded_packet(loci._active, "out_3", 8000.000)
    end)

    assert(#sent_out == 0, "all 3 jittered outbound packets must be queued")
    assert(#loci._active.outbound == 3, "expected 3 queued outbound packets")
    assert(math.abs(loci._active.outbound[1].deliver_at - 8000.077) < 1e-6, "out_1 deliver_at mismatch")
    assert(math.abs(loci._active.outbound[2].deliver_at - 8000.050) < 1e-6, "out_2 deliver_at mismatch")
    assert(math.abs(loci._active.outbound[3].deliver_at - 8000.023) < 1e-6, "out_3 deliver_at mismatch")

    -- Flush all 3 in a single tick -> must deliver in ascending deliver_at order
    loci._mock_time = 8000.100
    loci.update(0.016)
    assert(#sent_out == 3, "all 3 outbound packets must flush at 8000.100")
    assert(sent_out[1] == "out_3" and sent_out[2] == "out_2" and sent_out[3] == "out_1",
        "outbound jitter must reorder ready packets by deliver_at")
    assert(#loci._active.outbound == 0, "outbound queue must drain completely")

    -- Equal deliver_at preserves FIFO insertion order
    sent_out = {}
    with_simulator_samples({ 0.50, 0.50 }, function()
        proto_submod_12.deliver_encoded_packet(loci._active, "fifo_1", 8001.000)
        proto_submod_12.deliver_encoded_packet(loci._active, "fifo_2", 8001.000)
    end)
    loci._mock_time = 8001.100
    loci.update(0.016)
    assert(sent_out[1] == "fifo_1" and sent_out[2] == "fifo_2", "equal deliver_at must preserve FIFO order")

    -- Negative delay clamping when simulate_latency = 0.0 and simulate_jitter > 0
    sent_out = {}
    loci.netcode.simulate_latency = 0.0
    loci.netcode.simulate_jitter = 0.020
    with_simulator_samples({ 0.0, 1.0 }, function()
        proto_submod_12.deliver_encoded_packet(loci._active, "clamp_immediate", 8002.000)
        proto_submod_12.deliver_encoded_packet(loci._active, "clamp_delayed", 8002.000)
    end)
    assert(#sent_out == 1 and sent_out[1] == "clamp_immediate", "clamped <=0ms jitter packet must send immediately")
    assert(#loci._active.outbound == 1 and math.abs(loci._active.outbound[1].deliver_at - 8002.020) < 1e-6,
        "positive jitter packet must queue for +20ms")
    loci._active.outbound = {}

    -- 12.3 Inbound simulate_jitter: reordering and delayed watchdog timestamp
    local inbound_queue = { "in_1", "in_2" }
    local dispatched_in = {}
    loci._active.udp = {
        send = function() end,
        receive = function()
            if #inbound_queue > 0 then
                return table.remove(inbound_queue, 1)
            end
            return nil, "timeout"
        end,
        close = function() end
    }
    loci._dispatch_raw_packet = function(data)
        table.insert(dispatched_in, data)
        loci._handle_world_state({tick = (loci._last_state_tick or 0) + 1, entities = {{id = 819}}})
    end
    loci._active.inbound = {}
    loci.netcode.simulate_latency = 0.050
    loci.netcode.simulate_jitter = 0.030
    loci.netcode.connection_timeout = 4.0
    local false_timeout = false
    loci.on_connection_lost = function() false_timeout = true end
    loci._mock_time = 8096.650
    loci._handle_world_state({tick = 1, entities = {{id = 819}}})
    seed_activity(8096.650)
    loci._mock_time = 8100.500

    with_simulator_samples({ 0.95, 0.05 }, function()
        loci.update(0.016)
    end)

    assert(#dispatched_in == 0, "delayed inbound packets must not dispatch immediately")
    assert(#loci._active.inbound == 2, "expected 2 queued inbound packets")
    assert(loci._last_packet_received_time == 8096.650,
        "watchdog timestamp must NOT refresh while inbound packets are still queued")

    loci._mock_time = 8100.600
    loci.update(0.016)
    assert(#dispatched_in == 2, "both inbound packets must dispatch once deliver_at passes")
    assert(dispatched_in[1] == "in_2" and dispatched_in[2] == "in_1",
        "inbound jitter must reorder ready packets by deliver_at")
    assert(loci._last_packet_received_time == 8100.600,
        "watchdog timestamp must update upon effective inbound delivery")
    assert(not false_timeout and loci.my_entity_id == 819,
        "pre-deadline queued packets sustain activity")

    -- Immediate zero-delay inbound packet updates watchdog timestamp immediately
    inbound_queue = { "in_immediate" }
    dispatched_in = {}
    loci.netcode.simulate_latency = 0.0
    loci.netcode.simulate_jitter = 0.0
    loci._mock_time = 8104.550
    loci.update(0.016)
    assert(#dispatched_in == 1 and dispatched_in[1] == "in_immediate", "zero-delay packet must dispatch immediately")
    assert(loci._last_packet_received_time == 8104.550, "zero-delay packet must update watchdog timestamp immediately")
    assert(not false_timeout and loci.my_entity_id == 819,
        "an immediately delivered packet must also prevent a heartbeat timeout")

    -- 12.4 Watchdog starvation under simulate_packet_loss = 1.0 with active socket traffic
    loci._dispatch_raw_packet = saved.dispatch_raw
    admit(820, "LossTester")
    loci._handle_world_state({tick = 1, entities = {{id = 820}}})
    local loss_dispatched = 0
    local lost_reason = nil
    local poll_burst = 0
    loci._active.udp = {
        send = function() end,
        receive = function()
            if poll_burst == 0 then
                poll_burst = 1
                return "dropped_world_state_bytes"
            end
            poll_burst = 0
            return nil, "timeout"
        end,
        close = function() end
    }
    loci._dispatch_raw_packet = function()
        loss_dispatched = loss_dispatched + 1
    end
    loci.on_connection_lost = function(reason)
        lost_reason = reason
    end
    loci.netcode.connection_timeout = 4.0
    loci.netcode.auto_reconnect = false
    loci.netcode.simulate_packet_loss = 1.0
    loci.netcode.simulate_latency = 0.0
    loci.netcode.simulate_jitter = 0.0
    loci._active.inbound = {}
    loci._active.outbound = {}
    seed_world(8200.000)

    for _, t in ipairs({ 8201.0, 8202.0, 8203.0, 8203.9 }) do
        loci._mock_time = t
        loci.update(0.016)
        assert(loss_dispatched == 0, "100% simulate_packet_loss must drop all inbound packets")
        assert(loci._last_packet_received_time == 8200.000,
            "dropped packets must NOT refresh _last_packet_received_time")
        assert(lost_reason == nil, "connection must not time out before connection_timeout elapses")
    end

    loci._mock_time = 8204.1
    loci.update(0.016)
    assert(lost_reason == "heartbeat timeout",
        "100% simulate_packet_loss must trigger on_connection_lost('heartbeat timeout'), got: " .. tostring(lost_reason))
    assert(loci.my_entity_id == nil, "watchdog timeout must clear my_entity_id")
    assert(not loci._candidate, "automatic recovery disabled")
    assert(loci._last_state_tick == nil and loci._last_state_timestamp == nil,
        "reconnecting after a timeout must allow a restarted server's tick sequence")

    -- 12.5 Delayed WorldState packets traverse the real decoder and snapshot handler.
    if ok_pb and pb then
        local snapshot_fields = {
            "entities", "_entities_list_cache", "obstacles", "_obstacles_list_cache",
            "globals", "server_tick_rate", "network_stats", "on_entity_spawned",
            "on_property_changed", "_schema_loaded",
        }
        local snapshot_saved = {}
        for _, field in ipairs(snapshot_fields) do
            snapshot_saved[field] = loci[field]
        end
        loci.entities = {}
        loci.obstacles = {}
        loci._entities_list_cache = nil
        loci._obstacles_list_cache = nil
        loci.network_stats = stats_submod.new({ capacity = 4 })
        loci.on_entity_spawned = function() end
        local property_changes = 0
        loci.on_property_changed = function() property_changes = property_changes + 1 end
        loci._dispatch_raw_packet = saved.dispatch_raw
        loci.netcode.simulate_packet_loss = 0.0
        loci._mock_time = 8300
        admit(821, "JitterTester")
        loci.netcode.simulate_latency = 0.050
        loci.netcode.simulate_jitter = 0.030

        local function encode_snapshot(tick, hp)
            return pb.encode("loci2d.ServerPacket", {
                sequence_id = tick, room_id = 1, session_epoch = 1,
                world_state = {
                    tick = tick,
                    timestamp = tick * 33,
                    entities = { { id = 821, name = "JitterTester", properties = { { key = "hp", value = hp } } } },
                },
            })
        end

        local packets = { (encode_snapshot(10, "100")), (encode_snapshot(11, "80")) }
        loci._active.udp = {
            receive = function() return table.remove(packets, 1) end,
        }
        loci._mock_time = 8300.000
        with_simulator_samples({ 0.95, 0.05 }, function() loci.update(0.016) end)
        loci._mock_time = 8300.030
        loci.update(0.030)
        assert(loci.entities[821].hp == 80 and loci._last_state_tick == 11, "the newer snapshot must apply first")
        loci._mock_time = 8300.100
        loci.update(0.070)
        assert(loci._last_packet_received_time == 8300.030, "the stale packet must not refresh activity")
        assert(loci.entities[821].hp == 80 and loci._last_state_tick == 11, "a late snapshot must not roll back state")
        assert(loci._last_state_received_time == 8300.030 and #loci._snapshot_buffer == 1,
            "stale snapshots must not refresh prediction or enter the interpolation buffer")
        assert(property_changes == 0 and loci.network_stats.out_of_order_count == 1,
            "a stale snapshot must be visible in telemetry without firing property callbacks")

        for _, field in ipairs(snapshot_fields) do
            loci[field] = snapshot_saved[field]
        end
    end

    -- Restore state
    loci.netcode._random = orig_random
    loci.netcode.simulate_latency = saved.sim_latency
    loci.netcode.simulate_jitter = saved.sim_jitter
    loci.netcode.simulate_packet_loss = saved.sim_loss
    loci.netcode.connection_timeout = saved.conn_timeout
    loci.netcode.auto_reconnect = saved.auto_reconnect
    loci._active = saved.active
    loci._send_intent = saved.send_intent
    loci._dispatch_raw_packet = saved.dispatch_raw
    loci.on_connection_lost = saved.on_lost
    loci.my_entity_id = saved.my_entity_id
    loci._last_packet_received_time = saved.last_pkt_t
    loci._last_state_received_time = saved.last_state_t
    loci._last_state_tick = saved.last_state_tick
    loci._last_state_timestamp = saved.last_state_timestamp
    loci._snapshot_buffer = saved.snapshot_buffer
    loci._active.inbound = saved.delayed_in
    loci._active.outbound = saved.delayed_out
    loci._mock_time = saved.mock_time
end

-- ============================================================================
-- 10. ACK/Snapshot-Driven Stop Reconciliation (Card #170 / ADR 0003 amendment)
-- ============================================================================
do
    local transport_mod = require("loci.network.transport")
    local schema_mod = require("loci.network.schema")
    local orig_create_udp = transport_mod.create_udp
    local orig_policy = loci._policy
    local orig_interval = loci.netcode.stop_reconcile_interval
    local orig_sim_latency = loci.netcode.simulate_latency
    local orig_capabilities = loci._capabilities
    local orig_clock = loci._clock
    local orig_mock_time = loci._mock_time
    local orig_hb = loci.netcode.heartbeat_interval

    local ok_codec, codec = schema_mod.prepare("lib")
    assert(ok_codec, "schema must prepare for stop reconciliation tests")

    local now, wire, active_room, active_epoch
    transport_mod.create_udp = function()
        return {
            receive = function() end,
            close = function() end,
            send = function(_, data)
                wire[#wire + 1] = codec.decode("loci2d.GamePacket", data)
                return #data
            end,
        }
    end

    local function deliver(pkt)
        pkt.room_id = active_room
        pkt.session_epoch = active_epoch
        loci._dispatch_raw_packet(codec.encode("loci2d.ServerPacket", pkt))
    end

    local function push_world(tick, ack, vx, vy, props)
        local prop_list = {}
        if props then
            for k, v in pairs(props) do
                prop_list[#prop_list + 1] = { key = k, value = tostring(v) }
            end
        end
        deliver({
            sequence_id = tick,
            ack_movement_sequence_id = ack,
            world_state = {
                tick = tick,
                timestamp = tick * 33,
                entities = {
                    {
                        id = 1,
                        name = "StopTest",
                        position = { x_bits = 0, y_bits = 0 },
                        velocity = {
                            x_bits = math.floor((vx or 0) * 65536 + 0.5),
                            y_bits = math.floor((vy or 0) * 65536 + 0.5),
                        },
                        properties = prop_list,
                    },
                },
            },
        })
    end

    local function count_stops(from_idx)
        local n = 0
        for i = (from_idx or 1), #wire do
            local m = wire[i].intent and wire[i].intent.move and wire[i].intent.move.direction
            if m and (m.x_bits or 0) == 0 and (m.y_bits or 0) == 0 then
                n = n + 1
            end
        end
        return n
    end

    local function setup_session(legacy)
        loci.disconnect()
        now, wire = 100.0, {}
        loci._mock_time = now
        loci._clock = nil
        loci._capabilities = 0
        loci.netcode.simulate_latency = 0
        loci.netcode.stop_reconcile_interval = 0.150
        loci.netcode.heartbeat_interval = 10.0
        loci.set_movement_policy(nil)
        assert(loci.connect_with({
            host = "peer",
            port = 1,
            player_name = "StopTest",
            compatibility = legacy and "legacy" or "strict",
            tick_rate = 30,
        }))
        local join_seq = wire[#wire].sequence_id
        active_room = legacy and 0 or 4
        active_epoch = legacy and 0 or 9
        deliver({
            sequence_id = join_seq,
            response = {
                sequence_id = join_seq,
                status = "joined",
                room_id = active_room,
                session_epoch = active_epoch,
                entity_id = legacy and 0 or 1,
                session_token = "tok_stop",
            },
        })
        push_world(1, 0, 0, 0)
        return loci._active
    end

    local function advance(dt)
        now = now + dt
        loci._mock_time = now
        loci.update(dt)
    end

    -- 10.1 SCOPED_ID: all 3 initial stops lost, snapshot keeps moving -> throttled reconcile with RTT
    do
        local a = setup_session(false)
        loci.send_move(-1, 0)
        local move_seq = wire[#wire].sequence_id
        push_world(2, move_seq, -2.2, 0)

        local mark = #wire + 1
        loci.send_move(0, 0)
        advance(0.035)
        advance(0.035)
        assert(count_stops(mark) == 3, "initial stop burst must emit 3 packets")

        -- Server still reports stale velocity with ACK pointing only at move_seq
        advance(0.100)
        push_world(6, move_seq, -2.2, 0)
        advance(0.040)
        assert(count_stops(mark) == 3, "must NOT reconcile before 150ms interval elapses")

        advance(0.020) -- total since 3rd stop = 160ms >= 150ms
        assert(count_stops(mark) == 4, "must emit 1st reconcile stop after 150ms")
        local rec_seq = wire[#wire].sequence_id

        -- RTT = 250ms widens cooldown to 250ms
        a.rtt_us = 250000
        push_world(11, move_seq, -2.2, 0)
        advance(0.160)
        assert(count_stops(mark) == 4, "must respect RTT-scaled cooldown (250ms)")
        advance(0.100) -- 260ms >= 250ms
        assert(count_stops(mark) == 5, "must emit 2nd reconcile stop after RTT cooldown")

        -- Once velocity reaches zero (even without new ACK), reconcile stops
        push_world(19, move_seq, 0, 0)
        advance(0.400)
        assert(count_stops(mark) == 5, "must stop reconciling once authoritative velocity is zero")

        -- Sanity: rec_seq was a valid stop sequence strictly after move_seq
        assert(rec_seq > move_seq)
    end

    -- 10.2 SCOPED_ID: ACK covering stop suppresses reconcile even with residual velocity (inertia/knockback)
    do
        setup_session(false)
        loci.send_move(1, 0)
        local mark = #wire + 1
        loci.send_move(0, 0)
        local stop_seq = wire[#wire].sequence_id
        advance(0.035)
        advance(0.035)
        assert(count_stops(mark) == 3)
        for t = 1, 10 do
            advance(0.050)
            push_world(2 + t, stop_seq, 4.0, 0)
        end
        assert(count_stops(mark) == 3, "confirmed stop ACK must suppress reconcile despite residual velocity")
    end

    -- 10.3 LEGACY_UNSCOPED: reconciles without ACK and stops at safety cap (12 retries)
    do
        setup_session(true)
        loci.send_move(-1, 0)
        local mark = #wire + 1
        loci.send_move(0, 0)
        advance(0.035)
        advance(0.035)
        assert(count_stops(mark) == 3)
        for t = 1, 20 do
            advance(0.160)
            push_world(2 + t, nil, -2.2, 0)
        end
        assert(count_stops(mark) == 15, "legacy reconcile must cap at 3 burst + 12 retries = 15, got " .. count_stops(mark))
    end

    -- 10.4 Guards: dashing_until, stunned_until, paralyzed_until, is_dead suppress reconcile
    do
        for _, guard in ipairs({
            { key = "dashing_until", active = "100", clear = "0" },
            { key = "stunned_until", active = "100", clear = "0" },
            { key = "paralyzed_until", active = "100", clear = "0" },
            { key = "is_dead", active = "true", clear = "false" },
        }) do
            setup_session(false)
            loci.send_move(1, 0)
            local move_seq = wire[#wire].sequence_id
            local mark = #wire + 1
            loci.send_move(0, 0)
            advance(0.035)
            advance(0.035)
            assert(count_stops(mark) == 3)
            push_world(5, move_seq, -2.2, 0, { [guard.key] = guard.active })
            advance(0.300)
            assert(count_stops(mark) == 3, guard.key .. " must suppress stop reconciliation")
            push_world(15, move_seq, -2.2, 0, { [guard.key] = guard.clear })
            advance(0.010)
            assert(count_stops(mark) == 4, "clearing " .. guard.key .. " must resume stop reconciliation")
        end
    end

    -- 10.5 Movement policy denial and server rejection suppress reconcile
    do
        local a = setup_session(false)
        loci.send_move(1, 0)
        local move_seq = wire[#wire].sequence_id
        local mark = #wire + 1
        loci.send_move(0, 0)
        advance(0.035)
        advance(0.035)
        assert(count_stops(mark) == 3)

        local allow_stop = false
        assert(loci.set_movement_policy(function(_, input)
            if input.kind == "stop" then return allow_stop end
            return true
        end))
        push_world(5, move_seq, -2.2, 0)
        advance(0.300)
        assert(count_stops(mark) == 3, "movement policy denial must suppress stop reconciliation")

        allow_stop = true
        advance(0.010)
        assert(count_stops(mark) == 4, "allowing policy must resume stop reconciliation")

        -- Server rejection marks d.refused and halts further reconciliation
        a.decision.refused = true
        push_world(10, move_seq, -2.2, 0)
        advance(0.400)
        assert(count_stops(mark) == 4, "refused stop decision must not reconcile")
    end

    -- 10.6 Delayed outbound cancellation at handoff & single in-flight reconcile
    do
        local a = setup_session(false)
        loci.send_move(1, 0)
        local move_seq = wire[#wire].sequence_id
        local mark = #wire + 1
        loci.send_move(0, 0)
        advance(0.035)
        advance(0.035)
        assert(count_stops(mark) == 3)

        loci.netcode.simulate_latency = 0.080
        push_world(5, move_seq, -2.2, 0)
        advance(0.160)
        assert(count_stops(mark) == 3, "reconcile stop must sit in outbound queue under latency")
        local pending = 0
        for _, item in ipairs(a.outbound) do
            if item.stop_reconcile then pending = pending + 1 end
        end
        assert(pending == 1, "must enqueue exactly one in-flight stop reconcile")

        -- Before delay expires, server reports stationary -> handoff must drop queued reconcile
        advance(0.040)
        push_world(8, move_seq, 0, 0)
        advance(0.060)
        assert(count_stops(mark) == 3, "handoff must cancel queued reconcile once server stops")
    end

    -- 10.7 Disabling via stop_reconcile_interval = 0 or false
    for _, disabled in ipairs({ 0, false }) do
        setup_session(false)
        loci.netcode.stop_reconcile_interval = disabled
        loci.send_move(1, 0)
        local move_seq = wire[#wire].sequence_id
        local mark = #wire + 1
        loci.send_move(0, 0)
        advance(0.035)
        advance(0.035)
        push_world(5, move_seq, -2.2, 0)
        advance(0.500)
        assert(count_stops(mark) == 3, "disabled stop_reconcile_interval must not reconcile")
    end

    loci.disconnect()
    transport_mod.create_udp = orig_create_udp
    loci.set_movement_policy(nil)
    loci._policy = orig_policy
    loci.netcode.stop_reconcile_interval = orig_interval
    loci.netcode.simulate_latency = orig_sim_latency
    loci.netcode.heartbeat_interval = orig_hb
    loci._capabilities = orig_capabilities
    loci._clock = orig_clock
    loci._mock_time = orig_mock_time
end

-- ============================================================================
-- 11. Full-Match CSV Telemetry Preservation & Quit Deduplication (Card #174)
-- ============================================================================
do
    local stats_mod = require("loci.telemetry.stats")
    local orig_stats = loci.network_stats
    local orig_auto = loci.netcode.auto_export_csv_on_quit
    local orig_export = loci.export_network_stats_csv
    local orig_io_open = io.open
    local orig_love = love

    -- 11.1 Default 18,000 rows, lazy allocation, exact ordering & FIFO wrap
    local s = stats_mod.new({ clock = function() return 1.0 end })
    assert(s.max_csv_rows == 18000, "default max_csv_rows must be 18000")
    assert(#s.csv_rows == 0, "csv_rows must allocate lazily")
    assert(not s:has_unexported_csv(), "fresh buffer must not report unexported data")

    for i = 1, 18000 do
        s:record_telemetry_row(i * 33, i, 60.0)
    end
    assert(s.csv_count == 18000 and s.csv_dropped == 0 and #s.csv_rows == 18000)
    assert(s:has_unexported_csv())

    local full_path = os.tmpname() .. ".csv"
    local p, count = s:export_csv(full_path)
    assert(p == full_path and count == 18000 and not s:has_unexported_csv())
    local fh = assert(io.open(full_path, "r"))
    local header = fh:read("*l")
    assert(header == "client_time_ms,server_tick,rtt_ms,jitter_ms,delta_snapshot_ms,loss_pct,fps")
    local rows_seen = 0
    for line in fh:lines() do
        rows_seen = rows_seen + 1
        local t_ms, tick = line:match("^(%d+),(%d+),")
        assert(tonumber(tick) == rows_seen and tonumber(t_ms) == rows_seen * 33,
            "row " .. rows_seen .. " out of order: " .. tostring(line))
    end
    fh:close()
    assert(rows_seen == 18000)
    os.remove(full_path)

    -- Push 500 more -> FIFO wraps, oldest 500 dropped, #csv_rows stays capped
    for i = 18001, 18500 do
        s:record_telemetry_row(i * 33, i, 60.0)
    end
    assert(s.csv_count == 18000 and s.csv_dropped == 500 and #s.csv_rows == 18000)
    assert(s:has_unexported_csv())
    local wrap_path = os.tmpname() .. ".csv"
    p, count = s:export_csv(wrap_path)
    assert(p == wrap_path and count == 18000)
    fh = assert(io.open(wrap_path, "r"))
    fh:read("*l")
    local first_line = fh:read("*l")
    assert(first_line:match("^16533,501,"), "first retained row after wrap must be 501, got " .. tostring(first_line))
    local last_line
    for line in fh:lines() do last_line = line end
    fh:close()
    assert(last_line:match("^610500,18500,"), "last retained row after wrap must be 18500, got " .. tostring(last_line))
    os.remove(wrap_path)

    -- 11.2 set_max_csv_rows validation, shrink & expand
    local r = stats_mod.new({ max_csv_rows = 10, clock = function() return 1.0 end })
    for _, bad in ipairs({ 0, -5, 1.5, math.huge, "10" }) do
        local ok_set, err = r:set_max_csv_rows(bad)
        assert(not ok_set and err == "invalid_max_csv_rows")
    end
    for i = 1, 8 do r:record_telemetry_row(i, i, 60.0) end
    assert(r:set_max_csv_rows(5))
    assert(r.max_csv_rows == 5 and r.csv_count == 5 and r.csv_dropped == 3)
    local shrink_path = os.tmpname() .. ".csv"
    p, count = r:export_csv(shrink_path)
    assert(p == shrink_path and count == 5)
    fh = assert(io.open(shrink_path, "r"))
    fh:read("*l")
    assert(fh:read("*l"):match("^4,4,"), "shrink must keep newest rows in order (starting at 4)")
    fh:close()
    os.remove(shrink_path)
    assert(r:set_max_csv_rows(20))
    assert(r.max_csv_rows == 20 and r.csv_count == 5)
    r:record_telemetry_row(9, 9, 60.0)
    local exp_path = os.tmpname() .. ".csv"
    p, count = r:export_csv(exp_path)
    assert(p == exp_path and count == 6)
    fh = assert(io.open(exp_path, "r"))
    fh:read("*l")
    assert(fh:read("*l"):match("^4,4,"))
    fh:close()
    os.remove(exp_path)

    -- 11.3 Deduplication: manual export + quit, empty quit, F4 mid-match + quit, write failure retry
    local exports = {}
    local t_stats = stats_mod.new({ max_csv_rows = 100, clock = function() return 1.0 end })
    loci.network_stats = t_stats
    loci.netcode.auto_export_csv_on_quit = true
    loci.export_network_stats_csv = function(filepath)
        local target = filepath or (os.tmpname() .. ".csv")
        local out, n = t_stats:export_csv(target)
        if out then
            exports[#exports + 1] = { path = out, count = n }
            return out
        end
        return nil
    end

    -- Empty buffer: quit must not export
    loci.quit()
    assert(#exports == 0, "quit on empty buffer must not export")

    -- Manual export followed by quit with no new rows: must not duplicate
    t_stats:record_telemetry_row(100, 1, 60)
    t_stats:record_telemetry_row(200, 2, 60)
    local manual_path = loci.export_network_stats_csv()
    assert(manual_path and #exports == 1 and exports[1].count == 2)
    loci.quit()
    assert(#exports == 1, "quit after manual export without new rows must not write duplicate CSV")

    -- Mid-match F4 + more rows + quit exports full buffer (0..end)
    t_stats:record_telemetry_row(300, 3, 60)
    t_stats:record_telemetry_row(400, 4, 60)
    assert(t_stats:has_unexported_csv())
    loci.quit()
    assert(#exports == 2 and exports[2].count == 4, "quit after new rows must export full buffer")

    -- Write failures keep csv_dirty = true so later retry succeeds
    t_stats:record_telemetry_row(500, 5, 60)
    for _, method in ipairs({ "write", "flush", "close" }) do
        io.open = function()
            local ok = function() return true end
            local f = { write = ok, flush = ok, close = ok }
            f[method] = function() return nil, "disk_full" end
            return f
        end
        assert(loci.export_network_stats_csv() == nil)
        assert(t_stats:has_unexported_csv(), "failed " .. method .. " must keep csv_dirty = true")
    end
    io.open = function() return nil end
    love = { filesystem = { write = function() return false end } }
    assert(loci.export_network_stats_csv() == nil and t_stats:has_unexported_csv())
    io.open = orig_io_open
    love = orig_love
    loci.quit()
    assert(#exports == 3 and exports[3].count == 5 and not t_stats:has_unexported_csv())
    for _, e in ipairs(exports) do os.remove(e.path) end

    -- 11.4 Session lifecycle: resume/reconnect preserves CSV, fresh initial clears CSV
    local transport_mod = require("loci.network.transport")
    local schema_mod = require("loci.network.schema")
    local orig_create_udp = transport_mod.create_udp
    local orig_mock_time = loci._mock_time
    local orig_caps = loci._capabilities
    local ok_codec, codec = schema_mod.prepare("lib")
    assert(ok_codec)
    local wire = {}
    transport_mod.create_udp = function()
        return {
            receive = function() end,
            close = function() end,
            send = function(_, data)
                wire[#wire + 1] = codec.decode("loci2d.GamePacket", data)
                return #data
            end,
        }
    end
    local function deliver_pkt(pkt, room, epoch)
        pkt.room_id, pkt.session_epoch = room, epoch
        loci._dispatch_raw_packet(codec.encode("loci2d.ServerPacket", pkt))
    end
    loci.disconnect()
    t_stats:clear_csv()
    loci._mock_time = 200.0
    loci._capabilities = 0
    assert(loci.connect_with({ host = "peer", port = 1, player_name = "CsvTest", tick_rate = 30 }))
    local j1 = wire[#wire].sequence_id
    deliver_pkt({
        sequence_id = j1,
        response = { sequence_id = j1, status = "joined", room_id = 4, session_epoch = 10, entity_id = 1, session_token = "tok1" }
    }, 4, 10)
    t_stats:record_telemetry_row(1000, 1, 60)
    t_stats:record_telemetry_row(1033, 2, 60)
    assert(t_stats.csv_count == 2)

    -- Explicit resume with continuity preserves accumulated rows
    assert(loci.resume_with({ host = "peer", port = 1, player_name = "CsvTest", session_token = "tok1", tick_rate = 30 }))
    local j2 = wire[#wire].sequence_id
    deliver_pkt({
        sequence_id = j2,
        response = { sequence_id = j2, status = "resumed", room_id = 4, session_epoch = 11, entity_id = 1, session_token = "tok1" }
    }, 4, 11)
    assert(t_stats.csv_count == 2, "resumed session must preserve CSV rows")

    -- Fresh initial connection (after disconnect) clears previous match CSV
    loci.disconnect()
    assert(loci.connect_with({ host = "peer", port = 1, player_name = "CsvTest", session_token = "", tick_rate = 30 }))
    local j3 = wire[#wire].sequence_id
    deliver_pkt({
        sequence_id = j3,
        response = { sequence_id = j3, status = "joined", room_id = 4, session_epoch = 12, entity_id = 2, session_token = "tok2" }
    }, 4, 12)
    assert(t_stats.csv_count == 0 and not t_stats.csv_dirty, "fresh initial join must clear previous CSV")

    loci.disconnect()
    transport_mod.create_udp = orig_create_udp
    loci._mock_time = orig_mock_time
    loci._capabilities = orig_caps
    loci.network_stats = orig_stats
    loci.netcode.auto_export_csv_on_quit = orig_auto
    loci.export_network_stats_csv = orig_export
    io.open = orig_io_open
    love = orig_love
end

-- ============================================================================
-- 12. Connection Loss, Recovery & Snapshot Gap Telemetry (Card #175 / Issue #46)
-- ============================================================================
do
    local transport_mod = require("loci.network.transport")
    local schema_mod = require("loci.network.schema")
    local stats_mod = require("loci.telemetry.stats")
    local orig_create_udp = transport_mod.create_udp
    local orig_stats = loci.network_stats
    local orig_auto = loci.netcode.auto_export_csv_on_quit
    local orig_caps = loci._capabilities
    local orig_mock_time = loci._mock_time
    local orig_clock = loci._clock
    local orig_auto_rec = loci.netcode.auto_reconnect
    local orig_io_open = io.open
    local orig_export_fn = loci.export_network_stats_csv

    local ok_codec, codec = schema_mod.prepare("lib")
    assert(ok_codec)

    local now, wire = 100.0, {}
    local function set_now(t)
        now = t
        loci._mock_time = t
    end
    transport_mod.create_udp = function()
        return {
            receive = function() end,
            close = function() end,
            send = function(_, data)
                wire[#wire + 1] = codec.decode("loci2d.GamePacket", data)
                return #data
            end,
        }
    end
    local function deliver(pkt, room, epoch, udp)
        pkt.room_id, pkt.session_epoch = room, epoch
        loci._dispatch_raw_packet(codec.encode("loci2d.ServerPacket", pkt), udp)
    end
    local function push_world(tick, room, epoch, ent_id, ack)
        deliver({
            sequence_id = tick,
            ack_movement_sequence_id = ack or 0,
            world_state = {
                tick = tick,
                timestamp = tick * 33,
                entities = {
                    { id = ent_id or 1, name = "EvTest", position = { x_bits = 0, y_bits = 0 } }
                },
            },
        }, room, epoch)
    end
    local function file_exists(path)
        local f = io.open(path, "r")
        if f then f:close(); return true end
        return false
    end
    local function read_all(path)
        local f = assert(io.open(path, "r"))
        local body = f:read("*a")
        f:close()
        return body
    end

    local t_stats = stats_mod.new({ clock = function() return now end })
    loci.network_stats = t_stats
    loci._clock = nil
    loci._capabilities = 0
    loci.netcode.auto_reconnect = true
    loci.netcode.auto_export_csv_on_quit = true

    -- 12.1 Outage + auto-reconnect distinguishing snapshot_gap_ms vs recovery_ms without leaking secrets
    loci.disconnect()
    wire = {}
    set_now(100.000)
    assert(loci.connect_with({
        host = "peer",
        port = 1,
        player_name = "EvTest",
        access_token = "INVITE_SECRET_ABC",
        tick_rate = 30,
    }))
    local j1 = wire[#wire].sequence_id
    deliver({
        sequence_id = j1,
        response = {
            sequence_id = j1, status = "joined", room_id = 4, session_epoch = 10,
            entity_id = 1, session_token = "SECRET_TOKEN_XYZ",
        },
    }, 4, 10)
    push_world(144, 4, 10, 1, 0)
    assert(t_stats.connection_events_count == 0, "healthy initial join must emit 0 outage events")

    -- 4.1s silence triggers watchdog (loss_detected + recovery_started)
    set_now(104.100)
    loci.update(0.100)
    local cand = assert(loci._candidate)
    local j2 = wire[#wire].sequence_id
    assert(t_stats.connection_events_count == 2)

    -- Server resumes at t=106.002 with same entity and tick 324 (gap = 6002ms, recovery = 1902ms)
    set_now(106.002)
    deliver({
        sequence_id = j2,
        response = {
            sequence_id = j2, status = "resumed", room_id = 4, session_epoch = 11,
            entity_id = 1, session_token = "SECRET_TOKEN_XYZ",
        },
    }, 4, 11, cand.udp)
    push_world(324, 4, 11, 1, 0)

    local evs = t_stats:get_connection_events()
    assert(#evs == 3, "expected loss_detected, recovery_started, playable_restored; got " .. #evs)
    assert(evs[1].event == "loss_detected" and evs[1].last_server_tick == 144)
    assert(evs[2].event == "recovery_started" and evs[2].operation == "auto_reconnect")
    assert(evs[3].event == "playable_restored")
    assert(evs[3].same_entity == true and evs[3].last_server_tick == 144 and evs[3].resumed_server_tick == 324)
    assert(math.abs(evs[3].snapshot_gap_ms - 6002.0) < 1.0, "snapshot_gap_ms mismatch: " .. tostring(evs[3].snapshot_gap_ms))
    assert(math.abs(evs[3].recovery_ms - 1902.0) < 1.0, "recovery_ms mismatch: " .. tostring(evs[3].recovery_ms))
    assert(t_stats.last_snapshot_gap_ms and t_stats.last_recovery_ms and t_stats.last_snapshot_gap_ms > t_stats.last_recovery_ms)

    local base_csv = os.tmpname() .. ".csv"
    local p, n, ev_p, ev_n = t_stats:export_csv(base_csv)
    assert(p == base_csv and n == 2 and ev_p and ev_n == 3 and not t_stats:has_unexported_csv())
    local main_body = read_all(p)
    local ev_body = read_all(ev_p)
    assert(main_body:match("^client_time_ms,server_tick,rtt_ms,jitter_ms,delta_snapshot_ms,loss_pct,fps\n"))
    assert(ev_body:match("^client_time_ms,event,operation,code,room_id,session_epoch,entity_id,same_entity,last_server_tick,resumed_server_tick,snapshot_gap_ms,recovery_ms\n"))
    assert(not main_body:find("SECRET_TOKEN_XYZ", 1, true) and not main_body:find("INVITE_SECRET_ABC", 1, true))
    assert(not ev_body:find("SECRET_TOKEN_XYZ", 1, true) and not ev_body:find("INVITE_SECRET_ABC", 1, true))
    assert(ev_body:find("playable_restored", 1, true) and ev_body:find(",true,144,324,", 1, true))
    os.remove(p)
    os.remove(ev_p)

    -- 12.2 Terminal failure after outage and terminal failure on initial join (with 0 snapshots)
    set_now(110.500)
    loci.update(0.100) -- watchdog fires at 106.002 + 4.0 = 110.002
    assert(loci._candidate ~= nil)
    set_now(119.000) -- exceeds 8s auto_reconnect deadline
    loci.update(0.100)
    evs = t_stats:get_connection_events()
    local last_ev = evs[#evs]
    assert(last_ev.event == "terminal_failure" and last_ev.code == "join_timeout")
    assert(last_ev.snapshot_gap_ms and last_ev.recovery_ms and last_ev.snapshot_gap_ms > last_ev.recovery_ms)

    -- Fresh initial join that times out with 0 snapshot rows still triggers auto-export on quit
    loci.disconnect()
    t_stats:clear_csv()
    t_stats:clear_connection_events()
    wire = {}
    set_now(200.000)
    assert(loci.connect_with({ host = "peer", port = 1, player_name = "EvTest", tick_rate = 30 }))
    assert(t_stats.csv_count == 0 and t_stats.connection_events_count == 0)
    set_now(204.500)
    loci.update(0.100)
    assert(t_stats.connection_events_count == 1 and t_stats:has_unexported_csv())
    local quit_exports = 0
    local saved_paths = {}
    loci.export_network_stats_csv = function()
        local out = os.tmpname() .. ".csv"
        local op, _, oep = t_stats:export_csv(out)
        if op then
            quit_exports = quit_exports + 1
            saved_paths[#saved_paths + 1] = op
            if oep then saved_paths[#saved_paths + 1] = oep end
            return op, oep
        end
    end
    loci.quit()
    assert(quit_exports == 1 and not t_stats:has_unexported_csv())
    loci.quit()
    assert(quit_exports == 1, "second quit must not re-export events")
    for _, fp in ipairs(saved_paths) do os.remove(fp) end
    loci.export_network_stats_csv = orig_export_fn

    -- 12.3 Stable session: 0 events, export_csv does not create sidecar, explicit export_events_csv writes header
    loci.disconnect()
    t_stats:clear_csv()
    t_stats:clear_connection_events()
    wire = {}
    set_now(300.000)
    assert(loci.connect_with({ host = "peer", port = 1, player_name = "EvTest", tick_rate = 30 }))
    local j3 = wire[#wire].sequence_id
    deliver({
        sequence_id = j3,
        response = {
            sequence_id = j3, status = "joined", room_id = 4, session_epoch = 12,
            entity_id = 2, session_token = "tok3",
        },
    }, 4, 12)
    for t = 1, 10 do
        set_now(300.000 + t * 0.033)
        push_world(t, 4, 12, 2, 0)
    end
    assert(t_stats.connection_events_count == 0)
    local stable_csv = os.tmpname() .. ".csv"
    local stable_ev = stable_csv:gsub("%.csv$", "_events.csv")
    local sp, sn, sep = t_stats:export_csv(stable_csv)
    assert(sp == stable_csv and sn == 10 and sep == nil and not file_exists(stable_ev))
    local ep_out, en_out = t_stats:export_events_csv(stable_ev)
    assert(ep_out == stable_ev and en_out == 0 and file_exists(stable_ev))
    os.remove(stable_csv)
    os.remove(stable_ev)

    -- 12.4 Sidecar write failure keeps dirty flag set, and FIFO event ring caps at max_connection_events
    local capped = stats_mod.new({ max_connection_events = 3, clock = function() return 1.0 end })
    for i = 1, 5 do
        capped:record_connection_loss({ now = i, room_id = 1, session_epoch = i, entity_id = 1, last_server_tick = i })
    end
    assert(capped.connection_events_count == 3 and capped.connection_events_dropped == 2)
    local cap_evs = capped:get_connection_events()
    assert(#cap_evs == 3 and cap_evs[1].session_epoch == 3 and cap_evs[3].session_epoch == 5)
    capped:record_telemetry_row(1000, 1, 60)
    local calls = 0
    io.open = function()
        calls = calls + 1
        if calls == 2 then return nil, "disk_full" end
        local good = function() return true end
        return { write = good, flush = good, close = good }
    end
    assert(not capped:export_csv("fail_sidecar.csv") and capped:has_unexported_csv())
    io.open = orig_io_open

    loci.disconnect()
    transport_mod.create_udp = orig_create_udp
    loci.network_stats = orig_stats
    loci.netcode.auto_export_csv_on_quit = orig_auto
    loci.netcode.auto_reconnect = orig_auto_rec
    loci._capabilities = orig_caps
    loci._mock_time = orig_mock_time
    loci._clock = orig_clock
    loci.export_network_stats_csv = orig_export_fn
    io.open = orig_io_open
end

print("All loci_client.lua SDK unit tests passed successfully!")
