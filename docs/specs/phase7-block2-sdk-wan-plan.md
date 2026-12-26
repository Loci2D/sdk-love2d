# Phase 7 · Block 2 — SDK implementation plan

**Draft for review · 2026-12-26 · Decisions 1–5 approved · Consolidated review · No implementation approved**

[ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md) · [Português](../adr/pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) · [Phase 7 spec](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-multi-room-and-wan-spec.md) · [Server handoff and acceptance matrices](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md)

## Baseline and evidence

- SDK `develop` at `abffc6a3a04bd33af379f7b11c7fa18e80ccea33`, reporting version `0.6.9`. The update from `4834d58` changed only the release workflow. Separate Lua 5.1 processes loading the existing text and binary descriptors both exposed just fields 1–3 on `ServerResponse`. Neither path can yet convey the new identity.
- [Server v0.7.1](https://github.com/Loci2D/loci2d/releases/tag/v0.7.1) and [PR #95](https://github.com/Loci2D/loci2d/pull/95) point to `4f7a1c30a341370bb951cde688445832c834c2ae`. All seven GitHub asset digests and all six entries in `SHA256SUMS.txt` matched. The Linux x86_64, Windows x86_64 and macOS arm64 archives contain the corresponding standalone binaries byte for byte. The published Linux binary verified the three synthetic v1/v2 fixtures. Windows and macOS execution remains untested here.
- The [wire schema](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto) keeps `SCHEMA_VERSION = 1`. `ServerResponse` adds room 4, epoch 5 and authoritative `uint64 entity_id = 6` relative to this SDK. Rooms, invites, capabilities, movement ACKs, snapshot ACKs, keyframe requests, fragments, obstacle recovery and Pong must also cross the Lua boundary. No SDK schema files were synchronized during planning.

## Existing behavior and ownership

| Surface at the SDK baseline | Gap and proposed owner |
|---|---|
| [Schema loader](../../loci/network/schema.lua) and [packaging](../../.github/workflows/release.yml) | Dynamic parsing takes precedence over the binary fallback. Verify each loaded descriptor independently. The loader depends on `pb` for both paths. Running a job labelled fallback alone cannot prove a wire round trip. Check candidate paths with and without a base directory and with a stale descriptor nearby. |
| [Protocol](../../loci/network/protocol.lua) | Generic sequence correlation records RTT before payload classification. Only world states and responses are dispatched. Validate the full envelope, route each payload and accept credentials only after validation. |
| [Connection and state](../../loci/init.lua) | `connect` resets state and closes the old socket. The first matching name claims ownership. Globals and obstacles are replaced on each update. Split pending operation, active binding and materialized world. |
| [Transport](../../loci/network/transport.lua) | Raw traffic refreshes activity before dispatch. Missing player triggers joins. A 400 ms heartbeat misses the idle delta ACK bound. Use separate handshake, transport and synchronization timers. |
| [Entity](../../loci/entity.lua), [obstacles](../../loci/obstacle.lua) and [buffer](../../loci/netcode/buffer.lua) | Materialize a complete accepted tick and independently versioned geometry before consumer callbacks. Keep authoritative data separate from predicted positions. |
| [Reconciler](../../loci/netcode/reconciler.lua) and [prediction](../../loci/netcode/prediction.lua) | Position error smoothing alone has no movement ACK history. Retire consumed inputs on scoped profiles and apply the R-07 correction path for the active mode. |
| [Stats](../../loci/telemetry/stats.lua) and [CSV](../../loci/telemetry/exporter.lua) | Feed only correlated Pong samples into transport RTT. Define missing samples and loss denominators, including rows during recovery. Preserve existing columns or document a migration. |

## Decision 1 — Approved public contract

Option B and policy 2 are approved for planning. The [bilingual ADR](../adr/en/0004-local-identity-session-and-wan-sync.md#approved-decision-1--public-api-and-compatibility) defines the eight requirements. No SDK implementation is authorized by this approval.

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

## Decision 2 — Approved replacement model

Options B and B.1 preserve one public SDK instance. A is the active session, B is the pending operation and C is an optional successor to B. The commit point is the first fully validated success of the current attempt. At that instant B owns the public session and enters `AWAITING_STATE`. Readiness requires a subsequent complete matching state and SDK R-02 sequence initialization when applicable. A valid legacy handshake follows decision 1 and defers name resolution to that state.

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

## Decision 3 — Approved timing and capacity policy

Option B extends ADR 0002 for B2-03. Use the [approved budgets](../adr/en/0004-local-identity-session-and-wan-sync.md#approved-decision-3--deadlines-retries-and-memory) as the initial MVP settings. Keep the [server handoff](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#r-03) as the behavioral contract. Decision 5 defines calibration and acceptance thresholds. Record any proposed changes against measured traces.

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

## Decision 4 — Approved identifiers and movement history

Options B for 4.1 and 4.2 follow [ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#approved-decision-4--identifiers-and-movement-reconciliation) and [ADR 0022 §3](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md). Apply exact values from descriptor loading through public lookup. Reconciliation depends on committed state and the movement-specific ACK.

**Planning evidence.** Isolated Lua 5.1 and LuaJIT probes used the local native module and the server v0.7.1 text schema. Default decoding collapsed adjacent IDs `9007199254740992` and `9007199254740993` and yielded `-1` for `18446744073709551615`. With `int64_as_string` the large IDs and movement ACKs round-tripped exactly using the library prefix. Passing unprefixed large decimal strings directly to the encoder lost precision in tested cases. Repeat with both synchronized descriptors and packaged libraries during implementation.

| Requirement | Implementation boundary and evidence |
|---|---|
| D4.1 · Exact values | Centralize validation, normalization, equality, unsigned ordering, checked increment and encoding. Public IDs use numbers from 0 through 9,007,199,254,740,991 and canonical decimal strings from 9,007,199,254,740,992 through 18,446,744,073,709,551,615. Reject unsafe numeric input and out-of-range text before conversion. Normalize every lookup and public return consistently. |
| D4.2 · Codec isolation | Use [the library's string mode](../../lib/src/pb.c#L352) in an isolated SDK context. Normalize numeric and prefixed results. Restore the private prefix on large decimal text before encoding. Check both loaders, candidate failure and an unrelated protobuf consumer. |
| D4.3 · Field audit | Cover entity and room keys, handshake, sequences, tick ordering, delta baselines, timestamps, ACKs, Pong matching, interpolation, diagnostics and persistence boundaries. Preserve epoch equality and modular obstacle version ordering. Flag numeric owner ID conversions for Arena Block 3. |
| D4.4 · Commit | On scoped bindings advance movement retirement only from the consistent ACK of a complete, validated and applied snapshot. Keep snapshot ACK, response correlation, Pong statistics and movement history independent. |
| D4.5 · Scope | Track movement sends within the confirmed binding. Prevent future, stale, duplicate, non-movement and wrong-epoch values from advancing retirement. Preserve continuity for active same-address rejoin. Clear old history, gap bounds and ACKs on grace resume, rebind and new admission. |
| D4.6 · Time and replay | Record simulated time intervals for movement and destination commands. Account for retransmissions without integrating elapsed time twice. Retire commands through the valid ACK even on Lua refusal. In replay-capable R-07 modes reapply eligible later intervals over authoritative state before ADR-0001 smoothing. Retain ADR-0003 stop behavior and the 500 ms prediction horizon. |
| D4.7 · Bounded degradation | Limit pending history to 256 movements and 2 s per binding. On eviction of unacknowledged work retain the highest discarded sequence and update it across further gaps. Continue authoritative play with prediction suspended. Resume only on a committed state whose valid ACK covers the gap, with intact remaining history and normal prediction eligibility. Do not force reconnect or assume keyframe receipt repairs input history. |
| D4.8 · Evidence | Record maximum pending count and age, discarded sequence coverage, correction magnitudes and time in authoritative fallback. Exercise the matrix below on Lua 5.1 and LuaJIT with text and binary descriptors. Include extracted-package coverage and independent expected wire bytes. |

### Decision 4 acceptance matrix

| Case | Expected observation | Coverage |
|---|---|---|
| Numeric boundaries | Test 0, 1, both sides of 2^32, 2^53 and 2^63, and the uint64 maximum. Verify wire bytes, public type, equality, numeric order, increment and overflow handling. Apply field-specific zero semantics. | K1, K7 |
| Adjacent large IDs | Use 9007199254740992, 9007199254740993 and 9007199254740994 together. Distinct keys survive lookup, namesakes, swapped order, callbacks, updates and removal. No public `#` prefix. | K1, K6, K8 |
| Invalid or imprecise input | Reject unsafe Lua numbers, fractions, negatives, malformed decimals and values above the maximum. Exercise exact room selection and return through `get_room_id()`. | K1, K4 |
| Shared protobuf process | Load both descriptors separately, then fail a replacement while A and an unrelated protobuf user remain active. Verify original options and exact re-encoding. | K1, K4, K7 |
| Large sequence and tick comparisons | Cross the numeric boundary for baseline, packet sequence, movement ACK and Pong. Check exact correlations and separate uint32 epoch and obstacle wrap rules. | K2, K5 |
| Missing or conflicting fragment | No retirement before complete atomic application. Older ticks, late fragments and conflicting ACKs cannot advance the movement history. | K2, K5 |
| Interleaved traffic | Send moves 100 and 102, ping 101, action 103, turn 104 and stop 105. Movement ACK 102 retires only moves through 102. Replay eligible intervals for 104 and 105 once. | K5, K8 |
| Invalid ACK progression | Repeat, regress, exceed the last movement, use a non-movement sequence or change the epoch. Verify no false retirement or regression. | K4, K5 |
| Refusal, stop and recovery | Include stun, destination movement, keepalives and redundant stops. Consumed Lua-rejected commands stay retired after recovery. Repeated sends never multiply elapsed displacement. | K5, K8 |
| Binding transition | Preserve movement continuity on active same-address rejoin despite delta reset. Grace resume, rebind and fresh admission invalidate previous history and delayed ACKs. | K3, K5 |
| Independent limits | Test 255, 256 and 257 pending sends and ages just below, at and above 2 s. Exercise the 500 ms prediction horizon separately. Verify bounded storage, authoritative fallback and session continuity. | K5, K8 |
| Multiple evictions and recovery | A keyframe with insufficient ACK leaves prediction suspended. Further eviction advances the required bound. A covering ACK on applicable state with intact suffix permits normal prediction without another join or reconnect callback. | K2, K3, K5, K8 |

## Decision 5 — Approved WAN acceptance and calibration

Option B separates mandatory correctness, empirical thresholds and diagnostics. Follow [ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#approved-decision-5--wan-acceptance-and-calibration). The implementation must satisfy the contractual limits from the outset. Calibrate the initial empirical thresholds below, document any changes with evidence and obtain approval before freezing the acceptance configuration. All measurements and test results remain pending.

**G1 · Functional correctness.** Require 100% of the existing SDK suite and K1–K8 to pass. Fail on any wrong identity, cross-room or cross-epoch contamination, partial snapshot commit, tick or ACK regression, incorrect or repeated callback, replay of consumed input, credential disclosure, runtime failure or breach of decisions 2–4. Exercise these guarantees throughout the applicable fault scenarios, including stress.

**G2 · Network profiles and G3 · Correction limits.** Values for jitter, loss and reordering apply independently in each direction. The table lists nominal round-trip time and the base delay to inject on each leg. Measure effective RTT. Stress also exercises loss bursts and 6.2 s outages. Distinguish link interruption from an application pause.

| Profile | RTT (ms) | One way (ms) | Jitter (ms) | Loss | Reordering | P95 (world_units) | P99 (world_units) | Max (world_units) | Unwarranted hard snaps |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| LAN control | 0 | 0 | 0 | 0% | 0% | ≤ 2 | ≤ 4 | ≤ 10 | 0 |
| Light WAN | 80 | 40 | ±5 | 1% | 1% | ≤ 4 | ≤ 8 | ≤ 20 | 0 |
| Nominal WAN | 100 | 50 | ±15 | 3% | 2% | ≤ 6 | ≤ 12 | ≤ 30 | 0 |
| Adverse WAN | 120 | 60 | ±25 | 5% | 5% | ≤ 9 | ≤ 18 | ≤ 45 | 0 |
| Stress | 180 | 90 | ±45 | 12% | 5% | Diagnostic | Diagnostic | Diagnostic | Diagnostic |

Use the SDK reference scenario at 3 world units per tick and 30 Hz. Sample the Euclidean distance in world units between the pre-correction prediction and the authoritative position after replaying eligible input intervals to the same instant, before ADR-0001 smoothing. Report teleports, respawns, knockback and other forced displacements separately. Record time in prediction fallback alongside errors. Stress retains mandatory correctness and recovery checks.

**G4 · Recovery and telemetry.**

| Check | Acceptance evidence |
|---|---|
| Transport RTT | Absolute error ≤ 1 ms against the deterministic clock reference. Subtract server hold once. Zero samples from unrelated messages. Report observed real UDP timing separately. |
| ACK and interpolation | At most 200 ms between idle snapshot ACKs with deltas and regular updates. Adaptive WAN interpolation within 66–120 ms. Retain a LAN control. |
| Isolated loss | Keyframe recovery P95 ≤ 1 s and obstacle recovery P95 ≤ 1.5 s. Count recovery only on usable atomic state or complete geometry. |
| Finite repair | Enforce 5 s per repair under D3.5–D3.6. Record fault injection, restored delivery, first detection, requests and completion or failure. Restoration of delivery cannot renew the deadline. |
| Outcome | Require 100% full recovery in controlled recoverable cases. Exercise persistent loss separately and verify bounded failure. No unbounded queue or history growth. |

**G5 · Execution levels.** Each row applies per runtime and configuration selected for the suite. Durations are simulated. Measure wall-clock cost separately for CI planning.

| Suite | Runs per profile | Duration per run | Runs across five profiles | Purpose |
|---|---:|---:|---:|---|
| Smoke | 3 | 30 s | 15 | Development CI |
| Full | 20 | 120 s | 100 | Required before merging the implementation |
| Extended | 50 | 300 s | 250 | Calibration and release preparation |

| Requirement | Work and evidence |
|---|---|
| D5.1 · LAN | Capture v0.6.9 and candidate behavior and cost on shared workloads. Document differences in available features and instrumentation. |
| D5.2 · Method | Specify formulas, units, sample points, warm-up, denominators, exclusions and percentile method before testing. Retain per-scenario, per-run statistics and raw sample counts. Separate missing samples from zero error. |
| D5.3 · Repeatability | Capture seeds and actual packet schedules in both directions for jitter, loss, reordering, duplication and bursts. Replay the same schedules on Lua 5.1 and LuaJIT. |
| D5.4 · Freeze | Use disjoint calibration and final seeds. Version the approved profiles, measurement method, thresholds and configuration before the final run. Preserve failed results and document any change and approval. |
| D5.5 · Distribution | Check the extracted SDK outside the checkout, text and binary descriptors separately, published v0.7.1, actual UDP, single-room and RoomManager modes. |
| D5.6 · Capacity | Measure Lua heap, sockets, packet counts, bytes, queue occupancy, assemblies, movement history and time per update under prolonged saturation. Calibrate and freeze the R-06 budgets for D3.7 polling and queues before final acceptance. |
| D5.7 · Artifacts | Produce the four SDK R-05 artifacts and verify complete-run integrity. Include exact versions, commits, commands, parameters, seeds, fault schedules, percentiles and failures. Sanitize secrets in all outputs. |
| D5.8 · Handoff | Isolate the continued-movement regression at SDK level. Reserve both maps, zero `sdk_server_kept_moving`, zero `out_of_bounds`, zero replay divergence, verified replay capture, real Pong CSV and remote 3v3 playtest for Arena Block 3. |

### Decision 5 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| Existing suite, protocol and session matrices | All mandatory cases pass with zero G1 violations. | G1 · K1–K8 |
| LAN baseline and matched movement traces | Identify shared scenarios and feature differences. Report candidate cost and correction distribution for each run. | G2, G3 · D5.1–D5.2 |
| Controlled network schedule | Show the injected direction, actual delivery order, effective RTT and reproducible fault trace on both runtimes. | G2 · D5.3 |
| Prediction, movement refusal and stops | Compare pre-smoothing residuals against the frozen profile limits. Separate forced moves and authoritative fallback. | G3 · D4.6–D4.8 |
| Isolated keyframe and obstacle loss | Record usable restoration, P95 and deadline compliance for each repair type. Verify completeness against expected state. | G4 · D3.5–D3.6 |
| Persistent loss, stall and saturation | Distinguish bounded failure from recoverable faults. Verify memory, progress and release of pending work. | G1, G4 · D3.7, D5.6 |
| Transport measurement | Inject unrelated traffic and delayed Pongs. Check deterministic RTT error, idle ACK gaps, adaptive delay and real UDP evidence separately. | G4 · D3.3 |
| Frozen full suite and package | Record all profiles, configurations, repetitions, approvals and sanitized artifacts. Keep release calibration and Arena QA separately identifiable. | G5 · D5.4–D5.8 |

## SDK review R-01 — Snapshot progress after READY

Option B extends D3.3–D3.5 without adding a state, public API or server change. This SDK review item is distinct from the server plan's R-01 on response scope. Apply the [ADR recovery policy](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-01--snapshot-progress-after-ready) in delivery slices 3–6.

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

## SDK review R-02 — Movement sequence after restart

Options B and B.2 extend D4.5 for initial sequence allocation. This SDK review item complements the server plan's R-02 on callback purpose. Follow [ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-02--movement-sequence-after-restart). The [same-address test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L535-L595) covers rejoin with and without a token. The [UDP test](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/v07_protocol_sync_test.rs#L316-L349) distinguishes rejoin from rebind. Those server checks establish the contract. Client acceptance remains pending.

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

## SDK review R-03 — Compatibility and reconciliation

Option B and policy B.2 keep D1's public API and separate identity, transport scope and optional features. Use the [ADR classification table](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-03--compatibility-and-reconciliation) on correlated successes. The server plan's R-03 state machine still applies. The following versions are reference cases. Select by validated wire behavior without guessing a version from a timeout.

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

## SDK review R-04 — Asynchronous failures and callbacks

Options B and B.2 extend D1.5. Use the [ADR callback contract](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-04--asynchronous-failures-and-callbacks) throughout admission, transport, synchronization and recovery. The server [distinguishes rejection scopes](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L607-L633), [reports a fatal disconnect](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L718-L752) and [can skip an oversized snapshot while continuing simulation](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L901-L929).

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

## SDK review R-05 — QA telemetry integrity

Options B and B.1 extend D5.7 under the [ADR capture contract](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-05--qa-telemetry-integrity). Keep the [production ring](../../loci/telemetry/stats.lua#L97) and provide a separate, optional incremental collector for the headless suite. Fix the [existing exporter](../../loci/telemetry/exporter.lua#L8-L77) in the same work item.

**Planning evidence.** At the SDK baseline, a Lua 5.1 export of 9,000 synthetic samples retained rows 1,801–9,000. At 18,000 it retained 10,801–18,000. A write control against a full device failed while the exporter returned a path and count. [Current snapshot telemetry](../../loci/init.lua#L404-L422) also precedes stale-tick rejection. A received packet, a committed state and an eligible correction can have different counts. Repeat these checks against the implementation.

| Requirement | Implementation boundary and evidence |
|---|---|
| R-05.1 · Production export | Preserve the 7,200-row default ring, HUD, F4, configurable export and public API. Check actual output results including delayed failures at flush or close. Cover native I/O and the LÖVE fallback. Surface errors through the existing failure path without success messages. |
| R-05.2 · Optional QA collection | Attach an internal, injectable collector at actual SDK observation points. Keep production independent of QA files and preserve identical simulation outcomes with capture disabled or enabled on the same controlled trace. |
| R-05.3 · Batches | Bound each batch at 256 records and 256 KiB of serialized data. Flush at the first limit, at most 1 s of simulated time with pending data, and at finalization. Flush before a row would overflow. Treat a record that cannot fit safely as an explicit collection failure. Keep one continuous file per series. |
| R-05.4 · Sampling | Assign contiguous collection ordinals per series, independent of server ticks, before buffering. Distinguish datagrams, snapshot commits, correlated Pong measurements, reconciliation and recovery. Count real duplicates and reordering in transport data without inventing additional commits or RTT samples. |
| R-05.5 · Integrity | Reserve an exclusive run directory. Check open, write, flush, close, readback and final publication of temporary `.partial` files. Compare produced, written and reread counts per series and verify ordinal continuity, record shape and aggregates. Never overwrite a previous run or accept an incomplete set. |
| R-05.6 · Verdict | Issue `PASS` only for complete valid evidence meeting the criteria, `FAIL` for complete valid evidence of a failed criterion and `INVALID` for missing, insufficient, truncated, interrupted or inconsistent evidence. Preserve observed failures even if integrity fails. Both adverse outcomes block required CI. The supervising runner must detect missing completion independently of the writer. |
| R-05.7 · Measurement | Account separately for simulated elapsed time, real processing time and collector overhead including I/O. Compute complete-run statistics without retaining all rows during simulation. Preserve exact decimal uint64 fields, explicit unavailable metrics under R-03, and sanitized outputs including temporary files and errors. |
| R-05.8 · Reproduction | Execute the matrix below. Independently recompute totals, maxima, percentiles and verdict from the collected data and the frozen methodology. Check seed isolation and agreement across all four artifacts. |

**Per-run publication.** Keep each stream incremental. Finalize and verify the two CSV files before reporting completion. Publish the validated summary and use `results.json` as the last completion record. The runner checks all four artifacts for a completed run. A write failure can leave no readable verdict. A missing or inconsistent completion record must yield `INVALID` in the runner even in that case. Retain whatever diagnostic data was written safely.

| Final file | Required contents |
|---|---|
| `summary.md` | Human-readable profile, revisions, seed, outcome, passed and failed criteria, percentiles, maxima and integrity report. |
| `results.json` | Format version, effective configuration, runtime, descriptor, exact revisions, commands, parameters, seeds, fault schedule references, counts by series, aggregates, completion status, verdict and causes. |
| `telemetry.csv` | Ordered numerical samples with collection ordinal, type, monotonic time, tick where available, valid RTT and jitter, pre-smoothing correction, history occupancy, interpolation delay, prediction availability and queue occupancy. Include R-08.7 update and history samples. |
| `events.csv` | Ordered, timed records of fault injection and actual delivery, admission, resume, state transitions, drops, fragment handling, keyframe and obstacle recovery, synchronization loss, callbacks and terminal outcomes. Include RF-02.7 deadline decisions, R-08.7 resource events, ordinals and scope sufficient for correlation without secrets. |

### SDK review R-05 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 7,199, 7,200 and 7,201 source records | Production retains the most recent 7,200 at most, in order. QA preserves every record, including the first. | R-05.1, R-05.4 |
| 9,000 and 18,000 records across ring wraps | Verify full QA series and high errors deliberately placed at the start. Production first retained ordinals are 1,801 and 10,801. | G5, D5.7 |
| Record, byte and simulated-time boundaries | Test below, at and above each limit independently. End with an incomplete batch. Verify no unbounded queue, hidden loss or duplicate write. | R-05.3, D5.6 |
| Fragments, reordering, duplicate packets and Pongs | Count each observation in the appropriate population. One committed snapshot cannot produce multiple corrections due to transport duplication. | K2, G4 |
| Unavailable legacy measurements and large ticks | Preserve unavailable versus measured zero and adjacent uint64 values beyond double precision through export and readback. | D4.3, R-03.7 |
| Unwritable path, full device, failed flush or close | Production never reports false success. QA reports `INVALID` through the runner even if the writer cannot persist the verdict. | R-05.1, R-05.6 |
| Truncation, dropped or repeated ordinal, malformed row | Detect corruption even when the total row count matches. Preserve diagnostics and reject the run as `INVALID`. | R-05.5, R-05.6 |
| Interrupted run or publication error | Stop during capture and between file publications. Missing completion or a partial set cannot pass. Retain recoverable evidence. | R-05.5, R-05.6 |
| Consecutive seeds and repeated run identifiers | Reset counts, timers and aggregates. No shared output, overwrite or accidental reuse of a prior verdict. | D5.3, R-05.5 |
| Collector overhead under saturation | Compare identical simulated traces with and without collection. Measure peak batch usage and elapsed I/O separately from SDK processing. | D5.6, R-05.7 |
| Valid success, valid regression and insufficient evidence | Independently recompute outcomes `PASS`, `FAIL` and `INVALID`. Only the first permits mandatory acceptance. Review final and partial artifacts for secret leakage. | G1, K6, D5.7 |

## SDK review R-06 — Reusable QA and acceptance methodology

Option B implements the [measurement protocol in ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-06--reusable-qa-and-acceptance-methodology). Keep G1, evidence integrity, measurement rules, minimum counts, required configurations, finite recovery and UDP integration mandatory. Calibrate G3, coverage, recovery targets and resource budgets. Stress visual quality and coverage, host performance and real UDP latency are diagnostic. Keep contractual checks active during stress and warm-up.

| Requirement | Implementation and evidence |
|---|---|
| R-06.1 · Units | Capture pre-correction prediction and the D4 reconciled position for the active R-07 mode at the same instant once per new eligible atomic commit. Compute `E_world = hypot(x_pred − x_reconciled, y_pred − y_reconciled)` before smoothing or visual clamps, independently of display resolution and zoom. Predeclare forced displacements. Retain them separately. |
| R-06.2 · Statistics | Use ascending one-based nearest rank `X[ceil(p × N)]` without intermediate rounding. Publish P50, P95, P99, maximum and included/excluded counts by cause. Apply G3, snaps and coverage per run. Check every valid deterministic RTT, deadline and functional invariant. Never average percentiles, trim outliers or combine seeds to hide a failure. |
| R-06.3 · Sampling | Start the G5 movement clock at first usable state. Include 5 s of warm-up in the duration. Keep all records and exclude warm-up only from movement quality statistics. Check resources from startup and measure connection operations from invocation. Treat insufficient required evidence as `INVALID`, preserving observed defects. |
| R-06.4 · Coverage | Integrate simulated durations, `100 × T_active_during_eligible / T_expected`. Use independent eligibility intervals. Count unexpected pauses, missing state, saturation and failed recovery inside them as unavailable. Record durations by cause. Initial floors for LAN, light, nominal and adverse are 99%, 98%, 95% and 90%. Missing required denominator is invalid. Deliberately disabled prediction is unavailable by design only on designated scenarios. |
| R-06.5 · Recovery | Run independent episodes from healthy state on dedicated traces. Finish or record failure and reset before the next fault. Retain per-run evidence. Pool raw times only by repair type, scenario, profile, suite and configuration, including runtime and descriptor. Five episodes per type per seed yield 100 full and 250 extended. Smoke P95 is diagnostic. Enforce 100% controlled recovery and all individual deadlines at every level. |
| R-06.6 · Network and execution | Freeze G2 profiles, versioned directional traces, generator parameters, seeds, runtimes and loaders. Explicit reorder is additional to jitter. Log scheduled and observed delays, loss, jitter, order, duplicates and bursts. Replay the same schedule across runtimes without depending on matching random generators. For each correlated simulated Pong compare RTT to independent actual send, delivery and processing times less `server_hold_us` once, within 1 ms. Reject invalid samples also in real UDP tests. |
| R-06.7 · Capacity and calibration | Apply both count and payload limits below across the SDK instance with fair service to both sockets. Record occupancy, additional latency, peak Lua heap, update cost, timer progress and internal drops separately from injected loss. Calibrate on separate seeds. Document, approve and freeze method, scenarios, thresholds, budgets and schedules before blind acceptance. Preserve failed trials. Any adjustment needs evidence, approval and a fresh acceptance set. |
| R-06.8 · Independent verdict | Recompute metrics and verdict outside the SDK from R-05 `telemetry.csv`, `events.csv` and frozen inputs. Check both `summary.md` and `results.json` against the reconstruction. Verify episode counts and suite-level criteria independently of run completion. Require complete evidence and all mandatory checks for `PASS`. Valid regressions yield `FAIL`. Missing or inconsistent evidence yields `INVALID`. Both block acceptance. |

**Recovery clocks.** Record `t_fault`, `t_detected`, `t_request` (first actual request), `t_link_restored` and `t_recovered` or terminal failure. Report detection and first-request delay relative to the fault, total outage `t_recovered − t_fault` and primary recovery time `t_recovered − t_link_restored`. For isolated loss use the scheduled drop as restoration. Natural recovery may have no request. Preserve that absence. Stop timing only on a usable atomic world for keyframes or complete expected geometry for obstacles. Require full and extended P95 ≤ 1 s and ≤ 1.5 s respectively. Keep D3's 5 s and six sends from each repair's own start across restoration. Record persistent outage as a separate bounded-failure test. Distinguish infrastructure failure from failed recovery.

**Execution matrix.** Smoke and full each require all four combinations of Lua 5.1 and LuaJIT with `.proto` and `.pb`. Extended requires Lua 5.1 with `.proto` and LuaJIT with `.pb` at minimum for calibration and release, plus other combinations affected by changes to loaders or runtimes. Full is mandatory before implementation merge. Main totals multiply five profiles by G5 runs and required configurations. Budget separately for recovery, compatibility, saturation, additional scenarios and D5.5 real UDP runs.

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

Keep the D3 and D4 ceilings of two sockets, two assembling ticks, 256 pending movements and 32 outstanding Pings. Test count and byte limits independently. The R-05 collector has separate budgets.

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

### SDK review R-06 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| Common instant, different zoom and smoothing | A six-unit residual at 3 units/tick and 30 Hz stays six units, two ticks and approximately 66.67 ms. Missing reference speed leaves normalized metrics unavailable. | R-06.1, GEN3 |
| Known ordered series, ties and one extreme | Check rank, maximum and inclusion of an unlabelled extreme. Keep predeclared teleport, respawn and knockback separate. A failing seed cannot be offset by other seeds. | R-06.1–2, G3 |
| Warm-up and sample boundaries | Verify below, at and above each minimum. An early protocol error still fails. Duplicate fragments and empty windows cannot manufacture samples. | R-06.3, G1 |
| Denominator and missing prediction | Independently schedule inactivity, incapacitation or forced motion. A stall inside expected movement lowers coverage. Disabling prediction cannot pass a required profile. Distinguish zero, unavailable and invalid. | R-06.4, GEN5 |
| Recovery populations | Verify separate keyframe and geometry P95 at the minimum count and insufficient evidence one episode below it. Never merge runtimes, types or profiles. | R-06.5, G4 |
| Drop, restored link, natural repair and persistent loss | Verify both clocks, absent request, usable completion and independent absolute deadlines. A failed controlled episode cannot disappear from the verdict. | R-06.5, D3.5–6 |
| Identical directional traces | Compare injected and observed data on both runtimes. Isolate jitter-induced order changes from explicit reordering. Check every valid RTT against the independent clock including server hold. | R-06.6, G2 |
| Configuration and distribution | Check all mandatory combinations and minimum totals. Exercise the extracted package against published v0.7.1 over real UDP in single-room and RoomManager modes. Verify correlation and zero false samples. | R-06.6, D5.5 |
| Sustained pressure on both sockets | Cross each count and byte boundary with fragmented keyframes, obstacle bursts and application pauses. Verify progress on both sockets, heartbeat, watchdog, ACKs, bounded queues and attributed drops. | R-06.7, D3.7 |
| Freeze and rerun | Detect overlapping calibration and acceptance seeds, altered thresholds or missing failed runs. Reproduce identical frozen fault schedules and retain all attempts. | R-06.7, D5.4 |
| Independent evaluator | Feed known synthetic records, alter a published percentile or verdict and remove samples. Verify agreement on valid success and regression, and rejection of inconsistent or insufficient evidence. | R-06.8, R-05 |
| Two games without Arena | Run the standalone reference and a second generic workload with different rate, scale and movement. Reuse the same runner, simulator, collector and evaluator. Change scenario inputs and empirical criteria only. | GEN1–GEN8 |

## SDK review R-07 — Custom prediction and ACK replay

Option B, variant B.2 extends ADR 0001. Follow the [mode table in ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-07--custom-prediction-and-ack-replay). This is SDK-local reconciliation. Keep server v0.7.1, protobuf and `.loci` unchanged. Document the optional API in SDK usage material during implementation. Arena remains an independent Block 3 consumer.

| Requirement | Implementation boundary and evidence |
|---|---|
| R-07.1 · Compatibility | Preserve [`set_prediction_handler(fn)`](../../loci/init.lua#L151), the live `fn(entity, dx, dy, dt)` call and order, and `nil` restoring defaults. Keep scoped tracking, ACK retirement and bounded history with this handler. Use ADR-0001 positional correction without invoking it during replay or substituting default motion. Keep R-03 unscoped correction across modes. Follow RF-01 for changes and isolation. |
| R-07.2 · Explicit model | Introduce `loci.set_prediction_model(model)` separately. Capture context on the live path. Use the same `simulate(state, input, dt, context)` on isolated state live and during replay, returning a new kinematic state. Require deterministic results without I/O, gameplay or audiovisual events, wall clock, uncontrolled randomness, mutable global reads or external writes. Only one mode integrates motion. |
| R-07.3 · Captured inputs | Associate each simulated interval with the movement sequence and effective `dt`, direction or destination, speed, restrictions, physics data and required geometry. Isolate `capture_context` output from future writes. Retain bounded immutable data or resolvable versions. Never recapture during replay, consult the live world or retain whole-world snapshots. |
| R-07.4 · Policy | Audit [immediate velocity](../../loci/init.lua#L273), [prediction gates and obstacle resolution](../../loci/netcode/prediction.lua#L137) and [movement retries](../../loci/network/transport.lua#L171). Preserve default and existing-handler conventions for death, stun, paralysis, dash and speed. Respect custom controls on live movement and retries, custom velocity and collision ownership. Keep all SDK session, readiness, generation, horizon and continuity checks mandatory. |
| R-07.5 · Rebuild | On an applicable atomic commit, retire acknowledged movements including Lua refusals. For replay-capable scoped sessions, start with authoritative kinematics, replay the eligible suffix in order once per reconstruction and smooth only the residual. Count simulated time independently of sends. Resolve each collision once. With prediction disabled keep server presentation without local input simulation. |
| R-07.6 · Missing context | Discard partial results. Record the reason and affected sequence range under D4.7, retain the session and suspend prediction while presenting authoritative state. Recover only with an applicable covering ACK, intact suffix and normal eligibility. Never guess historical data or switch physics to fill a gap. |
| R-07.7 · Capacity | Keep 256 pending movements, 2 s retention and a 500 ms horizon. Independently bound and instrument interval count, retained context memory including referenced data, and replay work. Measure peaks, update time and fallback duration across update rates. Use R-08 for the initial ceilings and distinct data and work exhaustion rules. Calibrate and freeze budgets under R-06 before acceptance. |
| R-07.8 · Independent evidence | Run the matrix below on Lua 5.1 and LuaJIT with `.proto` and `.pb`. Use the standalone R-06 reference and a second generic acceleration/deceleration model. Capture mode, profile, live and replay counts, resource usage, coverage, fallback causes and errors with R-05. Compare against independent expected states without Arena. |

### SDK review R-07 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| Default motion and a turn | Compare a known authoritative anchor plus the pending suffix to an independent result before smoothing. Apply the visual residual once. | R-07.5, D4.6 |
| Existing handler with an observable counter | Preserve live arguments and update ordering. Scoped ACKs retire entries without extra calls, duplicated effects or default replay. Clearing with `nil` restores default motion. | R-07.1, R-03.4 |
| Generic acceleration and deceleration | Reproduce successive position and velocity from identical starting conditions. Confirm that immediate default velocity cannot override model physics. | R-07.2, R-07.4, GEN7 |
| Mutable environment | Change speed, restrictions, other entities and geometry after capture. With retained context replay the original environment. Verify no recapture, live reads, external writes or duplicated events. | R-07.2–3 |
| Obstacles and control policy | Verify a single collision response per step, custom gates on retries, preserved conventional gates in the old paths and mandatory synchronization gates for all models. | R-07.4–5, R-01 |
| Direction, destination, Lua refusal and stop | Retire rejected but consumed inputs. Vary frame lengths and include keepalives, retransmissions and redundant stops. Preserve exactly the applicable simulated duration. | R-07.5, D4.4–6 |
| Duplicate, stale, future, foreign and partial ACK evidence | No false retirement or double integration. A newer valid state with the same ACK can reconstruct its suffix from the new anchor. | R-07.5, K2, K5 |
| Context lost mid-reconstruction | Make a referenced geometry version unavailable. Publish no partial result. Observe authoritative fallback and a diagnostic. Insufficient ACK cannot resume prediction. A covering ACK with intact suffix restores eligibility. | R-07.6, D4.7 |
| One held movement at high update rates | Stress interval count, retained memory and replay work independently of pending send count. Exercise each frozen limit on both sides and at equality. Verify bounded fallback and progress. | R-07.6–7, R-06.7 |
| Prediction disabled and unscoped compatibility | No local integration when disabled. No ACK-dependent queue or replay for any `LEGACY_UNSCOPED` mode. Keep these scenarios distinct from mandatory prediction coverage. | R-07.1, R-07.5, R-06.4 |
| Rejoin, grace resume, rebind and replacement | Preserve eligible history on active same-address rejoin. Invalidate obsolete intervals and contexts on changed binding. A pending replacement cannot consume the active session's history. | R-07.3, D2.5, K5 |
| Reusable evidence | Run both standalone scenarios without Arena. Check costs, coverage and raw errors by mode. Recompute the expected trajectory independently across all four runtime/descriptor combinations. | R-07.8, GEN7–GEN8 |

## SDK review R-08 — History limits and replay cost

Option B follows the [R-08 decision and rationale](../adr/en/0004-local-identity-session-and-wan-sync.md#consolidated-review-r-08--history-limits-and-replay-cost). Preserve local simulation cadence. Apply the initial inclusive limits below to replay-capable R-07 paths, independently of D4's 256 movements, 2 s retention and 500 ms horizon. Calibrate and freeze under R-06. Never create an ACK-dependent queue in `LEGACY_UNSCOPED` or run replay for the old handler or disabled prediction.

| Resource | Initial inclusive ceiling | Scope |
|---|---:|---|
| Retained intervals | 512 | Per binding |
| Data in one context | 4 KiB | Per context |
| Historical context data | 256 KiB | Per binding |
| Replay integrations | 1,024 | Per `loci.update(dt)` call across all reconstructions |

| Requirement | Implementation boundary and evidence |
|---|---|
| R-08.1 · Independent accounting | Track movement count, age, intervals, per-context and aggregate data, and steps separately. Check capacity before exceeding a limit. Charge every replay integration attempted, including abandoned work. Reset work only on a new SDK update, never per snapshot, socket or generation change within it, including RF-01 model switches. |
| R-08.2 · Time | Keep actual ordered `dt` and inputs. Never merge adjacent intervals automatically or impose fixed steps in the MVP. Compare acceleration over two steps against a single combined step to detect changes to the original integration. |
| R-08.3 · Context | Define a bounded, size-verifiable isolated representation before implementing capture. Reject functions, closures, cycles, live entities, mutable references, world copies and unverifiable structures. Account for retained immutable resources and version handles with explicit ownership and release through the last reference. Document the sizing rule and measure actual Lua heap separately. |
| R-08.4 · Cause | Reject invalid or excessive context with diagnostics. If required data is unavailable or evicted, advance the D4.7 gap bound through the affected movement and apply R-07.6. If only work runs out, retain intact history and allow retry on the next eligible update without a new ACK. Recheck continuity and readiness at retry. |
| R-08.5 · Publication | Stage replay separately from the committed world and its ACK. On exhaustion discard incomplete local results, present applicable authoritative state and never smooth a partial residual. Restart from the applicable anchor with the eligible suffix. A complete replay uses R-07 smoothing once. |
| R-08.6 · Liveness | Maintain heartbeat, snapshot ACK, watchdog, both repair schedules and fair candidate service under D2, D3, R-01 and R-06.7. Preserve the binding and callback rules under R-04. Exhausting local replay work alone cannot initiate a join, a reconnect or a wait for world progress. |
| R-08.7 · Evidence | In `telemetry.csv` record intra-update peaks for movement and interval counts, retained bytes and oldest age, plus steps per update and reconciliation time. In `events.csv` record resource-specific exhaustion, gap bounds and fallback transitions. Publish peaks, counts, elapsed fallback by cause and coverage in `results.json` and `summary.md`. Recompute independently. Count unavailable time under R-06.4 and never invent a zero error for a skipped reconstruction. |
| R-08.8 · Calibration | Exercise 30, 60, 120, 144 and 240 Hz client updates plus variable timing independently of server rate. Use both R-06 scenarios, test limits independently below, at and above each ceiling and record actual CPU and heap costs. Keep this focused calibration separate from G5 main totals. Repeat boundary cases against the frozen values. |

### SDK review R-08 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| Held direction and frequent turns | Compare simulated intervals with actual movement sends including keepalives. At 240 Hz, 2 s of uninterrupted simulation yield 480 steps before retirement. Vary client rate while preserving server progress. | R-08.1, D4.6 |
| 511, 512 and 513 required intervals | Isolate count from age, movement and byte ceilings. Cover overflow without retaining excess data. Test the D4 movement, age and horizon boundaries separately. | R-08.1, D4.7 |
| Variable steps and acceleration | With zero initial speed, acceleration 100 and velocity updated before position, two 50 ms steps yield 0.75 units versus 1 unit for one 100 ms step. Replay the original split exactly. | R-08.2, R-07.2 |
| 4,095, 4,096 and 4,097 bytes in one context | Measure the stated accounting unit, accept valid data through the ceiling and reject excess before retention. Test invalid structures separately from size. | R-08.3–4 |
| 262,143, 262,144 and 262,145 aggregate bytes | Use individually valid contexts and track shared immutable data, version changes and last release. Check accounted bytes separately from peak heap. | R-08.1, R-08.3 |
| 1,023, 1,024 and 1,025 requested integrations | Deliver multiple valid snapshots after an interruption in one update. Permit at most 1,024 calls in total, including abandoned work. No renewal per snapshot. | R-08.1, R-08.5 |
| Work exhausted with intact history | Expose authoritative state and preserve its ACK. Never expose a partial trajectory. Retry on a later eligible update with unchanged movement ACK and no false gap, duplicate effects or artificial delay. | R-08.4–5, R-07.5 |
| Data lost during fallback | Drop required context, then commit insufficient and covering ACKs. A fresh work budget or a keyframe alone cannot clear the gap. Require an intact remaining suffix. | R-08.4, R-07.6, D4.7 |
| Saturation while A and B coexist | Verify fair service, control traffic, timers, repairs, explicit priority and absence of spurious callbacks. A real transport or progress timeout still takes its normal path. | R-08.6, R-01, R-04 |
| Rejoin, replacement, disconnect and repeated runs | Preserve eligible history only for proven continuity. Release obsolete references, queues and contexts on changed binding or disconnect. Verify no cross-run accumulation. | R-08.3, D2.5, K5 |
| Mode and profile isolation | Check both scoped profiles with each R-07 mode and the unscoped profile. No invented replay costs, pending contexts or ACK dependencies in ineligible paths. | R-03.4, R-07.1 |
| Independent cost and coverage audit | Recompute peaks, exhaustion counts, unavailable durations and coverage from R-05 records at fixed and variable rates. Include a peak released within one update and a retry against the same commit. Verify no duplicate correction, zero-error placeholder or retention of raw custom data. | R-08.7–8, R-05.8, R-06.8 |

## SDK review RF-01 — Prediction model lifecycle

Option B, variant B.2 and policy B follow the [RF-01 decision](../adr/en/0004-local-identity-session-and-wan-sync.md#final-review-rf-01--prediction-model-lifecycle). Preserve D4 network accounting independently of R-07 prediction mode. R-08 ceilings still apply across local changes. Model isolation is a local prediction condition, separate from the four connection states and nine R-04 failure codes.

| Requirement | Implementation boundary and evidence |
|---|---|
| RF-01.1 · Generation | Track private prediction generation on replay intervals independently of operation, socket and wire epoch. Advance on effective model, handler or enablement transitions. Keep direction, speed and behavior captured by a stable model in interval context. Reject stale results. |
| RF-01.2 · Selection | Make `set_prediction_handler(fn)` and `set_prediction_model(model)` mutually exclusive. Either setter with `nil` restores the default selection. Honor `prediction_enabled` on immediate velocity, live prediction and replay. Validate before replacement and retain the registered functions independently of subsequent caller table writes. Equivalent healthy registration is a no-op. |
| RF-01.3 · History | Release obsolete physics data while retaining movement send records, monotonic allocation, acknowledged progress and outstanding gaps. Preserve player, credentials, binding, baseline, control traffic and watchdog. Apply R-07 positional correction on the old handler path without replaying the handler. |
| RF-01.4 · Recovery | Track the maximum uncovered affected movement sequence under D4.7. Extend it only for further lost continuity. Keep capturing eligible new-generation intervals while waiting, without publishing speculative motion across a gap. Resume from applicable authoritative state with a healthy eligible model and intact suffix once the gap is covered. Require neither an empty queue nor arbitrary ACK progress. For `LEGACY_UNSCOPED` recover from a fresh applicable state without an ACK queue. |
| RF-01.5 · Failure | Use `pcall` around `capture_context` and `simulate` on applicable paths. Validate the returned state, including finite kinematics. Isolate a throwing model or one returning invalid state. Discard partial output, present authoritative state and stop automatic invocation until explicit valid registration starts a healthy generation. Do not silently switch to default physics. Keep existing handler semantics and document that external effects cannot be undone. |
| RF-01.6 · Atomicity | Defer reentrant configuration changes to a safe boundary. Recheck pending change, generation, binding and ownership after consumer calls and before publishing. Never mix models within a reconstruction, resolve a collision twice, reset the R-08 update counter or revive a retired binding. Release old references once unused. |
| RF-01.7 · Diagnostics | Report bounded sanitized diagnostics to the consumer. Record generation, mode, isolation and fallback time in `telemetry.csv`, and changes, causes, highest affected sequence, capture/simulation failures and recovery transitions in `events.csv`. Reconcile counts and durations in `results.json` and `summary.md`. Preserve R-06 coverage and omit raw game data, error payloads and secrets. |
| RF-01.8 · Verification | Use both standalone R-06 scenarios across Lua 5.1 and LuaJIT with both descriptors. Check live and replay invocation counts, state visibility, wire traffic, ACK retirement, reference release, diagnostic integrity and absence of spurious session callbacks. |

**Recovery example.** With 101 acknowledged, switching models invalidates pending intervals through 103. Continue tracking valid new-generation movements 104 and 105. ACK 102 leaves prediction suspended. ACK 103 permits replay of the intact eligible suffix 104–105 from an applicable state. Another loss can advance the required bound. When only computation runs out, R-08.4 permits retry without advancing that bound. Reject invalid or excessive context and mark a gap only where required data is lost. Suspend geometry-dependent prediction until the required geometry and continuity are available. Neither condition alone isolates the model as a throwing function would.

### SDK review RF-01 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Repeat healthy registration | Same effective functions leave generation, history and eligibility unchanged. Mutating the original table cannot replace the captured functions. | RF-01.1–2 |
| 02 · Default to custom with no pending work | With a usable anchor, switch once without artificial ACK delay. Check restoration of the default via `nil`. | RF-01.2, RF-01.4 |
| 03 · Model A to B with outstanding movement | Never run A intervals through B. Retain sent records and retire them only by valid ACK. | RF-01.3–4 |
| 04 · A to B to C | Preserve the highest unresolved affected sequence through both switches. A lower ACK cannot clear it. Release unused contexts. | RF-01.3–4 |
| 05 · Sustained movement | Run the 101–105 example. New intact movements cannot postpone recovery indefinitely. No fabricated stop or repeated displacement. | RF-01.4, D4.7 |
| 06 · Legacy handler to custom model | Preserve positional correction before switching, require a safe anchor and prevent replay of legacy calls. Also switch back to the handler. | RF-01.2–4, R-07.1 |
| 07 · Disable and re-enable | No local integration while disabled. Continue scoped ACK tracking. Re-enable only with safe continuity and no stale intervals. | RF-01.1–4 |
| 08 · Behavior change in a stable model | Change captured behavior, speed and direction. Keep the generation and reproduce each interval's original behavior. | RF-01.1, R-07.3 |
| 09 · Capture exception | Isolate the model once and preserve session progress. Compare with invalid or oversized context and temporary geometry loss under R-08. | RF-01.5, RF-01.7 |
| 10 · Replay exception | Throw after a successful step. Publish no partial result, preserve the committed ACK and stop automatic calls to the faulty generation. | RF-01.5–6 |
| 11 · Invalid simulation result | Reject missing state, malformed fields, NaN and infinities live and during replay. Isolate the model without publishing invalid kinematics. | RF-01.5 |
| 12 · Invalid registration over a healthy model | Keep the prior selection, generation, live control and history unchanged. | RF-01.2 |
| 13 · Explicit reactivation | Re-register the same corrected functions after isolation. Start a healthy generation. Require applicable state and gap coverage where needed. | RF-01.2, RF-01.4–5 |
| 14 · Change during reconciliation | Trigger replacement from consumer code. No mixed or obsolete publication, duplicate collision or write to a successor binding. | RF-01.6, D2.7 |
| 15 · Change near the work ceiling | Switch after 1,023 replay calls. Permit at most one further integration in the update. Pure work exhaustion cannot create a false ACK gap. | RF-01.6, R-08.4 |
| 16 · Rebind, grace resume and disconnect | Release obsolete history on each transition. No stale callbacks, retained references or cross-epoch publication. | RF-01.3, RF-01.6, K5 |
| 17 · Unscoped server without ACK | Restore on a fresh applicable state. Never accumulate ACK-dependent work or wait for a movement ACK. | RF-01.4, R-03.4 |
| 18 · Simultaneous network and prediction saturation | Preserve deadlines, fair polling, control traffic and diagnostics. Check all four artifacts, resource peaks and fallback coverage. No connection event from local model failure alone. | RF-01.7, RF-01.8, R-08.6 |

## SDK review RF-02 — Simultaneous deadline precedence

Option B, variant B.2 and policy B use the [RF-02 precedence table in ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md#final-review-rf-02--simultaneous-deadline-precedence). Resolve applicable deadlines by absolute time, then use the table for exact ties on the same transition. Keep admission and active-session outcomes independent. Preserve all D3 durations, send caps and R-04 notification categories.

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

## Proposed delivery order

These are reviewable slices. Prepare the R-05 capture boundaries and R-06 scenarios and evaluator for the D5.1 baseline before changing behavior. B2-01 spans several slices and closes at K8. B2-03 owns retry policy under decision 3. The remaining labels below describe work, without allocating further issue numbers. Keep capabilities disabled until their receive, recovery and validation paths are ready.

1. **Schema and runtime evidence.** From a clean checkout of the pinned server tag use [the sync tool](https://github.com/Loci2D/loci2d/blob/v0.7.1/tools/sync_sdk_proto.sh) with a verified `protoc`. Compare the copied text to the tag and regenerate the binary descriptor. Run the actual loader twice in fresh Lua processes with exactly one descriptor accessible per run. Assert field numbers, types, oneofs, encode/decode of a positive multibyte ID and omitted zero. Repeat from the distribution bundle outside the checkout. A stale descriptor must fail the strict compatibility check. Apply D4.1–D4.3 before exposing identifiers. Verify exact wire round trips and normalized public keys.
2. **B2-01 admission and ownership.** Apply decisions 1 and 2 with their migration and replacement matrices and SDK R-03 profile classification. Route admission outcomes through SDK R-04. Start with capability mask 0 against v0.7.1 to isolate identity from compression. Track the attempt and active session separately. Validate peer, sequence, room, epoch and response class before effects. Distinguish invite from resume token. Resolve alias 0 and stage the assigned ID. Gate readiness on the complete matching player state and SDK R-02 where applicable. Finish the affected K1–K7 cases with Pong correlation in slice 3. This internal milestone does not enable strict WAN play.
3. **B2-03 recovery and liveness.** Apply D3.1–D3.8, SDK reviews R-01 through R-04 and RF-02.1–RF-02.8 across slices 3–6. Implement bounded retries, distinct per-send sequences, operation purpose, independent deadlines and callback delivery per ADR 0004. Preserve independent activity and ownership during pending replacement as defined in decision 2. Handle token expiry, address reuse and explicit disconnect. Ignore stale queued sends and receives. Establish Pong correlation here so the watchdog and later metrics consume the same validated events.
4. **Atomic snapshots and geometry.** Test the two capabilities independently before combining them. Reassemble at most two ticks, 64 fragments and 72,192 logical bytes per tick. Check 1,200-byte datagrams for fragmented state and obstacle chunks. Validate the decoded tick against its envelope and reject conflicting fragments. An applicable delta has a positive baseline covered by the current materialized history and a newer tick. Account for cumulative deltas based on an earlier ACK. Replace the active ID set, preserve omitted fields for surviving entities, merge globals, and reset dynamic caches on full keyframes. Recover missing baselines with throttled explicit requests. ACK only applied snapshots, including at idle every 150–200 ms. Compare obstacle versions across wrap, recover missing chunks or a lost initial push, and clear geometry only on a complete explicit empty version. Bound assembly lifetime, memory and retry traffic.
5. **Movement, interpolation and diagnostics.** Apply SDK R-05 capture and verify production export failures. Apply D4.4–D4.8 and SDK R-02 allocation within the SDK R-03 profile boundaries. Apply SDK R-07.1–R-07.8, R-08.1–R-08.8 and RF-01.1–RF-01.8 to the default, existing handler, custom model and disabled paths. Associate sent movement sequences with input history and elapsed simulation intervals. Keepalives must not multiply displacement. Apply movement ACKs only with committed snapshots. Handle Lua rejection, same-address rejoin, grace and rebind. Preserve stop redundancy, crowd-control recovery and the prediction horizon. Derive transport RTT from local elapsed time minus server hold in consistent units. Reject invalid samples and correlate each Pong once. Report the latest valid RTT on subsequent pings. Evaluate WAN interpolation over 66–120 ms with a stable LAN option. Record jitter, loss, correction error and recovery latency without secrets.
6. **Packaged SDK and WAN acceptance.** Require intact R-05 evidence and a passing verdict for every mandatory run. Run K1–K8 and the existing [SDK suite](../../test_sdk.lua) with real descriptor coverage. Exercise single-room and managed UDP, explicit and default rooms, masks 0 and 3, and isolated bits in targeted cases. Use the published server and a clean extracted SDK package. Reproduce namesakes with independent clients. Run headless at 80, 100 and 120 ms round-trip latency with controlled jitter, loss and reordering in each direction. Record seeds, measured RTT, jitter, loss, error distribution, recovery time, retransmissions and peak pending memory. Distinguish one-way simulator delay from target RTT. Use G1–G5, D5.1–D5.8, the R-06 execution and acceptance matrices and the R-07, R-08 and RF-01 matrices for both generic scenarios. Run the RF-02 deadline matrix with controlled time. Capture the LAN baseline before changes and freeze calibration before running the full acceptance suite.

## Acceptance matrix

The [server plan §4](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#4-acceptance-and-traceability) defines the required cases. This table maps each to SDK evidence. All rows are pending.

| ID | Evidence required |
|---|---|
| K1 | Zero and missing ID both reject strict success. Malformed input changes neither retained credential nor active binding. Test Lua zero and descriptor defaults. |
| K2 | Swap response and snapshot delivery. Reverse and duplicate first-keyframe fragments, omit a fragment and interleave ticks. No partial view, ACK or callback. A later complete keyframe restores playability. |
| K3 | Run the full callback matrix with controlled loss, explicit and automatic recovery, replacement, reentry and callback failure. Inspect current properties from inside the callback. |
| K4 | Replay the scope matrix including unknown rooms, full rooms, wrong invites, stale retries, occupied-address rebind, invalid envelopes and asynchronous errors sharing a pending sequence. Check credentials, activity and callback counts before and after. |
| K5 | Exercise same-address rejoin, grace, rebind, expiry, recycled room, disconnect and delayed old traffic. Confirm tick zero cannot rewind tick 30. Verify ACK and input reset rules. |
| K6 | Vary synthetic token contents and entity order independently. Verify no identity inference from either, check logs, diagnostic errors, CSV and artifacts for secrets. |
| K7 | Both descriptors against v0.7.1, representative older servers and frozen wire shapes under SDK R-03. Cover explicit legacy mode with zero, one and two matching players, a namesake NPC, and an absent positive-ID target. No implicit downgrade. |
| K8 | Packaged SDK with three clients, two namesakes and a distinct control. Identify the correct avatar through independent movement and server responses. Verify loss during initial admission, explicit resume, automatic recovery and expiry with exact callback counts. |

Also run all [nine synchronization cases](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#r-03-cases) with controlled time. In particular, hold back state while delivering valid Pongs, then repeat with transport silence. Verify distinct termination causes, no repeated join after confirmation and no gameplay sends while waiting. Include player disappearance, namesake replacement, restoration and supersession. Assert actual outbound packets as well as public state.

## Review boundary

This planning change contains only the proposed ADR in both languages and this plan. No descriptor sync, production changes, test edits, version bump, release or Arena change belongs here. The five individual decisions are approved. Consolidated review and formal approval of the ADR and plan precede implementation. Record exact revisions, commands, failed attempts and results per K row in the future implementation review. Pin the accepted SDK revision in Arena only in Block 3, before Round 3 QA and the controlled WAN playtest.
