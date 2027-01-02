# Loci2D — Love2D Client SDK

> 🌐 *Read this in [Português (Brasil)](README.pt-BR.md)*

The **Loci2D Love2D SDK** (`loci_client.lua`) is a high-level abstraction layer designed to allow developers and students to build multiplayer games on the [LÖVE2D](https://love2d.org/) framework with minimal effort, without needing to interact directly with UDP sockets, raw Protocol Buffer buffers, or tick synchronization.

---

## SDK Directory Structure

```text
sdk-love2d/
├── loci.lua               # Primary module entry point (`require("loci")`)
├── loci_client.lua        # Backward-compatibility shim (`require("loci_client")`)
├── loci/                  # Modular SDK implementation
│   ├── init.lua           # Public API Facade & lifecycle manager
│   ├── entity.lua         # Entity metatable, properties auto-casting, queries
│   ├── obstacle.lua       # Obstacle metatable, bounds helpers, spatial queries
│   ├── network/           # Transport UDP, Protobuf schema, and protocol dispatch
│   ├── netcode/           # Snapshot buffer, interpolation, prediction & reconciliation
│   └── telemetry/         # Zero-GC RFC 3550 jitter, RTT, HUD overlay & CSV exporter
├── test_sdk.lua           # Unit test suite to validate the SDK locally
├── AI_REFERENCE.md        # Compact API reference formatted for LLMs / AI Agents
├── lib/
│   ├── game_packets.proto # Loci2D Protobuf packet definitions
│   ├── game_packets.pb    # Pre-compiled binary descriptor (ultra-fast loading)
│   ├── protoc.lua         # Pure-Lua Protobuf parser (fallback for runtime dynamic parsing)
│   └── network_stats.lua  # Backward-compatibility shim for telemetry
└── docs/
    ├── index.html         # Interactive visual guide for Love2D game development
    └── server_scripts.html# Guide for authoring server-side game rules
```

---

## Schema Loading Mechanism

Both descriptor paths require the native `pb` module. The SDK looks for `game_packets.proto` first and uses `game_packets.pb` when the text is absent. Pass a directory as `base_path` to select that directory only. The selected descriptor must match the bundled v0.7.1 contract even for older peers. A missing or incompatible schema makes `connect` or `resume` return `false` before sending or changing an existing session. Correct the path and retry.

Entity and obstacle IDs, callback keys and snapshot ticks are numbers through `9007199254740991` and canonical decimal strings above that through `18446744073709551615`. Keep these keys intact. Converting a large string with `tonumber` can merge two different IDs.

## Admission and migration

`connect(host, port, player_name, base_path, tick_rate, session_token)` and `resume(host, port, player_name, session_token, base_path, tick_rate)` keep their argument order. Both `connect_with` and `resume_with` accept the same named fields, including optional `base_path`, `tick_rate` and `session_token`.

```lua
local ok, code = loci.connect_with({
    host = "127.0.0.1", port = 8080, player_name = "Twin",
    room_id = 0, access_token = invite, compatibility = "strict"
})
```

A return of `true` means local startup succeeded. A replacement keeps the previous session playable until confirmation, then hides the player until a full state contains the assigned PLAYER. Check `get_my_entity()` for readiness. Handle terminal failures through `on_connection_failed(code, reason, context)`. Inspect `context.operation`, `phase`, `session_retained` and `retrying`. A local failure returns `false, code` synchronously. LÖVE provides the monotonic clock. Headless tests inject seconds through `loci._clock = require("loci.clock").new(source)` before connecting.

Room 0 selects the server default. Store `get_session_token()` only with its host, port and confirmed `get_room_id()`. The room is nil when unknown. `resume` can reuse the active credential at that destination. `set_session_token(token)` stages a token for the next explicit call, and nil clears staging. The getter prefers the active token. Keep the invite (`access_token`) separate.

The default requires v0.7.1 identity. For older peers select `compatibility = "legacy"` before connecting. A missing ID then permits one exact PLAYER name match. Multiple matches fail. Without room and epoch, address reuse remains ambiguous. Strict connections advertise both v0.7.1 capabilities (mask 3). Legacy connections use full snapshots (mask 0). When a scoped resume has no reliable local sequence history, the SDK waits for a matching Pong and a newer full state with the player. An uncertain unscoped resume fails with `sequence_unavailable`.

### Snapshots and obstacles

The SDK publishes a tick only after validating the entire snapshot and merging applicable deltas. It acknowledges committed ticks even at idle. Entity and obstacle lists use ascending numeric ID order. `get_snapshot_buffer()` returns a copy of the recent authoritative positions and velocities, in world units and units per tick. Use `x` and `y` for drawing.

A compact snapshot can arrive before its obstacle chunks. The last complete geometry stays visible while the SDK requests missing data and pauses collision-dependent prediction. Gameplay can continue. Only a complete empty revision clears versioned geometry. Capacity overflow or exhausted repair ends the binding with `obstacle_sync_failed` in phase `obstacles`.

### Movement and prediction

Call `loci.send_move(dx, dy)` for a direction and `loci.send_move(0, 0)` to stop. A direction keeps its 100 ms refresh. A transition to stop allows up to three sends, at least 30 ms apart within 500 ms. After that burst, if a newer authoritative snapshot still reports speed above `0.05` u/tick and the stop has not been acknowledged or refused, the SDK reconciles with `loci.netcode.stop_reconcile_interval` (default `0.150` s, scaled up to RTT and capped at `0.500` s; `<= 0` or `false` disables). On scoped bindings, `ack_movement_sequence_id` stops reconciliation immediately to preserve inertia and knockback; legacy unscoped bindings cap at 12 retries. Use `local ok, code = loci.send_move_to_position(x, y)` once per click. Pass absolute world coordinates from −32768 through 2147483647/65536. The SDK rounds down to I16F16. A true result means local acceptance. A lost destination can leave previous server motion active. A valid new choice cancels obsolete queued commands and retries. A movement ACK confirms consumption even when Lua refuses the effect.

Draw `x, y` and use physical `vx, vy` for animation. Public velocities remain in units per tick. The four `server_*` mirrors come from one commit. Camera transforms and visual decay stay outside physical simulation. Configure the actual room `tick_rate`. Scoped default prediction rebuilds eligible intervals after each commit. Missing history, uncertain timing or incompatible geometry can pause prediction while controls remain usable. Unscoped peers use positional correction.

* `loci.set_movement_policy(function(view, input) return true end)` authorizes live movement independently of prediction. Return a boolean. Errors and invalid results block the command. Pass nil to remove the policy.
* `loci.set_prediction_handler(fn)` keeps the live-only `fn(entity, dx, dy, dt)` hook. For replay, migrate to `loci.set_prediction_model(model)`. Either setter with nil restores default physics. Set `loci.netcode.prediction_enabled = false` for server presentation.
* Model v1 requires `version=1` and `simulate(state,input,dt,context)`. Return a fresh table containing exactly finite `x,y,vx,vy` in world units and units **per second**. Apply command effects only for the matching kind. Handle `continue` without starting a direction, destination or stop. Set `predict_destination=true` only when this is reproducible. Choose one `collision_mode` from `model` (default), `sdk` and `none`.
* Optional `capture_context(view,input,dt)` returns bounded plain data or `nil,"unavailable"`. Read properties and complete geometry in the callback. Return `view.geometry` inside the context for later scoped reads via `:count()` and `:get(i)`. Optional `align(state,delta_seconds,context)` continues motion for up to 50 ms and can also decline. Simulation must always return valid kinematics. Throws and invalid kinematics isolate the model until explicit registration. Use only the callback arguments. External effects cannot be rolled back.

The source checkout includes examples in `examples/slice5/` (`acceleration.lua`, `geometry.lua`, `keyboard.lua`, `click.lua`, `mixed.lua`) and directed checks in `tests/slice5/README.md`.

### Recovery and input

Initial admission and explicit resume allow five attempts in 4 seconds. On transport loss after play, `on_connection_lost(reason, context)` reports whether recovery is underway in `context.retrying`. Ordinary automatic admission allows nine attempts in 8 seconds from detection. Confirmation stops retries and starts a separate 5-second synchronization wait. Pongs can keep the 4-second transport watchdog alive while synchronization still fails with `sync_timeout`.

After 500 ms without world progress, the SDK suspends gameplay and attempts one stop for a safe, active direction. A missing player or a confirmed sequence conflict also suspends control. The world may remain visible. A sequence conflict permits one bounded transfer to a new epoch. The server may keep moving the avatar until it receives fresh input.

`loci.get_input_revision()` returns `nil` whenever `get_my_entity()` is unavailable. Each return to play publishes a fresh opaque value before callbacks. Compare it only for equality. Reading it has no side effects. A game that sends only input changes can miss an interruption and recovery inside one `update` if it checks only the player.

```lua
-- Keep last_revision across frames. Run this after loci.update(dt).
local revision = loci.get_input_revision()
if revision and controls_enabled and (revision ~= last_revision or direction_changed) then
    local dx, dy = read_current_direction() -- include (0, 0) on release
    loci.send_move(dx, dy)
    last_revision = revision
end
```

Combine this check with any resample requested by `on_reconnected`. Recovery on the same binding can be silent. Never replay a saved direction or a discrete action. The source checkout includes recovery contract and UDP instructions in `tests/slice3/README.md`.

---

## Prerequisites

If you have already verified your environment via the root script (`./tools/setup_environment.sh`), Love2D is ready to go. Otherwise:

1. **LÖVE 11.x+**: Installed on your system ([love2d.org](https://love2d.org/)).
2. **lua-protobuf (`pb`)**: Fast C/Lua binary module for Protobuf encoding and decoding.
   * **Linux:** `sudo luarocks install lua-protobuf` (or place `pb.so` inside `lib/`).
   * **Windows:** Place `pb.dll` in your project root or inside `lib/`.
   * **macOS:** `luarocks install lua-protobuf`.

---

## Testing the SDK Locally

Before launching your game in Love2D, you can verify that all abstractions (such as `Entity` metatables, auto-typed property casting, spatial radius queries, and event dispatching) are functional on your system by running:

```bash
lua test_sdk.lua
```

If the environment is configured correctly, the test suite will output:
```text
All loci_client.lua SDK unit tests passed successfully!
```

---

## Quickstart Integration Example

```lua
-- main.lua
package.path = package.path .. ";./loci2d/?.lua;./?.lua"
local loci = require("loci_client")

function love.load()
    -- Connect to the authoritative server
    loci.connect("127.0.0.1", 8080, "Player1")

    loci.on_action_cast = function(entity, ability_id, dir_x, dir_y)
        print("Ability cast by entity:", entity.id)
    end
end

function love.update(dt)
    -- Process incoming network packets and interpolate entities
    loci.update(dt)

    -- Send movement input
    local dx, dy = 0, 0
    if love.keyboard.isDown("w") then dy = -1 end
    if love.keyboard.isDown("s") then dy = 1 end
    if love.keyboard.isDown("a") then dx = -1 end
    if love.keyboard.isDown("d") then dx = 1 end
    loci.send_move(dx, dy)
end

function love.draw()
    for _, entity in ipairs(loci.get_entities()) do
        if entity:is_local_player() then
            love.graphics.setColor(0.3, 0.6, 1.0)
        else
            love.graphics.setColor(0.3, 0.8, 0.4)
        end
        love.graphics.circle("fill", entity.x, entity.y, 16)
    end
    -- Draw network telemetry overlay if active (F3)
    loci.draw()
end

function love.keypressed(key)
    loci.keypressed(key) -- F3: Toggle HUD | F4: Export CSV
end

function love.quit()
    loci.quit()
    loci.disconnect("Game closed")
end
```

---

## Action & Aiming API

- `loci.send_action(ability_id, dir_x, dir_y, [preserve_magnitude])`: Sends an ability cast intent. By default, `(dir_x, dir_y)` is normalized to unit length (`1.0`). Pass `preserve_magnitude = true` to keep magnitudes in `(0, 1]` while safely clamping vectors with `len > 1.0`.
- `loci.send_action_scaled(ability_id, dir_x, dir_y)`: Convenience helper equivalent to `loci.send_action(ability_id, dir_x, dir_y, true)`. Preserves aim magnitude in `(0, 1]` (clamping `len > 1.0` to `1.0`) for variable-distance ground-targeted abilities (e.g., analog touch aim).
- `loci.send_action_at_position(ability_id, target_world_x, target_world_y)`: Calculates the direction from the local player entity to `(target_world_x, target_world_y)` and calls `loci.send_action`.
- `loci.send_action_direction(ability_id, dir_x, dir_y)`: Explicit directional alias for `loci.send_action`.

```lua
-- Example: cast a ground-targeted ability at 60% of max range to the right
loci.send_action_scaled(2, 0.6, 0.0)
```

---

## Network Telemetry & Localhost Validation (`tc`/`netem`)

The SDK measures RTT in ms from correlated Pongs, subtracting server hold once. Check `loci.get_network_stats().rtt_available`. The bounded FIFO CSV ring defaults to 18,000 rows (10 min at 30 Hz, lazily allocated, configurable via `NetworkStats.new({ max_csv_rows = ... })` or `loci.network_stats:set_max_csv_rows(n)`) and leaves unavailable RTT and jitter blank. When the limit is reached, oldest rows are dropped and counted in `csv_dropped`. Jitter tracks absolute RTT changes with weight 1/16. Estimated loss compares committed snapshots with the inclusive tick span since the first commit. Lower replication frequency also creates gaps. Inspect `correction_error`, `keyframe_recovery_ms`, `geometry_recovery_ms` and `diagnostic` in network stats. Keep the fixed 50 ms LAN delay or enable `loci.netcode.adaptive_interpolation = true` for 66–120 ms.

* **F3**: Toggle on-screen debug HUD (`[REDE] Ping: 42ms (min: 35 | max: 85) | Jitter: 8.2ms | Loss: 1.2% | Tick: 30.1 Hz`).
* **F4**: Export raw CSV log to `logs/network_stats_<timestamp>.csv` (keeps the buffer intact for the rest of the match). When connection outages, recoveries, or terminal failures occurred, a sanitized `<base>_events.csv` sidecar is exported alongside it distinguishing `snapshot_gap_ms` from `recovery_ms` (without credentials). Use `loci.export_network_events_csv([filepath])` to export the events file explicitly.
* **Export on Exit**: Enable `loci.netcode.auto_export_csv_on_quit` before `loci.quit()`. Skips duplicate writes if no new rows or connection events were recorded since the last successful export.

### Localhost Simulation (Linux `tc`/`netem`)

To validate telemetry metrics against synthetic perturbations on `127.0.0.1`:

* **Stable Wi-Fi (40ms latency, ±5ms jitter, 0.5% loss):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 40ms 5ms loss 0.5%
  ```

* **Congested Wi-Fi (80ms latency, ±25ms jitter, 5% loss):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 80ms 25ms loss 5%
  ```

* **Bursts & Packet Reordering (60ms latency, 25% reordered):**
  ```bash
  sudo tc qdisc add dev lo root netem delay 60ms 10ms reorder 25% 50%
  ```

* **Restore Normal Localhost (remove rules):**
  ```bash
  sudo tc qdisc del dev lo root
  ```

### Built-in Synthetic Network Simulator

You can also simulate unstable Wi-Fi or packet-loss blackouts directly inside the SDK (cross-platform, no `tc` required):

```lua
-- Simulate 60ms +/- 25ms jitter (with out-of-order UDP delivery) and 5% packet loss
loci.netcode.simulate_latency = 0.060
loci.netcode.simulate_jitter = 0.025
loci.netcode.simulate_packet_loss = 0.05

-- Simulate 100% downlink/uplink blackout to test connection_timeout & on_connection_lost
loci.netcode.simulate_packet_loss = 1.0
```

For the complete interactive guide, open `docs/index.html` in your browser.
