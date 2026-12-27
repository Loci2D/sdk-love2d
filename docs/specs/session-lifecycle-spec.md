# Session lifecycle and synchronization

**Proposed for Phase 7, Block 2 · Formal approval pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0004](../adr/en/0004-public-api-authoritative-identity-and-compatibility.md) · [ADR 0005](../adr/en/0005-two-stage-session-replacement-and-transport-ownership.md) · [ADR 0006](../adr/en/0006-session-state-machine-synchronization-and-notifications.md) · [ADR 0007](../adr/en/0007-exact-identifiers-movement-reconciliation-and-prediction-model.md) · [ADR 0009](../adr/en/0009-client-determinism-boundary-and-reproducibility.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this contract for admission, identity, transport ownership, state replication, exact identifiers and failure handling. It also defines which committed state can authorize local control. The prediction specification owns movement replay. The validation specification owns network profiles, measurement and calibration.

For [WAN-01](wan-validation-spec.md#evidence-authority-matrix), use controlled time, peer evidence and an independent consumer observer to reconstruct session ownership, SL-01 activity, RF-02 deadlines, suspension, restoration and expected callback order. Distinguish a proven omission at a healthy consumer from missing observer data.

Under [WAN-02](wan-validation-spec.md#transmission-boundary), retire unsent work by owner while preserving the original route of accepted datagrams. Validate late traffic against current scope. Keep D3.7 limits separate from the external link. Exercise [outage and application pause](wan-validation-spec.md#impairment-semantics) separately, with RF-02 precedence at processing time and real UDP checks for source-sensitive transitions.

For [WAN-03](wan-validation-spec.md#independent-populations), correlate scheduled replication opportunities with new atomic commits by scope and authoritative identity. Preserve evidence of fragments, stale ticks, missing commits and duplicates separately. An SLC-02 suspension can leave replication active. Record its cause and duration without shrinking independently expected gameplay time.

Under [WAN-05](wan-validation-spec.md#validation-stages-and-promotion-matrix), bind session and K1–K8 evidence to the candidate package, observed runtime, descriptor, native library and server identity. Isolate module caches, sockets and clocks across workers. Verify actual wire exchanges in clean processes. A skipped test or silent loader fallback cannot prove the requested combination.

[State machine](#session-and-synchronization-model) · [D1](#d1-public-api) · [D2](#d2-transport-ownership) · [D3](#d3-deadlines-and-capacity) · [SL-04](#sl-04-automatic-reconnect-window) · [SL-01](#sl-01-transport-activity) · [D4.1–3](#d4-exact-identifiers) · [R-01](#r-01-world-progress) · [SL-02](#sl-02-input-revision) · [R-02](#r-02-movement-sequence-initialization) · [SL-03](#sl-03-persistent-movement-ack-contradictions) · [SLC-01](#slc-01-exceptional-rebind-precedence) · [SLC-02](#slc-02-gameplay-availability) · [R-03](#r-03-compatibility-profiles) · [SL-05](#sl-05-movement-ack-normalization) · [R-04](#r-04-notifications-and-failures) · [SLC-03](#slc-03-exceptional-recovery-notifications) · [RF-02](#rf-02-deadline-precedence)

Requirement and matrix identifiers belong to the SDK review. Server review numbers are local to the linked server documents. Acceptance cases describe work to verify during implementation.

## Session and synchronization model

Each connection has its own state. A pending B can coexist with a playable A. The diagram follows one connection and shows the normal path and recovery. Explicit disconnect or terminal failure retires the affected scope under D2 and R-04.

```mermaid
stateDiagram-v2
    [*] --> DISCONNECTED
    DISCONNECTED --> JOIN_PENDING: connect or resume
    JOIN_PENDING --> AWAITING_STATE: validated success
    JOIN_PENDING --> DISCONNECTED: rejected or expired
    AWAITING_STATE --> READY: player committed and sequence ready
    READY --> AWAITING_STATE: player missing or world stalled
    READY --> JOIN_PENDING: eligible recovery after loss
    AWAITING_STATE --> JOIN_PENDING: eligible loss after prior readiness
    AWAITING_STATE --> DISCONNECTED: terminal failure
    READY --> DISCONNECTED: loss without recovery
```

### 1. Separate the attempt, confirmed session and available player

Keep the signatures of `connect`, `resume`, `get_my_entity` and `on_reconnected`. Capture operation purpose, destination, room, original credential and any known binding before clearing state. Track a replacement attempt independently from an active session. Failure of the attempt alone preserves A's local context, subject to its own watchdog and remote validity.

The table describes normal operation. [SLC-02](#slc-02-gameplay-availability) restricts the `READY` row during a confirmed sequence incident. The connection may still replicate the world while the player and input revision are unavailable to gameplay.

| Per-connection state | Allowed traffic | Local player view |
|---|---|---|
| `DISCONNECTED` | No automatic sends | Unavailable |
| `JOIN_PENDING` | Join and bounded retries for the current operation | Unavailable on the new connection |
| `AWAITING_STATE` | Heartbeat, ACK and state recovery, no join retries | Private ID, `get_my_entity() == nil` |
| `READY` | Control and gameplay | Confirmed, up-to-date `PLAYER` |

A valid success stops join retries and atomically commits the server, profile, opaque token and available room, epoch and ID fields. For name profiles resolve ownership on complete state under R-03. Enter `READY` after applying a complete state containing that `PLAYER` and completing R-02 sequence initialization when required. Require public gameplay eligibility before publishing local control, predicting, reconciling or notifying the game of restored playability. If the player disappears, suspend gameplay including movement retransmissions and return to `AWAITING_STATE` with the binding intact. Restoring the player alone cannot rearm a callback. An omitted delta name does not imply despawn.

### 2. Validate before mutating state

- Give each send a distinct sequence tied to its connection and destination. Check origin, type and matching inner and outer response sequence, room and epoch. Only the current attempt can consume success or unbound rejection. Discard stale, contradictory and consumed replies without affecting timers, credentials, RTT or callbacks.
- For modern confirmation require positive room and epoch and a nonempty token. Strict mode also requires a positive ID. An explicit room must match. Resolve alias 0 once and use the resolved room for recovery. After confirmation on a scoped profile, every outbound `GamePacket` for that binding (heartbeats/`PingIntent`, movement, actions, keyframe or obstacle repair requests, and `DisconnectIntent`) must carry the resolved `room_id` and confirmed `session_epoch` rather than alias `0` or epoch `0`. Never infer identity from token contents, names, ACKs or allocation order.
- An unbound `rejected:` response has room and epoch 0/0, zero ID and an empty token even for an explicitly requested room. End only the matching attempt. Bound errors and rejections require the current session, zero ID and an empty token. A coincident tick cannot end a different attempt. Distinguish silence from rejection. Never infer the reason for a timeout or branch on free-form reason text.
- Select compatibility before sending. In strict mode report a correlated legacy success without identity as incompatible. Lua treats zero as truthy. Check missing and zero IDs explicitly. Only explicit legacy mode may use a unique exact player name in a complete state within the older server's limits. No matches keep the bounded wait active, multiple matches signal ambiguity. Positive identity always wins. Never treat mismatched modern scope as legacy.

### 3. Recover without carrying unrelated state forward

| Event | Handling |
|---|---|
| Active same-address rejoin | Preserve ID, epoch, movement sequence and stale-tick guard. Reset delta reference and discard partial assemblies. |
| Grace resume or address change | Retain avatar and credential on continuity. Start a new epoch and reset ACKs, input history and assemblies. |
| Fresh admission or recycled room | Discard old state including delayed queues and prediction. A repeated numeric ID cannot establish continuity. |

Purpose survives retries. For `SEQUENCE_RECOVERY` use [SLC-03](#slc-03-exceptional-recovery-notifications). The following ordinary admission counts apply exclusively to `on_reconnected`. `INITIAL`, including `resume` without an available token, fires zero callbacks even if a retry returns `resumed` after a lost first reply. `EXPLICIT_RESUME` includes token-bearing `connect` and fires once only on confirmed continuity with the requested token, destination, room and any known ID. Replacement admission fires zero times. `AUTO_RECONNECT` requires a previously usable connection and fires once upon restored playability, including accepted fresh admission. For any eligible operation consume the event before calling game code, after updating properties. Test duplication, callback errors and reentry.

### 4. Apply the world atomically

- Discard snapshots and fragments for the pending connection before confirmation. Then filter room and epoch and reject stale or repeated ticks before touching the game view. Distinguish first tick zero from delayed zero. Track last applied tick separately from the ACK baseline.
- With deltas, assemble at most two concurrent ticks, each with up to 64 fragments and 72,192 logical bytes in datagrams of at most 1,200 bytes. Check scope, tick, ACK, count, indices and duplicate content before publishing. Partial state never advances ACK or emits events.
- Snapshots list active entities. Merge omitted names, properties and globals from a usable same-session baseline for deltas. A keyframe replaces dynamic state. Without a usable baseline, discard the delta and issue bounded `request_keyframe` retries. ACK zero alone preserves an established server baseline.
- With versioned obstacles retain the last complete geometry until the next version completes. Compare versions using modular 32-bit arithmetic, recover missing chunks and honor explicit clears. Compact snapshots normally omit geometry. An initially empty room staying at obstacle version `0` emits no spontaneous initial chunk and does not by itself trigger obstacle repair.
- Publish position and velocity from the same committed state to the [PR-05 snapshot buffer](prediction-reconciliation-spec.md#state-ownership-and-public-fields). Neither visual smoothing nor local extrapolation can change the authoritative baseline.

### 5. Separate timers and acknowledgments

Start heartbeat and watchdog on session confirmation. Refresh the watchdog only on [new, validated evidence for that binding](#sl-01-transport-activity). An accepted fragment can establish transport activity before the SDK has a world to apply. Only a new atomic snapshot commit advances world progress. Neither clock extends an existing synchronization wait. With deltas report the highest applied tick of the current baseline every 150–200 ms even when idle. Maintain an independent synchronization deadline in `AWAITING_STATE`. Pongs cannot renew it. End exhausted attempts and prevent unbounded loops.

On scoped profiles use the applied state's `ack_movement_sequence_id` to retire consumed inputs, including movements rejected by Lua. Follow R-07 to choose positional correction or replay of eligible later inputs from authoritative state. Apply ADR-0001 smoothing to the residual error. Measure transport RTT only from correlated Pongs, subtract `server_hold_us` and report `client_rtt_us` on the next ping. Keep admission latency, loss and jitter distinct. Never log invites or tokens.

## D1 Public API

Option B and policy 2 preserve both positional signatures. All four entry points share one internal operation. Validate the [modern local descriptor](#sl-05-movement-ack-normalization) before any admission send, including explicit legacy calls. Strict compatibility is the default. Table values are copied before dispatch.

| Entry point | Arguments |
|---|---|
| `connect` | `host, port, player_name, base_path, tick_rate, session_token` |
| `resume` | `host, port, player_name, session_token, base_path, tick_rate` |
| `connect_with` and `resume_with` | One options table with the D1.2 fields below. |

Both options tables accept `host`, `port`, `player_name`, `base_path`, `tick_rate`, `room_id`, `access_token`, `session_token` and `compatibility`. Fresh admission defaults to room alias `0`. Resume a known binding in its resolved room. `compatibility = "strict"` requires positive `ServerResponse.entity_id` and scope. Only an explicit `"legacy"` selection allows name resolution. All reference versions use `SCHEMA_VERSION = 1`.

A successful local start returns `true`. Wait for public player availability to play. Operational `READY` alone cannot override a confirmed sequence suspension. A local failure returns `false` with an optional error code. Read the resolved room from `get_room_id()`. Observe [`get_input_revision()`](#sl-02-input-revision) alongside `get_my_entity()` to detect a break in continuous input even within a single update. Scope persisted credentials to host, port and resolved room even after starting with alias zero. The [R-03 classification](#r-03-compatibility-profiles) and [R-04 callbacks](#r-04-notifications-and-failures) apply to both API forms.

| Requirement | Work to plan and evidence |
|---|---|
| D1.1 · Shared operation | Keep both positional signatures, including their different token positions. Normalize `connect_with(options)` and `resume_with(options)` into the same flow. Preserve the initial, explicit resume and automatic recovery purposes across retries. |
| D1.2 · Captured options | Validate and copy host, port, player name, schema path, tick rate, room, invite, session token and compatibility before dispatch. Verify retries use the captured values. Default fresh connections to room alias 0. |
| D1.3 · Credentials and room | Keep `access_token` and `session_token` distinct and opaque. Retrieve a stored credential only for its original destination. Expose the confirmed room via `get_room_id()`, returning `nil` if unknown. A failed replacement preserves the active session's getters. `get_session_token()` returns the active confirmed binding's opaque token (or the pre-staged token when no active binding exists); `set_session_token(token)` only stages or clears a credential for the next explicit operation (scoped to its target destination) and must never mutate the active binding A or already-captured parameters of a pending attempt B. |
| D1.4 · Local initialization | Preserve the boolean return and allow an optional local error code on failure. A caller can retry a local schema path failure. A pending handshake is already a successful local start. |
| D1.5 · Async failure | Verify `on_connection_failed(code, reason, context)` once per terminal failure using the nine codes and optional trailing context under SDK R-04. Keep gameplay rejection and connection loss distinct. Do not derive policy from reason strings or expose credentials. |
| D1.6 · Policy | All entry points default to `strict`. Select `legacy` explicitly before dispatch. Require a complete state and exactly one matching player for legacy fallback. Prefer positive ID in both modes. No automatic downgrade. |
| D1.7 · Capabilities | Keep capability selection internal. Initially send mask 0 for legacy. Exercise masks 0, 1, 2 and 3 in controlled modern tests. Enable both features for WAN only after recovery works. |
| D1.8 · Migration | Run the matrix below alongside K1–K8. Document old-server opt-in and package validation. Apply the consumer changes in Block 3. |

### Decision 1 acceptance matrix

Test equivalent inputs across positional and table calls where supported. Record actual envelopes, post-call state and callback counts. Run descriptor-sensitive cases in separate processes for each schema path.

| Case | Expected behavior | Coverage |
|---|---|---|
| Positional API with v0.7.1 | Successful admission using default alias and strict identity | K1, K2 |
| Table API with v0.7.1 | Equivalent defaults, plus explicit room and invite support | K1, K4 |
| Strict with v0.7.0 | Correlated success without ID reports incompatibility without adopting credentials | K1, K7 |
| Strict with v0.6.x | Same failure for correlated legacy success. Ignore unrelated traffic. | K4, K7 |
| Explicit legacy with a unique name | One exact player in a complete state can bind if ID is missing. Zero matches continue the bounded wait. | K2, K7 |
| Explicit legacy with namesakes | Two matching players cause ambiguity. Exclude non-player namesakes. | K7 |
| Explicit legacy with positive ID | Use the ID even with duplicate names. Missing target cannot trigger fallback. | K2, K7 |
| Caller mutates options after start | Original destination, credentials and policy persist across retries | K4, K6 |
| Change room at the same endpoint | No implicit transfer of either credential. Repeat for host and port changes. | K5, K6 |
| Resume after alias admission | Persist and target the confirmed room even if the default changes | K3, K5 |
| Rejected replacement | Preserve the original player, credentials, confirmed room, activity and watchdog | K4, K5 |
| Packaged SDK and Arena | Reproduce checkout behavior from the actual bundle. Verify consumer integration in Block 3. | K8 |

**Arena handoff.** The current client retries a second schema path on local initialization failure, enters the game when the player becomes available and can manually resume without supplying a token. Preserve these call patterns. In Block 3 associate saved sessions with host, port and confirmed room together. Never assign the old session's token to a newly selected destination. Treat old records without a known room as unscoped. Keep invites out of session persistence. Surface terminal errors without waiting for the current six-second UI timeout. Align that timeout with decision 3 and audit ID conversions under decision 4. Test an extracted release bundle independently of the sibling checkout selected by the setup script.

## D2 Transport ownership

Options B and B.1 preserve one public SDK instance. A is the active session, B is the pending operation and C is an optional successor to B. The commit point is the first fully validated success of the current attempt. At that instant B owns the public session and enters `AWAITING_STATE`. Readiness requires a subsequent complete matching state and SDK R-02 sequence initialization when applicable. A valid legacy handshake follows decision 1 and defers name resolution to that state.

| Operation | Transport |
|---|---|
| Initial connection | Open a socket for the attempt. |
| Retry of the same attempt | Keep socket and purpose. Use a distinct sequence. |
| Intentional rejoin of the active session | Reuse the healthy socket for that binding. |
| Recovery of that binding after loss | Reuse where viable or perform a controlled rebind when a different socket is needed. |
| Different room, server or port, or independent admission in the same room | Use an exclusive candidate socket. Respect invite and capacity checks while A may still occupy a slot. |

Explicit `disconnect()` invalidates both operations and closes each socket once. Use `DisconnectIntent` only for a confirmed, independent old binding when replacing it. The server can transfer a binding before its response arrives. Local timeout cannot prove rollback.

A and B may both have traffic in flight. This example covers independent admission and the instant at which the public binding changes.

```mermaid
sequenceDiagram
    participant A as Active A
    participant SDK
    participant B as Candidate B
    SDK->>B: Join on exclusive socket
    A->>SDK: Applicable state
    SDK->>A: Eligible ACK and control
    alt B confirms
        B->>SDK: Validated success
        SDK->>SDK: Promote B and hide player
        SDK->>A: Best effort disconnect using old scope
        B->>SDK: Complete applicable state
        SDK->>SDK: Publish when player and sequence are ready
    else B fails before promotion
        SDK->>SDK: Release B and preserve still valid A
    end
```

| Requirement | Implementation boundary and evidence |
|---|---|
| D2.1 · Bounded contexts | Separate active and pending data in [the SDK entry point](../../loci/init.lua). Replace the eager reset and close at connection start. One active binding, one pending attempt, two sockets maximum even during supersession. Count live sockets and closes. |
| D2.2 · Generation | Stamp deferred work with the owning operation and transport. Preserve purpose across retries, issue unique wire sequences, and correlate replies against the latest send. Exercise delayed inbound and outbound work before and after replacement. |
| D2.3 · Socket ownership | Open a fresh socket initially. Reuse it across retries. Borrow a healthy active socket for intentional same-binding rejoin. Recover on the same transport where viable or rebind deliberately. Use an exclusive candidate for independent admission, including another room on the same peer. Only the owner closes a socket. Preserve a surviving borrower under RF-02.4. |
| D2.4 · Active progress | Keep A's public view and eligible traffic alive during B. Route once per socket using scope and sequence. Budget polling fairly and track activity per session. Audit [schema loading](../../loci/network/schema.lua) for shared descriptor state. Check A can still decode after B fails. |
| D2.5 · Commit | Switch the full confirmed context once. Observe getters before, during callbacks and after promotion. Verify tick guard and movement sequence survive same-address rejoin while the baseline resets. Clear obsolete input, prediction, baseline and assembly state on a changed binding. |
| D2.6 · Retirement | Capture A's old scope for a single best-effort disconnect only on independent replacement. Do not wait for a reply. No disconnect for the resumed binding, transferred binding or unconfirmed attempt. Close obsolete owned sockets once. |
| D2.7 · Reentry | Explicit operations take precedence over automatic recovery. Recheck ownership after callbacks even if a socket is reused. Explicit disconnect retires timers, delayed packets and both contexts. |
| D2.8 · Verification | Run the matrix below with controlled time and delivery. Record actual sends, callback order, closes, active scope, watchdog and high-water marks without secrets. Repeat source-address-sensitive cases against the published server. |

### Decision 2 acceptance matrix

| Case | Expected observation | Coverage |
|---|---|---|
| A active, B full | Reject only B. A still accepts state and sends eligible movement. | K4, K8 |
| A active, invalid invite for B | One failure for B. Preserve A's room, identity and token. | K4, K6 |
| Unreachable independent server B | B times out. A continues on its own activity clock. | K4, K5 |
| Candidate socket creation fails | Local failure, A's socket remains open. | K4 |
| Candidate schema fails validation | A's descriptor, parser, socket and public view remain usable. | K1, K7 |
| Independent B confirms while A is active | Switch once. Send cleanup scoped to A, close its socket, never expose A's player under B. | K3, K5 |
| First snapshot of confirmed B is lost | B stays in `AWAITING_STATE` with control traffic. No extra join or automatic rollback. | K2, K8 |
| C supersedes pending B | Ignore late B responses and delayed sends. Release B's exclusive resources without closing a borrowed socket. | K4, K5 |
| Active same-address rejoin | Same epoch and movement sequence, reset baseline, no cleanup disconnect. | K3, K5, K8 |
| Rebind succeeds remotely but reply is lost | Replay response loss over UDP. Retry on the candidate within budget. Never infer remote rollback, disconnect the transferred session or repeat the callback. | K3, K5, K8 |
| A times out while B is pending | B cannot keep A alive. A's failure cannot supersede explicit B. | K4, K5 |
| Failure callback starts C | B's returning stack cannot mutate C or close its socket. | K3, K4 |
| Explicit disconnect during B | Invalidate both operations. No late callbacks, leaked sockets or speculative disconnects. | K5 |
| Both transports continuously readable | Bound work per update and demonstrate progress for both, including timers and ACKs. | K5, K8 |

A local timeout retains only the state that is still valid under A's own lifecycle. The [server's rebind and same-address paths](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1275-L1390) can change remote state before the SDK sees a response. A lost reply requires bounded recovery. An independent admission can legitimately fail if A still occupies the last slot.

## D3 Deadlines and capacity

Option B extends ADR 0002 for B2-03. The tables below define the initial MVP settings. Keep the [server handoff](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#r-03) as the behavioral contract. Decision 5 defines calibration and acceptance thresholds. Record any proposed changes against measured traces.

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

| Initial D3.7 budget | Datagrams | Payload |
|---|---:|---:|
| Receive per update | 256 | 512 KiB |
| Simulated inbound queue | 1,024 | 2 MiB |
| Simulated outbound queue | 256 | 512 KiB |

Keep the D3 and D4 ceilings of two sockets, two assembling ticks, 256 pending movements and 32 outstanding Pings. Test count and byte limits independently. The R-05 collector has separate budgets.

For the D3.2 automatic budget see the [SL-04 timing example](#sl-04-automatic-reconnect-window). For D3.3 use the [SL-01 eligibility matrix](#watchdog-eligibility) for every payload. Use [RF-02](#rf-02-deadline-precedence) to resolve expirations and [R-06](wan-validation-spec.md#r-06-measurement-protocol) for calibration. Heartbeat without deltas keeps the legacy cadence.

For [WAN-04](wan-validation-spec.md#episode-clocks-and-completion), distinguish the contractual start of each repair budget from detection, local attempts and the first effective request. A restored link cannot restart the budget. Check RF-02 before accepting late completion. Keep natural recovery, automatic reconnect and exceptional rebind outside explicit repair percentiles.

Apply [WANC-02 precedence](wan-validation-spec.md#precedence-and-dependencies) to each obligation. A healthy observer proving a missed mandatory request establishes a functional failure. Link the unavailable request delay to that cause. Lost evidence instead compromises integrity. Verify incident limits per episode, session identity and callbacks per run, and aggregate repair latency only in the authorized population.

For [WANC-03](wan-validation-spec.md#functional-configurations), bind each session trace to the planned runtime, descriptor and mask. Verify the actual modules and negotiated behavior in every attempt. Keep logical QA identities separate from room, epoch, entity and request correlation. Reconstruct the transitions leading to a selected recovery with sanitized references. Never copy credentials into the manifest or evidence.

Apply [WANC-04 sufficiency checks](wan-validation-spec.md#sufficiency-and-qualification) before reinterpreting transitions. Verify actual sends, exact scope, event order, deadline ties and independent consumer observations. A healthy observer proving a missing callback establishes a functional failure. A collector that missed a suspension before assigning ordinals invalidates the affected proof even with a continuous series. Requalify capture and repeat dependent executions.

[WANC-05 acceptance resumption](wan-validation-spec.md#frozen-resumption-plan) concerns the QA runner. Keep in-game reconnects, pauses and rebinds inside the original session timeline with their accumulated deadlines. Restart an interrupted test run with a clean fixture and replay the prescribed admission and transitions. Preserve proven timeout and callback violations. A worker exit alone cannot establish an external interruption.

A missing baseline triggers `request_keyframe = true` only when the corresponding feature is enabled. Share the D3.7 budgets across both sockets per SDK instance. Measure Lua heap separately from payload.

| Requirement | Implementation boundary and evidence |
|---|---|
| D3.1 · Clock | Inject one monotonic time source into scheduling and simulation. Store absolute deadlines per operation, binding or assembly. After a long update gap process expiry before retry. Skip missed sends instead of flushing a backlog. |
| D3.2 · Admission | Initial and explicit resume each allow 4 s and 5 sends. Automatic recovery allows 8 s and 9 sends starting at loss detection. Count the immediate send. Wait 250 ms, 500 ms, then 1 s between sends. Preserve purpose and socket, rotate sequence, stop on success, terminal rejection, supersession or either limit. After the last send accept a valid response until expiry. |
| D3.3 · Transport | Start the 4 s silence watchdog and heartbeat at confirmation. Refresh only on validated current traffic. Target 150 ms with deltas and at most 200 ms between idle ACKs during normal updates, including while waiting for the player. Send zero until an applicable tick is available. Preserve legacy heartbeat at 400 ms, movement keepalive at 100 ms and prediction horizon at 500 ms. Cap outstanding ping correlations at 32. |
| D3.4 · Synchronization | Allow 5 s from entry into `AWAITING_STATE`, including stalls after readiness under SDK review R-01. Suspend gameplay and movement retries. Neither Pongs, fragments, repairs nor repeated missing-player states move the deadline. Report the earliest applicable cause once, using RF-02 for exact ties. Retire failed work without an automatic retry loop. Preserve decision 2 priority and decision 1 failure categories. |
| D3.5 · Keyframes | Expire each assembly 500 ms after its first fragment. Enforce 2 ticks, 64 fragments and 72,192 logical bytes per tick. On unusable baseline request a keyframe immediately, back off with at least 250 ms between requests, stop at 6 sends or 5 s and cancel on recovery. Never use zero ACK as a reset. Reject partial state and preserve the outer synchronization deadline. |
| D3.6 · Obstacles | Independently allow 5 s and 6 sends with at least 250 ms between requests. Recover a lost positive-version push or request missing indices within the datagram budget (absence of an initial push while the room stays at version `0` does not trigger repair). Keep one pending version, at most 256 chunks and 300 KiB of pending payload. Surface exhaustion or overflow, retain complete geometry and discard incomplete work. These are local caps. |
| D3.7 · Fairness | Keep the two-socket ceiling. Bound packets and bytes per update and count and bytes of delayed queues in both directions. Use the initial R-06 budgets and measure both limits during calibration. Retire old generations, preserve progress on both sockets and measure Lua heap usage separately from payload bytes. |
| D3.8 · Integration | Capture outbound counts, elapsed time, peak allocations and terminal callbacks for the cases below. Initial admission plus synchronization allows up to 9 s. In Block 3 replace Arena's 6 s cancellation with `on_connection_failed` and player availability, retaining a defensive 10 s initial UI deadline. Keep automatic recovery separate. |

### Historical geometry ownership

Keep D3.6 pending assembly, committed world geometry and [PRC-03 historical resources](prediction-reconciliation-spec.md#geometry-access-and-lifetime) distinct. The 300 KiB pending payload ceiling cannot authorize retention above the 256 KiB historical aggregate. Historical saturation alone does not fail assembly, retire the binding or start obstacle repair. Continue the independent repair deadline when a network repair is required.

Only complete applicable geometry can supply a capture reference. During repair preserve the last complete world and suspend dependent prediction under R-04.7. Never label stale geometry as the missing version. A complete explicit clear is a valid empty resource. Omission in a compact snapshot cannot establish a clear. Preserve required historical versions across replacements without exposing them as live geometry. Respect modular ordering, proven same-epoch continuity and separate ownership across bindings. Revalidate all applicable gates before resuming. A repair cannot backfill a missed original capture.

At atomic world commit retain the applied tick and applicable obstacle revision for [PRCC-01](prediction-reconciliation-spec.md#prcc-01-temporal-geometry-compatibility), independently of chunk delivery. Resolve resource identity only from complete applicable data. An explicit clear, embedded geometry and an incomplete version require distinct handling. Assembly completion can restore resource availability without advancing world progress or establishing activation time. Recheck the dependent path separately, including when a newer anchor has the same movement ACK. Temporal incompatibility alone cannot start another D3.6 repair, suspend independent movement or change connection state. Preserve SLC-02 and every independent recovery condition.

### Decision 3 acceptance matrix

Use controlled time immediately before, exactly at and immediately after each deadline. Include simultaneous expirations and updates crossing multiple deadlines. Record event order and verify no duplicate notifications, retries at expiry or leaked timers.

| Case | Expected observation | Coverage |
|---|---|---|
| Silent initial or explicit join | Send at 0, 250, 750, 1,750 and 2,750 ms with regular updates. End at 4 s with one `join_timeout`. A retained independent session continues. | K3, K4 |
| Rejection, success or supersession during backoff | Retire retries immediately. A late packet cannot promote an expired attempt. A valid last-send reply before expiry still works. | K3, K4 |
| Previously ready connection loses traffic | Detect silence at 4 s. If eligible, allow at most 9 recovery sends over the following 8 s. Never supersede an explicit attempt or restart an exhausted loop. | K3, K5 |
| Confirmed binding, then total silence | Transport deadline wins at 4 s. No extra join for missing state and no fabricated prior readiness. | K3, K5 |
| Pongs without player, missing player after readiness or incomplete first state | Transport can remain live. Fail synchronization at 5 s unless readiness returns. Verify suspended gameplay, correct callback eligibility and no rollback to A. | K2, K3, K7 |
| Idle ACKs, late Pongs and both sockets busy | Verify maximum ACK gap, applied tick, zero before baseline, independent activity, 32 pending pings maximum and no stale RTT sample. Repeat with legacy heartbeat. | K4, K5, K8 |
| Burst loss, reordering, conflicting or late fragments | Check assembly lifetime and limits at capacity and one over. Repair a lost baseline with bounded requests. A complete keyframe stops requests immediately. | K2, K5 |
| Missing, oversized or superseded geometry | Check both caps independently, including a sparse request list, version wrap and explicit empty geometry. Verify observable failure and no partial publication. | K2, K8 |
| 6.2 s link interruption versus application pause | Keep updates running during link loss. Separately pause updates, advance the clock and resume. Check bounded sends, valid recovery or terminal failure and no catch-up burst. | K3, K5, K8 |
| Delayed queues under sustained load | Check high-water marks, fair polling, timer progress and cleanup across replacement. Capture counts and memory without credentials. | K5, K6, K8 |
| Late confirmation followed by slow state | Exercise the combined 9 s budget in the SDK harness. Track Arena's UI migration separately for Block 3. | K3, K8 |

## SL-04 Automatic reconnect window

This window applies only to ordinary `AUTO_RECONNECT`. The [public classification of an exceptional attempt](#exceptional-notification-matrix) never selects this budget. An automatic attempt can start while the link is still down. D3.2 gives it 8 s after loss detection and at most nine sends. Initial admission and explicit resume keep their own 4 s and five sends. The [Phase 7 rough regression](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-multi-room-and-wan-spec.md#L87) motivates the 6,200 ms example. The method applies to other durations and games.

### Nominal schedule and assumptions

Assume a previously playable session, automatic recovery enabled, no competing operation or earlier failure, and a bidirectional blackout starting with the last eligible activity and world commit at 0 ms. Process updates exactly when due. Assume every scheduled send is dispatched, with no response ending the attempt early. A datagram dropped by the link still counts as a send.

| Elapsed time | Observation |
|---|---|
| 500 ms and 1,000 ms | Suspend gameplay under R-01 and request a keyframe if eligible. Neither action refreshes transport. |
| 4,000 ms | Watchdog wins before the 5,500 ms synchronization deadline. Detect loss, retire old deadlines and send attempt 1 immediately. |
| 4,250, 4,750 and 5,750 ms | Attempts 2–4 are lost during the blackout. |
| 6,200 ms | Delivery resumes. The original recovery deadline remains in force. |
| 6,750, 7,750, 8,750, 9,750 and 10,750 ms | Attempts 5–9 are available if still pending. Each new send replaces the previous correlation. |
| 12,000 ms | Admission expires. A valid response to the final send must be processed strictly before expiry. |

Compute `admission_deadline = t_detected + 8 s` and `remaining_margin = admission_deadline − t_link_restored`. Count scheduled sends at or after restoration and strictly before expiry, stopping at the send cap or any earlier terminal outcome. Here the remaining margin is 5,800 ms. The first opportunity is 550 ms after restoration and the last leaves 1,250 ms for a response. Under the same nine-send cap, 4 s and 6 s windows would leave two and four opportunities respectively. Extending the window beyond 8 s would only increase the wait for the last reply. These are nominal opportunities. Scheduling delays, send failures and residual loss or jitter affect measured outcomes.

Confirmation stops admission retries and starts independent D3 synchronization and transport deadlines. With prompt detection, confirmation just before 12 s and continuing eligible traffic, readiness can take nearly 17 s from last activity (4 + 8 + 5). This is a conditional upper bound for that schedule. Silence, rejection or another applicable expiry can end recovery earlier. The D3.8 initial UI safeguard applies to initial startup.

### Pauses and server continuity

If updates stop at 0 ms and resume at 6,200 ms, the watchdog was due at 4,000 ms. Apply RF-02 before processing queued data. Record 2,200 ms lateness, detect the loss at 6,200 ms and start eligible recovery then. The first send is immediate and admission expires at 14,200 ms. Never replay sends for time before detection. If a pause occurs during an already active attempt, keep its original absolute deadline and skip missed sends.

The server measures inactivity from its own last accepted client activity. Its [v0.7.1 defaults](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/config.rs#L48-L53) are 10 s of inactivity and [30 s of grace](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/config.rs#L7). The operator can change both without negotiating them with the SDK. A 6.2 s outage starting just after server activity normally leaves that session active. For a controlled grace case use, for example, 3 s of inactivity and 30 s of grace, and verify the server actually entered grace before accepting the resume. This is a test fixture only. A changed epoch alone cannot distinguish grace resume from active rebind.

| Requirement | Implementation boundary and evidence |
|---|---|
| SL-04.1 · Existing limits | Keep D3.1–D3.4 unchanged. Exercise a 4 s watchdog, 8 s automatic admission with nine sends maximum and 5 s synchronization. Preserve explicit priority and R-04 eligibility. |
| SL-04.2 · Arithmetic | Reconstruct expiry, remaining margin and send opportunities from detection, restoration, backoff and cap. Check the immediate send, latest correlation and final response window. |
| SL-04.3 · Actual delivery | Separate the nominal schedule, SDK processing, actual dispatch and link delivery. Contrast continuous updates with pauses, skipped retries and strict RF-02 expiry. |
| SL-04.4 · Clock ownership | Keep local budgets independent of operator settings. Record server inactivity, grace configuration and observed remote transitions separately for integration cases. |
| SL-04.5 · Outcomes | Distinguish active same-address rejoin, active rebind, grace resume, fresh admission and terminal failure. Prove continuity with the appropriate scope, identity, epoch and server evidence. |
| SL-04.6 · Independent waits | Start synchronization at confirmed promotion. Stop admission retries. Prove the late-confirmation path and earlier competing outcomes without extending either budget. |
| SL-04.7 · Observability | Capture [the WAN recovery timeline](wan-validation-spec.md#automatic-reconnect-evidence) under R-05 and reconstruct decisions under R-06. Keep unavailable events explicit. |
| SL-04.8 · Runner lifetime | Leave enough time for setup, fault injection, eligible recovery, synchronization and observation. Identify premature harness termination separately from a protocol timeout. Revisit the Arena runner in Block 3. |

### SDK review SL-04 acceptance matrix

Use a generic controlled clock and link. Cases 01–03 use the nominal assumptions above. Hold replies to verify all opportunities, then repeat with success and verify immediate cancellation of later sends. Use live server evidence for cases 05–07. Include callback counts, player availability and input revision where applicable.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · 4,600 ms blackout | First remaining send at 4,750 ms, seven opportunities. Bound retries and restore once on eligible success. | SL-04.1–3, K3 |
| 02 · 5,200 ms blackout | First remaining send at 5,750 ms, six opportunities. No duplicate notification on a delayed reply. | SL-04.2–3, K3 |
| 03 · 6,200 ms blackout | Five opportunities starting at 6,750 ms. Inspect the last reply just before and at 12,000 ms. Only the earlier processing can succeed. | SL-04.1–3, K5 |
| 04 · 6,200 ms application pause | Resolve watchdog expiry before late traffic, count one loss, start at detection and verify no catch-up burst. Contrast an already running attempt. | SL-04.3, RF-02.2 |
| 05 · Remotely active | Verify same-address rejoin keeps epoch and movement sequence. Repeat with a changed address and prove active rebind resets epoch-specific state. | SL-04.4–5, K5 |
| 06 · Confirmed grace | Observe grace entry, credentialed resume of the same avatar, changed epoch, reset sequence state, fresh input revision and no stale movement. | SL-04.4–5, K3, K5 |
| 07 · Grace expired | Prove expiry independently. Exercise permitted fresh admission with cleared state and a policy preventing admission. Check actual rejection or silence and the corresponding terminal outcome. | SL-04.5, K4, K8 |
| 08 · Late confirmation and slow state | Confirm just before admission expiry. Maintain transport with valid Pongs and test readiness just before and at the new 5 s deadline. Repeat with earlier silence expiry. Verify runner lifetime and trace completeness. | SL-04.6–8, RF-02.5 |

## SL-01 Transport activity

D3.3 measures time since the last evidence of communication from the confirmed peer. [R-01](#r-01-world-progress) measures time since the last new world commit. A functioning downlink can carry only part of each snapshot. The SDK must still bound the wait for a playable world even when that traffic keeps the transport alive.

### Watchdog eligibility

Apply [RF-02](#rf-02-deadline-precedence) at processing time first. Validate the peer, owning generation, profile, scope, payload type, negotiated features and category-specific fields before granting activity. Apply [SL-05 envelope and fragment checks](#ack-interpretation-by-envelope) before crediting a datagram. For an eligible event set the binding's last activity to the current monotonic processing time. Its watchdog expires 4 s later. A single datagram earns at most one refresh. World progress below means a new atomic commit, even when the player is absent or sequence initialization is pending.

| Event after validation | Watchdog effect | World progress |
|---|---|---|
| Latest correlated `joined` or `resumed` promoted under D2 | Start on the confirmed binding | No |
| New complete snapshot or usable cumulative delta applied | Refresh | Yes |
| New applied state without the confirmed player | Refresh | Yes, keep or enter the bounded wait |
| New structurally valid delta whose only obstacle is an unavailable baseline | Refresh once for the tick, request bounded repair | No |
| Previously unseen fragment admitted to a valid live assembly | Refresh | No |
| Final new fragment completing a validated, applied state | Refresh once | Yes |
| New chunk accepted for the pending obstacle version, including its final chunk | Refresh once, no second credit for publication | No |
| First valid Pong matching an outstanding Ping under R-02.3 | Refresh | No |
| Bound gameplay `rejected:` correlated to a real current send for the first time | Refresh | No |
| Bound asynchronous `error:` with demonstrably new server tick | Refresh | No |
| Valid current `Disconnect:` | Retire under R-04 | No |
| Unbound rejection, pending B traffic evaluated for A or any local send | None | No |
| Old or duplicate snapshot, duplicate or conflicting fragment, obsolete or repeated chunk | None | No |
| Unmatched or consumed Pong, repeated response or unproven novelty | None | No |
| Malformed or contradictory data, wrong peer, room, epoch or generation, or expired work | None | No |

A missing baseline cannot excuse a malformed delta. Accept only a newer state with consistent envelope and tick, enabled delta support and a positive baseline earlier than its tick. If the reference is unavailable, retain the applied world and ACK baseline and follow D3.5. An unchanged movement ACK on a new tick is normal. It cannot disqualify a new snapshot or prove novelty on its own.

| Requirement | Implementation boundary and evidence |
|---|---|
| SL-01.1 · Central decision | Route validated category outcomes through one per-binding activity decision. Raw reads, enqueue, simulation delivery time, outgoing heartbeat and local retries grant no credit. Start only on promotion. |
| SL-01.2 · Independent clocks | Separate last transport activity, last world commit time and last applied tick. Transport evidence alone cannot advance either ACK, publish state, end a wait, extend repair or synchronization, or prevent an otherwise applicable reordered state from committing. |
| SL-01.3 · Bounded novelty | Reuse per-tick fragment indices, per-version chunk indices and outstanding correlations. Retain bounded retirement information across expiry, eviction and repair. Recreating an assembly cannot make old evidence new. Release obsolete scope on retirement. Test memory under repeated replay. |
| SL-01.4 · Responses | For gameplay rejection consume a matching current send correlation once. For asynchronous `error:` validate bound scope and require a tick newer than the last applied world and the last credited error when those references exist. Distinguish unset from zero. Never infer novelty from reason text or a coincident join sequence. When proof is unavailable, follow R-04 without timer credit. |
| SL-01.5 · Ownership | Route once per socket and credit only the logical owner. A pending B cannot refresh A even on a borrowed socket. Preserve applicable novelty guards across same-epoch continuity. Isolate fresh bindings and changed epochs. |
| SL-01.6 · Processing boundary | Require `now < deadline` under RF-02 before refresh. Resolve earlier expirations and recheck ownership after transitions. No backdating or revival by paused, queued or simulated packets. |
| SL-01.7 · QA evidence | In R-05 `events.csv` link each decision to its delivery ordinal, sanitized scope, category, processing time, eligibility, reason for exclusion, last activity, last world commit and resulting watchdog deadline. Preserve unset values. Reconstruct both clocks and the RF-02 outcome independently within the existing collector budgets. |
| SL-01.8 · Verification | Run the matrix below with a controlled clock. Assert actual activity changes, deadlines, commits, repair and join sends, ACKs, callback order and terminal causes. Cover scoped and unscoped profiles where applicable and both socket arrangements. |

For bounded deduplication, an implementation can keep seen-index masks for live assemblies and a retired tick boundary for transport credit. Track deltas rejected solely for lack of a baseline with a separate highest credited tick. A live older assembly can still accept its unseen indices. Eviction must never reopen credit for a replayed index. Keep this accounting separate from the applied-tick guard. An invalid completion receives no credit and cannot retroactively undo earlier valid fragments. Use modular version ordering for geometry. Apply the [gameplay response limits](#gameplay-response-correlation) separately. Once evidence has been discarded, uncertainty cannot authorize a refresh.

### Gameplay response correlation

Under [PRC-02](prediction-reconciliation-spec.md#prc-02-asynchronous-gameplay-rejection) retain up to 256 compact gameplay correlations per binding for less than 2 s from each actual successful transport send, including movement and non-movement gameplay. These initial ceilings are independent of D4 history, admission and Pong accounting. Use monotonic send time. Expire before processing at equality under RF-02, evict oldest first at capacity and never extend age on reception, retirement or replay. Release obsolete scope on retirement of the binding. Keep eligible records and consumed-response guards across proven same-epoch continuity. Losing correlation alone neither creates a D4.7 gap nor removes an established physical exclusion.

Track the owning binding and transport, exact sequence, intent kind, applicable decision, send time and one-use eligibility. Retain no physics context or mutable entity. Allocation, queueing, simulator loss before dispatch, local denial and failed sends create no proof. A movement ACK can retire history while a matching response remains eligible. Never rebuild discarded correlations from an ACK or an allocated sequence.

Resolve expiry and ownership first. Require the expected peer, `rejected:` category, matching inner and outer exact sequences, valid response ACK under SL-05, zero entity ID, empty token and matching room and epoch on scoped profiles. Require independent unambiguous correlation under R-03 for `LEGACY_UNSCOPED`. Route admission and `error:` separately. A borrowed socket or a coincident number cannot supply proof. Ignore ambiguous, foreign, repeated or expired evidence for notification, control, physics and activity. Sanitize diagnostics and never branch on reason text.

Consume response eligibility, decide SL-01 credit once and commit [selective invalidation](prediction-reconciliation-spec.md#selective-reconstruction-and-future-sends) or safe fallback before invoking `on_intent_rejected(reason)` under R-04. Protect the handler with `pcall` and recheck deadlines, ownership, revision and generation before further effects, including on failure. A missing handler never reopens eligibility. Preserve unrelated work, the four public states and the existing callback signature. The response alone cannot advance the world, satisfy a wait or lift SLC-02 suspension.

Apply [PRCC-02 context reuse](prediction-reconciliation-spec.md#context-reuse-matrix) to the affected decision before further integration. Notification, correlation expiry and control restoration cannot revive its refused effects. Keep independent authoritative motion, later eligible decisions and the existing SL-02 revision rules. Use the context of each new eligible interval after fresh sampling. Never repeat movement authorization, original capture or rejection notification during reconstruction. Eligible simulation and alignment calls follow PR-04 and PRC-01.

### SDK review SL-01 acceptance matrix

Unless stated otherwise start with a playable binding at 30 Hz, last activity and commit at 0 ms, regular updates and no competing expiry. For sustained traffic supply eligible events less than 4 s apart through 5,500 ms. Where the watchdog wins, check loss and eligible recovery after prior readiness, or `transport_timeout` before first readiness.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · New incomplete assemblies | Accept distinct fragments of successive ticks, never a complete state. Observe bounded repair and one `sync_timeout` at 5,500 ms with no automatic join. | SL-01.1–3, K2 |
| 02 · Replay after assembly expiry | Accept one fragment at 100 ms, expire at 600 ms and repeat it. Watchdog stays due at 4,100 ms. Repeat with eviction and conflicting copies. | SL-01.3, K2 |
| 03 · Unusable delta baseline | A new valid delta sustains transport once per tick. Bound keyframe requests, preserve both ACKs and apply a later valid repair. Malformed controls earn nothing. | SL-01.2–3, K2 |
| 04 · Duplicate snapshots | Repeating the last committed state causes loss at 4,000 ms. In a separate run a newer applied state with the same movement ACK advances both clocks. | SL-01.2, K5 |
| 05 · Correlated Pongs only | Maintain transport, enter the wait at 500 ms and emit only `sync_timeout` at 5,500 ms. | SL-01.1, R-02.5 |
| 06 · Duplicate or unmatched Pongs | A pending correlation earns credit once. Wrong timestamps, foreign scope, unknown or consumed sequences produce no refresh or RTT sample. | SL-01.3–4, K4 |
| 07 · New obstacle chunks | Credit each accepted new index once. Completion publishes geometry without a second refresh or world commit. | SL-01.2–3, D3.6 |
| 08 · Repeated obstacle chunks | Duplicate, conflicting or obsolete chunks cannot extend either deadline. Repeat across version wrap. | SL-01.3, K5 |
| 09 · Correlated gameplay rejection | Refresh once for a current send and preserve the session. Separately credit a new bound `error:` tick once. No fabricated RTT, movement retirement or join result. | SL-01.4, K4 |
| 10 · Old response matches a pending number | Repeated error tick, stale reply and consumed send cannot affect B or renew A. A matching unbound rejection ends only B. | SL-01.4–5, K4 |
| 11 · B traffic while A is silent | Start explicit B at 1,000 ms on exclusive and borrowed sockets in separate runs. Process only inconclusive B traffic. At 4,000 ms preserve B and observe A loss without competing recovery. | SL-01.5, RF-02.4 |
| 12 · Activity at expiry | Process eligible traffic just before, at and after expiry in separate runs. Only the first refreshes. Repeat with earlier enqueue and a paused update. | SL-01.6–7, RF-02.5 |
| 13 · Unscoped legacy transport | New full states sustain the session without Pong. Duplicate states and ambiguous responses cannot extend activity. | SL-01.4, R-03.5, K7 |
| 14 · Applied state missing the player | Advance both clocks, hide the player and preserve the 5 s deadline from first wait entry across repeated commits. Restore only on eligible state. | SL-01.2, R-01.5 |

## D4 Exact identifiers

**4.1 · Option B.** Use exact hybrid values. Expose each public identifier as a `number` from `0` through `2^53 − 1` and as a canonical decimal string from `2^53` through `2^64 − 1`. Apply the same rule to keys, entities, getters and callbacks. This preserves existing numeric use for small IDs. The `#` prefix belongs inside the protobuf adapter.

**Planning evidence.** Isolated Lua 5.1 and LuaJIT probes used the local native module and the server v0.7.1 text schema. Default decoding collapsed adjacent IDs `9007199254740992` and `9007199254740993` and yielded `-1` for `18446744073709551615`. With `int64_as_string` the large IDs and movement ACKs round-tripped exactly using the library prefix. Passing unprefixed large decimal strings directly to the encoder lost precision in tested cases. Repeat with both synchronized descriptors and packaged libraries during implementation.

| Requirement | Implementation boundary and evidence |
|---|---|
| D4.1 · Exact values | Centralize validation, normalization, equality, unsigned ordering, checked increment and encoding. Public IDs use numbers from 0 through 9,007,199,254,740,991 and canonical decimal strings from 9,007,199,254,740,992 through 18,446,744,073,709,551,615. Reject unsafe numeric input and out-of-range text before conversion. Normalize every lookup and public return consistently. |
| D4.2 · Codec isolation | Use [the library's string mode](../../lib/src/pb.c#L352) in an isolated SDK context. Normalize numeric and prefixed results. Restore the private prefix on large decimal text before encoding. Check both loaders, candidate failure and an unrelated protobuf consumer. |
| D4.3 · Field audit | Cover entity and room keys, handshake, sequences, tick ordering, delta baselines, timestamps, ACKs, Pong matching, interpolation, diagnostics and persistence boundaries. Preserve epoch equality and modular obstacle version ordering. Flag numeric owner ID conversions for Arena Block 3. |

Validate, normalize, compare, order, increment and encode `uint64` centrally. Avoid lexical ordering of decimal strings and lossy `tonumber` conversion. Keep `session_epoch` and obstacle versions as `uint32` with their own comparison rules. A private codec may decode a number through `2^32 − 1` or return `#`-prefixed digits above it. Test both representations and both descriptor paths. Preserve unrelated protobuf consumers during replacement.

D4.4–D4.8 and the [single D4 acceptance matrix](prediction-reconciliation-spec.md#decision-4-acceptance-matrix) cover the transition from these exact values to ACK-driven history. For [PR-01](prediction-reconciliation-spec.md#per-binding-time-estimate), expose validated observations with their original monotonic receipt and processing times. Keep prediction timing separate from the R-02 initialization floor, SL-01 activity and RF-02 deadlines. An uncertain estimate leaves an otherwise playable session available.

## R-01 World progress

R-01 extends D3.3–D3.5 using the four existing states and the published server contract. [SL-02](#sl-02-input-revision) adds one getter to make recovery observable to consumers. This SDK review item is distinct from the server plan's R-01 on response scope.

With regular updates after a commit and activity at 0 ms, enter `STATE_STALLED` at 500 ms and request a keyframe at 1,000 ms if eligible. Silence or only duplicates since 0 ms cause transport loss at 4,000 ms. A stream of [eligible new fragments or Pongs](#watchdog-eligibility) without a commit keeps transport alive but synchronization expires at 5,500 ms. These examples assume no earlier competing deadline.

For R-01.6 a valid binding must also have a safe movement sequence. [SLC-02](#slc-02-gameplay-availability) suppresses the stop on an unsafe binding even if a stall follows the contradiction. Keep the reason for `AWAITING_STATE` private and independent of operation purpose. The consumer only needs to know when to resample input.

| Reason | Entry |
|---|---|
| `INITIAL_SYNC` | Confirmation of admission or resume, including automatic recovery. |
| `PLAYER_MISSING` | A committed state after `READY` no longer contains the confirmed player. |
| `STATE_STALLED` | The session in `READY` reaches the time limit without world progress. |

| Requirement | Implementation boundary and evidence |
|---|---|
| R-01.1 · Progress | Keep a monotonic last-commit time per binding. Advance it only on a new, validated, atomically applied snapshot, including usable cumulative deltas. Never use the raw packet, Pong or fragment clock for this purpose. |
| R-01.2 · Wait reason | Use private reasons `INITIAL_SYNC` after confirmation, `PLAYER_MISSING` when an applied state loses the confirmed player and `STATE_STALLED` when world progress stops in `READY`. Keep operation purpose separate. While waiting hide the local player and allow only control traffic, including heartbeat and eligible ACKs. |
| R-01.3 · Escalation | For 30 Hz, measure both thresholds from the last commit. At 500 ms suspend gameplay and prediction. At 1 s without progress request a keyframe with deltas enabled. An unusable baseline triggers immediate repair independently of these thresholds. Avoid duplicate repair schedules. Test lower room rates during D5 calibration. |
| R-01.4 · Budgets | Preserve 4 s transport silence, 5 s from wait entry and the independent 6-send, 5 s repair budget with backoff and at least 250 ms between requests. Reason changes, repeated triggers and pauses cannot replenish budgets. No further sends at the cap. Honor the earliest applicable deadline and RF-02 precedence on exact ties. |
| R-01.5 · Continuity | Preserve scope, credential, confirmed identity, tick guard, usable baseline and eligible movement history. Require a new committed state with the matching player to restore play. Cancel satisfied repairs. Apply D4.7 independently before enabling prediction. |
| R-01.6 · Directional stop | On stall entry only, invalidate obsolete queued movement and attempt one fresh, sequenced stop before leaving `READY` if direction is active and the binding valid. Account for the actual send. Suppress keepalives, redundant stops and stale input replay while waiting. Respect destination semantics. Resample current input after recovery where needed. |
| R-01.7 · Lifecycle | No new join or `on_reconnected` for same-binding repair. Synchronization expiry retires the failed binding with one `sync_timeout`. Transport loss first cancels old deadlines, preserves prior readiness eligibility and respects explicit replacement priority. SDK review R-04 owns terminal callback mapping. |
| R-01.8 · Evidence | Capture last applied tick, wait reason, stall and wait duration, recovery outcome, actual outbound requests and stops, ACKs and callback counts. Include D5 correction coverage and time without prediction. |

### SDK review R-01 acceptance matrix

Measure from the last committed snapshot at t = 0 unless otherwise stated. Exercise immediately before, at and after each threshold with a controlled clock. Verify actual sends on both active and pending transports.

| Case | Required observation | Coverage |
|---|---|---|
| 350 ms interruption | A usable cumulative delta advances the clock without wait, keyframe request or reconnect event. | K2, K5 |
| 500 ms and 1 s boundaries | Enter the wait at 500 ms. With a usable baseline request recovery only if the stall reaches 1 s. A valid earlier update cancels escalation. | K2, K8 |
| 1.4 s interruption | With delta support, observe bounded requests and restore the correct player on a usable state without a new join or callback. | K2, K3 |
| Pongs only | Valid Pongs sustain transport. With regular updates, wait from 500 ms and fail synchronization once at 5.5 s. | K3, K5 |
| No progress despite traffic | Repeat with incomplete assemblies, old ticks, duplicates, responses and obstacle chunks. Check progress independently of which messages qualify as transport activity. | K2, K4, K5 |
| Invalid baseline or disabled deltas | Request immediately for an unusable delta reference. With deltas disabled await full state without a keyframe request. Neither path creates an infinite wait. | K2, K7 |
| Player absent during recovery | A new applied state without the player cannot rearm the wait or bind a namesake. Restore only the confirmed player. Keep prediction suspended across uncovered movement gaps. | K2, K3, K5 |
| 6.2 s total outage versus application pause | With no traffic since t = 0, transport expires at 4 s before synchronization. Verify bounded eligible recovery. After a pause honor earlier deadlines without catch-up sends. | K3, K5, K8 |
| Active movement, queued sends and stop loss | Inspect a single best-effort stop before transition, fresh sequence, history, invalidated queue and no gameplay while waiting. Repeat with a lost stop, idle player and destination movement. Do not restore stale direction. | K5, K8 |
| Explicit B during stall of A | Isolate clocks, avoid automatic replacement of B and prevent stale timers from mutating the promoted binding. | K3, K4, K5 |
| Lower effective room rate | Record ordinary inter-snapshot gaps and false transitions for calibration before freezing thresholds. | G2, G4, D5.4 |

## SL-02 Input revision

A directional game can send only changes and rely on the SDK for keepalives. A single `update(dt)` can enter `AWAITING_STATE`, stop movement under R-01.6 and return to `READY` before the game polls the player. A held direction then looks unchanged to the game even though the SDK has invalidated it. Restoring the old vector would also move a player who released the control during the wait.

### Public observation and ownership

`loci.get_input_revision()` returns an opaque, process-local value for the publicly playable binding, or `nil` while public control is unavailable. Apply the [SLC-02 eligibility check](#slc-02-gameplay-availability) to every transition below. Compare non-nil values only for equality. The revision identifies continuous input availability. Neither its representation nor its order carries protocol meaning. No serialization, server support, new event or forced frame of unavailability is required.

[PR-03](prediction-reconciliation-spec.md#reconstruction-identity) reuses this internal identity to reject speculative results from an earlier playable period. A new revision invalidates that work even when binding and model are unchanged. Preserve independently eligible network history.

| Public transition | Observation |
|---|---|
| Disconnected, admission without playable A, or a confirmed binding waiting for state | `nil` |
| First playable entry to `READY` or restoration of public control after a wait | Fresh revision, including leave and return within one update |
| Confirmed sequence contradiction, including subsequent world repair on A | `nil` until a safe eligible binding becomes playable |
| Explicit resume, automatic recovery or replacement after promotion | Hidden until ready, then fresh even for the same numeric player ID or wire epoch |
| B pending, rejected, timed out or canceled before promotion | Follow A alone. Keep A's revision while A remains continuously playable |
| New snapshots, loss below the stall threshold, repair or keyframe without a readiness break | Same revision |
| Prediction disabled, model changed or isolated, history gap or replay budget exhausted while still playable | Same revision |

Consumers compare the current value after the SDK update with their last observed playable revision. On a new value mark one pending resample, then remember the value. Combine it with any existing request from entity absence or reconnection. If controls are blocked, retain the request and sample the current controls when eligible. Discard obsolete requests on retirement and replace them on a newer revision. A consumer that skips several transitions needs only the latest playable value. Multiple observers may read it, with the game coordinating which system issues movement.

| Requirement | Implementation boundary and evidence |
|---|---|
| SL-02.1 · Local scope | Keep the revision local to the SDK. Preserve the wire protocol, RoomManager, credentials, replay files and all session and movement counters. Never derive it from an entity ID, epoch, tick, ACK or model generation. |
| SL-02.2 · Stable equality | Preserve equality across reads during uninterrupted play. Every new playable interval must differ from all earlier values still held by consumers, including across disconnect and readmission. Avoid numeric precision loss, wraparound and reuse. Keep only the current value in the SDK. |
| SL-02.3 · Publication | Publish the player, properties, required R-02 sequence initialization and revision atomically before eligible callbacks. Hide both player and revision outside public readiness. Apply D2 ownership and RF-02 reentry guards even within one update. |
| SL-02.4 · Notifications | Preserve R-04 eligibility and cardinality. Same-binding repair emits no `on_reconnected`. An eligible reconnection and a new revision require only one consumer resample. Reading the getter never consumes or rearms an event. |
| SL-02.5 · Fresh intent | Preserve the R-01.6 safety stop. Prevent keepalives or fresh sends from an invalidated direction. Let the consumer submit current direction, including neutral, subject to its control policy. Destination movement requires a current game decision. Never repeat a discrete action because the revision changed. |
| SL-02.6 · Prediction | Keep [movement history and prediction](prediction-reconciliation-spec.md#d4-movement-history) independent. Revision changes alone cannot clear pending ACK evidence, fabricate a send or restart prediction. Authoritative fallback alone leaves the revision intact. |
| SL-02.7 · Compatibility | Keep existing calls and callback signatures. Document that change-only consumers ignoring the getter can miss a complete interruption within one update. Migrate Arena in Block 3. |
| SL-02.8 · Independent verification | Use a synthetic change-only consumer without Arena or device dependencies. Record availability, equality changes, resample requests, current samples, callbacks and actual movement sends. Separate the safety stop, the consumer's new intent and normal SDK retransmissions. |

### SDK review SL-02 acceptance matrix

Run with controlled time and delivery. Observe the getters before and after updates and inside eligible callbacks. For cases 05–07 start from a nonzero direction, exercise both recovery timings and keep the input unchanged for several subsequent updates. Count consumer submissions separately from packets emitted under ADR 0003.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · First readiness | No revision before the player and any required sequence floor are ready. Publish one fresh value with the player. | SL-02.1–3, K2 |
| 02 · Continuous snapshots | Keep equality across ticks, a short interruption and a keyframe without leaving `READY`. No forced resample. | SL-02.2, R-01.3 |
| 03 · Stall across updates | Observe `nil` during the wait and a new value on restoration. No same-binding reconnection event. | SL-02.3–4, K3 |
| 04 · Stall and repair within one update | Both external player reads succeed, but the values before and after differ. No artificial extra waiting frame. | SL-02.2–3, R-01.6 |
| 05 · Direction held | Resample once and submit the current held direction even though it equals the last pre-stall command. | SL-02.5, K5 |
| 06 · Control released | Accept neutral input after recovery, including when the safety stop was lost. No old direction reappears. | SL-02.5, K5 |
| 07 · Direction reversed | Submit only the newly sampled opposite direction after restoration. | SL-02.5, K5 |
| 08 · Player temporarily absent | Hide the revision while missing. Publish a fresh value only with the correct player. | SL-02.3, R-01.5 |
| 09 · Automatic recovery | Observe the fresh value and updated player inside the eligible callback. Coalesce callback and polling into one resample. Repeat for eligible explicit resume. | SL-02.3–4, K3 |
| 10 · B rejected | Preserve continuously playable A's revision across B's failure, including inside the failure handler. | SL-02.3, D2.4 |
| 11 · B confirmed | Follow A until promotion. Expose no A value during B synchronization. Publish a fresh value with playable B. | SL-02.3, D2.5 |
| 12 · Recycled player ID | Disconnect, observe `nil`, then admit the same numeric ID. The saved and new revisions differ. | SL-02.1–2, K5 |
| 13 · Model and history changes | Switch models and exhaust history and replay work independently. Preserve the revision while playable. | SL-02.6, R-08.6, RF-01.3 |
| 14 · Multiple readers | Repeated reads by independent observers agree regardless of order. Reading or sending cannot consume the value. | SL-02.2, SL-02.4 |
| 15 · Destination and discrete controls | No automatic reissue of destination, attack, ability, item or interaction. Apply only fresh consumer decisions. | SL-02.5, SL-02.8 |
| 16 · Movement temporarily blocked | Defer the pending resample through incapacitation or custom restrictions. Change input while blocked and submit the current sample once eligible. | SL-02.5, R-07.4 |

## R-02 Movement sequence initialization

Options B and B.2 extend D4.5 for initial sequence allocation. This SDK review item complements the server plan's R-02 on callback purpose. The [same-address test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L535-L595) covers rejoin with and without a token. The [UDP test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/v07_protocol_sync_test.rs#L316-L349) distinguishes rejoin from rebind. Those server checks establish the contract. Client acceptance remains pending.

The first matched Pong’s `server_tick` is a fixed lower time bound, including tick zero. A later Pong cannot shift the target. A delayed movement from a previous process can still arrive after that bound. Treat an isolated future ACK as invalid during normal operation. Apply [SL-03](#sl-03-persistent-movement-ack-contradictions) to persistent evidence under R-02.7. Preserve the original operation purpose and the independent deadlines throughout initialization.

| Requirement | Implementation boundary and evidence |
|---|---|
| R-02.1 · Accounting | Keep the shared intent allocator, last movement actually sent and last confirmed movement ACK distinct. An inherited sequence floor is neither a locally sent move nor evidence of local input retirement. |
| R-02.2 · Eligibility | Arm a private one-time step on validated modern `resumed` without a reliable local reference. Include uncertain retries and tokenless rejoin. Preserve purpose and wait reason. Skip for fresh `joined`, known same-epoch continuity, proven epoch reset and same-binding R-01 repair. Address pre-ACK servers under SDK R-03. |
| R-02.3 · Time reference | Send a fresh post-confirmation Ping. Check peer, generation, room, epoch, sequence and echoed timestamp. Latch the first matched Pong tick once. Require a complete applicable state with the correct player and a strictly later tick. Check ACK agreement across fragments. Never derive movement ACK from Pong. |
| R-02.4 · Allocation | Compute `max(highest_allocated_sequence, snapshot_movement_ack)` exactly at commit, including intervening control sends. The next intent uses a checked successor. Support zero ACK. Block and report exhaustion at the uint64 maximum. |
| R-02.5 · Readiness | Remain in `AWAITING_STATE` with control traffic only. No player exposure, movement retries, gameplay, prediction or reconnection event before initialization. Commit the allocator and state before entering `READY` and invoking eligible callbacks. Use the existing 5 s synchronization deadline and 4 s silence watchdog. Valid Pongs refresh transport activity only. |
| R-02.6 · Normal validation | Disarm once initialized. Future or unrelated ACKs cannot advance the normal allocator or trim history. Retire pending references on disconnect, replacement or epoch change. No changes to ordinary D4.4–D4.5 retirement or D4.7 gap handling. |
| R-02.7 · Late movements | A Pong cannot exclude later delivery of old movements. Require persistent contradiction across successive valid states before suspending incompatible sends. Surface it and allow a bounded exceptional rebind with a valid token where feasible. Require a confirmed new epoch for reset. Do not preempt explicit work, loop or silently discard commands. Surface failure when recovery is unsafe or exhausted. |
| R-02.8 · Verification | Exercise the cases below with exact counters, tick ordering, actual sends, first server-consumed movement and callback counts. Repeat address-sensitive paths against v0.7.1 over live UDP. Preserve the original operation's K3 and K8 expectations. |

### SDK review R-02 acceptance matrix

| Case | Expected observation | Coverage |
|---|---|---|
| Restart with retained server ACK 8500 | Reuse the source address after losing local history. A later authoritative state sets the floor. The next intent is above 8500 and the server consumes the first new movement. | K3, K5, K8 |
| Tokenless same-address rejoin | Where admission is allowed, a validated `resumed` can preserve a nonzero sequence. Initialize when unknown while retaining initial callback semantics. | K3, K5 |
| Lost fresh reply then `resumed` | Keep operation purpose across retries. A changed token cannot prove explicit continuity. Sequence initialization alone never authorizes a callback. | K3, K8 |
| Known continuity and R-01 recovery | Preserve the existing counter and tick guard without introducing a fresh Pong gate or rearming an event. | K3, K5 |
| Fresh admission, grace and active rebind | Fresh admission starts normally. A proven new epoch clears epoch-specific state. An unknown prior epoch requires the eligibility check. | K5, K8 |
| Delayed, mismatched or duplicate Pong | Ignore pre-confirmation, wrong scope, sequence or timestamp. Pin the first valid reference even at tick zero. Later Pongs cannot move it. | K4, K5 |
| Snapshot before, at or after the reference | A stale or equal tick, conflicting fragments or missing player cannot authorize gameplay. Complete a later valid snapshot and verify initialized state inside the callback. | K2, K3, K5 |
| Zero ACK or control counter ahead | The shared allocator never regresses. No fabricated movement or retirement. Verify the next intent and subsequent movement independently. | K5 |
| Precision and exhaustion | Cover adjacent values above 2^53, uint64 max minus one and max. Check the final valid successor, no wrap and observable failure. | K1, K5 |
| Missing Pong or qualifying state | Apply existing deadlines without extending the wait. A transport timeout, explicit replacement or disconnect invalidates pending work. | K3, K4, K5 |
| Old move arrives after initialization | An isolated future ACK has no authority. Persistent contradiction suspends incompatible movement. Exercise successful bounded rebind, unavailable credentials, exhausted recovery and explicit operation priority. | K3, K4, K5, K8 |
| Normal play after initialization | Regressive, duplicate, future or foreign ACKs cannot repeat the exception, advance allocation, retire unsent work or repeat the callback. | K3, K5 |

## SL-03 Persistent movement ACK contradictions

After R-02 initialization, a delayed movement from the previous process can reach the server on the same address and epoch. The [server drops movements at or below the last consumed sequence](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1006-L1040). For example, the inherited floor is 8500 and the new process sends movement 8501. An old movement 8600 arrives next. A later world can legitimately report 8600 while the server drops local movement 8502. Repeating the one-time initializer would give an unexplained ACK authority over local allocation and history.

### Evidence and confirmation

For `SCOPED_ID` and `SCOPED_NAME` compare the exact movement ACK with `max(inherited_movement_floor, last_movement_sent)` in the current continuity. Use zero for a missing reference. Include only movements actually sent. The shared intent allocator can be ahead because of control traffic. An ACK above this movement bound is future evidence. Other impossible values inside the bound remain subject to [D4.5](prediction-reconciliation-spec.md#d4-movement-history).

Three consecutive qualifying commits, including the first, confirm a contradiction. At 30 Hz with one commit per tick this spans two tick intervals, about 66.7 ms. Loss or slower publication can extend that interval. Count committed states rather than elapsed time. R-01, SL-01 and RF-02 continue to govern progress, silence and expiry.

| Observation in the same continuity | Effect on evidence |
|---|---|
| First future ACK on a new applicable world commit | Start at one. Remember the first tick, observed ACK and movement bound at observation. |
| Same suspect value or a higher future value on a later commit | Increment once and retain the highest suspect value. A repeated ACK on a new tick is evidence even if the numeric value is unchanged. |
| Regressive contradiction | Break the run. Reevaluate the value as a possible first future observation. Preserve the protection against retroactive credit. |
| Zero, omitted ACK or another committed state without qualifying evidence | Break the run. Do not infer resolution from missing evidence or accept a previously suspect value by coincidence. |
| Valid later ACK proving local movement progress beyond the suspect range | Clear the suspicion and resume ordinary validation. Count only proven movements under D4. |
| Old, duplicate, foreign or incomplete state, fragment alone, Pong, control send or local allocation | Neither increment nor break the run. Apply the independent transport rules. |
| Third qualifying commit | Confirm once. Suspend incompatible movement, queued retries and dependent prediction. Start at most one eligible exceptional rebind. |
| Retired binding or proven epoch change | Release obsolete evidence. Carry the incident's retry restriction through its recovery until fresh movement progress. |

Keep the evidence bounded. If 8503 is already suspect, subsequently sending movement 8503 cannot establish that a repeated ACK 8503 refers to that send. Preserve the suspect range independently of the consecutive count. A valid ACK for an actual later movement above the range can establish progress. A single suspect value must never advance the allocator, retire a command, close a gap or force a rebind. Continue to apply otherwise valid worlds and track transport activity independently.

### Exceptional rebind and failure routing

Use the existing D2 candidate path for the same destination and resolved room. The [server rebind path](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1275-L1300) resets the movement sequence on a new epoch. Rejoining the same address can preserve it. A fresh local socket alone proves neither the externally observed address nor the epoch.

| Stage | Limit and outcome |
|---|---|
| Eligibility | One credentialed operation per incident. Keep explicit work first and at most two sockets. Use an exclusive candidate. No competing automatic attempt. |
| Admission | Reuse D3.2's explicit-resume budget from exceptional dispatch. Allow 4 s and at most 5 sends on that candidate at nominal offsets 0, 250, 750, 1,750 and 2,750 ms. Rotate sequences, skip missed retries, accept only the latest correlated response before expiry. |
| Promotion | Require validated `resumed`, continuity of destination, room, credential and known identity, and a confirmed changed epoch. Neither a fresh `joined` nor the old epoch permits reset. Promote atomically under D2, retire old epoch state without disconnecting the transferred session and reject late traffic. |
| Synchronization | Apply D3's 5 s wait and 4 s silence watchdog from confirmation, with RF-02 precedence. Publish a fresh SL-02 revision only with the correct playable state. Preserve the exceptional purpose and apply [SLC-03](#exceptional-notification-matrix) to R-04 delivery. |
| Rearming | A valid ACK on a committed state covering an actual new-epoch movement is required before another incident may trigger recovery. Readiness, a Pong, a local send or an inherited floor alone cannot rearm it. |

Apply [SLC-01](#slc-01-exceptional-rebind-precedence) first when transport loss competes with exceptional admission. If safe recovery is unavailable, rejected, exhausted or unproven and no competing deadline takes priority, retire only the affected unsafe binding and report `sequence_unavailable` in `movement` once. Preserve sanitized detail about the underlying cause. Never silently drop a command or use the incident to fabricate a transport loss. A confirmed repeat before rearming cannot start a loop. Preserve independent explicit work and its deadlines. Explicit cancellation stays silent under D2 and R-04. After promotion, synchronization or silence expiring first yields `sync_timeout` or `transport_timeout` respectively before first readiness. Preserve other independently selected R-04 outcomes.

| Requirement | Implementation boundary and evidence |
|---|---|
| SL-03.1 · Profiles | Apply only to scoped movement ACKs after initialization, including mask zero. Keep `LEGACY_UNSCOPED` on R-03.5. Never reopen the R-02 initializer. |
| SL-03.2 · Commits | Confirm on three consecutive qualifying, strictly increasing applied ticks within one binding and epoch. Require complete consistent assembly. Add no timer or public state. |
| SL-03.3 · Exact evidence | Preserve the original bound and suspect range with exact unsigned comparisons. Never grant retroactive credit when allocation or an actual later send catches up. Keep streak and range separate. |
| SL-03.4 · Isolation | Validate world, transport and movement evidence independently. Preserve D4 history safeguards and R-08 fallback. Model faults, gaps or exhausted budgets alone cannot trigger recovery. |
| SL-03.5 · Continuity | Require [D2 promotion](#d2-transport-ownership) with proven continuity and new epoch. Restore playability under [SL-02](#sl-02-input-revision). Verify actual movement progress before rearming. |
| SL-03.6 · Ownership and limits | Enforce the single-operation budget above, explicit priority, RF-02 expiry and callback reentry guards. Never allocate a third socket or roll back a transferred binding. Verify one terminal result when unsafe. |
| SL-03.7 · Diagnostics | Record first suspect tick, observed ACK, last actual movement send, inherited floor, streak, resolution or recovery reason, rebind outcome, epochs and first confirmed new movement in [R-05 evidence](wan-validation-spec.md#r-05-evidence-integrity). Use exact values and sanitized scope. |
| SL-03.8 · UDP verification | Reproduce delayed prior-process delivery on the published v0.7.1 server, confirm epoch transition and prove server consumption of the first new movement. Retain controlled traces for all cases below. |

### SDK review SL-03 acceptance matrix

Use controlled delivery and exact counters. Unless varied, start after initialization at floor 8500 with last local movement 8501 and suspect ACK 8600. Verify actual sends, allocator, history, callbacks, revisions and scopes throughout. Repeat profile-sensitive cases on both scoped profiles and verify exclusion on unscoped legacy.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Isolated future ACK | One suspect commit, no retirement, allocation jump or rebind. Apply the world normally. | SL-03.1–4, K5 |
| 02 · Two future ACKs | Two qualifying ticks leave recovery unstarted, regardless of the elapsed interval within surviving deadlines. | SL-03.2, K5 |
| 03 · Three equal future ACKs | Three distinct increasing ticks with 8600 confirm once and suspend incompatible sends. | SL-03.2, K5 |
| 04 · Increasing future ACKs | 8600, 8601 and 8602 confirm once and retain the upper bound. | SL-03.2–3, K5 |
| 05 · Regressive contradiction | 8600, 8601 and 8599 cannot confirm. Reevaluate 8599 as the start of a new run. | SL-03.2–3 |
| 06 · Proven normalization | A valid ACK for a real local movement above the suspect range clears suspicion without a rebind. | SL-03.3, D4.5 |
| 07 · Zero or omitted | Break the streak in both encodings. No false confirmation, downgrade or retroactive credit. | SL-03.1–3, R-03.2 |
| 08 · Repeated or old state | Duplicate, stale and foreign ticks leave the count unchanged. | SL-03.2, K4 |
| 09 · Partial evidence | Partial fragments and correlated Pongs never increment or reset the streak. Verify SL-01 activity separately. | SL-03.2–4, K2 |
| 10 · Control allocator ahead | Send Ping and Action above 8501. Their sequence numbers cannot justify a future movement ACK. | SL-03.3, D4.5 |
| 11 · Later movement matches suspect value | Observe 8503 before sending it. A later send of 8503 cannot legitimize the earlier or repeated ACK. | SL-03.3, K5 |
| 12 · Exact large values | Repeat adjacent comparisons above `2^53` and near the unsigned maximum. No rounding or wrap. | SL-03.3, D4.1 |
| 13 · Confirmed new epoch | Promote once, clear obsolete epoch data, synchronize and expose a fresh input revision. Verify both post-promotion timeout paths separately. | SL-03.5, K3 |
| 14 · Continuity unproven | Same epoch, fresh admission, wrong credential or mismatched identity cannot authorize a reset. | SL-03.5, K4 |
| 15 · No credential or exhausted admission | Without a usable token send nothing. Under silence bound retries to five in 4 s. Verify one `sequence_unavailable` when unsafe. | SL-03.6, R-04.2 |
| 16 · Explicit work wins | Exercise B already pending, supersession and explicit disconnect. Preserve independent ownership, callback order and the socket ceiling. | SL-03.6, RF-02.4 |
| 17 · Repeat before proven progress | A confirmed repeat before the first new movement ACK fails once without another rebind. Verify rearming separately after proven progress. | SL-03.5–6, K5 |
| 18 · Real delayed movement | Release a prior-process movement after initialization over UDP. Observe server consumption, contradiction, one rebind, a changed epoch and the first fresh movement consumed in it. | SL-03.7–8, K5, K8 |

## SLC-01 Exceptional rebind precedence

A is the binding with a confirmed movement sequence contradiction. B is the exclusive candidate recovering that same session under [SL-03](#exceptional-rebind-and-failure-routing). A valid third snapshot can refresh A's watchdog and trigger B in one update. The server can then transfer the binding before its reply arrives, leaving A silent while B can still succeed. Retiring A must preserve a still-eligible B.

Distinguish ordinary transport recovery, exceptional sequence recovery and explicit consumer operations internally. Allow at most one internal recovery at a time. B owns the recovery of this incident until promotion, failure or cancellation. An explicit C takes priority. This rule uses the four existing session states and the two-socket ceiling.

### Exceptional recovery precedence matrix

Compare A's watchdog deadline (last eligible A activity + 4 s) and B's admission deadline (first exceptional dispatch + 4 s) on the same monotonic clock. Apply [RF-02](#rf-02-deadline-precedence) in chronological order. At each expiry recheck ownership and remaining work. An earlier deadline stays earlier even when both are processed after a pause. Process a reply only while its own operation remains valid.

| Event | Required disposition |
|---|---|
| A live, B confirms continuity and a new epoch | Promote B once and start its independent synchronization and watchdog. |
| A live, B exhausts admission first | End B, retire unsafe A and report `sequence_unavailable` once. |
| A live, B receives a valid terminal rejection | End recovery with `sequence_unavailable` and retain the sanitized cause. |
| A expires strictly before B | Retire A. Keep B as the only recovery candidate with its original deadline, even if expiry processing is late. Recheck B before further work. |
| A retired, B subsequently confirms in time | Promote the surviving candidate under the same SL-03 proof requirements. |
| A retired, B subsequently exhausts admission | End the surviving operation with `sequence_unavailable`. No further admission. |
| A watchdog and B admission expire at exactly the same instant | Retire both. Transport loss is the sole public cause. For previously playable A emit only `on_connection_lost` with `retrying = false`. Record both expirations and suppress the competing sequence failure. |
| B response processed at or after B's deadline | Expire first. Never promote B from that response. |
| B response processed at or after A's expiry but before B's deadline | Retire A first and allow promotion only if B still owns the attempt and the response validates. |
| Explicit C starts while B is pending | Cancel B, release its exclusive resources and honor C. No third socket or later B effect. |
| Explicit disconnect | Cancel all operations silently, invalidate deferred work and close each owned socket once. |
| Promoted B loses transport before first readiness, watchdog first | Apply `transport_timeout` under RF-02. |
| Promoted B has live transport but synchronization expires first | Apply `sync_timeout` under RF-02. |
| Contradiction confirmed again before SL-03 rearming | Fail once with `sequence_unavailable`. No new exceptional attempt. |

The exact tie above concerns one incident. For the independent explicit B of RF-02.4, A and B retain their separate outcomes. When A expires strictly earlier, its retirement and the later result of B are distinct transitions. An eligible B keeps its remaining time even if the remote transfer is already complete. Apply [SLC-02](#slc-02-gameplay-availability) to public availability throughout the attempt. Apply [SLC-03](#accumulated-deadlines) when both deadlines have elapsed before dispatch.

| Requirement | Implementation boundary and evidence |
|---|---|
| SLC-01.1 · Ownership | Identify the internal recovery owner and originating incident independently of socket, admission purpose and public state. Preserve explicit priority. |
| SLC-01.2 · Absolute deadlines | Keep the two deadlines independent. Valid snapshots and Pongs on A can refresh only A. Preserve B's five-send cap, original backoff, latest correlation and strict processing boundary. |
| SLC-01.3 · No chaining | Neither loss of A during B nor exhaustion of B can open an additional 8 s transport recovery for this incident. Preserve SL-03's movement-progress requirement before rearming. |
| SLC-01.4 · Candidate survival | Retain B's socket, credential, peer, resolved room, expected identity, previous epoch, latest sequence, sends consumed and absolute deadline when A expires first. Retire A's binding and timers without inferring remote rollback. |
| SLC-01.5 · Chronology | Compare exact deadlines before processing late packets or retries. Only an exact terminal tie selects transport over the simultaneous sequence failure. Preserve both causes in QA. |
| SLC-01.6 · Reentry | Recheck generation, cancellation and ownership after each transition or protected callback and before further effects. Verify closure counts and the two-socket ceiling during supersession. |
| SLC-01.7 · Evidence | Record [exceptional recovery decisions](wan-validation-spec.md#exceptional-recovery-evidence) in the existing R-05 artifacts. Independently reconstruct chronology, candidate survival, suppressed recovery and terminal outcome under R-06. |
| SLC-01.8 · Promotion | End exceptional admission on promotion. Arm the new 4 s watchdog and 5 s synchronization deadline from confirmation. Promotion alone does not rearm exceptional recovery. |

### SDK review SLC-01 acceptance matrix

Use a previously playable A, a confirmed contradiction at 0 ms and no earlier competing repair failure. For cases 01–03 apply the indicated processing times on a controlled clock, reverse timer enumeration and compare decisions. For all cases observe actual sends, deadlines, retained candidate context, callback order, socket high-water mark and eventual closes. Keep the ordinary explicit replacement cases under RF-02 as controls.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · B expires 1 ms earlier | Dispatch B at 0 ms and credit A at 1 ms. At 4,000 ms report only `sequence_unavailable`. No loss at 4,001 ms. | SLC-01.2–3, RF-02.2 |
| 02 · A expires 1 ms earlier | Last A activity at 0 ms, B dispatch at 1 ms. At 4,000 ms retire only A. Preserve B until 4,001 ms. | SLC-01.4–5, D2.3 |
| 03 · Exact terminal tie | Both start at 0 ms. At 4,000 ms record both causes, one loss, no retry and no terminal sequence callback. | SLC-01.5, R-04.4 |
| 04 · Valid Pongs on A | Refresh A using correlated Pongs. B still expires at its original deadline with no extra send. | SLC-01.2, SL-01.1 |
| 05 · Applied snapshots on A | Advance A's activity and world clocks. B retains its original deadline, count and correlation. | SLC-01.2, SL-01.2 |
| 06 · B confirms after A expiry | Dispatch B at 100 ms, retire A at 4,000 ms and process a valid latest reply at 4,050 ms. Promote once before 4,100 ms. | SLC-01.4, SL-03.5 |
| 07 · B expires after A | Repeat case 06 without a reply. At 4,100 ms end B with `sequence_unavailable` and verify no successor recovery. | SLC-01.3–4, K3 |
| 08 · Reply exactly at B expiry | Keep A live, enqueue a valid response earlier and process at B expiry. No promotion or late credential adoption. | SLC-01.5, RF-02.5 |
| 09 · Pause across both deadlines | Resume after both expirations for cases 01–03. Preserve scheduled chronology, timer-order independence and zero catch-up sends. | SLC-01.5–7, RF-02.2 |
| 10 · Remote transfer before local confirmation | Delay the latest response after remote transfer. A goes silent. Keep B eligible, avoid a disconnect of the transferred binding and prove continuity on promotion. | SLC-01.4, K5, K8 |
| 11 · Explicit C during B | Supersede B before opening C. Observe at most two sockets and no delayed promotion, send or cleanup by B against C. | SLC-01.1, SLC-01.6 |
| 12 · Disconnect during B | Cancel both contexts silently and close each owned socket once. Repeat after A retirement. | SLC-01.6, D2.7 |
| 13 · Callback starts a successor | Reenter from an eligible callback. Recheck ownership and suppress stale effects after return, including after an exception. | SLC-01.6, RF-02.6 |
| 14 · Silence after promotion | Confirm B, then withhold traffic. Its new watchdog wins at 4 s with `transport_timeout`. Old admission timers stay retired. | SLC-01.8, K3 |
| 15 · Live transport after promotion | Supply valid Pongs without usable state. At 5 s from confirmation report `sync_timeout` once. | SLC-01.8, K3 |
| 16 · Repeat before movement progress | Reach readiness and confirm a new contradiction before a legitimate new movement ACK. No second rebind or fresh automatic budget. | SLC-01.3, SL-03.5 |

## SLC-02 Gameplay availability

A binding may still receive a usable world after [SL-03](#sl-03-persistent-movement-ack-contradictions) confirms that it cannot safely sequence movement. Use one private eligibility check for local player access, input revision, gameplay sends, prediction and retries. Require the current public owner, operational `READY`, the correct available player, completed sequence initialization where required and no confirmed sequence suspension on that binding. Apply game-specific restrictions separately. Only call the [PR-04 movement policy](prediction-reconciliation-spec.md#movement-policy-and-collision-ownership) for otherwise eligible live movement. Recheck before dispatching delayed or repeated sends. Policy failure blocks the affected command locally even when prediction is disabled. Under [PR-02](prediction-reconciliation-spec.md#fallback-eligibility-matrix), prediction-only fallback preserves otherwise eligible gameplay. A confirmed suspension on A also blocks control-dependent interval capture, even if the prediction model is healthy.

Suspend A atomically on the third qualifying commit, before any consumer code can act on that commit. Apply the [PR-03 invalidation matrix](prediction-reconciliation-spec.md#invalidation-matrix) immediately to active and deferred prediction work. This includes [PRC-01 alignment](prediction-reconciliation-spec.md#prc-01-temporal-alignment). Block entry while suspended and discard in-flight results on invalidation, even after same-update restoration. A renewed work budget cannot restore control. Keep the suspension attached to the unsafe binding even if the candidate is canceled. Neither a waiting candidate alone nor the first two contradictory observations suspend an otherwise playable session. Keep the existing four states and three R-01 wait reasons. This condition starts no timer and does not enter `AWAITING_STATE` by itself.

### Public availability matrix

Assume a previously playable A. Normal eligibility includes negotiated features, ownership, deadlines, prediction safeguards and game restrictions. The suspension column covers A while exceptional B is pending. Once A retires, stop using its public view and traffic. B cannot inherit that view. After promotion apply the usual wait for B's own state.

| Surface | Normal play | Suspicion only | Confirmed contradiction | Safe play restored |
|---|---|---|---|---|
| `get_my_entity()` | Player | Player | `nil` | Current player |
| `get_input_revision()` | Current | Unchanged | `nil` | Fresh revision |
| `get_entities()` | Current world | Current world | Authoritative view while A is valid | Current world |
| `get_room_id()` | Confirmed room | Confirmed room | Confirmed room while valid | Confirmed room |
| Authoritative snapshots | Apply eligible states | Same | Continue eligible commits | Normal |
| Heartbeat | Eligible | Same | Continue while eligible | Normal |
| Snapshot ACK | Applied baseline | Same | Continue for applicable commits | Current baseline |
| Pong and RTT | Correlated | Same | Continue valid correlation | Current binding only |
| Geometry recovery | Eligible | Same | Continue within existing limits | Normal |
| Directional movement | Eligible | Same | Block | Fresh consumer decision |
| Destination movement | Eligible | Same | Block | Fresh consumer decision |
| Gameplay actions | Eligible | Same | Block | Fresh consumer decision |
| Movement keepalive | Active input | Same | Block | Only after fresh input |
| Directional stop | Eligible | Same | Suppress, including R-01.6 | Honor current neutral input |
| Local prediction | Eligible | Subject to valid history | Suspend | Recheck all prediction conditions |

The suspension prevents the SDK from claiming control of an entity it can still render. Clear local speculative offsets immediately under [PR-05](prediction-reconciliation-spec.md#visual-continuity-across-transitions). Restored control cannot revive an obsolete correction. A missing local getter alone cannot remove the entity from the authoritative world or generate a despawn. General queries may still expose the avatar, properties, globals and geometry. Cached references and direct API calls cannot bypass the send check.

### Stop and restoration policy

Use [PR-06 decision ownership](prediction-reconciliation-spec.md#movement-decision-ownership) for direction, destination and explicit stops. Changing modality leaves the SL-02 revision intact. On suspension invalidate unsent work of every modality without erasing actual sends. Follow the [movement recovery matrix](prediction-reconciliation-spec.md#movement-recovery-matrix) on restoration. A new revision alone triggers neither a destination resend nor a directional stop for navigation.

Invalidate old direction, unsent gameplay, keepalives and pending stop redundancy. Retain accounting for actual sends under D4. A stop is itself a sequenced movement. Never send one on the unsafe sequence or jump past a suspect ACK. Ordinary R-01 stalls with an active direction and a safe sequence retain the single best-effort stop. Never synthesize it for destination navigation. This internal R-01.6 stop is independent of the consumer movement policy. Ordinary explicit neutral input and its retries follow that policy. A real stall or missing player during recovery still follows R-01 independently. Restoring A's world alone cannot lift the suspension or renew B's admission budget.

The [v0.7.1 active rebind](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1275-L1318) changes the epoch and resets sequence tracking without explicitly stopping the avatar. Measure possible continued movement on the server. A local direction cleared to zero supplies no proof of a remote stop.

After proven transfer, keep both getters unavailable until B's player and sequence are ready. A valid independent admission can also restore control on its own binding. Publish the player and a fresh [SL-02 revision](#sl-02-input-revision) together before eligible notifications. Let the game resample current controls when permitted. Honor explicit neutral input even if local direction already reads zero. Preserve bounded ADR 0003 stop redundancy for this recovery case so losing the first neutral packet can be repaired. Never synthesize a destination, repeat an action or restore an old vector. Control can resume before SL-03 permits another exceptional rebind. The first legitimate movement ACK is required for rearming, not for sending that movement.

| Requirement | Implementation boundary and evidence |
|---|---|
| SLC-02.1 · Eligibility | Centralize the public gameplay check above. Enforce it at publication, every gameplay entry point and actual dispatch. Recheck after callbacks and ownership changes. |
| SLC-02.2 · Side effects | Block before direction, immediate velocity, timers, sequence allocation, pending history, prediction, delayed queues or wire output can change due to the command. Cancel obsolete gameplay work and preserve actual-send accounting. |
| SLC-02.3 · Observation | Keep eligible authoritative replication, general queries and control traffic available on valid A. Verify absence of synthetic despawn, local control or premature exposure of B. |
| SLC-02.4 · Independent lifecycle | Preserve D3, R-01 and SLC-01 clocks and ownership. Add no wait reason, state or deadline. Suppress the directional stop on an unsafe binding even when a separate stall occurs. |
| SLC-02.5 · Safe restoration | Keep A suspended across new snapshots, transport activity, world repair, model changes, supersession or failed recovery. Release control only on a safe playable binding under D2 and SL-03. |
| SLC-02.6 · Current input | Publish a fresh revision atomically with control. Respect restrictions, resample when eligible and verify fresh neutral delivery with first-send loss. Keep rearming independent of readiness. |
| SLC-02.7 · Evidence | Capture [suspension evidence](wan-validation-spec.md#gameplay-suspension-evidence) in bounded R-05 records. Distinguish blocked calls, canceled work, suppressed stops, actual sends, world progress and server consumption. |
| SLC-02.8 · Reuse | Exercise a synthetic consumer and real v0.7.1 UDP without Arena dependencies. Reserve the game-specific input, display and focus checks for Block 3. |

### SDK review SLC-02 acceptance matrix

Use controlled sequence evidence on playable A. Observe getters and command side effects inside the update as well as afterward. Compare control traffic separately from gameplay. Exercise direct calls, deferred sends and a consumer holding an old entity reference.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · First contradiction | Keep control and revision. Isolate the suspect ACK without granting retirement. | SLC-02.1, SL-03.2 |
| 02 · Second contradiction | Preserve eligible gameplay and the same revision. No early recovery. | SLC-02.1, SL-03.2 |
| 03 · Third contradiction | Both local getters become `nil` atomically before consumer effects. No new synchronization timer from suspension alone. | SLC-02.1, SLC-02.4 |
| 04 · Live snapshots | Advance the authoritative view and eligible snapshot ACKs without restoring control or emitting a despawn. | SLC-02.3, SL-01.2 |
| 05 · Pongs and heartbeat | Preserve eligible control traffic and RTT correlation. No change to B's deadline. | SLC-02.3–4, SLC-01.2 |
| 06 · Direct `send_move()` | No direction, velocity, timer, sequence, history, queue or gameplay packet change from the call. | SLC-02.2, D4.5 |
| 07 · Direct neutral stop | Block `send_move(0, 0)` during suspension, including a focus-loss call without a player lookup. No redundancy is armed. | SLC-02.2, SLC-02.4 |
| 08 · Destinations and actions | Block all gameplay variants. No buffered action or destination appears on restoration. | SLC-02.2, SLC-02.6 |
| 09 · Preexisting queued movement | Invalidate unsent movements, retries and stop tails. Preserve accounting for real sends. Repeat with delayed simulator delivery. | SLC-02.2, D3.7 |
| 10 · Stall during rebind | Exercise the ordinary stall threshold. Suppress the unsafe stop and preserve independent deadlines. Compare a safe ordinary stall. | SLC-02.4, R-01.6 |
| 11 · Player disappears and returns on A | Process authoritative removal and return without granting control or publishing a revision. | SLC-02.3–5, R-01.5 |
| 12 · A's world recovers | Repair a stale world on A. Operational readiness can return while both local getters remain unavailable. | SLC-02.5, SL-02.3 |
| 13 · Model or budget changes | Switch models and exhaust independent budgets. Neither event clears the suspension or advances the revision. | SLC-02.5, RF-01.3 |
| 14 · B promoted | Hide the player and revision until a complete matching state and safe sequence are available. Recheck getters before eligible notifications. | SLC-02.5–6, D2.5 |
| 15 · Direction held | Observe a fresh revision and a new consumer command after recovery. Verify the first new movement can be sent before rearming. | SLC-02.6, SL-03.5 |
| 16 · Direction released | Submit neutral after recovery with local direction already zero. Drop the first send and verify a bounded retry is consumed and stops directional motion in the controlled fixture. | SLC-02.6–7, K5 |
| 17 · Explicit supersession | Start C while B is pending. Cancel B without restoring unsafe A, including if C fails. Only a safe successor can restore control. | SLC-02.5, SLC-01.6 |
| 18 · Live v0.7.1 rebind | Measure authoritative motion throughout suspension and epoch transfer. Verify the first fresh eligible movement is consumed and record the resulting motion. | SLC-02.7–8, K8 |

## R-03 Compatibility profiles

Option B and policy B.2 keep D1's public API and separate identity, transport scope and optional features. The server plan's R-03 state machine still applies. The following versions are reference cases. Select by validated wire behavior without guessing a version from a timeout.

| Room and epoch | ID | `strict` | `legacy` |
|---|---|---|---|
| Both positive | Positive | `SCOPED_ID` | `SCOPED_ID` |
| Both positive | Missing or zero | `incompatible_server` | `SCOPED_NAME` |
| Both zero or omitted | Missing or zero | `incompatible_server` | `LEGACY_UNSCOPED` if the destination permits |
| Only one positive | Any | Discard | Discard |
| Both zero or omitted | Positive | Discard | Discard |

Use the same [SL-05 modern descriptor](#sl-05-movement-ack-normalization) for all three profiles. Frozen historical schemas in R-03.8 are QA fixtures for generating or checking peer traffic. Apply [SL-01](#watchdog-eligibility) within the pinned profile. Both scoped profiles support correlated Pongs even at mask zero. For `LEGACY_UNSCOPED` use new full states and only provably correlated responses. Missing scope supplies no proof of novelty. Never require Pong for this profile.

Follow [WANC-01 capability evidence](wan-validation-spec.md#capability-evidence) at each admission, resume and rebind. Record required and configured masks, independently observe the transmitted bits and verify scoped effects. Server v0.7.1 does not echo a negotiated mask. Bit 0 controls versioned obstacles and bit 1 controls deltas and fragmentation. Keep mask 0 scoped when the validated envelope proves scope. Test forbidden requests separately from the [statistical matrix](wan-validation-spec.md#execution-by-mask).

The table applies only to correlated `joined` and `resumed` successes. First validate peer, operation, sequence, category, nonempty token and agreement between envelopes. Match the explicit room on scoped success. An unscoped response can never satisfy an explicit room, an invite or continuity requiring known scope. Keep rejection rules separate.

| Reference and explicit legacy case | Private profile | Ownership | Movement and telemetry |
|---|---|---|---|
| [v0.6.5-rev.9](https://github.com/Loci2D/loci2d/blob/v0.6.5-rev.9/proto/game_packets.proto#L129-L143) | `LEGACY_UNSCOPED` | Unique exact player name | ADR-0001 correction, heartbeat without Pong, no ACK queue |
| [v0.7.0](https://github.com/Loci2D/loci2d/blob/v0.7.0/proto/game_packets.proto#L171-L193) | `SCOPED_NAME` | Unique exact player name | D4 movement ACK and correlated Pong |
| [v0.7.1](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L171-L194) | `SCOPED_ID` | Authoritative ID even with namesakes | D4 movement ACK and correlated Pong |

| Requirement | Implementation boundary and evidence |
|---|---|
| R-03.1 · Policy | Keep only `strict` and `legacy` public. Strict requires scoped positive identity. Require explicit legacy opt-in for either name path. Resolve only a unique matching PLAYER on complete state and preserve the resulting binding. |
| R-03.2 · Classification | Validate successful status, source, pending operation, sequence, token, matching envelopes and requested scope. Pin the profile per binding. Reject mixed scope and positive ID without scope. Never infer support from schema version 1, mask, later snapshots, silence, zero ACK or missing Pong. Keep rejections separate. |
| R-03.3 · Capabilities | Send mask 0 on legacy calls. Keep deltas, keyframe requests and versioned geometry gated by each feature bit. Retain ACK and Pong on scoped bindings with mask 0. |
| R-03.4 · Shared reconciliation | Keep common prediction, smoothing and movement reliability. Use D4.4–D4.7 only on scoped sessions, with replay eligibility determined by R-07. For unscoped sessions apply the [existing positional correction](../../loci/netcode/reconciler.lua) directly and avoid any dependency on ACK-driven retirement. Preserve exact ID handling everywhere. |
| R-03.5 · Continuity | Apply SDK R-01 throughout, waiting for full states without delta support. Apply SDK R-02 only with scope. Unscoped fresh admission and known-counter rejoin can proceed. On uncertain `resumed`, allow bounded credentialed rebind under D2–D3. [Older servers](https://github.com/Loci2D/loci2d/blob/v0.6.5-rev.9/src/world/instance.rs#L552-L601) may preserve the counter and cannot confirm epoch change. Socket change alone proves nothing. If unresolved, fail visibly before `READY` without a reconnection callback or retry loop. |
| R-03.6 · Isolation | Refuse unscoped success for an explicit room, invite or required known scope. Keep unknown room getters nil. Verify no credential, profile, queue or state leaks across replacement. Document residual address-reuse ambiguity without a wire epoch. |
| R-03.7 · Observability | Represent unavailable RTT and RTT-derived jitter distinctly from measured zero. Exclude unavailable samples from WAN gates. Keep admission time, snapshot cadence, tick gaps and estimated loss separately labeled in diagnostics and exports. |
| R-03.8 · Verification | Exercise frozen schemas and representative servers across the three rows, using both current descriptor loaders. Record selected profile, actual feature mask, callback counts, queue occupancy and telemetry availability without credentials. |

### SDK review R-03 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| Strict versus historical successes | Report incompatibility on correlated valid success lacking ID. Never adopt its credentials or downgrade on missing fields. | K1, K4, K7 |
| Legacy against v0.6.x | Fresh unscoped admission resolves a unique player. Unknown room remains nil. No Pong gate, movement ACK history or keyframe requests. | K2, K7 |
| Legacy against v0.7.0 | Scoped name binding retains epoch filtering, Pong and movement ACK with mask 0. Run R-02 for an uncertain resume. | K3, K5, K7 |
| Legacy against v0.7.1 | Positive ID always wins with mask 0. Absent target cannot fall back to a namesake. Strict WAN uses independently enabled features. | K1, K7, K8 |
| Missing or ambiguous names | Test zero, one and two matching players plus a namesake NPC. Preserve bounded wait, unique selection and ambiguity behavior. | K2, K7 |
| Contradictory confirmation | Test mixed room and epoch, envelope mismatch, unscoped positive ID and unscoped success for a requested room or invite. Never publish a contradictory binding. | K4, K6 |
| Omitted ACK, zero ACK or lost Pongs | Scoped profile remains fixed. Missing samples cannot generate a zero RTT, disable ACK processing or bypass R-02. | K4, K5, G4 |
| Sustained unscoped play | Run beyond 2 s and 256 movement sends. No ACK-dependent overflow or permanent prediction suspension. Exercise keepalive, stop and R-01 recovery by full state. | K5, K7 |
| Known versus uncertain unscoped resume | Preserve a reliable counter. Repeat with process restart, address reuse and lost first success. If continuity remains unproven after any bounded attempt, fail once without false readiness. | K3, K5, K7 |
| Replacement across profiles | Exercise both directions, failed candidate and delayed old traffic. Preserve A's profile until commit and clear obsolete state on promotion. | K4, K5, K6 |
| Legacy measurements | Verify unavailable RTT and jitter in reports and CSV. Retain separately labeled snapshot metrics and exclude unavailable transport samples from WAN statistics. | G4, D5.2, D5.7 |

## SL-05 Movement ACK normalization

The [v0.7.1 schema](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L182-L194) defines `loci2d.ServerPacket.ack_movement_sequence_id` as a singular proto3 `uint64` at field 4. The [server encoder](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/network/packets.rs#L55-L66) omits zero. A local descriptor that lacks field 4 also yields a missing value, even when the peer sent a positive ACK. A blanket `or 0` would conceal this local failure.

### Descriptor and planning evidence

Before admission, validate the actual descriptor selected by the [SDK loader](../../loci/network/schema.lua) against the required v0.7.1 message, field and payload definitions. Check both the name and number of the ACK field, its unsigned type and singular cardinality. Also validate identity, scope, capabilities, snapshot, fragment, Pong and recovery fields under delivery slice 1. Use the same modern descriptor for every peer. A local schema failure follows D1.4 and R-04.1. Return `false` before dispatch, permit a caller retry with another path and preserve any usable A. Reserve `incompatible_server` for validated remote incompatibility.

Isolated planning probes used the existing loader and native module with Lua 5.1 and LuaJIT 2.1. Each process had only the text schema from v0.7.1 or its binary descriptor generated by `protoc` 31.1. Both paths with `int64_as_string` produced the following field reads on full snapshot and fragment envelopes. The zero and 17 wire suffixes are `20 00` and `20 11` in hexadecimal.

| Decoder option | Omitted field | Explicit zero | Positive control |
|---|---|---|---|
| `use_default_values` | `0` | `0` | `17` |
| `use_default_metatable` | `0` by lookup, `nil` by `rawget` | `0` | `17` |
| `no_default_values` | `nil` | `0` | `17` |

Both modern descriptor paths also preserved `9007199254740993` and `18446744073709551615` as exact prefixed strings. Repeating the full-state probes with the SDK v0.6.9 descriptors returned `nil` even for all three positive controls. These observations establish the decoding hazard. Verification of the proposed checks and the future extracted package remains pending.

### ACK interpretation by envelope

Validate decoding, ownership, negotiated features and envelope consistency first. Never substitute zero for a decoding error, malformed value or unsafe numeric conversion. Normalize only inside the private adapter using [D4 exact values](#d4-exact-identifiers). Key presence and decoder defaults cannot classify the peer.

| Validated context | Interpretation and permitted effects |
|---|---|
| `SCOPED_ID` or `SCOPED_NAME` with a snapshot | ACK available, including at capability mask zero. Omission and explicit zero both mean zero. Validate positive values against actual movement evidence. Only a complete applied state can affect movement accounting. |
| Scoped `WorldStateFragment` | Compare exact normalized values for the entire assembly, including duplicate indices. Omitted and explicit zero agree. Any mismatch invalidates the assembly. No fragment alone initializes a floor, retires movement or changes the SL-03 streak. |
| `LEGACY_UNSCOPED` with a full state | ACK unavailable. Keep positional correction and omit ACK-dependent queues and samples. No observed or default value enables scoped behavior. |
| `Pong`, `ServerResponse` or `ObstacleSyncChunk`, including admission replies before profile selection | Require omitted or zero ACK. Reject a nonzero field before correlation, watchdog refresh, RTT, promotion, geometry mutation or callback. Zero grants no movement authority. |

A conflicting fragment earns no activity credit and cannot revoke earlier valid SL-01 observations. Discard the contradictory assembly without publishing state or advancing either ACK. In contrast, a structurally valid, internally consistent snapshot can advance transport and world clocks while its future movement ACK is isolated under [SL-03](#sl-03-persistent-movement-ack-contradictions). Zero can participate in the one-time [R-02 initialization](#r-02-movement-sequence-initialization) only after all its gates. In a continuing epoch, zero cannot reset confirmed progress. On a new applied scoped tick it breaks a contradictory streak without clearing protected evidence.

| Requirement | Implementation boundary and evidence |
|---|---|
| SL-05.1 · Structure | Validate each selected descriptor before dispatch. Exercise text and binary separately. A stale or malformed local schema fails synchronously without credential adoption, sends or asynchronous failure. |
| SL-05.2 · Compatibility | Require the modern local schema even for explicit `legacy`. Keep historical schemas confined to fixtures. Pin the peer profile by R-03 handshake evidence alone. |
| SL-05.3 · Adapter | Centralize exact normalization before downstream consumers. Treat omitted and explicit zero equivalently on scoped snapshots across supported default modes. Reject invalid values before effects. |
| SL-05.4 · Isolation | Keep D4.2 codec state private. A failed candidate cannot change the active parser, descriptor, decoder options or another protobuf user's behavior. |
| SL-05.5 · Availability | Keep unavailable, available zero and exact positive values distinct in session state, reconciliation and telemetry. Mask zero does not disable scoped ACKs. |
| SL-05.6 · Atomicity | Compare normalized ACKs before accepting fragments or completing a world. Enforce the envelope table for every payload. Verify SL-01 activity effects and absence of partial publication. |
| SL-05.7 · Continuity | Preserve R-02 allocation, D4.5 retirement, R-08 gap tracking and SL-03 evidence. An omitted field cannot authorize regression, reinitialization, false gap repair or automatic downgrade. |
| SL-05.8 · Reproduction | Repeat the probes and matrix under the [WAN descriptor checks](wan-validation-spec.md#movement-ack-evidence) in isolated processes and the extracted distribution. Include historical peers and independent wire controls. |

### SDK review SL-05 acceptance matrix

Use the modern local descriptor unless deliberately testing a local failure. Cross runtime and descriptor choices with the cases below. Exercise both public policies where applicable. Check the raw fixture independently of the adapter under test.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Omitted scoped ACK | Obtain available zero. During uncertain resume require the correlated Pong and strictly later eligible state. Preserve any higher allocator value. | SL-05.3, R-02.3–4 |
| 02 · Explicit zero | Repeat case 01 with field 4 encoded as zero. Obtain identical movement accounting and profile. | SL-05.3, K5 |
| 03 · Positive ACK | A valid 17 survives decoding and retires only covered actual movements on commit. | SL-05.3, D4.4 |
| 04 · Adjacent large values | Keep `9007199254740992` and `9007199254740993` distinct in both envelopes and serialized evidence. | SL-05.3, D4.1 |
| 05 · Unsigned maximum | Preserve `18446744073709551615` exactly. Exercise checked exhaustion under R-02 without wrap. | SL-05.7, R-02.4 |
| 06 · Decoder defaults | Repeat all three probe modes, including metatable lookup versus raw key absence. Obtain equivalent normalized results without changing an unrelated consumer. | SL-05.3–4, K1 |
| 07 · Stale text descriptor | Fail locally before sending under both policies. Permit retry with a valid path. | SL-05.1–2, D1.4 |
| 08 · Stale binary descriptor | Make only the stale binary accessible. Verify the same local failure and retry contract. | SL-05.1–2, K1 |
| 09 · Wrong field shape | Vary number, name, type and cardinality separately. Reject before any admission. | SL-05.1, K1 |
| 10 · Unscoped historical peer | Use a modern descriptor and explicit legacy policy. Keep ACK unavailable in exports, with no retirement queue or R-02 gate. | SL-05.2, SL-05.5, K7 |
| 11 · Scoped mask zero | Exercise v0.7.0 under explicit legacy and v0.7.1 with positive identity. Retain ACK and correlated Pong. | SL-05.5, R-03.3 |
| 12 · Mixed zero encodings | Accept omitted and explicit zero in one consistent assembly. Publish once on completion, including reordered fragments. | SL-05.6, K2 |
| 13 · Conflicting fragments | Mix zero and 17, including a duplicate index with a changed ACK. Reject the assembly, deny credit to the conflict and preserve earlier valid activity. | SL-05.6, SL-01.3 |
| 14 · Zero after positive progress | Preserve confirmed ACK, pending history and uncovered gap. Break the SL-03 streak without erasing the suspect range. Repeat after a proven epoch reset. | SL-05.7, SL-03.3 |
| 15 · Positive ACK outside snapshots | Reject each incompatible payload before effects. Verify timers, correlations, binding, geometry, history and callbacks against zero controls. | SL-05.6, SL-01.1 |
| 16 · B fails schema validation | Confirm A continues decoding, moving and receiving on its original binding. Preserve public getters, input revision and independent protobuf state. | SL-05.4, D2.4, SL-02.3 |

## R-04 Notifications and failures

Options B and B.2 extend D1.5. Apply this contract throughout admission, transport, synchronization and recovery. The server [distinguishes rejection scopes](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L607-L633), [reports a fatal disconnect](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L718-L752) and [can skip an oversized snapshot while continuing simulation](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L901-L929).

| Callback | Responsibility |
|---|---|
| `on_intent_rejected(reason)` | Rejection of a current-session gameplay intent. Preserve the binding. |
| `on_connection_lost(reason, context)` | Transport loss on a previously playable binding. Indicate whether automatic recovery remains active at dispatch. |
| `on_reconnected(entity_id)` | Eligible restoration in `READY` with the player and properties already queryable, subject to the owning purpose and SLC-03 restoration eligibility. |
| `on_connection_failed(code, reason, context)` | Terminal failure of the operation, recovery or session identified by the context. |

Use sanitized display text for `reason` and stable codes for localization. Deliver an independent table for each loss or failure notification. Consumers accepting only the previous arguments continue to work.

| Field | Contract |
|---|---|
| `operation` | `initial`, `explicit_resume`, `auto_reconnect` or `session`. Use the original operation purpose or `session` for an event on the current binding. Use `auto_reconnect` for loss that starts automatic recovery or logically leaves an eligible exceptional candidate under SLC-03. |
| `phase` | `admission`, `synchronization`, `transport`, `movement` or `obstacles`. |
| `session_retained` | Boolean. A confirmed session remains after the transition, including while waiting. A pending attempt alone does not count. |
| `retrying` | Boolean. True only while automatic recovery of the reported loss remains eligible at dispatch. Always false for terminal failure. |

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

| Requirement | Implementation boundary and evidence |
|---|---|
| R-04.1 · Classification | Centralize validated cause, scope, operation, transition and notification. Distinguish synchronous local failure, silent cancellation, diagnostics, gameplay rejection, transport loss, restoration and terminal failure. |
| R-04.2 · Codes | Dispatch the nine terminal codes below by protocol markers and local outcomes. Never choose policy by matching human-readable reasons. Localize by code. Retain the actual failure cause after automatic recovery. |
| R-04.3 · Context | Extend `on_connection_failed(code, reason, context)` and `on_connection_lost(reason, context)` with a fresh trailing table. Preserve `on_intent_rejected(reason)` and `on_reconnected(entity_id)`. Test existing short signatures, mutation and absence of shared references. |
| R-04.4 · Cardinality | One event per transition. An earlier loss and a later failed recovery are distinct. Never emit loss plus failure for the same expiration. Consume eligibility before invoking the handler. |
| R-04.5 · Publication | Commit state, update getters and finish timer and resource cleanup first. Protect consumer code with `pcall`. Recheck generation and ownership before further effects, also after exceptions. |
| R-04.6 · Scope | Before B confirms, a failed B cannot clear valid A. While explicit B is pending, loss of A cannot cancel B or start competing automatic recovery. After promotion do not restore A. Derive retained state at notification time. |
| R-04.7 · Diagnostics | Validate the binding of asynchronous responses. Preserve last good state on `error:`. Never promote or cancel a join on a coincident tick. Retain complete geometry during repair and suspend geometry-dependent prediction. Sanitize all consumer, log, CSV and QA output. |
| R-04.8 · Verification | Record exact callback order, arguments, state inside handlers, actual sends, closures and remaining timers. Include absent and throwing handlers, duplicate delivery, reentry, simultaneous deadlines, replacement and existing Arena signatures. |

For an exact terminal tie within an exceptional recovery, apply the [SLC-01 precedence matrix](#exceptional-recovery-precedence-matrix). For R-02.7 use [SL-03 failure routing](#exceptional-rebind-and-failure-routing) to distinguish an unsafe sequence from failure to materialize an already promoted binding.

[SL-01.4](#sl-01-transport-activity) governs watchdog credit independently of response routing. Apply [gameplay correlation](#gameplay-response-correlation) even after movement retirement. A diagnostic cannot renew the timer merely because it was displayed. A valid server disconnect retires the binding immediately.

**Context.** Apply the [exceptional notification matrix](#exceptional-notification-matrix) to `SEQUENCE_RECOVERY`. For ordinary operations use the original purpose for operation failures and `session` for an established binding. Set `operation` to one of `initial`, `explicit_resume`, `auto_reconnect`, `session` and `phase` to one of `admission`, `synchronization`, `transport`, `movement`, `obstacles`. Set `session_retained` only when a confirmed session survives, even in `AWAITING_STATE`. Set `retrying` only on loss with `operation = "auto_reconnect"` and recovery still eligible at dispatch. A pending explicit operation does not count as recovery of A. All terminal failures report `retrying = false`.

### SDK review R-04 acceptance matrix

For exceptional recovery use [SLC-03](#exceptional-notification-matrix) for loss and restoration eligibility. In this matrix failure means one `on_connection_failed` with the given code. Loss denotes `on_connection_lost`. Retire only the affected operation or binding. Exercise terminal states with and without a retained session where applicable.

| Case | Required observation | Coverage |
|---|---|---|
| Local configuration, schema or socket failure | Return false with a local code. No asynchronous event. Preserve a retained binding. | D1.4, K4 |
| Incompatible correlated success | Failure `incompatible_server` in `admission`. No credential adoption. | K1, K7 |
| Unbound rejection matching latest join | Failure `join_rejected` in `admission`, including on automatic recovery. No gameplay rejection. | K3, K4 |
| Silent or unanswered join | Failure `join_timeout` in `admission` after the finite budget. Do not infer a reason such as room absence. | K4, K8 |
| Pongs without a usable world or exhausted R-01 recovery | Failure `sync_timeout` in `synchronization`. Retire the failed binding and its deadlines. | K2, K5 |
| First usable state never reached and transport expires first | Failure `transport_timeout` in `transport`. No loss callback for a binding that was never playable. | K3, K5 |
| Several eligible legacy players | Failure `ambiguous_identity` in `synchronization`. No player selection. | K7 |
| Safe movement sequence unavailable after allowed recovery | Failure `sequence_unavailable` in `movement`. Cover R-02 exhaustion and R-03 uncertain continuity. | K3, K5, K7 |
| First admission succeeds | Reach `READY` with no reconnection event. Preserve K3 semantics on lost first response. | K3, K8 |
| Current gameplay intent rejected | Only `on_intent_rejected` with a sanitized reason. Preserve session and unrelated pending work. | K4, K6 |
| Bound `error:`, temporary stall or history saturation | Diagnose without a terminal event. Repair under R-01 or D4.7 as applicable. Same-binding repair cannot fire `on_reconnected`. | K2, K5 |
| Obstacle chunk loss followed by recovery | Retain complete geometry and suspend dependent prediction. Restore when safe, with no terminal callback. | D3.6, G4 |
| Proven obstacle capacity breach or repair exhaustion | Retire the affected binding. Failure `obstacle_sync_failed` in `obstacles`. Never publish partial geometry. | D3.6, G4 |
| Current server `Disconnect:` | Failure `server_disconnect` in `transport`. Retire this binding without automatic rejoin. Ignore stale or foreign messages. | K4, K5 |
| Previously playable transport lost, automatic recovery enabled | One loss with `retrying = true`. Later emit exactly one eligible `on_reconnected` with updated player or the specific failure of the recovery attempt. | K3, K8 |
| Previously playable transport lost, automatic recovery disabled | Only one loss with `retrying = false`. No automatic send or duplicate terminal notification. | K3, K5 |
| B rejected or expired before promotion while A remains confirmed | Failure for B with `session_retained = true`, including when A is waiting for state. Check A's getters and timers. | K4, K5 |
| A expires during explicit B | Loss for A with `retrying = false`. Preserve B and its deadline. B alone does not make `session_retained` true. | K3, K5 |
| B fails synchronization after promotion | Failure for B with `session_retained = false`. No rollback. | K3, K5 |
| C supersedes B, explicit disconnect or delayed canceled response | Silent cancellation. No stale events, credential changes or leaked timers. | K4, K5 |
| Missing, throwing or reentrant handler | Exercise connect, resume and disconnect from handlers. Never retry a consumed event or mutate the successor. Check prior signatures and context mutation. | K3, K6 |
| Duplicate responses, coincident sequence and tick, simultaneous deadlines | Apply scope before correlation. Apply RF-02 to select the earliest cause and resolve exact ties once per transition. Preserve independent operations. | K3, K4, K5 |

**Arena handoff.** In Block 3, show temporary gameplay rejection separately, display reconnecting only while retrying and observe the [input revision](#sl-02-input-revision) after the SDK update. Coalesce resampling with any pending reconnection or missing-player signal. Preserve a retained session after a failed replacement. Check player availability separately because a retained session may still be suspended. Respect an explicit pending destination when the old session is lost. Return to the connection screen on final failure without a retained session or successor. Keep the D3.8 UI safeguard.

## SLC-03 Exceptional recovery notifications

**Option B.2, alternative 2 and policy 2.** A sequence contradiction can suspend control while the transport and world are healthy. Games need fresh input on every return to play, but a connectivity notification only when connectivity actually changed. Use [SLC-01](#exceptional-recovery-precedence-matrix) to select transitions, [SLC-02](#public-availability-matrix) to determine playability and R-04 to deliver events.

### Exceptional notification matrix

A was playable before the incident. B is its exceptional candidate. Give B the private purpose `SEQUENCE_RECOVERY` even after promotion until first public readiness or termination. Never inherit the eligibility of the operation that established A. Record whether A actually lost transport while B remained eligible. That fact determines the public `operation` of this recovery. The public label cannot change admission policy, start SL-04, renew a deadline or relax the continuity and new-epoch checks.

| Transition | Public event in order | Context or publication |
|---|---|---|
| Contradiction confirmed, A still live | No connectivity event | Suspend gameplay immediately. A world stall alone creates no loss. |
| B promoted | None on confirmation alone | Start B's own synchronization and watchdog. Keep any restoration obligation. |
| B playable without intervening loss | No connectivity event | Publish a fresh input revision even within one update. |
| A watchdog strictly first, B survives | One `on_connection_lost` | `auto_reconnect`, `transport`, `session_retained = false`. Set `retrying` from B's eligibility at dispatch. |
| B playable following that loss | One `on_reconnected` | Publish the new playable view and revision first. Consume restoration once. |
| A watchdog and B admission expire in an exact terminal tie | Only `on_connection_lost` | `session`, `transport`, both flags false. Record both causes. No restoration is due. |
| Recovery unavailable, rejected, exhausted or unproven at expiry, or repeat before rearming | One `on_connection_failed` with `sequence_unavailable` | `movement`. B expiring first retires unsafe A and invalidates A's later watchdog. |
| Promoted B expires before first readiness | One `on_connection_failed` with `sync_timeout` or `transport_timeout` | `synchronization` or `transport` respectively, selected by RF-02. No second loss. |
| Explicit supersession or disconnect | No event for canceled work | Invalidate remaining effects for that owner. Preserve independent transitions. |

For both failure rows, use `session` without a prior loss and `auto_reconnect` for the surviving B that followed A's loss. All failures have `retrying = false`. Derive `session_retained` at dispatch from a surviving confirmed binding, never from a candidate alone. Restoration ends the obligation. A repeat after readiness and before rearming is a failure of the current session. Preserve other valid R-04 causes and independent explicit operations.

### Accumulated deadlines

Before dispatch, resolve all already due deadlines for the incident in chronological order, rechecking validity after each transition. If only A has expired, dispatch its loss before processing a queued reply for B. Recheck ownership and the strict processing deadline after the handler returns. Queue distinct outcomes with their logical cause and owner. Recheck live context before each delivery. With A due at 4,000 ms, B at 4,100 ms and processing at 6,200 ms, A's loss logically leaves B alive. B then expires before any callback. Deliver loss followed by failure, both with `operation = auto_reconnect`, `session_retained = false` and `retrying = false`. No intermediate send, late promotion or reconnecting indication is valid. If B was due first, only its failure survives. An exact tie selects only the loss. A late update cannot turn unequal deadlines into a tie.

| Requirement | Implementation boundary and evidence |
|---|---|
| SLC-03.1 · Purpose | Track `SEQUENCE_RECOVERY` with the incident and generation through promotion. Keep the four public operations, four context fields, nine failure codes and four callbacks unchanged. |
| SLC-03.2 · Projection | Apply the matrix after chronological selection. Separate historical operation from live flags. Preserve B's original 4 s and five-send ceiling, with no automatic fallback or fresh admission. |
| SLC-03.3 · Restoration | Arm once on the logical loss of previously playable A with eligible B, independently of handler presence or success. Clear on consumption, termination or cancellation. Never replay A's prior restoration. |
| SLC-03.4 · Publication | Publish identity, entity, properties, safe sequence, control availability and fresh `get_input_revision()` atomically before any restoration handler. Require the same publication for silent success. |
| SLC-03.5 · Delivery | Consume each event before protected invocation, including when no handler exists. Keep committed terminal outcomes deliverable after ordinary retirement. Revalidate incident and generation after reentry or errors. Suppress superseded effects without affecting unrelated work. |
| SLC-03.6 · Rejections | Local blocking creates no `on_intent_rejected`. Only an eligible validated gameplay rejection may trigger it. Preserve independent diagnostic routing. |
| SLC-03.7 · Evidence | Reconstruct [notification evidence](wan-validation-spec.md#exceptional-notification-evidence) for every case, including skipped handlers, suppressed outcomes and accumulated deadlines. |
| SLC-03.8 · Consumer | In Block 3, guard `love.focus` against duplicate resume during SDK recovery or pending explicit work. Process ordered outcomes before acting on loss, honor `retrying` and coalesce callback and revision signals into one fresh sample after update. |

### SDK review SLC-03 acceptance matrix

Use a controlled clock, a generic consumer and the actual callback arguments. Check suppression as well as delivery. Verify fresh context tables and exact ordering under repeated updates.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Live contradiction | Suspend control without loss, failure or restoration. Repeat with a world stall and live transport. | SLC-03.1, SLC-03.2 |
| 02 · A from `INITIAL` | B restores play silently with one new revision, including after a lost initial reply. | SLC-03.1, SLC-03.4 |
| 03 · A from `EXPLICIT_RESUME` | Successful B without loss never repeats the earlier continuity callback. | SLC-03.1, SLC-03.3 |
| 04 · A from `AUTO_RECONNECT` | Silent B success cannot reuse a consumed restoration or start another window. | SLC-03.1, SLC-03.3 |
| 05 · A first, B pending | One transport loss with `auto_reconnect`, no retained session and `retrying = true`. Preserve B's deadline and sends. Repeat with a queued reply that expires during the handler and reject it on return. | SLC-03.2, SLC-03.3 |
| 06 · B ready after loss | Promotion alone emits nothing. One restoration sees the new entity, properties, safe controls and revision. Duplicates emit nothing. | SLC-03.3, SLC-03.4 |
| 07 · B later fails | After delivered loss, rejection or exhaustion produces one automatic recovery failure in movement, no restoration or further attempt. | SLC-03.2, SLC-03.3 |
| 08 · B first | Only `sequence_unavailable` in `session` and `movement`. Later A expiry has no effect. | SLC-03.2, SLC-03.5 |
| 09 · Exact terminal tie | Only session transport loss, both flags false, both expirations recorded and no restoration due. | SLC-03.2, SLC-03.7 |
| 10 · Pause over both deadlines | Reproduce the accumulated example, reverse order and exact tie. Check distinct outcomes, flags, zero intervening sends and no late success. | SLC-03.2, SLC-03.7 |
| 11 · No eligible candidate | Missing credential or unavailable socket yields one session movement failure. Check the same classification for a repeat before rearming. | SLC-03.1, SLC-03.2 |
| 12 · Promoted B stalls | Live transport and expired synchronization yield `sync_timeout` in `synchronization`. Check `session` without loss and `auto_reconnect` after loss. | SLC-03.2, SLC-03.3 |
| 13 · Promoted B silent | Watchdog first or tied yields `transport_timeout` in `transport` under both histories, without another loss. | SLC-03.2, SLC-03.3 |
| 14 · Cancellation | Explicit C supersedes B or disconnect cancels all. No stale B restoration or failure escapes. If C fails while A remains confirmed, report C’s failure with `session_retained = true` and keep both local getters unavailable. | SLC-03.3, SLC-03.5 |
| 15 · Missing or throwing handler | Loss is consumed once and B can still restore once. Absent or throwing restoration handlers never cause redelivery. | SLC-03.3, SLC-03.5 |
| 16 · Reentry | Start C or disconnect inside the loss handler, including during accumulated delivery. Suppress obsolete B effects and preserve the successor. | SLC-03.5, SLC-03.7 |
| 17 · Blocked gameplay | No synthetic rejection from blocked movement or actions. A valid scoped rejection of a prior send still follows R-04. | SLC-03.6 |
| 18 · Consumer coalescence | One update publishes revision and restoration together. Resample once, including neutral input. Focus regain during recovery issues no competing resume. | SLC-03.4, SLC-03.8 |

## RF-02 Deadline precedence

**Option B, variant B.2 and policy B.** Resolve by absolute deadline and scope with strict validity `now < deadline`. Apply the table only to exact ties competing for the same transition on the same binding. Admission has its own deadline. Use [SLC-01](#slc-01-exceptional-rebind-precedence) for a watchdog competing with its own exceptional rebind. RF-02.4 still governs independent explicit replacement. Preserve D3 durations and R-04 categories. Apply the [SL-01 activity decision](#watchdog-eligibility) only to work still eligible after expiry processing.

| Priority | Deadline | Effect when selected |
|---|---|---|
| 1 | Transport watchdog | Before first `READY`, fail with `transport_timeout`. On a previously playable binding, emit `on_connection_lost` and evaluate permitted recovery. |
| 2 | World synchronization | Retire the binding with `sync_timeout`. |
| 3 | Obstacle repair | Retire the binding with `obstacle_sync_failed`. |
| 4 | Keyframe repair | Apply D3.5 and R-01 without extending synchronization or creating another terminal code. |
| 5 | Fragment assembly | Discard the incomplete assembly and evaluate applicable repair. |

| Requirement | Implementation boundary and evidence |
|---|---|
| RF-02.1 · Clock | Compare absolute deadlines on the same injected monotonic clock in consistent units without rounding distinct times into ties. Record scheduled delivery separately from SDK processing time. |
| RF-02.2 · Chronology | Select the oldest applicable expired deadline before processing late work, including after an application pause. Recheck validity after each transition. Never replay a backlog of missed sends. |
| RF-02.3 · Binding | On exact contention within a binding, order transport, synchronization, obstacles, keyframe repair and fragment assembly. Select a single cause per transition. Preserve R-04 prior-readiness rules. A nonterminal internal action must leave unrelated eligible work intact. |
| RF-02.4 · Operations | For simultaneous A and explicit B expiry, preserve B's explicit priority at selection, resolve A then B and prevent retroactive recovery of A. If only A expires while B borrows its socket, preserve or transfer ownership without transferring the retired binding. Keep the two-socket ceiling, one reader per socket and one eventual close. |
| RF-02.5 · Boundary | Require `now < deadline` at actual processing for the affected operation, binding or assembly. At equality expire first. Reject stale success, late activity, expired fragment completion and retries at expiry. Preserve unrelated scopes and later valid repairs. |
| RF-02.6 · Atomicity | Commit simultaneous outcomes, retire stale timers, resolve ownership and update getters before dispatching callbacks in A then B order. After each protected call, revalidate remaining notifications against reentry, cancellation, generation and ownership. Preserve RF-01 publication guards. |
| RF-02.7 · Evidence | Include scoped timer type, start, absolute deadline, processing time, lateness, tied causes, selected cause, resulting transition and callback delivered or suppressed in R-05 `events.csv`. Use sanitized scope identifiers. Independently reconstruct precedence and notification counts under R-06. |
| RF-02.8 · Verification | Exercise the matrix below with a controlled clock before, at and after boundaries. Check actual datagrams, resource ownership, public getters, R-04 context, callback order and suppressed work under load. Verify equal results when the enumeration order of timers changes. |

### SDK review RF-02 acceptance matrix

Use a previously playable A unless stated otherwise. For cases 01–03 fix the last committed state at 0 ms and enter the R-01 wait at 500 ms, giving a synchronization deadline of 5,500 ms. Use valid Pongs to place the watchdog deadline as indicated. Case 04 starts a new operation at 0 ms instead. Arrange other activity so unrelated deadlines do not preempt the case under test.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Transport earlier | Last activity at 1,499 ms. Watchdog wins at 5,499 ms. Observe only the applicable loss transition even if both deadlines are seen in one update. | RF-02.1–2, R-01.7 |
| 02 · Synchronization earlier | Last activity at 1,501 ms. Synchronization wins at 5,500 ms with `sync_timeout` even when the later watchdog has also elapsed. | RF-02.2–3, R-04.4 |
| 03 · Exact tie after readiness | Last activity at 1,500 ms. Both expire at 5,500 ms. Emit one `on_connection_lost` and follow recovery eligibility, without simultaneous failure. | RF-02.3, R-04.4 |
| 04 · Exact tie before first readiness | Confirm at 0 ms, receive a valid Pong at 1,000 ms and never materialize the player. At 5,000 ms emit only `transport_timeout`. | RF-02.3, R-02.5 |
| 05 · Synchronization and obstacle tie | Start both waits together and keep transport live. At their common deadline emit only `sync_timeout` and record both causes. | RF-02.3, RF-02.7 |
| 06 · Obstacles earlier | Start obstacle repair before entering synchronization wait. Earlier expiry yields `obstacle_sync_failed` regardless of evaluation order. | RF-02.2, D3.6 |
| 07 · Transport, synchronization and obstacles tied | With all three deadlines equal, select transport. Check prior readiness, cleanup and absence of secondary terminal notifications. | RF-02.3, R-04.7 |
| 08 · Keyframe and synchronization tied | With live transport, emit one `sync_timeout`. No extra repair send, deadline extension or new failure code. | RF-02.3, D3.5 |
| 09 · Last fragment at assembly expiry | Deliver the final fragment for processing 500 ms after the first. Discard the expired assembly. No commit, ACK advance or partial publication. Verify later independent recovery. | RF-02.5, K2 |
| 10 · Admission response around expiry | In separate runs process a matching latest response just before, at and after expiry. Only the first can confirm. Include an earlier queued datagram processed at expiry. | RF-02.1, RF-02.5, D3.2 |
| 11 · Retry due at expiry | Align a pending retry with expiry. Emit no retry. A heartbeat or Pong processed at the watchdog deadline cannot revive expired A. | RF-02.5, D3.1 |
| 12 · Pause across multiple deadlines | Resume at 6,200 ms with watchdog due at 4,000 ms and synchronization at 5,500 ms. Verify chronology, one loss, no catch-up burst and recorded processing delay. Repeat with synchronization earlier. | RF-02.1–2, RF-02.7 |
| 13 · A watchdog and explicit B admission tied | With no surviving binding or reentry, observe A loss (`operation = session`, `retrying = false`) then B failure (`join_timeout`). Both report `session_retained = false` and no retry. No automatic revival of A. | RF-02.4, RF-02.6, R-04.6 |
| 14 · A expires while B borrows its socket | Preserve valid B with its original deadline, correlation and usable socket. Test later B success, failure and cancellation. Verify single ownership and exactly one eventual close. | RF-02.4, D2.3 |
| 15 · First callback starts C or disconnects | Observe committed getters inside the first callback. Recheck eligibility before dispatching remaining work. Never mutate C, close its socket or deliver canceled events. Repeat with a throwing callback. | RF-02.6, D2.7 |
| 16 · Network and replay saturation | Exercise both sockets and R-08 work exhaustion. Check chronological outcomes, valid control traffic, scoped diagnostics and independent reconstruction of delivered and suppressed events. | RF-02.7, RF-02.8, R-08.6 |
