# Loci2D Client SDK - AI Agent Reference

> **Context:** You are an AI assistant helping a developer build a multiplayer 2D game using Love2D and the `loci2d` game engine. 

## Engine Architecture (For the AI)
- `loci2d` is an authoritative Rust server that handles all physics, collisions, and state.
- The developer is using the `loci` (`loci_client.lua`) SDK, which abstracts away all UDP sockets, Protocol Buffers, and network interpolation. **DO NOT generate any `luasocket` or `protobuf` code.**
- The server uses fixed-point math internally, but the SDK automatically converts this. **Always use standard Lua floats** for coordinates (`x`, `y`).
- The SDK automatically manages the player's connection and session heartbeat.

## Public SDK API

### 1. Connection Lifecycle & Session Resume
- `loci.connect(ip, port, player_name, [base_path], [tick_rate], [session_token])`: Connects to the server (and optionally resumes an existing session if `session_token` is provided).
- `loci.resume(ip, port, [player_name], [session_token], [base_path], [tick_rate])` reuses a known binding's socket, credential and resolved room for the same destination. Supply the name when starting without a known binding.
- `loci.connect_with(options)` and `loci.resume_with(options)` take `host`, `port`, `player_name`, optional `base_path`, `tick_rate`, `room_id`, `access_token` (invite), `session_token` and `compatibility`. The default `"strict"` requires a scoped authoritative player ID. Only explicit `"legacy"` permits a unique exact PLAYER name match when the ID is unavailable.
- All four calls return `true` on local startup or `false, code` on local failure. An old session can remain playable until the new handshake confirms. Wait for the new binding's matching player before sending gameplay. An uncertain scoped resume waits for a correlated Pong and a strictly newer complete state containing the player. An uncertain unscoped resume fails with `sequence_unavailable`.
- `loci.get_room_id()` returns the confirmed room or nil. Persist session credentials per host, port and resolved room. `loci.get_session_token()` returns the active token, otherwise a staged token. `loci.set_session_token(token)` stages or clears a credential for the next explicit operation. Keep invites separate and never log either value.
- `loci.disconnect(reason)`: Disconnects gracefully and invalidates the current `session_token`.
- `loci.update(dt)`: **MUST** be called every frame inside `love.update(dt)`. It processes a bounded batch of packets, handles entity interpolation, and runs the automatic reconnection watchdog.

### 2. State Access
Keep entity and obstacle IDs, callback keys and snapshot ticks as returned. Values through `9007199254740991` are Lua numbers. Larger values are decimal strings through `18446744073709551615`. Preserve them in storage and lookups, including owner IDs. Avoid `tonumber` on large IDs and raw `<` on mixed types.

Strict sessions use deltas, fragmented snapshots and independent versioned obstacles. Legacy sessions use full snapshots. The SDK handles ACKs and bounded repairs. During geometry repair, the last complete map remains visible and collision-dependent prediction pauses. Handle `obstacle_sync_failed` as a terminal session failure. Entity and obstacle queries return ascending numeric ID order.

- `loci.get_snapshot_buffer()` returns a copy of recent atomic commits. Each entry has `tick`, `receive_time`, `obstacles_version` and `entities[id]` with authoritative `x`, `y`, `vx`, `vy`. A version alone does not prove the chunks have arrived.
- `loci.get_entities()` returns the active entities. Draw `x` and `y`. The last committed transform is mirrored in `server_x`, `server_y`, `server_vx` and `server_vy`. Velocities are in units per tick.
- `loci.get_entities_by_blueprint(blueprint_name)`: Filters active entities by blueprint name.
- `loci.get_entities_by_type(entity_type)`: Filters active entities by normalized type (`"player"`, `"npc"`, `"prop"`, `"projectile"`), sorted by `id`.
- `loci.get_projectiles()`: Convenience helper returning all active projectile entities (`entity:is_projectile()`), sorted by `id`.
- `loci.get_my_entity()` returns nil during synchronization, after 500 ms without a world commit or while sequence recovery suspends gameplay. General entity queries can still show the avatar.
- `loci.get_input_revision()` returns nil without control and a stable opaque value during continuous play. Compare only for equality after `update`. A change-only game can miss loss and restoration within one update without this check. On a new revision sample current controls once when permitted, including neutral input. Coalesce this with any reconnection resample. Never replay cached movement or actions.
- `loci.get_globals()`: Returns a table of global match properties (e.g., scores, timers).
- `loci.get_entities_in_radius(center_x, center_y, radius)`: Spatial query helper.
- `loci.get_obstacles()`: Returns a list of all active static obstacles (`wall`, `crate`, `trigger`), sorted by `id`.
- `loci.get_obstacle(id)`: Returns a single `Obstacle` by ID, or `nil`.
- `loci.get_obstacles_by_blueprint(blueprint_name)`: Filters active obstacles by blueprint (e.g., `"wall"`, `"crate"`).
- `loci.get_solid_obstacles()`: Returns only solid physical blockers (`obs.is_solid == true`).
- `loci.get_obstacles_in_radius(center_x, center_y, radius)`: Spatial query checking shape overlap within `radius`.

