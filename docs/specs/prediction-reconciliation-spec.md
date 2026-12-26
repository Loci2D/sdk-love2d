# Prediction and movement reconciliation

**Proposed for Phase 7, Block 2 · Formal approval pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this specification to implement ACK retirement, reproduce motion across updates and integrate a custom simulation model. The [session contract](session-lifecycle-spec.md#d4-exact-identifiers) owns exact IDs and authorizes state commits. The [WAN protocol](wan-validation-spec.md#r-06-measurement-protocol) defines measurement and calibration.

[D4.4–8](#d4-movement-history) · [R-07](#r-07-prediction-modes) · [R-08](#r-08-replay-budgets) · [RF-01](#rf-01-model-lifecycle)

Requirement and matrix identifiers belong to the SDK review. Server review numbers are local to the linked server documents. Acceptance cases describe work to verify during implementation.

## D4 Movement history

Options B for 4.1 and 4.2 follow [the exact identifier rules](session-lifecycle-spec.md#d4-exact-identifiers) and [ADR 0022 §3](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md). Apply exact values from descriptor loading through public lookup. Reconciliation depends on committed state and the movement-specific ACK.

Both `MoveIntent` and `MoveToPositionIntent` use the movement-specific `ack_movement_sequence_id`. A movement sequence identifies a send. A simulation interval records elapsed motion. Rendering frames, keepalives and snapshot commits have separate clocks. Retire a consumed input even when Lua refused its effect. Never add a second interval for time already simulated.

For each eligible committed state, begin from authoritative kinematics. Retire covered commands and replay the remaining eligible intervals in order. Measure the residual at the same simulation instant before applying [ADR 0001 smoothing](../adr/en/0001-client-side-prediction-and-snapshot-interpolation.md). Keep a separate authoritative anchor so visual decay never feeds the next reconstruction.

Apply the [R-03 profile](session-lifecycle-spec.md#r-03-compatibility-profiles) before selecting the R-07 replay path. On restart, the [R-02 initializer](session-lifecycle-spec.md#r-02-movement-sequence-initialization) alone can establish an inherited sequence floor. The combined matrix below covers D4.1–D4.8.

| Requirement | Implementation boundary and evidence |
|---|---|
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

## R-07 Prediction modes

Option B, variant B.2 extends ADR 0001. This is SDK-local reconciliation. Keep server v0.7.1, protobuf and `.loci` unchanged. Document the optional API in SDK usage material during implementation. Arena remains an independent Block 3 consumer.

| Mode | Normal update | Reconciliation in `SCOPED_ID` and `SCOPED_NAME` |
|---|---|---|
| Default | SDK kinematics | Replay eligible intervals with the same model. |
| `set_prediction_handler(fn)` | Existing callback on the local entity | Apply ADR-0001 positional correction. Never replay the callback or substitute default physics. |
| `set_prediction_model(model)` | Custom model on isolated state | Replay with the same model and each interval's preserved context. |
| Prediction disabled | Server-based presentation | No integration or replay of local inputs. |

Prediction mode is independent of the transport profile. Scoped profiles retain D4 ACK validation, retirement and history limits even with the old handler. In `LEGACY_UNSCOPED`, preserve R-03 positional correction in all modes without ACK-dependent history. Only the active mode may integrate an interval. Apply RF-01 to selection, replacement and fault isolation.

The existing `loci.set_prediction_handler(fn)` hook mutates the live entity and can read the current world. Copying the entity alone cannot restore other players or map data from an earlier instant. Keep this hook live-only. The new model captures the input environment once and simulates from isolated state. A static obstacle reference is usable only while its original version remains available. Use [RF-01](#rf-01-model-lifecycle) for model selection, changes and errors.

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

## R-08 Replay budgets

Option B preserves local cadence. Apply the initial inclusive limits below to replay-capable R-07 paths, independently of D4's 256 movements, 2 s retention and 500 ms horizon. Calibrate and freeze under R-06. Never create an ACK-dependent queue in `LEGACY_UNSCOPED` or run replay for the old handler or disabled prediction.

| Resource | Initial inclusive ceiling | Scope |
|---|---:|---|
| Retained intervals | 512 | Per binding |
| Data in one context | 4 KiB | Per context |
| Historical context data | 256 KiB | Per binding |
| Replay integrations | 1,024 | Per `loci.update(dt)` call across all reconstructions |

### Why the budgets are independent

For a steady client rate `f` over retention window `T`, estimate the number of intervals as `ceil(f × T)`. The table assumes one integration per update and no early retirement. Variable rates require counting actual intervals. A server tick rate of 30 Hz does not constrain the number of client updates.

| Client updates/s | Intervals in 2 s | Occupancy at the initial ceiling |
|---:|---:|---:|
| 30 | 60 | 11.7% |
| 60 | 120 | 23.4% |
| 120 | 240 | 46.9% |
| 144 | 288 | 56.3% |
| 240 | 480 | 93.8% |

At 240 updates/s, 2 s of continuous simulation produce 480 intervals. With 512 occupied intervals, the aggregate budget allows an average of 512 bytes per interval with its own context. The update ceiling accommodates two 512-step reconstructions. These calculations explain the starting values. Actual cost depends on the model, retained references and runtime.

The individual ceiling rejects a single outsized context. Repeated valid captures can still reach the aggregate ceiling first. Reference lifetimes and Lua object overhead require actual heap measurements. Multiple snapshots delivered in one update share the work ceiling, even across a model switch. A call count bounds integrations, while CPU time depends on the model.

### Why the original steps matter

For `v ← v + a × dt`, then `x ← x + v × dt`, start at rest at zero with acceleration 100 world units/s². After 50 ms velocity is 5 and position is 0.25. After the second 50 ms velocity is 10 and position is 0.75. Combining them into 100 ms gives the same velocity and position 1.00. Automatic merging would change the reconstructed trajectory. A fixed local rate would also change the timing supplied to existing games.

### Retention and publication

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

## RF-01 Model lifecycle

Option B, variant B.2 and policy B. Preserve D4 network accounting independently of R-07 prediction mode. R-08 ceilings still apply across local changes. Model isolation is a local prediction condition, separate from the four connection states and nine R-04 failure codes.

For frequent changes such as walking and driving, one stable model can record the behavior in each interval's context. Replacing an entire model requires an explicit transition. Keeping a chain of old closures could retain mutable external data and defeat the memory bound. Waiting for every pending move to retire could block prediction indefinitely during continuous input.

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
