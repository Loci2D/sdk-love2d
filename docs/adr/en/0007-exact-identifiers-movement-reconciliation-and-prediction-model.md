# ADR 0007: Exact Identifiers, Movement Reconciliation, and Prediction Model

[Português](../pt/0007-identificadores-exatos-reconciliacao-de-movimento-e-modelo-de-predicao.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27 (decision baseline: 2026-12-26)
- **Amends:** [ADR 0001](0001-client-side-prediction-and-snapshot-interpolation.md)
- **Preserves:** [ADR 0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md)
- **Relates to:** [ADR 0004](0004-public-api-authoritative-identity-and-compatibility.md), [ADR 0006](0006-session-state-machine-synchronization-and-notifications.md), [ADR 0009](0009-client-determinism-boundary-and-reproducibility.md)

## Context

In SDK `v0.6.9`, local reconciliation relies only on exponential positional smoothing without tracking movement acknowledgments. Under WAN latency, jitter, and packet loss, the client cannot tell which inputs the server has already consumed, and a restarted process can accidentally inherit a higher movement sequence from an earlier run.

In addition, Lua numbers cannot losslessly represent full `uint64` protocol identifiers, and re-running the existing live `set_prediction_handler(fn)` callback on historical copies is unsafe because game handlers may read mutable state or trigger side effects.

## Decision

### 1. Exact identifiers and movement sequence initialization
- **Lossless hybrid `uint64` representation:** Preserve exact `uint64` values across codecs, keys, lookups, callbacks, and ordering. Keep safe small IDs as Lua numbers and expose larger values as canonical decimal strings without leaking protobuf adapter prefixes.
- **Restart-safe sequence initialization:** On a scoped resume with uncertain continuity, use the first correlated `Pong` tick as a lower bound and initialize from the movement acknowledgment of a strictly newer complete snapshot containing the local player. On persistent future movement acknowledgment contradictions, allow one bounded rebind per incident, resetting the sequence only after confirming the same session in a new epoch.

### 2. Temporal reconciliation and visual separation
- **Movement ACK retirement:** Retire pending movement sends strictly via validated movement acknowledgments, including commands consumed and refused by authoritative server logic. Snapshot acknowledgments and `Pong` correlation remain separate.
- **Separated send, step, and snapshot time:** Track actual sends, simulated local intervals, and per-binding snapshot time estimates using exact tick differences and room tick rate. Replay the eligible unacknowledged suffix from authoritative state before smoothing; allow an optional model `align(state, delta_seconds, context)` hook when a server tick falls between local steps. Keep history retention independent of the prediction extrapolation horizon.
- **Physics vs. presentation:** In replay-capable modes, apply authoritative physical corrections immediately and smooth only the visual offset (`x`/`y` presented position; `vx`/`vy` physical per-tick velocity). Drop the visual offset when visual continuity is lost.

### 3. Live handlers vs. reproducible custom prediction models
- **Preserve legacy handler:** Keep `set_prediction_handler(fn)` strictly for live updates with legacy positional correction.
- **Isolated v1 prediction model:** Offer `set_prediction_model(model)` for deterministic replay using captured historical context, standardized in world units and per-second velocities converted at the SDK boundary. Models own collision response by default (with optional SDK delegation or local disable) and pair with an independent `set_movement_policy(fn)` usable during recovery or when prediction is disabled. Track model generation separately from protocol epochs, keep network accounting across local model switches, and isolate a generation on exception until explicit reactivation.
- **Fallback, geometry, and context safety:** Keep capturing eligible inputs and trajectory-independent context during authoritative fallback so prediction can recover during continuous movement. Validate reconstructions against the active input revision, binding, model generation, anchor, history, and target instant before publication. Allow `capture_context` to report unavailability without isolating the model, expose scoped immutable `view.geometry` sharing revisions across retained history, verify temporal geometry compatibility across obstacle updates, and ensure refused inputs cannot re-enter physics through reused context.

### 4. Destination movement, rejections, and resource bounds
- **Single-send destination steering:** Add `loci.send_move_to_position(x, y)` with exclusive movement decision ownership so stale redundant stops cannot cancel a new target. Submit each destination once (never auto-retrying with a fresh sequence). Keep navigation authoritative by default; allow v1 model prediction only when explicitly opted in via `predict_destination = true`.
- **Bounded asynchronous rejections:** Correlate gameplay rejection responses independently of ACK retirement by age and count, deliver `on_intent_rejected(reason)` once, exclude refused speculative effects, and rebuild the trajectory when evidence suffices without overriding newer movement decisions.
- **Independent resource limits:** Bound movement history, simulated intervals, retained context, and replay work separately. Missing history creates a continuity gap and exhausted work allows retry on a later eligible update; neither justifies partial publication or forced disconnect.

## Alternatives Considered

- **Converting all `uint64` IDs to Lua numbers or exposing codec-specific prefixes:** Rejected because floating-point precision can merge distinct identities and internal prefixes couple games to a specific protobuf library.
- **Replaying `set_prediction_handler(fn)` on copied entities:** Rejected because live handlers may consult mutable world state or cause unintended side effects when invoked multiple times.
- **Smoothing physical coordinates directly:** Rejected because blending visual error into simulation corrupts collision checks and distorts measured physical error.
- **Automatically retransmitting `MoveToPositionIntent` on loss:** Rejected because resending a destination with a new sequence can restart server routes and re-execute game logic.

## Consequences

- **Positive:** Accurate input-replay reconciliation works under WAN latency without coupling the SDK to game-specific physics.
- **Positive:** Legacy games keep their existing handler behavior and can migrate to the reproducible model independently.
- **Negative / Trade-offs:** Consumers opting into custom replay must supply deterministic, side-effect-free physics with bounded historical context.
- **Negative / Trade-offs:** Missing context, uncertain geometry timing, or exhausted replay budgets can temporarily fall back to authoritative presentation without disconnecting.

## References

- [Session lifecycle specification — Exact identifiers](../../specs/session-lifecycle-spec.md#d4-exact-identifiers)
- [Session lifecycle specification — Movement sequence initialization](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization)
- [Prediction and movement reconciliation specification](../../specs/prediction-reconciliation-spec.md)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)