### 3. The `Entity` Object
Entities are NOT simple tables. They have a metatable that automatically casts properties.
- **Transform**: `entity.x`, `entity.y`, `entity.vx`, `entity.vy` (all floats).
- **Metadata**: `entity.id`, `entity.blueprint` (string), `entity.entity_type` (`"player"`, `"npc"`, `"prop"`, or `"projectile"`).
- **Collider radius**: `entity.radius` and `entity:get_radius()` return the radius in world units. Both prefer a positive radius from the snapshot, then the numeric `radius` property, then `loci.netcode.default_entity_radius`.
- **Dynamic Properties**: Accessed directly via `entity.prop_name` (e.g., `entity.hp`, `entity.team`). Values are automatically cast to `number` or `boolean`.
- **Methods**: 
  - `entity:is_local_player()` -> bool
  - `entity:is_projectile()` / `entity:is_player()` / `entity:is_npc()` / `entity:is_prop()` -> bool
  - `entity:distance_to(other_entity_or_table)` -> number

### 3b. The `Obstacle` Object
Static obstacles (`wall`, destructible `crate`, `trigger` zone) also use an auto-casting metatable:
- **Geometry & Transform**: `obs.x`, `obs.y`, `obs.shape` (`"aabb"` or `"circle"`), `obs.width`, `obs.height` (for AABB), `obs.radius` (for Circle).
- **Metadata**: `obs.id`, `obs.blueprint`, `obs.is_solid` (bool), `obs.collision_type` (`"solid"`, `"destructible"`, `"trigger"`).
- **Dynamic Properties**: Accessed via `obs.prop_name` or `obs:get(key, default)` (e.g., `obs.hp`, `obs.material`).
- **Methods**:
  - `obs:bounds()` -> `min_x, min_y, max_x, max_y`
  - `obs:contains_point(px, py)` -> bool
  - `obs:intersects_circle(cx, cy, radius)` -> bool
  - `obs:distance_to(other_or_table)` -> number

### 4. Sending Intents (Client -> Server)
- `loci.send_move_to_position(x,y)` accepts absolute I16F16 coordinates from −32768 through 2147483647/65536 once per selection. Check `true` or `false,code`. Loss can leave previous server movement active. A new direction, explicit stop or target supersedes previous retries. A movement ACK confirms consumption independently of Lua refusal.
- Use `loci.set_movement_policy(fn)` for a live boolean authorization check on `fn(view,input)`, including stops and retries. Passing nil removes it. Keep authorization independent of simulation.
- `loci.set_prediction_handler(fn)` is live-only. For replay select `loci.set_prediction_model({version=1,simulate=fn})`. Either setter with nil restores default physics. Disable simulation with `loci.netcode.prediction_enabled=false`. Configure the room tick rate explicitly. New setters return true or false and a code.
- Model `simulate(state,input,dt,context)` always returns a fresh table of exactly four finite numbers `x,y,vx,vy`. Model velocities are per second. Use only the supplied inputs. Apply effects conditionally for `direction` (dx,dy), `stop` and opted-in `destination` (x,y). For `continue` evolve existing motion without starting a command. Optional `predict_destination` defaults to false. Choose one `collision_mode` from `model` (default), `sdk` or `none`.
- Optional `capture_context(view,input,dt)` captures plain trajectory-independent data up to 4 KiB, including references. Use `view.properties`, `tick`, `tick_rate`, `entity_id` and applicable `geometry_version`. Return `view.geometry` inside the context for scoped historical `:count()` and one-based `:get(i)`. Optional `align(state,delta_seconds,context)` continues motion without command effects. Only capture and alignment can return `nil,"unavailable"`. Throws and invalid physics isolate the generation until valid re-registration.

