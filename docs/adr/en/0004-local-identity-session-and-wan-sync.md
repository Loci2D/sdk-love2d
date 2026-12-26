# ADR 0004 — Local identity, session lifecycle and WAN synchronization

**Proposed for discussion · Phase 7, Block 2 · 2026-12-26**

[Português](../pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) · [Plan and K1–K8 checks](../../specs/phase7-block2-sdk-wan-plan.md)

## Context and scope

[Server v0.7.1](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) supplies `ServerResponse.entity_id` on `joined` and `resumed`. At SDK revision `abffc6a`, [the first matching name](../../../loci/init.lua#L478-L485) can select another player's avatar. [Transport](../../../loci/network/transport.lua#L125-L167) uses the absence of an avatar to retry the join. Losing the first snapshot after successful admission can therefore restart the handshake and delay synchronization.

[ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md) and the [B2-01 plan, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) define the contract. This proposal assigns SDK responsibilities. It extends [ADR-0001](0001-client-side-prediction-and-snapshot-interpolation.md) for reconciliation and [ADR-0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md) for timers. It preserves [ADR-0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) for retransmission, stop handling and player availability inside callbacks. Arena integration belongs to Block 3.

> **Review status.** The five decisions D1–D5 are individually approved. Reviews R-01 through R-08 and RF-01 through RF-02 are incorporated. Formal approval of this ADR and the implementation plan is pending. SDK v0.6.9 remains the baseline. The APIs described here are proposed.

## How to read this decision

This ADR records the architectural choices and their consequences. The linked technical specifications define the exact rules, initial limits and acceptance matrices for each domain. The [Block 2 plan](../../specs/phase7-block2-sdk-wan-plan.md#traceability) maps each requirement group to delivery steps and tests. The [documentation index](../../README.md) distinguishes proposals from the published SDK.

## D1 — Public API and compatibility

**Option B and policy 2.** Preserve `connect(host, port, player_name, base_path, tick_rate, session_token)` and `resume(host, port, player_name, session_token, base_path, tick_rate)`, including their different token positions. Add `connect_with(options)` and `resume_with(options)`. All paths capture immutable operation parameters before dispatch and use the same admission logic. The first boolean result describes local startup. Only asynchronous confirmation and a complete usable state can enable play.

Make `strict` the default. The server assigns ownership through `ServerResponse.entity_id`. The game can explicitly select `legacy` before sending. A unique exact player name is usable only when that profile lacks authoritative identity. A namesake cannot inherit ownership. Timeouts, missing fields and schema errors cannot opt a game into a weaker policy.

Keep the admission invite separate from the opaque session credential. Scope each credential to the intended destination. Use `get_room_id()` to expose a confirmed room. The SDK owns capability negotiation. Separating identity, transport scope and optional compression allows a scoped connection to retain movement ACK and Pong support even with feature mask zero.

See [public calls](../../specs/session-lifecycle-spec.md#d1-public-api) and [profile classification](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles).

## D2 — Replacement and transport ownership

**Option B, variant B.1.** Keep the public singleton. Allow one confirmed binding A and one pending attempt B with at most two sockets. A same-binding rejoin may borrow the active socket. An independent admission needs an exclusive candidate, even at the same endpoint. Keep credentials, timers, queues, callbacks and local generations isolated.

A continues eligible play until B receives a fully validated success. Transfer authority atomically at that point. Materialize the new player's world afterwards. Closing A at the start would destroy a usable session on a rejected replacement. Waiting to transfer until B is playable would require two worlds and could not undo a rebind already accepted remotely.

Preserve proven same-address continuity and reset obsolete state on a new epoch or independent admission. Failure after promotion cannot restore the old binding. An explicit user operation takes priority over automatic recovery. A shared socket must survive as long as its valid borrower needs it.

See [transport ownership](../../specs/session-lifecycle-spec.md#d2-transport-ownership) and [the state machine](../../specs/session-lifecycle-spec.md#session-and-synchronization-model).

## D3 — Synchronization, recovery and notifications

**Option B.** Distinguish `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE` and `READY` per connection. Using `my_entity_id` alone would conflate a missing snapshot with loss of the connection. A confirmed session can carry control traffic while the player remains unavailable. Return `nil` from `get_my_entity()` until the committed state contains the correct player and any required sequence initialization has finished. Returning from a same-binding stall cannot generate a reconnection event.

Separate validated transport activity from world progress. Only an atomic commit of a new applicable snapshot advances the latter. Pongs can sustain a connection while world recovery expires. Never repeat admission solely because the player or a snapshot is missing. Assemble fragments within bounds, apply deltas only on a usable baseline and retain the last complete obstacle geometry during replacement.

Use independent finite deadlines and a common monotonic clock. The earliest applicable absolute deadline wins after a pause. Break exact ties within a binding by the RF-02 precedence table. A packet processed at expiry cannot revive expired work. Resolve independent operations separately and publish their resulting state before eligible callbacks. Recheck ownership after returning from game code.

Report one notification per transition. Preserve gameplay rejection, connection loss and `on_reconnected`. Add `on_connection_failed` with stable terminal codes and sanitized context. An explicit resume requires proven continuity for a reconnection notification. Automatic recovery can restore playability through a fresh admission. A lost initial response cannot turn a first join into a reconnection.

See [timers and capacity](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity), [world progress](../../specs/session-lifecycle-spec.md#r-01-world-progress), [callbacks](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures) and [deadline precedence](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence).

## D4 — Exact identifiers and movement reconciliation

**Option B for both decisions.** Preserve exact `uint64` values across codecs, keys, lookups, callbacks and ordering. Keep safe small identifiers numeric and expose larger ones as canonical decimal strings. Converting every value to a Lua number could collapse distinct identities. Exposing the protobuf adapter's internal string prefix would couple games to a specific codec.

A restarted process can inherit a movement sequence it never sent. On a scoped resume with uncertain continuity, use a correlated Pong to establish a fixed time reference. A later committed snapshot supplies the movement ACK for one-time initialization. During normal play only validated movement ACKs retire actual pending sends, including commands consumed and refused by Lua. Snapshot ACKs and Pong correlation serve different purposes.

Preserve local simulation cadence. Associate input with actual simulated intervals and replay the eligible suffix from authoritative state before smoothing. Redundant sends add no displacement. An acknowledged sequence cannot be used to invent elapsed time. Unscoped sessions keep positional correction without an ACK-dependent queue.

Preserve `set_prediction_handler(fn)` for live updates. A handler can consult a changing world or trigger effects, so calling it again on a copy of the entity is unsafe. Offer `set_prediction_model(model)` for isolated, reproducible simulation using captured context. Game physics remains under consumer control. Network eligibility, ACKs, history and publication remain SDK responsibilities.

Track model generation separately from the operation and wire epoch. Keep network accounting across local model changes. Resume when the affected sequence range is covered and the remaining history is intact. Requiring an empty queue could indefinitely suspend prediction during continuous movement. A model exception isolates the faulty generation until explicit reactivation.

Bound movement history, intervals, retained context and replay work independently. Losing required data creates a continuity gap. Exhausting work with intact history permits another attempt on a later eligible update. Neither case justifies partial publication or a forced reconnect.

See [exact identifiers](../../specs/session-lifecycle-spec.md#d4-exact-identifiers), [restart handling](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization) and [prediction, budgets and model lifecycle](../../specs/prediction-reconciliation-spec.md).

## D5 — Reusable WAN acceptance

**Option B.** Separate mandatory correctness and evidence integrity from empirical quality thresholds and diagnostic measurements. Establish the LAN baseline on shared workloads. Freeze approved methods, profiles, limits and fault schedules before blind acceptance with separate seeds. Retain failed trials and document any recalibration.

Keep a bounded production ring and an independent incremental QA collector. A circular export can omit early failures. Recompute results from the complete ordered evidence, preserving unavailable metrics and distinguishing `PASS`, `FAIL` and `INVALID`. Only `PASS` clears mandatory acceptance.

Measure pre-smoothing error in world units together with eligible prediction coverage. Evaluate controlled recovery, transport RTT, resource ceilings and diagnostic stress performance separately. Exercise both Lua runtimes and both descriptors. Require real UDP integration with the extracted SDK and published server, including RoomManager.

Keep the runner, simulator, collector and evaluator independent of Arena. A second generic movement scenario exercises different physics and scale. Games can calibrate their own quality targets while preserving shared functional guarantees.

See [acceptance groups](../../specs/wan-validation-spec.md#d5-wan-acceptance), [evidence integrity](../../specs/wan-validation-spec.md#r-05-evidence-integrity) and [measurement rules](../../specs/wan-validation-spec.md#r-06-measurement-protocol).

## Consequences and scope

Consumers using older servers must opt in explicitly. The SDK maintains more private state and must release it across replacement, faults and disconnect. Games can keep existing calls and migrate custom prediction independently. Wire compatibility remains bounded by the published server contract. Local input replay leaves the server and `.loci` format unchanged.

The [review boundary](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) leaves implementation, calibration and release pending. Arena migration, both map runs, replay verification and the remote playtest belong to Block 3.
