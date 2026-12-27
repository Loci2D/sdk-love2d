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

Entity and obstacle IDs, callback keys and snapshot ticks are numbers through `9007199254740991` and canonical decimal strings above that through `18446744073709551615`. Keep these keys intact. Converting a large string with `tonumber` can merge two different IDs. See the [Slice 1 checks](tests/slice1/README.md) in the source repository.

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

The SDK provides high-precision, **Zero-GC** network telemetry to measure RTT, RFC 3550 Jitter, Packet Loss %, and Snapshot Arrival Frequency (Hz).

* **F3**: Toggle on-screen debug HUD (`[REDE] Ping: 42ms (min: 35 | max: 85) | Jitter: 8.2ms | Loss: 1.2% | Tick: 30.1 Hz`).
* **F4**: Export raw CSV log to `logs/network_stats_<timestamp>.csv`.
* **Export on Exit**: Automatically flushed via `loci.quit()`.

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