- `loci.send_move(dir_x, dir_y)`: Sends a movement intent. The vector does not need to be normalized. Stops emit the 3-packet burst (`stop_redundancy_count`, 30 ms spacing) and then reconcile via `loci.netcode.stop_reconcile_interval` (default `0.150` s, RTT-scaled up to `0.500` s; `<= 0` or `false` disables) while an unacknowledged post-stop snapshot still reports velocity `> 0.05` u/tick (respecting CC, `dashing_until`, `set_movement_policy`, and a 12-retry cap on legacy unscoped peers).
- `loci.send_action(ability_id, dir_x, dir_y, [preserve_magnitude])`: Casts an ability aiming in a direction vector. By default (`preserve_magnitude` omitted or `false`), `(dir_x, dir_y)` is normalized to unit length (`1.0`). When `preserve_magnitude` is `true`, magnitudes in `(0, 1]` are preserved and vectors with `len > 1.0` are safely clamped to `1.0`.
- `loci.send_action_scaled(ability_id, dir_x, dir_y)`: Convenience wrapper for `loci.send_action(ability_id, dir_x, dir_y, true)`. Preserves aim magnitude in `(0, 1]` (clamping `len > 1.0` to `1.0`) for variable-distance / ground-targeted abilities.
- `loci.send_action_at_position(ability_id, target_world_x, target_world_y)`: Casts an ability towards a World Space coordinate (automatically calculates direction vector from local player entity).
- `loci.send_action_direction(ability_id, dir_x, dir_y)`: Explicit directional cast alias for `send_action`.

### 5. Event Callbacks (Server -> Client)
The developer must assign functions to these callbacks to react to server events:
- `loci.on_entity_spawned = function(entity)`
- `loci.on_entity_despawned = function(entity_id, last_entity)`: `last_entity` carries the final authoritative `x, y` and metadata for impact VFX/SFX.
- `loci.on_property_changed = function(entity, key, old_val, new_val)`: Ideal for updating UI or VFX.
- `loci.on_obstacle_spawned = function(obstacle)`
- `loci.on_obstacle_destroyed = function(obstacle_id, last_obstacle)`: Ideal for crate destruction VFX/SFX.
- `loci.on_obstacle_property_changed = function(obstacle, key, old_val, new_val)`
- `loci.on_action_cast = function(entity, ability_id, dir_x, dir_y)`: Fired when an entity successfully casts an ability; preserves any scaled magnitude sent by the caster. Trigger particle effects or sounds here.
- `loci.on_match_state_changed = function(state, winner)`: `state` is "running", "paused", or "ended".
- `loci.on_intent_rejected = function(reason)`: Fired if the server denies a client action.
- `loci.on_connection_failed = function(code, reason, context)` receives terminal failures. Use the code for policy and `context.session_retained` to check for a surviving binding.
- `loci.on_connection_lost = function(reason, context)`: Fires on transport loss after play. Check `context.retrying` before starting another operation. The 4-second watchdog is independent of the 5-second synchronization limit. Valid Pongs alone cannot prevent `sync_timeout`. Initial and explicit admissions allow five sends in 4 seconds. Ordinary automatic admission allows nine in 8 seconds from detection.
- `loci.on_reconnected = function(entity_id)`: Fires once after eligible restoration with the refreshed player available. A fresh join after explicit token expiry has no restoration event. Same-binding recovery is silent. A sequence rebind restores connectivity only after actual loss. Always check the input revision.

## AI Instructions
When asked to implement a game feature:
1. Put all visual/audio logic inside the event callbacks (e.g., play attack sound in `on_action_cast`).
2. Map Love2D inputs (`love.keypressed`, `love.mousepressed`) directly to `loci.send_move` and `loci.send_action`.
3. Read game state directly from `loci.get_entities()` and `loci.get_obstacles()` inside `love.draw` to render the game. Do not maintain a separate list of game objects.

