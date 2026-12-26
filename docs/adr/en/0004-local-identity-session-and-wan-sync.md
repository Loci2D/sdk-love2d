# ADR 0004 — Local identity, session lifecycle and WAN synchronization

**Proposed for discussion · Phase 7, Block 2 · 2026-12-26**

[Português](../pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) · [Plan and K1–K8 checks](../../specs/phase7-block2-sdk-wan-plan.md)

## Context and scope

[Server v0.7.1](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) supplies `ServerResponse.entity_id` on `joined` and `resumed`. At SDK revision `abffc6a`, [the first matching name](../../../loci/init.lua#L478-L485) can select another player's avatar. [Transport](../../../loci/network/transport.lua#L125-L167) uses the absence of an avatar to retry the join. Losing the first snapshot after successful admission can therefore restart the handshake and delay synchronization.

[ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md) and the [B2-01 plan, §§3–4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2) define the contract. This proposal assigns SDK responsibilities. It extends [ADR-0001](0001-client-side-prediction-and-snapshot-interpolation.md) for reconciliation and [ADR-0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md) for timers. It preserves [ADR-0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) for retransmission, stop handling and player availability inside callbacks. Arena integration belongs to Block 3.

## Approved decision 1 — Public API and compatibility

**Option B and policy 2.** Keep positional signatures and add table-based entry points. All four default to strict mode. Existing Lua calls remain valid, but older servers without authoritative identity require explicit opt-in with the new SDK. This approves the contract below.

1. **One internal operation.** Preserve `connect(host, port, player_name, base_path, tick_rate, session_token)` and `resume(host, port, player_name, session_token, base_path, tick_rate)`. Add `connect_with(options)` and `resume_with(options)`. Normalize all four into a common admission and recovery path with one handshake implementation.
2. **Per-operation configuration.** Accept `host`, `port`, `player_name`, `base_path`, `tick_rate`, `room_id`, `access_token`, `session_token` and `compatibility`. Validate and copy values before sending. Retain the selection across retries. Later mutations of the caller's table cannot affect an in-flight operation. Fresh admission defaults to alias `0`. Resume a known binding in its resolved room.
3. **Destination and credentials.** `access_token` is an admission invite. `session_token` is the opaque continuity credential. Never interchange them, log secrets or implicitly carry them across servers, ports or rooms. Read-only `get_room_id()` returns the confirmed room or `nil` when unknown. A pending attempt cannot replace that value. Arena will store the session token with host, port and resolved room, including after admission through the alias.
4. **Local result.** The first boolean return from each function indicates whether the operation started. A local failure may return a second error code alongside `false`. After `true`, play still requires asynchronous confirmation and a complete state.
5. **Asynchronous failure.** Use `on_connection_failed(code, reason, context)` for terminal failures with the nine codes and optional context under R-04. Preserve existing callbacks and distinguish gameplay rejection, transport loss and attempt failure.
6. **Explicit compatibility.** `compatibility = "strict"` requires authoritative identity. `"legacy"` requires explicit selection and initially uses zero capabilities. A timeout, missing field or schema load failure cannot change policy. The ownership rules below apply to both API forms.
7. **SDK-owned capabilities.** The game selects policy. The SDK advertises only verified features and keeps the bitmask internal. Enable versioned obstacles and deltas in the complete modern mode. Strict identity can be tested with mask zero.
8. **Verifiable migration.** Run the [decision 1 matrix](../../specs/phase7-block2-sdk-wan-plan.md#decision-1-acceptance-matrix) with both calling conventions and the distributed package. Document migration for v0.6.x callers and explicit incompatibility with older servers under the default policy.

Per-operation tables avoid extra positional arguments and global credential configuration. Separate entry points preserve existing calls without overloading the first parameter. Incomplete responses never select compatibility automatically.

## Approved decision 2 — Session replacement and UDP transport

**Options B and B.1.** Keep the public singleton and separate active session A from pending attempt B. Transfer local authority to B on fully validated handshake success. The first complete state determines when B can play. Waiting for that state before switching would require two worlds without guaranteeing rollback of a remote rebind.

| Operation | Transport |
|---|---|
| Initial connection | Open a socket for the attempt. |
| Retry of the same attempt | Keep socket and purpose. Use a distinct sequence. |
| Intentional rejoin of the active session | Reuse the healthy socket for that binding. |
| Recovery of that binding after loss | Reuse where viable or perform a controlled rebind when a different socket is needed. |
| Different room, server or port, or independent admission in the same room | Use an exclusive candidate socket. Respect invite and capacity checks while A may still occupy a slot. |

Compare destination, resolved room, binding and purpose. Matching IP and port alone cannot establish continuity. In [v0.7.1](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1275-L1390), a same-address join may resume the existing session. An active token from a different address can transfer the session before the reply arrives. A local timeout cannot prove A is still valid on the server.

1. **Limits.** Allow one public session, one pending attempt and at most two sockets. A new attempt supersedes the pending one in a controlled transition. Release its exclusive resources before opening another candidate.
2. **Internal generation.** Associate operation, transport, sequences, timers, simulated inbound and outbound queues, credentials and callbacks with their generation. Invalidate stale work. Continue checking wire fields even on shared sockets. The generation stays local.
3. **Ownership.** An attempt borrows A's socket or owns its own. Rejection, timeout and cancellation release only candidate-owned resources. Confirmation retains the shared socket or transfers ownership of the exclusive one. If A expires while B still needs the borrowed socket, follow RF-02.4 before closing it. Explicit `disconnect()` invalidates both operations and closes each socket once.
4. **Independent progress.** Until B confirms, A retains its getters, state, heartbeat, watchdog, ACKs, prediction, reconciliation and eligible gameplay. Give each transport a bounded fair share of polling. B cannot refresh A's activity. Actual loss of A is a separate event. Preparing B's schema cannot mutate A's live descriptor.
5. **Atomic switch.** Validate B before publishing transport, destination, room, epoch, identity, credential, policy and state together. Retire the attempt, apply the continuity rules below and enter `AWAITING_STATE`. Getters and callbacks must never expose a mix of A and B. If synchronization fails, recover B within its budget or terminate it without automatically restoring A.
6. **Previous session cleanup.** For independent bindings retain the old scope and make one best-effort `DisconnectIntent` send through A before closing its socket. Never disconnect the resumed or transferred binding itself or send speculative disconnects for unconfirmed attempts.
7. **Reentry and priority.** Explicit game actions take precedence over earlier automatic recovery. After invoking consumer code, recheck generation, transport and authority before proceeding. Loss of A must not start automatic recovery that supersedes an explicit B.
8. **Evidence.** Cover all 14 [replacement cases](../../specs/phase7-block2-sdk-wan-plan.md#decision-2-acceptance-matrix) with controlled time and delivery. Repeat cases that depend on source address and server behavior over real UDP.

## Approved decision 3 — Deadlines, retries and memory

**Option B · B2-03.** Give admission, transport, synchronization and repair independent deadlines. These are the approved initial MVP settings. Decision 5 defines measurement and calibration. Local deadlines are independent of the operator's server timeout and grace settings.

| Operation | Deadline | Maximum sends including the first |
|---|---:|---:|
| Initial admission | 4 s | 5 |
| Explicit resume | 4 s | 5 |
| Automatic reconnect after loss detection | 8 s | 9 |
| Synchronization on each entry to `AWAITING_STATE` | 5 s | — |
| Watchdog since confirmation or last valid activity | 4 s | — |
| Keyframe repair | 5 s | 6 |
| Obstacle repair | 5 s | 6 |
| Snapshot assembly from first fragment | 500 ms | — |

| Periodic traffic | Initial value |
|---|---:|
| Heartbeat with deltas | 150 ms |
| Maximum idle ACK gap with regular updates | 200 ms |
| Legacy heartbeat | 400 ms |
| Minimum interval between requests for the same repair | 250 ms |
| Existing movement keepalive | 100 ms |
| Existing prediction horizon | 500 ms |

| Resource | Ceiling |
|---|---:|
| Concurrent SDK sockets | 2 |
| Concurrent ticks under assembly | 2 |
| Fragments per tick | 64 |
| Logical payload per tick | 72,192 bytes |
| Obstacle versions under assembly | 1 |
| Chunks per pending version | 256 |
| Pending obstacle payload | 300 KiB |
| Pings awaiting correlation | 32 |

Snapshot limits follow the server contract. Obstacle and ping caps are local SDK limits. Measure the actual memory used by Lua tables and decoded objects as well. Keep the complete geometry in use separate from the pending assembly.

1. **Clock.** Use injectable monotonic time and the strict processing boundary in RF-02. After a pause evaluate expired absolute deadlines before rescheduling, without a burst of overdue sends.
2. **Attempts.** Send immediately, then wait 250 ms, 500 ms and subsequently 1 s between admission or resume sends, including automatic recovery. Stop at either limit and never send at expiry. Preserve purpose, change sequence on each send and cancel retries on confirmation or terminal rejection.
3. **Transport.** Start heartbeat and watchdog at confirmation. Only valid traffic for that binding refreshes activity. Keep A and B clocks independent under decision 2.
4. **Synchronization.** Pongs, partial assemblies and states missing the player cannot extend the wait. Suspend gameplay and movement retries. Distinguish transport loss from `sync_timeout` by the earliest applicable deadline and the RF-02 tie-break. Prevent unbounded automatic recovery and never rejoin solely for missing state.
5. **Keyframes.** Without a usable baseline, immediately send `request_keyframe = true`. Back off subsequent requests, enforce both repair limits and stop on recovery. A zero ACK alone preserves the server baseline. Repair cannot extend synchronization.
6. **Obstacles.** Recover a missing version or missing chunks in requests that fit the datagrams. Enforce independent time, traffic and memory limits. Preserve the last complete geometry and surface exhaustion or capacity failure without publishing partial data.
7. **Work per update.** Bound packets, bytes and pending queues, including simulated traffic. Ensure both sockets, timers and ACKs make progress. Discard work from retired generations.
8. **Evidence and migration.** Run the [timing matrix](../../specs/phase7-block2-sdk-wan-plan.md#decision-3-acceptance-matrix) at boundaries and under loss, reordering and pauses. Measure sends and peak memory. In Block 3 migrate Arena from its 6 s cancellation to asynchronous failure and player availability with a 10 s initial connection safeguard. Consecutive admission and synchronization can take up to 9 s.

## Approved decision 4 — Identifiers and movement reconciliation

**4.1 · Option B.** Use exact hybrid values. Expose each public identifier as a `number` from `0` through `2^53 − 1` and as a canonical decimal string from `2^53` through `2^64 − 1`. Apply the same rule to keys, entities, getters and callbacks. This preserves existing numeric use for small IDs. The `#` prefix belongs inside the protobuf adapter.

**4.2 · Option B.** Keep up to **256 pending movements** per binding, aged at most **2 s**. Preserve the **500 ms** prediction horizon and ADR-0001 residual smoothing. Retention allows late acknowledgments to be interpreted after extrapolation stops. Following a gap, require authoritative state and a consistent ACK before restoring prediction.

1. **Exact adapter.** Centralize `uint64` validation, normalization, equality, numeric ordering, increment and encoding. Reject unsafe Lua numbers, fractions, negative values and overflow. Validate decimal range before conversion. Normalize each value to one key. Avoid `tonumber` on large values, plain lexical ordering and lossy increments.
2. **Isolated protobuf.** Use `int64_as_string` within the SDK context on both `.proto` and `.pb` paths. The library may return a `number` through `2^32 − 1` and `#`-prefixed text above it. Adapt both directions, using the prefix to encode large strings exactly. Protect A during B and preserve other consumers' options.
3. **Coverage.** Handle entity and room IDs, sequences, ticks, delta baselines, timestamps, ACKs and Pong correlation. Keep `session_epoch` and obstacle versions as `uint32` with their respective comparison rules.
4. **Movement ACK.** Only `ack_movement_sequence_id` from a valid, atomically committed snapshot may retire movements. Require agreement across fragments. Keep snapshot ACK, admission response and telemetry separate.
5. **Continuity.** Advance only within the current binding, room and epoch, up to actual movement sends. Repeated ACKs are idempotent. Regressive, future or out-of-scope ACKs leave history unchanged. Preserve sequence and continuity on active same-address rejoin. Reset history, ACKs and gaps on grace resume, rebind or fresh admission.
6. **Replay.** Associate `MoveIntent` and `MoveToPositionIntent` with actual simulated intervals. Start from the authoritative position, retire acknowledged movements including those rejected by Lua, and replay only eligible later intervals in modes supporting replay under R-07. ADR-0003 keepalives and redundant stops cannot multiply displacement. Smooth only residual error.
7. **History gaps.** If insertion would exceed 256 entries or age exceeds 2 s, record the highest discarded unacknowledged sequence. Advance this bound on further evictions. Suspend prediction, retain the session and present authoritative state. Require an ACK covering the entire gap in an applicable state and intact subsequent history. A keyframe alone cannot prove input consumption. Avoid reconnecting due to saturation.
8. **Evidence.** Run the [precision and reconciliation matrix](../../specs/phase7-block2-sdk-wan-plan.md#decision-4-acceptance-matrix) on Lua 5.1 and LuaJIT with both descriptors. Measure occupancy, age, corrections and time without prediction. Audit numeric ID conversions and persisted keys in Arena during Block 3.

## Approved decision 5 — WAN acceptance and calibration

**Option B.** Functional correctness and contractual limits apply from the outset. The empirical values below are approved starting points for calibration. Freeze criteria, methodology and limits before final acceptance, with evidence and approval for any change. The [Block 2 matrix](../../specs/phase7-block2-sdk-wan-plan.md#decision-5-acceptance-matrix) defines the deliverables.

**G1 · Functional correctness.** Require 100% pass rates for the existing suite and K1–K8. Allow zero wrong identities, cross-room or cross-epoch contamination, partial snapshot publication, tick or ACK regression, incorrect or duplicate callbacks, replayed consumed movement, exposed credentials, runtime errors or breaches of decisions 2–4 limits.

**G2 · Network and G3 · Reconciliation.** Split nominal round-trip delay equally between directions. Apply jitter, loss and reordering per direction. Record observed RTT. Stress includes burst loss and controlled 6.2 s interruptions.

| Profile | RTT (ms) | Jitter (ms) | Loss | Reordering | P95 (world_units) | P99 (world_units) | Maximum (world_units) | Unwarranted hard snaps |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| LAN control | 0 | 0 | 0% | 0% | ≤ 2 | ≤ 4 | ≤ 10 | 0 |
| Light WAN | 80 | ±5 | 1% | 1% | ≤ 4 | ≤ 8 | ≤ 20 | 0 |
| Nominal WAN | 100 | ±15 | 3% | 2% | ≤ 6 | ≤ 12 | ≤ 30 | 0 |
| Adverse WAN | 120 | ±25 | 5% | 5% | ≤ 9 | ≤ 18 | ≤ 45 | 0 |
| Stress | 180 | ±45 | 12% | 5% | Diagnostic | Diagnostic | Diagnostic | Diagnostic |

For ordinary movement in the reference scenario at 3 world units per tick and 30 Hz, measure the distance between the prior prediction and the authoritative position after eligible intervals have been replayed to the same instant, before smoothing. Separate teleports, respawns, knockback and other forced displacements. Functional correctness and recovery remain mandatory under stress.

**G4 · Recovery and telemetry.** Require absolute RTT error ≤ 1 ms with a deterministic simulated clock and zero samples from invalid sources. Evaluate real UDP separately. With deltas and regular updates, bound idle ACK gaps at 200 ms. Keep adaptive WAN interpolation within 66–120 ms. After isolated loss, target P95 ≤ 1 s for keyframes and ≤ 1.5 s for obstacles. Enforce the 5 s deadline for each repair under decision 3. Require full recovery in 100% of controlled recoverable cases, bounded failure on persistent outage and no unbounded queue or history growth.

**G5 · Execution.** Repetitions and simulated duration per profile and configuration.

| Suite | Repetitions | Duration per run | Purpose |
|---|---:|---:|---|
| Smoke | 3 | 30 s | Development CI |
| Full | 20 | 120 s | Required for implementation merge |
| Extended | 50 | 300 s | Calibration and release preparation |

1. **LAN baseline.** Compare v0.6.9 and the candidate on compatible scenarios. Record behavior and cost.
2. **Method.** Fix formulas, units, sampling, warm-up, denominators and justified exclusions. Evaluate percentiles per scenario and run.
3. **Reproduction.** Record seeds and actual fault schedules by direction, including duplication and bursts. Reproduce on Lua 5.1 and LuaJIT.
4. **Calibration.** Separate calibration and acceptance seeds. Approve and freeze changes before evaluating the final set.
5. **Distribution.** Verify the extracted package, both descriptors, published v0.7.1 server, real UDP and RoomManager.
6. **Resources.** Measure Lua memory, queues, assemblies, inputs, sockets and update time. Calibrate the initial R-06 packet and byte limits under sustained saturation.
7. **Evidence.** Deliver the four R-05 artifacts in Markdown, JSON and CSV with versions, commits, parameters, seeds, percentiles and failures, free of credentials.
8. **Scope.** Acceptance enables Arena integration. Round 3 on both maps, replay verification and the remote playtest belong to Block 3.

## Consolidated review R-01 — Snapshot progress after `READY`

**Option B approved.** Reuse the four states. The private reason for `AWAITING_STATE` is independent of operation purpose and adds no public API.

| Reason | Entry |
|---|---|
| `INITIAL_SYNC` | Confirmation of admission or resume, including automatic recovery. |
| `PLAYER_MISSING` | A committed state after `READY` no longer contains the confirmed player. |
| `STATE_STALLED` | The session in `READY` reaches the time limit without world progress. |

1. **Progress per binding.** Track monotonic time at the last new, valid, atomically committed snapshot, including a usable delta. Pongs, responses, obstacle chunks, incomplete fragments, duplicates and old ticks cannot refresh it. Keep this clock independent of transport activity.
2. **Bounded wait.** Preserve the binding and keep the player ID private while waiting, with `get_my_entity() == nil`. Suspend prediction, gameplay and movement retries. Continue heartbeat, ACK of the last applicable tick and recovery control. Never rejoin solely for missing progress.
3. **Escalation.** At 30 Hz, enter the wait for `STATE_STALLED` at **500 ms** without progress. With deltas enabled and a still usable baseline, request a keyframe if the interruption reaches **1 s since the last applied state**. Without a usable baseline, request immediately under D3.5. Without that capability, await a complete snapshot under the same deadline. Calibrate thresholds for the effective room rate.
4. **Absolute deadlines.** Keep 5 s from wait entry, 4 s of transport silence and the independent repair budget of 6 sends within 5 s, with backoff and a minimum interval of 250 ms. Changing reason or sending another request cannot restart deadlines or counters. Exhausting sends stops further requests. Honor the first applicable deadline, including after pauses, without bursts. If synchronization wins under RF-02, retire the binding with `sync_timeout`.
5. **Continuity.** Preserve room, epoch, token, confirmed identity, stale-tick guard, still valid baseline and eligible history. Return to `READY` only with a newly committed state and the right player. Accept a valid cumulative delta or keyframe. Cancel satisfied repairs. Keep prediction suspended if a decision 4 gap remains.
6. **Stop before waiting.** Only on transition for `STATE_STALLED`, invalidate stale queued moves and, with a valid binding and active direction, attempt one directional stop with a fresh sequence before leaving `READY`. Account for the send in movement history. Delivery is best effort. Never send redundant stops during the wait or restore a stale direction. The consumer must resynchronize current input when needed. Respect separate destination movement semantics.
7. **Events and priority.** Restoring the same binding cannot fire `on_reconnected`. If transport expires first or wins an exact tie under RF-02, retire the previous deadline and apply eligible automatic recovery while preserving explicit attempt priority. Report terminal failure once. Apply the R-04 callback matrix.
8. **Evidence.** Run the [SDK R-01 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-01-acceptance-matrix). Measure time without progress and in the wait, actual requests and stops sent, callbacks and restored playability.

## Consolidated review R-02 — Movement sequence after restart

**Options B and B.2 approved.** In [v0.7.1](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L535-L595), active same-address rejoin preserves movement sequence even without a token when admitted. A new process may lack that sequence. Initialize the allocator inside `AWAITING_STATE` using a snapshot ACK beyond a correlated Pong tick. Keep the four states, R-01 wait reasons and existing API. No persisted counter or server change is required.

1. **Separate counters.** Distinguish the highest sequence allocated to any intent, the last movement actually sent in this context and the last confirmed movement ACK. Keep the inherited floor separate from local movement sends. Never fabricate commands, acknowledgments of local sends or previous process history.
2. **Eligibility.** Arm initialization once per modern binding on validated `resumed` without a trustworthy local reference. Include restart, tokenless rejoin and retry after first-response loss when continuity is uncertain. Preserve `INITIAL`, `EXPLICIT_RESUME` or `AUTO_RECONNECT` and callback rules. Fresh `joined` uses normal admission. Preserve a known counter in the same epoch and on R-01 repair. A proven epoch change clears epoch-specific history under normal reset rules. Sessions without ACK support belong to R-03.
3. **Fixed time reference.** Send a new Ping after confirmation. Validate peer, binding, room, epoch, echoed sequence and timestamp. Latch the first eligible Pong's `server_tick`, including zero. Later Pongs cannot move the target. Require a complete applicable state containing the right player at a tick **strictly greater** than that reference. Only the atomically committed snapshot ACK supplies the movement sequence.
4. **Exact arithmetic.** Before the next send, set the allocator to the greater of the highest sequence already allocated and the authoritative ACK. Accept zero ACK per protocol. Increment through the decision 4 adapter. On `uint64` exhaustion block sends without a valid successor and surface failure without wrapping to zero.
5. **Publication.** Maintain control traffic and heartbeat while waiting. Gate gameplay, retransmission, prediction, player exposure and recovery callbacks on completed initialization. Publish state and counter before `READY` and eligible callbacks. Keep the 4 s silence watchdog. A valid Pong refreshes transport activity. Neither it nor an intermediate state extends the 5 s synchronization deadline.
6. **Close the exception.** Consume permission once. The exception adjusts only initial allocation. D4.4 and D4.5 apply during normal operation, including future, regressive, duplicate and foreign ACKs. Invalidate pending work on cancellation, replacement or epoch change.
7. **Late inconsistency.** An old movement may still reach the server after the time reference. On persistent evidence across successive valid states, suspend incompatible moves and surface the inconsistency. Allow bounded exceptional recovery through rebind with a valid credential and confirmed new epoch where feasible. Respect explicit attempt priority, decision 2 and 3 budgets and loop prevention. Surface failure if safe recovery is unavailable. An isolated ACK cannot realign the allocator during normal operation.
8. **Evidence.** Run the [SDK R-02 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-02-acceptance-matrix), including real UDP for address reuse, rebind and grace. Verify the first movement actually consumed, callback counts and queryable state inside callbacks.

## Consolidated review R-03 — Compatibility and reconciliation

**Option B and policy B.2 approved.** Separate player identification from movement ACK support. The reference protocols use `SCHEMA_VERSION = 1`. The client mask controls optional synchronization features. Neither value alone identifies the server generation.

| Room and epoch | ID | `strict` | `legacy` |
|---|---|---|---|
| Both positive | Positive | `SCOPED_ID` | `SCOPED_ID` |
| Both positive | Missing or zero | `incompatible_server` | `SCOPED_NAME` |
| Both zero or omitted | Missing or zero | `incompatible_server` | `LEGACY_UNSCOPED` if the destination permits |
| Only one positive | Any | Discard | Discard |
| Both zero or omitted | Positive | Discard | Discard |

The table applies only to correlated `joined` and `resumed` successes. First validate peer, operation, sequence, category, nonempty token and agreement between envelopes. Match the explicit room on scoped success. An unscoped response can never satisfy an explicit room, an invite or continuity requiring known scope. Keep rejection rules separate.

1. **Public policy.** Keep `strict` as default and `legacy` as explicit opt-in. All three profiles are private per binding. Require the confirmed ID in `SCOPED_ID`. For the other profiles bind by a unique exact name among players in a complete state under D1.6. Never transfer ownership to a namesake.
2. **Classification.** Fix the profile at validated handshake. A zero or absent ACK, missing Pong, timeout or later snapshot cannot change the selection. Reject contradictory modern scope without reinterpreting it as legacy.
3. **Capabilities.** Advertise mask zero on `legacy` operations, including positive-ID cases. Use deltas, keyframe requests and versioned obstacles only with the relevant capability enabled. Both scoped profiles support movement ACK and Pong even at mask zero.
4. **Reconciliation.** Share ADR-0001 prediction and smoothing and ADR-0003 movement reliability. Apply decision 4 history and ACK retirement only in `SCOPED_NAME` and `SCOPED_ID`. Restrict replay within those profiles to eligible R-07 modes. In `LEGACY_UNSCOPED`, correct directly against authoritative position without accumulating an ACK-dependent queue.
5. **Demonstrable continuity.** Apply R-01 across profiles within their capabilities. Reserve R-02/B.2 initialization for scoped profiles. Without scope accept fresh `joined` and retain a trustworthy local counter on known rejoin. For `resumed` without trustworthy history, including first-success loss, allow a bounded rebind attempt with a valid credential. Changing sockets or receiving `resumed` without an epoch cannot establish a reset. If safe continuity remains unknown, fail explicitly before `READY` without a recovery callback. Use `sequence_unavailable` under R-04.
6. **Isolation.** Return `nil` from `get_room_id()` when the room is unknown. Isolate destinations, sockets, credentials, generations and queues. Without a wire epoch the SDK cannot reliably distinguish old datagrams delivered to a reused address. Never carry state forward based on that address alone.
7. **Telemetry.** Without Pong, mark transport RTT and derived jitter unavailable and exclude these samples from quantitative WAN acceptance. Keep admission latency, snapshot intervals and frequency, tick gaps and snapshot-based loss estimates separate. Never infer RTT from coincident sequences.
8. **Evidence.** Run the [SDK R-03 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-03-acceptance-matrix) against frozen shapes and representative servers from all three generations. Verify sustained operation, profile changes across connections and absence of unintended downgrades.

## Consolidated review R-04 — Asynchronous failures and callbacks

**Options B and B.2 approved.** This contract extends D1.5. Consumers may ignore the trailing context argument. Keep the existing gameplay rejection and recovery signatures.

| Callback | Responsibility |
|---|---|
| `on_intent_rejected(reason)` | Rejection of a current-session gameplay intent. Preserve the binding. |
| `on_connection_lost(reason, context)` | Transport loss on a previously playable binding. Indicate whether automatic recovery will follow. |
| `on_reconnected(entity_id)` | Eligible restoration in `READY` with the player and properties already queryable, subject to original purpose. |
| `on_connection_failed(code, reason, context)` | Terminal failure of the operation, recovery or session identified by the context. |

Deliver an independent table for each loss or failure notification. Consumers accepting only the previous arguments continue to work.

| Field | Contract |
|---|---|
| `operation` | `initial`, `explicit_resume`, `auto_reconnect` or `session`. Use the original operation purpose or `session` for an event on the current binding. Use `auto_reconnect` for loss that starts automatic recovery. |
| `phase` | `admission`, `synchronization`, `transport`, `movement` or `obstacles`. |
| `session_retained` | Boolean. A confirmed session remains after the transition, including while waiting. A pending attempt alone does not count. |
| `retrying` | Boolean. Indicates automatic recovery of the reported loss. Always false for terminal failure. |

| Terminal code | Phase | Condition |
|---|---|---|
| `incompatible_server` | `admission` | Correlated success incompatible with the requested policy. |
| `join_rejected` | `admission` | Explicit rejection of the correlated attempt. |
| `join_timeout` | `admission` | Admission or resume exhausted without a conclusive response. |
| `sync_timeout` | `synchronization` | Initial synchronization or world recovery exhausted, including R-01. |
| `ambiguous_identity` | `synchronization` | Multiple eligible players during name resolution. |
| `transport_timeout` | `transport` | Terminal transport loss while waiting for the operation's first usable materialization. |
| `server_disconnect` | `transport` | Valid server `Disconnect:` for the current binding. |
| `sequence_unavailable` | `movement` | Cannot establish or continue a safe sequence, including R-02 and R-03. |
| `obstacle_sync_failed` | `obstacles` | Confirmed capacity overflow or exhausted geometry recovery. |

1. **Single classification.** Centralize cause, scope, operation, transition and notification. Local initialization failure returns `false` with a local code and no callback. Explicit cancellation, supersession and stale replies are silent.
2. **Stable causes.** Select policy by validated category and stable code. Preserve the specific cause when automatic recovery fails. Provide a sanitized display `reason` and allow consumer localization.
3. **Compatible context.** Pass the four scalar fields in a fresh table without secrets or internal references. Verify consumer mutations cannot affect the session or later events.
4. **One notification per transition.** Before first `READY`, transport expiry produces only terminal failure. For a previously playable binding, report loss once. When automatic recovery is disabled or blocked by explicit work, report `retrying = false` and end that loss without a simultaneous failure. A subsequent automatic attempt can end in eligible recovery or its own failure. Follow RF-02 for simultaneous independent transitions.
5. **Ordering and reentry.** Consume event eligibility, update getters, retire timers and complete transfers or cleanup before calling consumer code. Protect callbacks with `pcall` and recheck generation and ownership upon return, including after errors.
6. **Isolation.** Failure of B before promotion preserves A if still valid. Loss of A during explicit B preserves B without competing recovery. Failure of B after promotion cannot restore A. Derive context from the actual resulting state.
7. **Diagnostics and termination.** A valid `error:` records a diagnostic and preserves the last consistent state. R-01 bounds stalled progress. Same-binding repair and history saturation trigger no reconnection events. During obstacle repair retain the last complete geometry and suspend dependent prediction. Retire the affected binding on terminal geometry failure or valid `Disconnect:`. Sanitize messages, logs, CSV and artifacts.
8. **Evidence.** Run the [SDK R-04 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-04-acceptance-matrix) with absent, reentrant and throwing callbacks. Verify compatibility with current Arena handlers and reserve consumer migration for Block 3.

## Consolidated review R-05 — QA telemetry integrity

**Options B and B.1 approved.** Preserve the circular production history and capture the entire headless run incrementally. Use one continuous file per series without numbered segments. A manual export of recent history cannot establish run completeness. Fixing false write success in the existing exporter is part of this item.

| Parameter | Initial value |
|---|---:|
| Circular production history | 7,200 records |
| Maximum records per QA batch | 256 |
| Maximum serialized bytes per batch | 256 KiB |
| Maximum flush interval | 1 s simulated |
| Lost records, collector duplicates or silent write failures | 0 |

Reserve an exclusive directory per run. The completed set contains four artifacts.

| File | Contents |
|---|---|
| `summary.md` | Profile, versions, commits, seed, outcome, criteria, percentiles, maxima and integrity. |
| `results.json` | Format version, effective configuration, counts, aggregate metrics, completion, verdict and causes. |
| `telemetry.csv` | Monotonic time, tick, valid RTT and jitter, correction, history, interpolation, prediction availability and queue occupancy. |
| `events.csv` | Admission, resume, transitions, drops, keyframe and obstacle repairs, synchronization loss, callbacks and failures. |

1. **Production.** Preserve the buffer, HUD, F4, configurable export and API. Check write and close errors on every applicable path. Never report success on failed output.
2. **Independent capture.** Inject the optional suite collector at actual SDK instrumentation points. Keep normal play independent of disk access and avoid expanding the public API.
3. **Bounded batches.** Flush at the first record, byte or time limit and on finalization, including partial batches. Enforce the ceiling before adding a row. Prevent unbounded growth and silent overwrite.
4. **Distinct populations.** Separate received datagrams, atomically applied snapshots, correlated Pongs, reconciliations and recovery events. Use collector sequences independent of ticks. Preserve genuine network duplicates as separate observations.
5. **Integrity.** Use temporary files with a `.partial` suffix. Check open, write, flush, close, readback and publication. Compare produced, written and reread records per series, including gaps and duplicates. Treat the set as complete only after full validation.
6. **Verdict.** `PASS` requires intact evidence and satisfied criteria. `FAIL` requires intact evidence of a failed criterion. `INVALID` identifies insufficient, interrupted, incomplete or inconsistent evidence. Both latter outcomes block mandatory acceptance and must reach CI. Preserve partial data for diagnosis, including when the verdict itself cannot be written.
7. **Measurement.** Separate simulated time, real processing and capture and write overhead. Compute statistics over the entire series without retaining every row in memory during simulation. Preserve exact `uint64`, distinguish unavailable values from zero under R-03 and sanitize all outputs.
8. **Evidence.** Run the [SDK R-05 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-05-acceptance-matrix) at boundaries, under storage failures and interruption. Recompute published results from reread records and check isolation across seeds.

## Consolidated review R-06 — Reusable QA and acceptance methodology

**Option B.** Fix the measurement rules, integrity checks, minimum evidence and functional guarantees for every applicable scenario. Calibrate the initial G3 limits, coverage floors, recovery targets and resource budgets against the SDK reference workload. Stress correction and coverage, host performance and real UDP timing are diagnostic. G1, bounded recovery and actual UDP integration remain mandatory.

**Measurement protocol**

1. **Correction.** Take one sample per new eligible atomic snapshot at a common simulation instant. Compute `E_world = hypot(x_pred − x_reconciled, y_pred − y_reconciled)` after D4 reconciliation for the applicable R-07 mode, before smoothing or visual clamping. Prelabel forced motion separately. Never exclude a sample because of its size.
2. **Statistics.** Sort ascending and use one-based nearest rank `X[ceil(p × N)]` without intermediate rounding. Publish P50, P95, P99, maximum, sample counts and exclusions by cause. Judge correction, coverage and unwarranted snaps per run. Enforce every applicable functional invariant, RTT tolerance and repair deadline individually. Never average percentiles or mask a failed seed.
3. **Window.** Start movement at the first usable state. Include 5 s of warm-up in each duration below. Exclude only that period from movement quality statistics. Collect evidence and check correctness and capacity from the start. Time admission and reconnect from invocation. Insufficient required evidence yields `INVALID`. Preserve any demonstrated failure.
4. **Coverage.** Divide simulated time actively predicting within eligible periods by independently scheduled eligible time and multiply by 100. Only independently established exclusions may shrink the denominator. Count unexpected stalls, saturation, missing state and recovery gaps as unavailable. Report durations and reasons. Require at least 99%, 98%, 95% and 90% on LAN, light, nominal and adverse reference runs respectively. A required empty denominator is invalid. Explicitly prediction-free scenarios report unavailable.
5. **Recovery.** Record `t_fault`, `t_detected`, first `t_request` when applicable, `t_link_restored` and `t_recovered` or failure. Report detection and first-request delays from the fault, total outage and recovery since restored delivery. For an isolated drop restoration coincides with the drop. Pool only independent episodes of the same repair type, scenario, network profile and configuration within one suite. Retain individual runs. Require usable atomic state or complete expected geometry. Apply G4 P95 to full and extended suites. Restoration cannot restart the 5 s or six-send budget per repair.
6. **Network.** Apply G2 explicit reordering in addition to jitter. Version injected and observed schedules by direction, including delay, order, loss, duplicates and bursts. Replay identical traces across runtimes independently of local random generators. Check every valid simulated Pong within 1 ms against independent send, delivery and processing timestamps, deducting `server_hold_us` once. Require valid correlation even over real UDP.
7. **Configurations.** Cross Lua 5.1 and LuaJIT with `.proto` and `.pb` for smoke and full. Extended requires at least Lua 5.1 with `.proto` and LuaJIT with `.pb` for calibration and release. Add remaining combinations affected by runtime or loader changes. Run real UDP separately with the extracted SDK and published v0.7.1 in single-room and RoomManager modes.
8. **Capacity.** Share the following limits fairly across both sockets per SDK instance. Preserve D3 and D4 caps. Under fragmentation, obstacle bursts, saturation and pauses, measure Lua heap, update time, occupancy, added delay, heartbeat and watchdog progress. Count internal drops independently of injected loss.

| Suite | Measured time after warm-up | Nominal ticks at 30 Hz | Minimum ordinary samples per run | Minimum episodes per repair type and applicable profile/configuration | Main runs / simulated time |
|---|---:|---:|---:|---|---|
| Smoke | 25 s | 750 | 300 | 3 (diagnostic P95) | 60 / 30 min |
| Full | 115 s | 3,450 | 1,000 | 100 | 400 / 13 h 20 min |
| Extended | 295 s | 8,850 | 3,000 | 250 | 500 / 41 h 40 min minimum |

| Initial D3.7 budget | Datagrams | Payload |
|---|---:|---:|
| Receive per update | 256 | 512 KiB |
| Simulated inbound queue | 1,024 | 2 MiB |
| Simulated outbound queue | 256 | 512 KiB |

**Generalization rules**

| Rule | Boundary |
|---|---|
| GEN1 | Ship a standalone SDK reference scenario with directional movement, turns, stops and static obstacles at 30 Hz and 3 world units per tick. |
| GEN2 | Configure tick rate, speed, scale, duration, motion, faults and quality thresholds per scenario. |
| GEN3 | Keep absolute error. Where meaningful, also report `E_ticks = E_world / v_ref` and `E_ms = 1000 × E_ticks / tick_rate` using positive scenario reference speed in world units per tick. Never use instantaneous speed. Otherwise mark both unavailable. |
| GEN4 | Preserve SDK invariants across games. Each game calibrates its own empirical tolerances. |
| GEN5 | Determine eligibility from the scenario or an independent callback. Avoid coupling the evaluator to properties such as `stunned_until`. |
| GEN6 | Separate runner, simulator, collector and evaluator from scenario scripts. QA configuration requires no new gameplay API. |
| GEN7 | Prove reuse with a second generic scenario varying rate, scale and movement behavior on the same infrastructure. |
| GEN8 | Keep dependencies one-way. Arena consumes the SDK in Block 3. SDK acceptance requires no Arena checkout, maps, assets or scripts. |

Version and approve the method, scenarios, seeds, schedules, budgets and thresholds before blind acceptance. Keep calibration and acceptance seeds disjoint. Preserve failed trials and justify and approve changes before a fresh evaluation. An independent evaluator must reproduce metrics and verdicts from the four R-05 artifacts. Apply the [SDK R-06 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-06-acceptance-matrix).

## Consolidated review R-07 — Custom prediction and ACK replay

**Option B, variant B.2.** Extend the prediction contract in [ADR 0001](0001-client-side-prediction-and-snapshot-interpolation.md) with a separate optional public model. The SDK owns sequencing, ACKs, history, eligibility, binding and smoothing. Games may supply physics and simulation-specific data. Local input replay requires no change to server v0.7.1, the wire protocol or `.loci` replays.

| Mode | Normal update | Reconciliation in `SCOPED_ID` and `SCOPED_NAME` |
|---|---|---|
| Default | SDK kinematics | Replay eligible intervals with the same model. |
| `set_prediction_handler(fn)` | Existing callback on the local entity | Apply ADR-0001 positional correction. Never replay the callback or substitute default physics. |
| `set_prediction_model(model)` | Custom model on isolated state | Replay with the same model and each interval's preserved context. |
| Prediction disabled | Server-based presentation | No integration or replay of local inputs. |

Prediction mode is independent of the transport profile. Scoped profiles retain D4 ACK validation, retirement and history limits even with the old handler. In `LEGACY_UNSCOPED`, preserve R-03 positional correction in all modes without ACK-dependent history. Only the active mode may integrate an interval. Apply RF-01 to selection, replacement and fault isolation.

1. **Compatibility.** Preserve `loci.set_prediction_handler(fn)`, the `fn(entity, dx, dy, dt)` call, its normal update ordering and restoration of the default with `nil`. Document each mode's guarantees. Arena migration to the new API belongs to Block 3.
2. **Simulation.** The `loci.set_prediction_model(model)` contract separates `capture_context` from `simulate(state, input, dt, context)`, which returns a new kinematic state. Use the same function live and during replay. Equal inputs must yield equal results without networking, events, audiovisual effects, current clock reads, uncontrolled randomness, mutable global reads or external mutations.
3. **Context.** Capture actual `dt`, direction or destination, speed, restrictions, physics parameters and geometry as applicable once per simulated interval. Isolate data from later mutation. Versioned references require access to the original version. Avoid whole-world copies and live world queries during replay.
4. **Ownership.** Preserve death, paralysis, stun, dash and speed conventions in the default and compatibility paths. Let the model define restrictions, immediate velocity and collision policy. Respect the same movement eligibility for retries. The SDK always enforces readiness, scope, generation, synchronization, horizon and history integrity.
5. **Single integration.** Start from committed authoritative state and reconstruct only eligible later D4 intervals in order, once per reconciliation. Retire consumed movements even on Lua refusal. Keepalives, retries and redundant stops add no time. Assign one owner to each collision resolution. Smooth only residual error after reconstruction.
6. **Degradation.** If required context is missing, discard the incomplete reconstruction, record the cause, suspend affected prediction and present authoritative state while preserving the session. Apply D4.7 to the gap. Require applicable state, a covering ACK and an intact later history before resuming. A keyframe alone is insufficient.
7. **Resources.** Preserve 256 pending movements per binding, maximum age of 2 s and a 500 ms prediction horizon. Also bound interval count, memory retained by contexts and replay work. One sustained movement can generate many intervals. Apply the independent R-08 ceilings and distinguish data loss from temporary work exhaustion. Calibrate under R-06 before acceptance.
8. **Evidence.** Run the [SDK R-07 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-07-acceptance-matrix) on both runtimes with both descriptors. Use the second R-06 generic scenario with acceleration and deceleration. Distinguish mode, coverage, cost and causes of unavailability in the evidence.

## Consolidated review R-08 — History limits and replay cost

**Option B.** Preserve the game's local update rate and bound retained data and work per update separately. Apply the following ceilings to replay enabled under R-07. These are starting values for R-06 calibration. D4 still limits each binding to 256 pending movements, 2 s retention and a 500 ms prediction horizon.

| Resource | Initial inclusive ceiling | Scope |
|---|---:|---|
| Retained intervals | 512 | Per binding |
| Data in one context | 4 KiB | Per context |
| Historical context data | 256 KiB | Per binding |
| Replay integrations | 1,024 | Per `loci.update(dt)` call across all reconstructions |

At 240 updates/s, 2 s of continuous simulation produce 480 intervals. With 512 occupied intervals, the aggregate budget allows an average of 512 bytes per interval with its own context. The update ceiling accommodates two 512-step reconstructions. These calculations explain the starting values. Actual cost depends on the model, retained references and runtime.

1. **Independent limits.** Account separately for movements, age, intervals, individual and aggregate bytes and replay work. Reserve capacity before crossing a ceiling. Charge steps already executed even in abandoned reconstructions. Neither a new snapshot nor an RF-01 generation change within one update can refresh the budget.
2. **Granularity.** Preserve each interval's order and effective `dt`. Avoid automatic aggregation and mandatory fixed steps in the MVP. Even at constant direction, integrating acceleration in two steps can produce a different position from one step of equal total duration.
3. **Accountable context.** Accept only isolated data of verifiable size. Reject live entities, world copies, mutable references, functions, closures, cycles and structures with unverifiable cost. For versioned immutable resources, track retention, cost and release through the last reference. Measure Lua heap separately from accounted data.
4. **Distinct causes.** Losing a required interval creates a gap under D4.7 and R-07.6. Reject and diagnose invalid or excessive contexts. If only computation runs out, present authoritative state and preserve intact history. Allow another attempt on the next eligible update without requiring artificial ACK advancement. Missing required data remains subject to gap recovery.
5. **Atomic publication.** Reconstruct on isolated state. Publish only the complete result or applicable authoritative state. Discard partial results. Smooth only the residual error specified by R-07. Local budget exhaustion cannot invalidate an accepted authoritative snapshot or its ACK.
6. **Progress.** Preserve heartbeat, snapshot ACKs, watchdog, keyframe and obstacle repairs and fair service to the candidate connection. Respect D3 and R-01 deadlines and R-06.7 budgets. Local degradation alone cannot change the session or trigger reconnect callbacks.
7. **Measurement.** Across the four R-05 artifacts record peak movements, intervals and retained bytes, maximum age, steps per update, reconciliation time, exhaustion counts by resource and fallback duration by cause. Preserve peaks even when occupancy drops before the update ends. Include unavailability in R-06 coverage. Retrying the same snapshot cannot create an additional correction sample. A call ceiling cannot guarantee a CPU time limit.
8. **Calibration.** Run the [SDK R-08 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-r-08-acceptance-matrix) at 30, 60, 120, 144 and 240 Hz and variable rates. Check below, at and above each boundary, recovery and resource release. Approve and freeze the limits under R-06 before blind acceptance.

## Final review RF-01 — Prediction model lifecycle

**Option B, variant B.2 and policy B.** Allow model changes during play. The SDK isolates incompatible generations, preserves network history and presents authoritative state when local reconstruction becomes unsafe. Frequent behavior changes such as switching between walking and driving can use one stable model with the mode recorded in each interval's context.

1. **Private generation.** Tag each replayable interval with the local prediction generation, independent of operation generation and `session_epoch`. Advance it for effective configuration changes, including disabling or re-enabling `prediction_enabled`. Direction, speed or behavior changes represented in context preserve the generation. Never publish stale work.
2. **Exclusive selection.** `set_prediction_handler(fn)` selects the legacy handler and `set_prediction_model(model)` selects the replayable model. `nil` restores the default selection. While prediction is disabled no selection integrates inputs. Validate before replacement and capture function references independently of later mutations to the caller's table. Repeating an equivalent healthy configuration is idempotent. Reject invalid registration while preserving the previous selection.
3. **Network continuity.** Release incompatible contexts and preserve sent movements, allocator, ACKs and gaps for the binding. Local replacement preserves identity, credentials, snapshot baseline, watchdog and send rules. It cannot start recovery of the connection or emit session events. Preserve legacy handler positional correction.
4. **Sequence-based recovery.** In scoped profiles retain the highest still-pending sequence whose reconstruction was compromised under D4.7, including across successive changes. Record eligible later history without publishing incompatible prediction. Replay requires applicable authoritative state, a covering ACK, an intact suffix, a healthy model and normal eligibility. With a safe anchor and no gap, require no artificial ACK advance. In `LEGACY_UNSCOPED`, use a new applicable authoritative state when a fresh anchor is needed, without waiting for a movement ACK.
5. **Fault isolation.** Protect `capture_context` and `simulate` with `pcall` and validate outputs before publication. An exception or invalid kinematic state isolates the faulty generation, stops automatic calls and requires explicit valid registration for reactivation, even with the same functions. Revalidate continuity before prediction. Invalid or oversized context, unavailable geometry and exhausted work follow R-07 and R-08. Preserve the legacy contract without promising rollback of external effects.
6. **Atomic transition.** Apply changes at a safe boundary. After calling consumer code and before publication, recheck configuration, generation, binding and authority. Discard partial or stale results without duplicate collisions or restoration of an earlier session. Release unused references and preserve the ceiling of 1,024 integrations within the same update.
7. **Observability.** Record generation, mode, transition reasons and counts, highest affected sequence, capture and simulation failures, isolation, time on authoritative state and recoveries. Use bounded sanitized SDK diagnostics and all four R-05 artifacts. Omit raw contexts and credentials. Preserve R-04 connection codes.
8. **Evidence.** Run the 18 cases in the [RF-01 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-rf-01-acceptance-matrix) with the R-06 generic scenarios, covering profiles, failures, reentry and concurrent network and prediction pressure. Verify publication, calls, ACKs, resource usage, coverage and release per binding.

## Final review RF-02 — Simultaneous deadline precedence

**Option B, variant B.2 and policy B.** Resolve by absolute deadline and scope with strict validity `now < deadline`. Apply the table only to exact ties competing for the same transition on the same binding. Admission has its own deadline. Preserve D3 durations and R-04 categories.

| Priority | Deadline | Effect when selected |
|---|---|---|
| 1 | Transport watchdog | Before first `READY`, fail with `transport_timeout`. On a previously playable binding, emit `on_connection_lost` and evaluate permitted recovery. |
| 2 | World synchronization | Retire the binding with `sync_timeout`. |
| 3 | Obstacle repair | Retire the binding with `obstacle_sync_failed`. |
| 4 | Keyframe repair | Apply D3.5 and R-01 without extending synchronization or creating another terminal code. |
| 5 | Fragment assembly | Discard the incomplete assembly and evaluate applicable repair. |

1. **Common clock.** Use one injectable monotonic source and consistent representation for all deadlines. Compare without intermediate rounding. Distinguish scheduled delivery from actual SDK processing.
2. **Chronology.** Evaluate the earliest expired and still applicable absolute deadline first, even after a pause. Deadlines observed in one update can have expired at different instants. Revalidate remaining work after each transition. Avoid bursts of overdue sends.
3. **Local tie-break.** Apply the precedence above only for equal instants. Record competing causes and issue one notification for the transition where applicable. If the action is internal and the binding survives, process other events that remain applicable.
4. **Independent operations.** On an exact tie between session A and explicit attempt B, consider B pending when deciding recovery for A. Resolve A then B. Simultaneous expiry of B cannot retroactively enable automatic recovery of A. If B remains valid and borrows A's socket, preserve or transfer ownership before cleanup, with one close by the final owner.
5. **Strict boundary.** From expiry onward, process the expiration before any late effect on the affected scope. Prevent retry at expiry, confirmation of an expired attempt, revival by late heartbeat and completion of an expired assembly. Use processing time even for queued datagrams.
6. **Publication and reentry.** Commit simultaneous independent transitions, getters, timers and resources before callbacks. Notify A before B when both remain eligible. After each callback, including errors, recheck generation, ownership and eligibility of remaining events. Respect RF-01 configuration changes.
7. **Diagnostics.** Record type, start, absolute deadline, processing instant and lateness, coincident causes, selected cause, transition and callback delivered or suppressed per scope. Preserve sanitized R-05 evidence and allow independent R-06 reconstruction of ordering.
8. **Evidence.** Run the 16 cases in the [RF-02 matrix](../../specs/phase7-block2-sdk-wan-plan.md#sdk-review-rf-02-acceptance-matrix) with a controlled clock. Verify actual packets, public state, callback context and order, socket ownership and progress under load.

## Session and synchronization model

### 1. Separate the attempt, confirmed session and available player

Keep the signatures of `connect`, `resume`, `get_my_entity` and `on_reconnected`. Capture operation purpose, destination, room, original credential and any known binding before clearing state. Track a replacement attempt independently from an active session. Failure of the attempt alone preserves A's local context, subject to its own watchdog and remote validity.

| Per-connection state | Allowed traffic | Local player view |
|---|---|---|
| `DISCONNECTED` | No automatic sends | Unavailable |
| `JOIN_PENDING` | Join and bounded retries for the current operation | Unavailable on the new connection |
| `AWAITING_STATE` | Heartbeat, ACK and state recovery, no join retries | Private ID, `get_my_entity() == nil` |
| `READY` | Control and gameplay | Confirmed, up-to-date `PLAYER` |

A valid success stops join retries and atomically commits the server, profile, opaque token and available room, epoch and ID fields. For name profiles resolve ownership on complete state under R-03. Enter `READY` after applying a complete state containing that `PLAYER` and completing R-02 sequence initialization when required. Publish the entity before predicting, reconciling or notifying the game. If the player disappears, suspend gameplay including movement retransmissions and return to `AWAITING_STATE` with the binding intact. Restoring the player alone cannot rearm a callback. An omitted delta name does not imply despawn.

### 2. Validate before mutating state

- Give each send a distinct sequence tied to its connection and destination. Check origin, type and matching inner and outer response sequence, room and epoch. Only the current attempt can consume success or unbound rejection. Discard stale, contradictory and consumed replies without affecting timers, credentials, RTT or callbacks.
- For modern confirmation require positive room and epoch and a nonempty token. Strict mode also requires a positive ID. An explicit room must match. Resolve alias 0 once and use the resolved room for recovery. Never infer identity from token contents, names, ACKs or allocation order.
- An unbound `rejected:` response has room and epoch 0/0, zero ID and an empty token even for an explicitly requested room. End only the matching attempt. Bound errors and rejections require the current session, zero ID and an empty token. A coincident tick cannot end a different attempt. Distinguish silence from rejection. Never infer the reason for a timeout or branch on free-form reason text.
- Select compatibility before sending. In strict mode report a correlated legacy success without identity as incompatible. Lua treats zero as truthy. Check missing and zero IDs explicitly. Only explicit legacy mode may use a unique exact player name in a complete state within the older server's limits. No matches keep the bounded wait active, multiple matches signal ambiguity. Positive identity always wins. Never treat mismatched modern scope as legacy.

### 3. Recover without carrying unrelated state forward

| Event | Handling |
|---|---|
| Active same-address rejoin | Preserve ID, epoch, movement sequence and stale-tick guard. Reset delta reference and discard partial assemblies. |
| Grace resume or address change | Retain avatar and credential on continuity. Start a new epoch and reset ACKs, input history and assemblies. |
| Fresh admission or recycled room | Discard old state including delayed queues and prediction. A repeated numeric ID cannot establish continuity. |

Purpose survives retries. The following counts apply exclusively to `on_reconnected`. `INITIAL`, including `resume` without an available token, fires zero callbacks even if a retry returns `resumed` after a lost first reply. `EXPLICIT_RESUME` includes token-bearing `connect` and fires once only on confirmed continuity with the requested token, destination, room and any known ID. Replacement admission fires zero times. `AUTO_RECONNECT` requires a previously usable connection and fires once upon restored playability, including accepted fresh admission. For any eligible operation consume the event before calling game code, after updating properties. Test duplication, callback errors and reentry.

### 4. Apply the world atomically

- Discard snapshots and fragments for the pending connection before confirmation. Then filter room and epoch and reject stale or repeated ticks before touching the game view. Distinguish first tick zero from delayed zero. Track last applied tick separately from the ACK baseline.
- With deltas, assemble at most two concurrent ticks, each with up to 64 fragments and 72,192 logical bytes in datagrams of at most 1,200 bytes. Check scope, tick, ACK, count, indices and duplicate content before publishing. Partial state never advances ACK or emits events.
- Snapshots list active entities. Merge omitted names, properties and globals from a usable same-session baseline for deltas. A keyframe replaces dynamic state. Without a usable baseline, discard the delta and issue bounded `request_keyframe` retries. ACK zero alone preserves an established server baseline.
- With versioned obstacles retain the last complete geometry until the next version completes. Compare versions using modular 32-bit arithmetic, recover missing chunks and honor explicit clears. Compact snapshots normally omit geometry.

### 5. Separate timers and acknowledgments

Start heartbeat and watchdog on session confirmation. Only valid current-session traffic refreshes activity. With deltas report the highest applied tick of the current baseline every 150–200 ms even when idle. Maintain an independent synchronization deadline in `AWAITING_STATE`. Pongs cannot renew it. End exhausted attempts and prevent unbounded loops.

On scoped profiles use the applied state's `ack_movement_sequence_id` to retire consumed inputs, including movements rejected by Lua. Follow R-07 to choose positional correction or replay of eligible later inputs from authoritative state. Apply ADR-0001 smoothing to the residual error. Measure transport RTT only from correlated Pongs, subtract `server_hold_us` and report `client_rtt_us` on the next ping. Keep admission latency, loss and jitter distinct. Never log invites or tokens.

## Alternatives and consequences

First-match name ownership fails for namesakes. Using only `my_entity_id` to drive connection state conflates delayed world delivery with session loss. Separating these concerns needs private state and explicit memory and time limits. It keeps sessions alive during recovery while exposing complete states to the game. All five decisions are individually approved. This ADR and the [plan](../../specs/phase7-block2-sdk-wan-plan.md#review-boundary) remain under consolidated review. This draft does not authorize implementation.
