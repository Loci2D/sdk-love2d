# Session lifecycle and synchronization

**Proposed for Phase 7, Block 2 · Formal approval pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this contract for admission, identity, transport ownership, state replication, exact identifiers and failure handling. It also defines which committed state can authorize local control. The prediction specification owns movement replay. The validation specification owns network profiles, measurement and calibration.

[State machine](#session-and-synchronization-model) · [D1](#d1-public-api) · [D2](#d2-transport-ownership) · [D3](#d3-deadlines-and-capacity) · [D4.1–3](#d4-exact-identifiers) · [R-01](#r-01-world-progress) · [R-02](#r-02-movement-sequence-initialization) · [R-03](#r-03-compatibility-profiles) · [R-04](#r-04-notifications-and-failures) · [RF-02](#rf-02-deadline-precedence)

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

## D1 Public API

Option B and policy 2 preserve both positional signatures. All four entry points share one internal operation. Strict compatibility is the default. Table values are copied before dispatch.

| Entry point | Arguments |
|---|---|
| `connect` | `host, port, player_name, base_path, tick_rate, session_token` |
| `resume` | `host, port, player_name, session_token, base_path, tick_rate` |
| `connect_with` and `resume_with` | One options table with the D1.2 fields below. |

Both options tables accept `host`, `port`, `player_name`, `base_path`, `tick_rate`, `room_id`, `access_token`, `session_token` and `compatibility`. Fresh admission defaults to room alias `0`. Resume a known binding in its resolved room. `compatibility = "strict"` requires positive `ServerResponse.entity_id` and scope. Only an explicit `"legacy"` selection allows name resolution. All reference versions use `SCHEMA_VERSION = 1`.

A successful local start returns `true`. Wait for `READY` to play. A local failure returns `false` with an optional error code. Read the resolved room from `get_room_id()`. Scope persisted credentials to host, port and resolved room even after starting with alias zero. The [R-03 classification](#r-03-compatibility-profiles) and [R-04 callbacks](#r-04-notifications-and-failures) apply to both API forms.

| Requirement | Work to plan and evidence |
|---|---|
| D1.1 · Shared operation | Keep both positional signatures, including their different token positions. Normalize `connect_with(options)` and `resume_with(options)` into the same flow. Preserve the initial, explicit resume and automatic recovery purposes across retries. |
| D1.2 · Captured options | Validate and copy host, port, player name, schema path, tick rate, room, invite, session token and compatibility before dispatch. Verify retries use the captured values. Default fresh connections to room alias 0. |
| D1.3 · Credentials and room | Keep `access_token` and `session_token` distinct and opaque. Retrieve a stored credential only for its original destination. Expose the confirmed room via `get_room_id()`, returning `nil` if unknown. A failed replacement preserves the active session's getters. |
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

Use [RF-02](#rf-02-deadline-precedence) to resolve expirations and [R-06](wan-validation-spec.md#r-06-measurement-protocol) for calibration. Heartbeat without deltas keeps the legacy cadence. A missing baseline triggers `request_keyframe = true` only when the corresponding feature is enabled. Share the D3.7 budgets across both sockets per SDK instance. Measure Lua heap separately from payload.

| Requirement | Implementation boundary and evidence |
|---|---|
| D3.1 · Clock | Inject one monotonic time source into scheduling and simulation. Store absolute deadlines per operation, binding or assembly. After a long update gap process expiry before retry. Skip missed sends instead of flushing a backlog. |
| D3.2 · Admission | Initial and explicit resume each allow 4 s and 5 sends. Automatic recovery allows 8 s and 9 sends starting at loss detection. Count the immediate send. Wait 250 ms, 500 ms, then 1 s between sends. Preserve purpose and socket, rotate sequence, stop on success, terminal rejection, supersession or either limit. After the last send accept a valid response until expiry. |
| D3.3 · Transport | Start the 4 s silence watchdog and heartbeat at confirmation. Refresh only on validated current traffic. Target 150 ms with deltas and at most 200 ms between idle ACKs during normal updates, including while waiting for the player. Send zero until an applicable tick is available. Preserve legacy heartbeat at 400 ms, movement keepalive at 100 ms and prediction horizon at 500 ms. Cap outstanding ping correlations at 32. |
| D3.4 · Synchronization | Allow 5 s from entry into `AWAITING_STATE`, including stalls after readiness under SDK review R-01. Suspend gameplay and movement retries. Neither Pongs, fragments, repairs nor repeated missing-player states move the deadline. Report the earliest applicable cause once, using RF-02 for exact ties. Retire failed work without an automatic retry loop. Preserve decision 2 priority and decision 1 failure categories. |
| D3.5 · Keyframes | Expire each assembly 500 ms after its first fragment. Enforce 2 ticks, 64 fragments and 72,192 logical bytes per tick. On unusable baseline request a keyframe immediately, back off with at least 250 ms between requests, stop at 6 sends or 5 s and cancel on recovery. Never use zero ACK as a reset. Reject partial state and preserve the outer synchronization deadline. |
| D3.6 · Obstacles | Independently allow 5 s and 6 sends with at least 250 ms between requests. Recover a lost push or request missing indices within the datagram budget. Keep one pending version, at most 256 chunks and 300 KiB of pending payload. Surface exhaustion or overflow, retain complete geometry and discard incomplete work. These are local caps. |
| D3.7 · Fairness | Keep the two-socket ceiling. Bound packets and bytes per update and count and bytes of delayed queues in both directions. Use the initial R-06 budgets and measure both limits during calibration. Retire old generations, preserve progress on both sockets and measure Lua heap usage separately from payload bytes. |
| D3.8 · Integration | Capture outbound counts, elapsed time, peak allocations and terminal callbacks for the cases below. Initial admission plus synchronization allows up to 9 s. In Block 3 replace Arena's 6 s cancellation with `on_connection_failed` and player availability, retaining a defensive 10 s initial UI deadline. Keep automatic recovery separate. |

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

## D4 Exact identifiers

**4.1 · Option B.** Use exact hybrid values. Expose each public identifier as a `number` from `0` through `2^53 − 1` and as a canonical decimal string from `2^53` through `2^64 − 1`. Apply the same rule to keys, entities, getters and callbacks. This preserves existing numeric use for small IDs. The `#` prefix belongs inside the protobuf adapter.

**Planning evidence.** Isolated Lua 5.1 and LuaJIT probes used the local native module and the server v0.7.1 text schema. Default decoding collapsed adjacent IDs `9007199254740992` and `9007199254740993` and yielded `-1` for `18446744073709551615`. With `int64_as_string` the large IDs and movement ACKs round-tripped exactly using the library prefix. Passing unprefixed large decimal strings directly to the encoder lost precision in tested cases. Repeat with both synchronized descriptors and packaged libraries during implementation.

| Requirement | Implementation boundary and evidence |
|---|---|
| D4.1 · Exact values | Centralize validation, normalization, equality, unsigned ordering, checked increment and encoding. Public IDs use numbers from 0 through 9,007,199,254,740,991 and canonical decimal strings from 9,007,199,254,740,992 through 18,446,744,073,709,551,615. Reject unsafe numeric input and out-of-range text before conversion. Normalize every lookup and public return consistently. |
| D4.2 · Codec isolation | Use [the library's string mode](../../lib/src/pb.c#L352) in an isolated SDK context. Normalize numeric and prefixed results. Restore the private prefix on large decimal text before encoding. Check both loaders, candidate failure and an unrelated protobuf consumer. |
| D4.3 · Field audit | Cover entity and room keys, handshake, sequences, tick ordering, delta baselines, timestamps, ACKs, Pong matching, interpolation, diagnostics and persistence boundaries. Preserve epoch equality and modular obstacle version ordering. Flag numeric owner ID conversions for Arena Block 3. |

Validate, normalize, compare, order, increment and encode `uint64` centrally. Avoid lexical ordering of decimal strings and lossy `tonumber` conversion. Keep `session_epoch` and obstacle versions as `uint32` with their own comparison rules. A private codec may decode a number through `2^32 − 1` or return `#`-prefixed digits above it. Test both representations and both descriptor paths. Preserve unrelated protobuf consumers during replacement.

D4.4–D4.8 and the [single D4 acceptance matrix](prediction-reconciliation-spec.md#decision-4-acceptance-matrix) cover the transition from these exact values to ACK-driven history.

## R-01 World progress

Option B extends D3.3–D3.5 without adding a state, public API or server change. This SDK review item is distinct from the server plan's R-01 on response scope.

**Option B approved.** Reuse the four states. The private reason for `AWAITING_STATE` is independent of operation purpose and adds no public API.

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

## R-02 Movement sequence initialization

Options B and B.2 extend D4.5 for initial sequence allocation. This SDK review item complements the server plan's R-02 on callback purpose. The [same-address test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L535-L595) covers rejoin with and without a token. The [UDP test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/v07_protocol_sync_test.rs#L316-L349) distinguishes rejoin from rebind. Those server checks establish the contract. Client acceptance remains pending.

The first matched Pong’s `server_tick` is a fixed lower time bound, including tick zero. A later Pong cannot shift the target. A delayed movement from a previous process can still arrive after that bound. Treat an isolated future ACK as invalid during normal operation. Preserve the original operation purpose and the independent deadlines throughout initialization.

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

## R-03 Compatibility profiles

Option B and policy B.2 keep D1's public API and separate identity, transport scope and optional features. The server plan's R-03 state machine still applies. The following versions are reference cases. Select by validated wire behavior without guessing a version from a timeout.

| Room and epoch | ID | `strict` | `legacy` |
|---|---|---|---|
| Both positive | Positive | `SCOPED_ID` | `SCOPED_ID` |
| Both positive | Missing or zero | `incompatible_server` | `SCOPED_NAME` |
| Both zero or omitted | Missing or zero | `incompatible_server` | `LEGACY_UNSCOPED` if the destination permits |
| Only one positive | Any | Discard | Discard |
| Both zero or omitted | Positive | Discard | Discard |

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

## R-04 Notifications and failures

Options B and B.2 extend D1.5. Apply this contract throughout admission, transport, synchronization and recovery. The server [distinguishes rejection scopes](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L607-L633), [reports a fatal disconnect](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L718-L752) and [can skip an oversized snapshot while continuing simulation](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L901-L929).

| Callback | Responsibility |
|---|---|
| `on_intent_rejected(reason)` | Rejection of a current-session gameplay intent. Preserve the binding. |
| `on_connection_lost(reason, context)` | Transport loss on a previously playable binding. Indicate whether automatic recovery will follow. |
| `on_reconnected(entity_id)` | Eligible restoration in `READY` with the player and properties already queryable, subject to original purpose. |
| `on_connection_failed(code, reason, context)` | Terminal failure of the operation, recovery or session identified by the context. |

Use sanitized display text for `reason` and stable codes for localization. Deliver an independent table for each loss or failure notification. Consumers accepting only the previous arguments continue to work.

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

**Context.** Use the original purpose for operation failures and `session` for an established binding. Set `operation` to one of `initial`, `explicit_resume`, `auto_reconnect`, `session` and `phase` to one of `admission`, `synchronization`, `transport`, `movement`, `obstacles`. Set `session_retained` only when a confirmed session survives, even in `AWAITING_STATE`. Set `retrying` only on loss starting automatic recovery, with `operation = "auto_reconnect"`. A pending explicit operation does not count as recovery of A. All terminal failures report `retrying = false`.

### SDK review R-04 acceptance matrix

In this matrix failure means one `on_connection_failed` with the given code. Loss denotes `on_connection_lost`. Retire only the affected operation or binding. Exercise terminal states with and without a retained session where applicable.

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

**Arena handoff.** In Block 3, show temporary gameplay rejection separately, display reconnecting only while retrying and refresh input on eligible recovery. Preserve a retained session after a failed replacement. Respect an explicit pending destination when the old session is lost. Return to the connection screen on final failure without a retained session or successor. Keep the D3.8 UI safeguard.

## RF-02 Deadline precedence

**Option B, variant B.2 and policy B.** Resolve by absolute deadline and scope with strict validity `now < deadline`. Apply the table only to exact ties competing for the same transition on the same binding. Admission has its own deadline. Preserve D3 durations and R-04 categories.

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
