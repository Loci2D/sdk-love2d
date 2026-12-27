# ADR 0004 — Local identity, session lifecycle and WAN synchronization

**Proposed for discussion · Phase 7, Block 2 · 2026-12-26**

[Português](../pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) · [Plan and K1–K8 checks](../../specs/phase7-block2-sdk-wan-plan.md)

## Context and scope

[Server v0.7.1](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) supplies `ServerResponse.entity_id` on `joined` and `resumed`. At SDK revision `abffc6a`, [the first matching name](../../../loci/init.lua#L478-L485) can select another player's avatar. [Transport](../../../loci/network/transport.lua#L125-L167) uses the absence of an avatar to retry the join. Losing the first snapshot after successful admission can therefore restart the handshake and delay synchronization.

[ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md) and the [B2-01 plan, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) define the contract. This proposal assigns SDK responsibilities. It extends [ADR-0001](0001-client-side-prediction-and-snapshot-interpolation.md) for reconciliation and [ADR-0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md) for timers. It preserves [ADR-0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) for retransmission, stop handling and player availability inside callbacks. Arena integration belongs to Block 3.

> **Review status.** The five decisions D1–D5 are individually approved. Reviews R-01 through R-08, RF-01 through RF-02, SL-01 through SL-05, SLC-01 through SLC-03, PR-01 through PR-06, PRC-01 through PRC-03, PRCC-01 through PRCC-02, WAN-01 through WAN-05 and WANC-01 through WANC-05 are incorporated. Formal approval of this ADR and the implementation plan is pending. SDK v0.6.9 remains the baseline. The APIs described here are proposed.

## How to read this decision

This ADR records the architectural choices and their consequences. The linked technical specifications define the exact rules, initial limits and acceptance matrices for each domain. The [Block 2 plan](../../specs/phase7-block2-sdk-wan-plan.md#traceability) maps each requirement group to delivery steps and tests. The [documentation index](../../README.md) distinguishes proposals from the published SDK.

## D1 — Public API and compatibility

**Per-operation parameters.** Preserve `connect(host, port, player_name, base_path, tick_rate, session_token)` and `resume(host, port, player_name, session_token, base_path, tick_rate)`, including their different token positions. Add `connect_with(options)` and `resume_with(options)`. All paths capture immutable operation parameters before dispatch and use the same admission logic. The first boolean result describes local startup. Only asynchronous confirmation and a complete usable state can enable play.

An options table accommodates room and invite without extending positional signatures or overloading the first argument. Global credentials would let a replacement attempt change the data used by the active session.

Make `strict` the default. The server assigns ownership through `ServerResponse.entity_id`. The game can explicitly select `legacy` before sending. A unique exact player name is usable only when that profile lacks authoritative identity. A namesake cannot inherit ownership. Timeouts, missing fields and schema errors cannot opt a game into a weaker policy.

A response cannot reliably identify the server version. Different releases share `SCHEMA_VERSION = 1`, valid negotiation can yield a zero mask and protobuf can omit a zero movement ACK. Neither an incomplete response nor a timeout proves the server is old.

Keep the admission invite separate from the opaque session credential. Scope each credential to the intended destination. Use `get_room_id()` to expose a confirmed room. The SDK owns capability negotiation. Separating identity, transport scope and optional compression allows a scoped connection to retain movement ACK and Pong support even with feature mask zero.

See [public calls](../../specs/session-lifecycle-spec.md#d1-public-api) and [profile classification](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles).

## D2 — Replacement and transport ownership

**Two-stage replacement.** Keep a single public instance with one confirmed binding A and one pending attempt B, using at most two sockets. A same-binding rejoin may borrow the active socket. An independent admission needs an exclusive candidate, even at the same endpoint. Keep credentials, timers, queues, callbacks and local generations isolated.

Keeping the public singleton reduces migration costs for games. Separating the attempt from the confirmed binding internally is sufficient for safe replacement. Exposing client instances with simultaneous playable sessions would require a separate decision.

A continues eligible play until B receives a fully validated success. Transfer authority atomically at that point. Materialize the new player's world afterwards. Closing A at the start would destroy a usable session on a rejected replacement. Waiting to transfer until B is playable would require two worlds and could not undo a rebind already accepted remotely.

Preserve proven same-address continuity and reset obsolete state on a new epoch or independent admission. Failure after promotion cannot restore the old binding. An explicit user operation takes priority over automatic recovery. A shared socket must survive as long as its valid borrower needs it.

See [transport ownership](../../specs/session-lifecycle-spec.md#d2-transport-ownership) and [the state machine](../../specs/session-lifecycle-spec.md#session-and-synchronization-model).

## D3 — Synchronization, recovery and notifications

**Separate confirmation and readiness.** Track the states `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE` and `READY` per connection. Using `my_entity_id` alone would conflate a missing snapshot with loss of the connection. A confirmed session can carry control traffic while the player remains unavailable. Return `nil` from `get_my_entity()` until the committed state contains the correct player and any required sequence initialization has finished. Returning from a same-binding stall cannot generate a reconnection event.

**Player control.** A session can remain in `READY` and receive a current world while the movement sequence is unsafe. On confirmed contradiction, [suspend local control](../../specs/session-lifecycle-spec.md#slc-02-gameplay-availability) before any gameplay effects. Preserve world observation and eligible control traffic. The SDK cannot safely send a stop using that sequence, and an epoch change alone cannot guarantee that the avatar has stopped on the server. This restriction is independent of waiting for snapshots and requires no additional state or deadline.

**Input continuity.** A game that sends only direction changes can miss a stop and recovery within one `update(dt)` call. The direction may have changed during the wait. Expose an [opaque local revision](../../specs/session-lifecycle-spec.md#sl-02-input-revision) through `get_input_revision()`. While control is unavailable, `get_my_entity()` and `get_input_revision()` return `nil`, including during exceptional recovery. Publish the player and a fresh revision together when control becomes available in `READY`, before eligible callbacks. Reading it preserves the value for other observers. Games can then resample continuous input in their own loop without another callback or automatic retransmission of old commands.

Separate validated transport activity from world progress. Only an atomic commit of a new applicable snapshot advances the latter. Pongs can sustain a connection while world recovery expires. Never repeat admission solely because the player or a snapshot is missing. Assemble fragments within bounds, apply deltas only on a usable baseline and retain the last complete obstacle geometry during replacement.

Use independent finite deadlines and a common monotonic clock. The earliest applicable absolute deadline wins after a pause. Break exact ties within a binding by the RF-02 precedence table. A packet processed at expiry cannot revive expired work. Resolve independent operations separately and publish their resulting state before eligible callbacks. Recheck ownership after returning from game code.

Each deadline bounds a different wait, such as obtaining confirmation, detecting silence or recovering world state. Bounded backoff works before the SDK has an RTT estimate. Adaptive deadlines require WAN calibration. Local limits are independent of the operator’s inactivity and grace settings, which the protocol does not negotiate.

Report one notification per transition. Preserve gameplay rejection, connection loss and `on_reconnected`. Add `on_connection_failed` with stable terminal codes and sanitized context. An explicit resume requires proven continuity for a reconnection notification. Automatic recovery can restore playability through a fresh admission. A lost initial response cannot turn a first join into a reconnection.

A movement sequence contradiction can suspend control while transport remains live. [Exceptional recovery](../../specs/session-lifecycle-spec.md#slc-03-exceptional-recovery-notifications) has a private purpose of its own (`SEQUENCE_RECOVERY`). Restoring control publishes a fresh input revision. The SDK emits `on_reconnected` only if this attempt survived actual loss of the previous connection. In that case `auto_reconnect` identifies the recovery in public context without opening another retry window. The `retrying` field indicates whether recovery is still underway at delivery.

Stable codes let games localize messages without parsing free text. A trailing context argument on loss and failure callbacks distinguishes a failed replacement from loss of the active session. Lua handlers with shorter signatures can ignore it.

See [timers and capacity](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity), [world progress](../../specs/session-lifecycle-spec.md#r-01-world-progress), [callbacks](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures) and [deadline precedence](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence).

## D4 — Exact identifiers and movement reconciliation

**Lossless hybrid representation.** Preserve exact `uint64` values across codecs, keys, lookups, callbacks and ordering. Keep safe small identifiers numeric and expose larger ones as canonical decimal strings. Converting every value to a Lua number could collapse distinct identities. Exposing the protobuf adapter's internal string prefix would couple games to a specific codec.

A restarted process can inherit a movement sequence it never sent. A persisted counter can be stale after a crash. Requiring an address change would depend on a valid credential and confirmation of a new epoch. On a scoped resume with uncertain continuity, the first correlated Pong fixes a lower tick bound. One-time initialization uses the movement ACK from a complete, applicable snapshot containing the correct player at a strictly greater tick. UDP arrival order cannot establish this relationship. A movement from the previous process can still arrive after the Pong, so a [persistent ACK contradiction](../../specs/session-lifecycle-spec.md#sl-03-persistent-movement-ack-contradictions) permits one bounded rebind operation per incident, with sequence reset contingent on confirmation of the same session in a new epoch.

During normal play only validated movement ACKs retire actual pending sends, including commands consumed and refused by Lua. Snapshot ACKs and Pong correlation serve different purposes.

Preserve local simulation cadence. Associate input with actual simulated intervals and replay the eligible suffix from authoritative state before smoothing. Redundant sends add no displacement. An acknowledged sequence cannot be used to invent elapsed time. Unscoped sessions keep positional correction without an ACK-dependent queue.

A movement ACK confirms consumption even when Lua refuses the effect. A held direction can span many local steps. [Temporal reconciliation](../../specs/prediction-reconciliation-spec.md#pr-01-temporal-reconciliation) therefore separates sends, simulated intervals and the estimated local instant of each snapshot per binding. Exact tick differences and the room rate avoid accumulating truncation in `WorldState.timestamp`. Choosing the first local boundary at or after the estimate preserves the original steps. Continue from authoritative state without replaying a consumed command. If the model cannot align both states to the same instant, retain authoritative presentation and measure unavailable time. Calibrate the estimate before WAN acceptance.

Even at stable rates, a server tick can fall between local steps. For [temporal alignment](../../specs/prediction-reconciliation-spec.md#prc-01-temporal-alignment) the SDK selects the boundary and the model evolves the physics up to it. A v1 model can provide `align(state, delta_seconds, context)` for that span without changing `simulate` or repeating input. An exact boundary needs no call. When a required span cannot be reproduced with historical context, keep authoritative presentation. Each call consumes one replay integration. Unavailable time during eligible periods reduces WAN coverage.

The prediction horizon bounds how long the SDK extrapolates motion. Retaining history longer allows the SDK to interpret late ACKs even after extrapolation stops.

Preserve `set_prediction_handler(fn)` for live updates. A handler can consult a changing world or trigger effects, so calling it again on a copy of the entity is unsafe. Offer `set_prediction_model(model)` for isolated, reproducible simulation using captured context. Game physics remains under consumer control. Network eligibility, ACKs, history and publication remain SDK responsibilities.

The [v1 prediction contract](../../specs/prediction-reconciliation-spec.md#pr-04-custom-prediction-model-contract) standardizes `x`, `y`, `vx` and `vy` in world units and velocities per second. The SDK converts per-tick velocities at the model boundary to preserve existing consumers. The game supplies historical context and controls integration and velocity. The model owns collision response by default and can delegate it to the SDK or disable it locally. Registering movement authorization separately with `loci.set_movement_policy(fn)` keeps the same restrictions available when prediction is disabled or recovering.

Track model generation separately from the operation and wire epoch. Keep network accounting across local model changes. Resume when the affected sequence range is covered and the remaining history is intact. Requiring an empty queue could indefinitely suspend prediction during continuous movement. A model exception isolates the faulty generation until explicit reactivation.

During [authoritative fallback](../../specs/prediction-reconciliation-spec.md#pr-02-history-during-authoritative-fallback), separate capture, integration and publication. While control remains available, retain eligible inputs, local steps and trajectory-independent context. Derive physical effects during reconstruction from authoritative state and historical context. Only actual loss of required data extends the gap. This allows prediction to recover during continuous input when later movements remain reproducible. Every blocking condition must clear before publication.

Control can be suspended and restored in one update with the same binding and model. To [validate a reconstruction](../../specs/prediction-reconciliation-spec.md#pr-03-reconstruction-validity), reuse the internal SL-02 input revision together with the binding and its owner, model generation, authoritative anchor, required history and comparison target. Recheck after calls into game code and before publication. If work becomes invalid, discard its result, preserve eligible data and charge the work already attempted. A fresh attempt starts from the applicable authoritative state.

The [separation of physics and presentation](../../specs/prediction-reconciliation-spec.md#pr-05-physical-state-and-visual-smoothing) refines [ADR 0001](0001-client-side-prediction-and-snapshot-interpolation.md). Preserve position and velocity from the same authoritative snapshot in history. In replay-capable modes correct simulation immediately and smooth only the visual offset. This keeps smoothing from changing the next collision or measured physical error. Keep `x` and `y` as presented position and `vx` and `vy` as physical velocity per tick. Discard the offset when visual continuity is lost and preserve legacy handler behavior.

Offer [destination movement](../../specs/prediction-reconciliation-spec.md#pr-06-destination-movement) through `loci.send_move_to_position(x, y)`. The current decision owns future sends so an old redundant stop cannot cancel a new target. Submit each destination once because repeating it with a fresh sequence can reset the route and execute game logic again. Datagram loss may leave the previous server movement active. The shared ACK confirms consumption without guaranteeing acceptance or arrival. Keep navigation authoritative by default and allow v1 model prediction only with `predict_destination = true` and reproducible context.

A [movement rejection](../../specs/prediction-reconciliation-spec.md#prc-02-asynchronous-gameplay-rejection) can arrive before or after the snapshot covering the send. Bound response correlations by age and count independently of ACK retirement to deliver `on_intent_rejected(reason)` once while proof remains available. Exclude speculative effects attributable to the refused send and rebuild the trajectory from authoritative state when evidence suffices. Otherwise keep authoritative presentation. The current decision retains ownership of future sends so a late refusal cannot cancel a new direction or trigger a destination retry.

[Historical context](../../specs/prediction-reconciliation-spec.md#prc-03-historical-context-and-geometry) must reproduce the conditions of the original interval. Allow `capture_context` to return `nil, "unavailable"` without isolating the model. Record a gap when required data was never preserved. When only access to preserved data is blocked, wait for access to recover. The SDK owns immutable geometry and offers the v1 model an opaque `view.geometry` reference readable only during authorized callbacks. Sharing each revision until its last reference avoids copying the map on every step. Charge each reference to its individual context and each shared resource once to the binding's aggregate budget.

An obstacle chunk may arrive as a retransmission. To establish [temporal geometry compatibility](../../specs/prediction-reconciliation-spec.md#prcc-01-temporal-geometry-compatibility), start with the applied snapshot version and check each dependent span, including alignment and terrain-derived values. Crossing revisions requires authoritative evidence placing the change at a recorded boundary. If timing is uncertain, keep authoritative presentation and preserve intact history. A new compatible reference can allow prediction to resume with the same ACK. Measuring assembly completion and prediction recovery separately exposes any remaining outage after repair.

Acceleration computed from a refused command can reappear even when the SDK excludes the input. For [context reuse](../../specs/prediction-reconciliation-spec.md#prcc-02-context-reuse-after-input-changes), allow `capture_context` to use the original input to select external data. The SDK determines the eligible input for each interval. The model applies the corresponding effects in `simulate` and preserves authoritative motion in `align` without initiating another command. Because the SDK cannot infer the meaning of game fields, verify physical equivalence between refusal and the absence of the refused effect. Keep kinematic output mandatory for `simulate`.

Bound movement history, intervals, retained context and replay work independently. Losing required data creates a continuity gap. Exhausting work with intact history permits another attempt on a later eligible update. Neither case justifies partial publication or a forced reconnect.

See [exact identifiers](../../specs/session-lifecycle-spec.md#d4-exact-identifiers), [restart handling](../../specs/session-lifecycle-spec.md#r-02-movement-sequence-initialization) and [prediction, budgets and model lifecycle](../../specs/prediction-reconciliation-spec.md).

## D5 — Reusable WAN acceptance

**Criteria by evidence type.** Separate mandatory correctness and evidence integrity from empirical quality thresholds and diagnostic measurements. Establish the LAN baseline on shared workloads. Freeze approved methods, profiles, limits and fault schedules before blind acceptance with separate seeds. Retain failed trials and document any recalibration.

Keep a bounded production ring and an independent incremental QA collector. A circular export can omit early failures. Recompute results from the complete ordered evidence, preserving unavailable metrics and distinguishing `PASS`, `FAIL` and `INVALID`. Only `PASS` clears mandatory acceptance.

The four artifacts can agree even when an SDK decision is wrong. For [independent evaluation](../../specs/wan-validation-spec.md#wan-01-independent-evaluation), use a separate Python process in QA to reconstruct each observable contract from frozen inputs and independent observations. Keep the references small and independent of SDK decision logic. The supervising runner checks completion and qualifies the evaluator with positive and negative controls. Python stays outside the distributed game.

A shared random stream lets unrelated game calls change network conditions. A local queue can also discard work before transmission. For [reproducible WAN tests](../../specs/wan-validation-spec.md#wan-02-reproducible-network-simulation), freeze independent directional schedules and apply faults to each accepted datagram. Use virtual time for exact ordering and a UDP proxy to verify real routing. Preserve traffic in flight across session changes. Keep the development simulator separate and disable its impairments during external validation.

Measure pre-smoothing error in world units together with eligible prediction coverage. Evaluate controlled recovery, transport RTT, resource ceilings and diagnostic stress performance separately. Exercise both Lua runtimes and both descriptors. Require real UDP integration with the extracted SDK and published server, including RoomManager.

A fixed sample minimum can be impossible at a lower replication rate and still hide missing measurements at a higher rate. [Check feasibility before acceptance](../../specs/wan-validation-spec.md#wan-03-sampling-and-eligibility). Keep the reference minima and freeze separate limits for other scenarios. Require every independently eligible comparison and assess active prediction time separately. Report commit availability by profile for diagnosis.

A loss can resolve naturally before the client needs to request repair. [Verify the intended fault effect](../../specs/wan-validation-spec.md#wan-04-controlled-recovery-episodes) independently and reserve separate populations for explicit keyframe and geometry repairs. Keep natural recovery and bounded failure as directed controls. Require every recoverable episode to succeed within its deadlines before accepting latency percentiles. Measure dependent prediction restoration separately from authoritative recovery.

Passing jobs can hide omitted cases or a different package. Use the same [execution and promotion rules](../../specs/wan-validation-spec.md#wan-05-execution-and-promotion) locally and in CI. Freeze the expected identities in a suite manifest and verify the effective runtime, descriptor and dependencies. Require Full before implementation merge and Extended for release preparation. Reuse evidence only after checking relevant content and provenance. Verify the distribution before publication. Calibrate parallelism and cost without reducing coverage.

Individual recoveries can meet their deadlines while the population misses its latency target. [Assign each criterion to an episode, run, population or suite](../../specs/wan-validation-spec.md#wanc-02-verdict-hierarchy) before execution. Keep published results immutable. Separate integrity, completeness, functional correctness and statistical acceptance so a compromised observation cannot conceal a proven defect. Only the supervisor may authorize promotion after checking the complete suite and candidate.

Reproducing a CI failure locally changes the execution environment and can preserve the workload. [Separate experiment, candidate and execution identities](../../specs/wan-validation-spec.md#wanc-03-experiment-candidate-and-execution-identity) in one frozen manifest. Derive the first two from versioned canonical content in QA and give each attempt a fresh ID. Verify the effective functional configuration and match logical obligations independently of worker assignment. Selective reproductions and comparisons cannot replace acceptance evidence.

A corrected calculation can use intact observations. Lost events require fresh capture. [Requalify QA tools by impact](../../specs/wan-validation-spec.md#wanc-04-requalification-and-evidence-reuse) on execution, capture, interpretation and consolidation. Verify sufficiency before reevaluating the entire affected scope. Publish linked decisions without overwriting historical evidence. Repeat the corresponding battery when impact is uncertain and require new acceptance for a changed experimental contract. Only the supervisor can authorize promotion.

An interrupted suite can contain complete runs with trustworthy results. [Resume acceptance in a new linked execution](../../specs/wan-validation-spec.md#wanc-05-resuming-interrupted-acceptance) after verifying the interruption and freezing the full plan. Preserve the original outcome and proven failures. Reuse only verified whole runs and restart unfinished runs from their initial conditions. The supervisor must reconstruct populations from individual observations and verify every obligation before promotion.

A session can pass functional tests while still exhibiting visible corrections. Suspending prediction during difficult periods can artificially improve error percentiles. Coverage exposes that loss of service, while each game’s scale and physics guide threshold calibration.

[Freeze applicability per obligation](../../specs/wan-validation-spec.md#wanc-01-validation-applicability) before execution. Server v0.7.1 does not echo the capability mask. Verify the transmitted bits and their effects independently so a regression cannot shrink the test population. Exercise all four masks functionally and reserve the primary statistical populations for mask 3. This keeps isolated feature checks without multiplying every workload by four.

Require both the 30 Hz default scenario and the 60 Hz custom model in Smoke, Full and Extended. Calibrate them independently. Separate transport repair from prediction dependencies. Keep the runner, simulator, collector and evaluator independent of Arena so other games can use their own physics and quality targets while preserving shared guarantees.

See [acceptance groups](../../specs/wan-validation-spec.md#d5-wan-acceptance), [evidence integrity](../../specs/wan-validation-spec.md#r-05-evidence-integrity) and [measurement rules](../../specs/wan-validation-spec.md#r-06-measurement-protocol).

## Consequences and scope

- **Compatibility.** Games can keep existing calls. Games targeting servers that require the legacy profile must select it explicitly.
- **Maintenance.** The SDK must track ownership of generations, timers, fragment assemblies and histories. Tests must verify cleanup on replacement, failure and disconnect.
- **Continuity.** Missing required history, exhausted replay budgets or a switch to an incompatible model may require temporary use of authoritative state without disconnecting the session.
- **Game responsibilities.** Games that send only direction changes need to observe the revision to detect interruptions contained within one update. Custom replay requires deterministic physics with bounded, reproducible context. The existing handler remains live-only with positional correction. Games can migrate the model independently.

Wire compatibility remains bounded by the published server contract. Local input replay leaves the server and `.loci` format unchanged.

The [review boundary](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) leaves implementation, calibration and release pending. Arena migration, both map runs, replay verification and the remote playtest belong to Block 3.
