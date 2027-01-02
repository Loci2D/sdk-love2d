# ADR 0008: Reusable WAN Validation and Evidence Integrity

[Português](../pt/0008-validacao-wan-reutilizavel-e-integridade-de-evidencias.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27 (decision baseline: 2026-12-26)
- **Amends:** [ADR 0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md), [ADR 0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) (test harness isolation)
- **Relates to:** [ADR 0004](0004-public-api-authoritative-identity-and-compatibility.md), [ADR 0005](0005-two-stage-session-replacement-and-transport-ownership.md), [ADR 0006](0006-session-state-machine-synchronization-and-notifications.md), [ADR 0007](0007-exact-identifiers-movement-reconciliation-and-prediction-model.md), [ADR 0009](0009-client-determinism-boundary-and-reproducibility.md)

## Context

Validating WAN netcode requires more than ad-hoc runs against a local loopback server. A bounded circular telemetry buffer can drop early failures, shared random streams let unrelated game logic alter simulated packet loss, and internal SDK assertions can agree with faulty SDK decisions.

Because the SDK is game-agnostic and ships to multiple Lua runtimes and protobuf descriptor paths, acceptance also needs reusable workloads independent of `loci-arena` so quality thresholds can be calibrated honestly before playtesting.

## Decision

- **Separate evidence classes:** Distinguish mandatory functional correctness and evidence integrity from empirical quality thresholds and diagnostic metrics. Establish a shared LAN baseline first, then freeze approved methods, profiles, limits, and fault schedules before blind acceptance with distinct seeds. Retain failed trials and document recalibrations.
- **Complete ordered capture:** Keep a bounded circular buffer in production and an independent incremental collector in QA. Recompute verdicts from complete ordered evidence, keeping unavailable metrics distinct from zero and classifying outcomes as `PASS`, `FAIL`, or `INVALID`. Only `PASS` clears mandatory acceptance.
- **Independent evaluator and reproducible simulation:** Run QA verification in a separate Python process qualified with positive and negative controls (Python never ships with the game). Apply frozen directional network impairment schedules at the transmission boundary: use virtual time for exact ordering and a real UDP proxy for routing and source-sensitive behavior. Keep the development simulator separate and disabled during external validation.
- **Feasible sampling and focused workloads:** Verify sample feasibility against each scenario's replication cadence and evaluate explicit keyframe/geometry recovery episodes separately from natural recovery and dependent prediction restoration. Cover both a 30 Hz default scenario and a 60 Hz custom prediction model across Lua runtimes and descriptors against published `loci2d v0.7.1`. Exercise all four capability masks functionally while reserving full statistical populations for the full-capability mask.
- **Immutable verdicts, identity, and controlled reuse:** Apply consistent execution and promotion rules locally and in CI. Derive experiment and candidate identities canonically in a frozen manifest and assign a fresh ID to every execution attempt. Keep verdicts immutable and scoped per episode, run, population, and suite. Allow evidence reuse only after impact-based QA tool requalification; on externally interrupted suites, resume in a new linked execution reusing only verified complete runs and restarting unfinished runs from scratch.

## Alternatives Considered

- **Using only the SDK's circular CSV export and Lua assertions:** Rejected because circular eviction can hide early failures and self-reported assertions can miss flawed client decisions.
- **Sharing RNG or impairment logic between game code and network simulation:** Rejected because unrelated game calls can perturb fault schedules and local queues can drop packets before transmission.
- **Running full statistical batteries on every capability mask or overwriting failed results:** Rejected because multiplying every workload by four inflates cost without proportional coverage, and mutating prior results destroys auditability.

## Consequences

- **Positive:** Acceptance results stay reproducible, game-agnostic, and free from self-confirming bias while keeping QA tooling outside the distributed SDK package.
- **Positive:** Separating functional correctness, statistical thresholds, and diagnostics exposes regressions (such as suspending prediction to improve error percentiles) without distorting measurements.
- **Negative / Trade-offs:** Building and maintaining the independent evaluator, directional simulator, and frozen manifest adds upfront QA engineering effort beyond implementing the core SDK runtime.

## References

- [WAN validation and telemetry specification](../../specs/wan-validation-spec.md)
- [WAN validation specification — Acceptance groups](../../specs/wan-validation-spec.md#d5-wan-acceptance)
- [WAN validation specification — Evidence integrity](../../specs/wan-validation-spec.md#r-05-evidence-integrity)
- [WAN validation specification — Measurement protocol](../../specs/wan-validation-spec.md#r-06-measurement-protocol)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)

## Amendment — Production CSV Capacity and Deduplication (`#45` / Card `#174`)
- The default production circular CSV buffer was raised from `7,200` to **`18,000` rows** (10 min at 30 Hz / 5 min at 60 Hz), lazily allocated and reused on FIFO wrap-around, and remains configurable via `max_csv_rows` / `set_max_csv_rows(n)`.
- The exporter tracks `csv_dirty` (cleared only after a successful `io.open`/`write`/`flush`/`close` or `love.filesystem.write`). `loci.quit()` with `auto_export_csv_on_quit = true` exports only when unexported rows exist (`has_unexported_csv()`), preventing duplicate CSVs when returning to a menu and exiting; manual exports (`F4` / `export_network_stats_csv`) preserve the buffer until a fresh `initial` connection, keeping history intact across reconnects.

## Amendment — Outage, Recovery, and Snapshot-Gap Events (`#46` / Card `#175`)
- `NetworkStats` records a bounded FIFO circular buffer (`max_connection_events`, default `256`) of sanitized connection lifecycle events: `loss_detected`, `recovery_started`, `playable_restored`, and `terminal_failure` — without credentials, tokens, or raw peer text.
- On restoration and terminal failure, records explicitly distinguish `snapshot_gap_ms` (total duration without snapshots since the pre-outage snapshot) from `recovery_ms` (recovery duration after loss detection), along with `same_entity`, `last_server_tick`, and `resumed_server_tick`.
- The primary CSV keeps its existing 7-column schema and metric semantics unchanged. When events exist, `export_csv` automatically writes a `<base>_events.csv` sidecar (leaving dirty state set if the sidecar write fails); `export_events_csv(filepath)` / `loci.export_network_events_csv(filepath)` allow explicit export even for stable sessions (header only).