### 6. Network Telemetry & Debugging (ADR / Card Telemetria)
The SDK measures RTT in ms from correlated Pongs, subtracting server hold once. Check `loci.get_network_stats().rtt_available`. The bounded FIFO CSV ring defaults to 18,000 rows (10 min at 30 Hz, lazily allocated, configurable via `max_csv_rows` / `set_max_csv_rows(n)`, oldest drops counted in `csv_dropped`) and leaves unavailable RTT and jitter blank. `loci.quit()` skips duplicate auto-export when no new rows were recorded since the last successful write (`has_unexported_csv()`), while manual exports keep the buffer intact and fresh `initial` connections clear it. Jitter tracks absolute RTT changes with weight 1/16. Estimated loss compares committed snapshots with the inclusive tick span since the first commit. Lower replication frequency also creates gaps. Inspect `correction_error`, `keyframe_recovery_ms`, `geometry_recovery_ms` and `diagnostic` in network stats. Keep the fixed 50 ms LAN delay or enable `loci.netcode.adaptive_interpolation = true` for 66–120 ms.
- `loci.get_ping()` / `loci.get_rtt()` -> number: Current RTT in milliseconds.
- `loci.get_jitter()` -> number: Current RFC 3550 EWMA jitter in milliseconds.
- `loci.get_packet_loss()` -> number: Packet loss percentage (0.0 to 100.0).
- `loci.get_tick_hz()` -> number: Measured server snapshot rate in Hz.
- `loci.get_network_stats()` -> table: All aggregated metrics.
- `loci.toggle_debug_overlay()`: Toggles the on-screen network telemetry HUD.
- `loci.draw_debug_overlay(x, y)` / `loci.draw()`: Renders `[REDE] Ping: 42ms (min: 35 | max: 85) | Jitter: 8.2ms | Loss: 1.2% | Tick: 30.1 Hz`.
- `loci.export_network_stats_csv([filepath])`: Exports telemetry to CSV (`logs/network_stats_<timestamp>.csv`) and, when connection events exist, writes a sanitized `<base>_events.csv` sidecar (`loss_detected`, `recovery_started`, `playable_restored`, `terminal_failure`) distinguishing `snapshot_gap_ms` from `recovery_ms`.
- `loci.export_network_events_csv([filepath])`: Explicitly exports the sanitized connection lifecycle events CSV (header-only when no outages occurred). Also inspectable via `loci.network_stats:get_connection_events()` and `get_network_stats()` (`connection_events_count`, `last_snapshot_gap_ms`, `last_recovery_ms`).
- `loci.keypressed(key)`: Handles `F3` (toggle overlay) and `F4` (export CSV).
- `loci.quit()`: Flushes and exports telemetry on game exit.
- **Built-in Synthetic Network Simulator (`loci.netcode`)**:
  - `loci.netcode.simulate_packet_loss` (`0.0` to `1.0`), `loci.netcode.simulate_latency` (seconds), and `loci.netcode.simulate_jitter` (`+/-` seconds) apply symmetrically to outbound and inbound UDP traffic, supporting out-of-order `deliver_at` delivery and accurate `connection_timeout` watchdog triggering under simulated packet loss.

### 7. Server-side scripting tips
- **Dash ability:** To implement a dash ability that passes through enemies but stops at walls, the server script should use `Loci.Physics.raycast` to find walls and `Loci.Commands.set_collision_filter` to temporarily ignore entities. Always remember to restore the original collision filter!
- **Walls, crates & trigger zones:** Spawn static geometry from `on_init` via `Loci.Commands.spawn_static_obstacle({ blueprint = "crate", position = { x = 10, y = 0 }, width = 4, height = 4, collision_type = "destructible", properties = { hp = 2 } })`. Client prediction automatically resolves against solid obstacles (`obs.is_solid == true`).
- **Physical projectiles:** Spawn projectiles with `Loci.Commands.spawn_entity({ blueprint = "fireball", entity_type = "Projectile", position = pos, velocity = { x = dir_x * 15, y = dir_y * 15 }, radius = 1.0, lifetime_ticks = 30 })`. Projectiles use swept CCD (anti-tunneling), sensor collision (`on_collision` without pushing targets), and notify `on_static_collision(entity_id, obstacle_id, nx, ny)` and `on_boundary_collision(entity_id, nx, ny)` for destruction or ricochet reflection.
