# ADR 0009: Client SDK Determinism Boundary and Reproducibility Contract

[Português](../pt/0009-fronteira-de-determinismo-e-reprodutibilidade-do-sdk.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27
- **Amends:** [ADR 0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md), [ADR 0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) (development network simulator RNG isolation and monotonic clock rules)
- **Relates to:** [ADR 0006](0006-session-state-machine-synchronization-and-notifications.md), [ADR 0007](0007-exact-identifiers-movement-reconciliation-and-prediction-model.md), [ADR 0008](0008-reusable-wan-validation-and-evidence-integrity.md), `loci2d` ADR-0007, `loci2d` ADR-0014

## Context

The `loci2d` server is strictly authoritative and achieves bit-exact cross-platform determinism in Rust using fixed-point arithmetic (`I16F16`), ordered maps (`BTreeMap`), and a sandboxed Lua VM that removes `pairs` in favor of `dpairs`, excludes `os`, replaces `math.random()` with an instance-seeded deterministic PRNG, and neutralizes `math.randomseed()`. Client SDK prediction runs in standard Lua 5.1 / LuaJIT and never feeds calculated positions back into server simulation or `.loci` replay hashes.

However, the `v0.6.9` SDK code contains concrete nondeterminism issues that affect client correctness, host-game isolation, and test reproducibility: the internal development network simulator calls global `math.random()` (polluting consumer games' PRNG); transport, protocol, and telemetry rely on non-monotonic `socket.gettime()` and CPU-time `os.clock()`; and obstacle collision resolution, despawn/destroy callbacks, and several entity queries iterate unordered `pairs(...)` maps.

## Decision

### 1. Three reproducibility tiers
- **Exactly reproducible (strict determinism):** Session state machine transitions, packet validation and routing, `uint64`/tick/sequence/epoch comparisons, tie-breaking for deadlines and delivery queues, observable callback and collision resolution order, and zero consumption of global `math.random()`.
- **Reproducible within numeric tolerance (IEEE 754 `double`):** Continuous local kinematics, interpolation, and exponential visual smoothing (`math.sqrt`, `math.exp`), which are continuously corrected by authoritative server snapshots in `I16F16`. Fixed-point arithmetic is explicitly **not** adopted in the client SDK.
- **Legitimately environment-dependent (injectable boundaries):** Real UDP arrival and jitter, frame `dt`, telemetry FPS, and wall-clock timestamps written to exported logs or files. All environment inputs sit behind injectable boundaries so tests can run with controlled drift-free inputs.

### 2. Concrete engineering rules
- **Randomness isolation:** Core SDK runtime paths never call global `math.random()` or `math.randomseed()`. Any optional development network simulator uses an isolated, seedable PRNG instance and stays disabled during external QA validation.
- **Clock separation:** Separate three clocks: (a) an injectable monotonic clock (`love.timer.getTime()` under LÖVE, injected source in headless/test runs) for deadlines, watchdogs, and RTT — eliminating `socket.gettime()` and `os.clock()` from protocol and telemetry timing; (b) simulated time (`dt` and server ticks) for prediction and reconciliation; and (c) wall-clock time strictly for external log/file metadata, never protocol decisions.
- **Canonical ordering:** Every operation with observable side effects — static obstacle collision resolution, entity/obstacle despawn and property callbacks, entity query lists, delivery queues, and simultaneous deadline tie-breaks — uses canonical deterministic ordering (by entity/obstacle/sequence ID or insertion order). Ordering for hybrid `uint64` IDs (`number` and canonical decimal `string`) must use a single numeric comparator rather than raw Lua `<`.
- **Numeric representation and tolerances:** Use Lua 5.1 / LuaJIT IEEE 754 `double` (53-bit exact integers, lossless for `I16F16`) for continuous math while keeping `uint64` identifiers lossless per [ADR 0007](0007-exact-identifiers-movement-reconciliation-and-prediction-model.md). Discrete decisions require exact equality; continuous positions and visual offsets accept explicit `epsilon` tolerances across platforms and runtimes.
- **Extensibility contract:** Each consumer callback must rely only on the authorized arguments of its contract: `capture_context(view, input, dt)` reads the call-scoped authorized view, original input, and step duration to produce bounded historical context; `simulate(state, input, dt, context)` and optional `align(state, delta_seconds, context)` evolve kinematics solely from intermediate physical state, input, step duration, and captured context; and `set_movement_policy(fn)` (`fn(view, input)`) evaluates live command authorization from the current authorized view and input without participating in historical replay. None of these callbacks may rely on global `math.random()`, external clocks, unordered `pairs(...)`, mutable external world state, or unintended side effects. Legacy live handlers (`set_prediction_handler`) remain exempt and non-replayable.
- **Lightweight CI verification:** Guard this boundary with targeted automated checks executed on both Lua 5.1 and LuaJIT: (a) verify global `math.random()` state is untouched by SDK operations, and (b) replay identical virtual-clock traces asserting exact equality on discrete transitions, callbacks, and collision order, plus bounded `epsilon` tolerance on continuous positions.

## Alternatives Considered

- **Porting fixed-point (`I16F16`) arithmetic and a restricted Lua sandbox into the client SDK:** Rejected because client prediction does not affect server authority or `.loci` hashes, while fixed-point Lua adds unnecessary complexity and friction for consumer games.
- **Leaving client ordering, clocks, and simulator RNG unspecified:** Rejected because non-monotonic wall clocks (`socket.gettime()`), CPU timers (`os.clock()`), global `math.random()` calls, and unordered `pairs()` collision passes already create latent bugs and flaky WAN tests.
- **Splitting each rule into micro-ADRs or a fourth large specification:** Rejected because the three reproducibility tiers and six rules form one cohesive cross-cutting contract best kept in a single concise ADR.

## Consequences

- **Positive:** Consumer games' global `math.random()` state is never polluted by the SDK; deadlines become immune to wall-clock/NTP jumps; collision resolution, callbacks, and tests become repeatable across Lua 5.1 and LuaJIT.
- **Positive:** Clear separation from server fixed-point determinism avoids unnecessary client-side fixed-point complexity while preserving server authority.
- **Negative / Trade-offs:** Sorting collections before callbacks or collision passes adds minor `O(N log N)` overhead when caches are rebuilt; existing `v0.6.9` call sites using `socket.gettime()`, `os.clock()`, global `math.random()`, and `pairs()` must be migrated during Phase 7 implementation.

## References

- [ADR 0006 — Session state machine, synchronization, and notifications](0006-session-state-machine-synchronization-and-notifications.md)
- [ADR 0007 — Exact identifiers, movement reconciliation, and prediction model](0007-exact-identifiers-movement-reconciliation-and-prediction-model.md)
- [ADR 0008 — Reusable WAN validation and evidence integrity](0008-reusable-wan-validation-and-evidence-integrity.md)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)
- [`loci2d` ADR-0007 — Deterministic simulation and fixed-point](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0007-deterministic-simulation-and-fixed-point.md)
- [`loci2d` ADR-0014 — Embedded Lua scripting and command buffer](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0014-embedded-lua-scripting-and-command-buffer.md)
