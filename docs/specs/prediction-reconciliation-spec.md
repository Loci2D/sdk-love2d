# Prediction and movement reconciliation

**Proposed for Phase 7, Block 2 · Formal approval pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0007](../adr/en/0007-exact-identifiers-movement-reconciliation-and-prediction-model.md) · [ADR 0009](../adr/en/0009-client-determinism-boundary-and-reproducibility.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this specification to implement ACK retirement, reproduce motion across updates and integrate a custom simulation model. The [session contract](session-lifecycle-spec.md#d4-exact-identifiers) owns exact IDs and authorizes state commits. The [WAN protocol](wan-validation-spec.md#r-06-measurement-protocol) defines measurement and calibration.

For [WAN-01](wan-validation-spec.md#evidence-authority-matrix), reconstruct the authoritative anchor, eligible movement suffix, refusals and geometry applicability from independent observations of sends, deliveries, commits and resource changes. Check pre-smoothing physics at a common instant against the scenario reference. Derive eligible time independently of SDK fallback decisions. Keep expected outcomes outside the candidate.

Apply the [WAN-03 eligibility matrix](wan-validation-spec.md#eligibility-matrix) to each new authoritative commit. Preserve one valid common-instant measurement per independently eligible commit, including a zero residual. Account for unavailable alignment, fallback, suspension and incompatible geometry by cause. A retry cannot add another sample or restore time coverage retroactively. A missing required comparison remains an obligation.

For [WAN-04](wan-validation-spec.md#episode-clocks-and-completion), record complete expected geometry and first valid publication of dependent prediction separately. Preserve PRCC-01 compatibility checks and the remaining unavailable time under WAN-03. An assembly, retry or new anchor alone cannot establish restored prediction. Identify unaffected prediction explicitly.

Map each required model, configuration, movement workload and repair population to the [WAN-05 manifest](wan-validation-spec.md#frozen-suite-manifest). Preserve the same interval selection, coverage obligations and verdicts under sequential and parallel execution. Isolate model state, histories, resources and clocks across workers. Report host costs separately from simulated durations.

Under [WANC-02 authority](wan-validation-spec.md#criterion-authority), evaluate G3, hard snaps, eligible time, ordinary minima and comparison completeness per run. Keep independent proof of missed comparisons separate from capture loss. Attribute each dependent prediction restoration to its episode without changing the geometry endpoint or retroactively increasing coverage. A population result cannot rewrite the original run.

For [WANC-03 comparisons](wan-validation-spec.md#comparison-guarantees), restore the input history, model, geometry revisions, impairment schedule and clock phase needed by the selected interval. Match controlled ACK decisions and deadline order exactly. Compare physical values at common instants under the frozen tolerances. A diagnostic replay cannot supply a missing comparison to the original run.

Use the [WANC-04 invalidation matrix](wan-validation-spec.md#invalidation-matrix) for corrections to QA calculations. Reevaluate a distance or ACK decision only from sufficient independent observations at the original instants and under the frozen rules. Lost movement identity, missing geometry context or incorrect simulated time requires repeating dependent executions. A changed metric definition requires new acceptance. Preserve independent prediction failures in all derived decisions.

On [WANC-05 resumption](wan-validation-spec.md#population-reconstruction-and-completion), restart an unfinished run from its frozen initial state and replay the entire input, ACK and geometry history. Never splice movement history or eligible time across attempts. Keep ordinary prediction criteria per run. Reconstruct authorized repair populations only from complete verified runs and retain proven prediction failures.

[D4.4–8](#d4-movement-history) · [PR-01](#pr-01-temporal-reconciliation) · [PR-02](#pr-02-history-during-authoritative-fallback) · [PR-03](#pr-03-reconstruction-validity) · [PR-04](#pr-04-custom-prediction-model-contract) · [PR-05](#pr-05-physical-state-and-visual-smoothing) · [PR-06](#pr-06-destination-movement) · [PRC-01](#prc-01-temporal-alignment) · [PRC-02](#prc-02-asynchronous-gameplay-rejection) · [PRC-03](#prc-03-historical-context-and-geometry) · [PRCC-01](#prcc-01-temporal-geometry-compatibility) · [PRCC-02](#prcc-02-context-reuse-after-input-changes) · [R-07](#r-07-prediction-modes) · [R-08](#r-08-replay-budgets) · [RF-01](#rf-01-model-lifecycle)

Requirement and matrix identifiers belong to the SDK review. Server review numbers are local to the linked server documents. Acceptance cases describe work to verify during implementation.

## D4 Movement history

Options B for 4.1 and 4.2 follow [the exact identifier rules](session-lifecycle-spec.md#d4-exact-identifiers) and [ADR 0022 §3](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/pt/0022-protocolo-unificado-v07-multi-sala-e-sincronizacao-wan.md). Apply exact values from descriptor loading through public lookup. Reconciliation depends on committed state and the movement-specific ACK.

Both `MoveIntent` and `MoveToPositionIntent` use the movement-specific `ack_movement_sequence_id`. A movement sequence identifies a send. A simulation interval records elapsed motion. Rendering frames, keepalives and snapshot commits have separate clocks. Retire a consumed input even when Lua refused its effect. Never add a second interval for time already simulated.

[SL-02 input revision](session-lifecycle-spec.md#sl-02-input-revision) tells consumers when to resample continuous controls. Keep it independent of model generations and ACK retirement. A model switch, fault, uncovered gap or exhausted work budget alone leaves the revision unchanged. A new revision cannot authorize an old direction for live movement, discard network history or bypass replay eligibility. Record a new send only when the consumer's current decision actually goes on the wire.

Consume only the [SL-05 normalized movement ACK](session-lifecycle-spec.md#ack-interpretation-by-envelope). Unavailable ACKs keep unscoped sessions on positional correction. Available zero can initialize a scoped floor under R-02. Within a continuing epoch it cannot regress retirement, close an uncovered gap or restore prediction on its own. Consistent fragments supply one observation at atomic commit. Conflicting or incomplete assemblies supply none.

[SL-03](session-lifecycle-spec.md#sl-03-persistent-movement-ack-contradictions) isolates future movement ACKs from otherwise applicable worlds. Compare against the inherited movement floor and actual movement sends, excluding control allocations. Retain suspect evidence even if a later local send uses that number. Never retire history, bridge a gap or advance the allocator on that coincidence. On confirmation suspend incompatible sends, retransmissions and dependent prediction. Keep the authoritative view available under the normal session gates. Reset epoch-specific history only on proven transfer or retirement. Prediction faults and budget exhaustion cannot supply evidence for a rebind.

[SLC-02](session-lifecycle-spec.md#slc-02-gameplay-availability) gates all gameplay before local effects, including [immediate velocity and stop scheduling](../../loci/init.lua#L247-L280), prediction hooks and delayed dispatch. Keep authoritative observation and actual-send history while the unsafe binding is valid. Cancel unsent gameplay and suppress even the R-01.6 stop once sequence safety is lost. On restoration recheck normal prediction eligibility independently. An explicit fresh neutral sample after recovery must be eligible for bounded ADR 0003 redundancy even when invalidation already cleared local direction. Never use a cached command or a prediction replay as that sample.

For each eligible committed state, begin from authoritative kinematics. Retire covered commands and select eligible intervals using [PR-01](#pr-01-temporal-reconciliation). Replay them in order. Measure the residual at the same simulation instant before applying [ADR 0001 smoothing](../adr/en/0001-client-side-prediction-and-snapshot-interpolation.md). Keep a separate authoritative anchor so visual decay never feeds the next reconstruction. Apply [PR-05](#correction-matrix) only after validating physical publication.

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

## PR-01 Temporal reconciliation

**Option B.2, alternative 2 and policy 3.** The [v0.7.1 movement ACK](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md#3-movement-specific-snapshot-ack-serverpacketack_movement_sequence_id) confirms consumption, including Lua refusal. It supplies no duration for a held direction. A keepalive can change the sequence without changing motion. Use the following rules on replay-capable scoped paths. Preserve R-07's positional and disabled paths.

### Send history and simulation time

| Record | What it establishes | What can retire or invalidate it |
|---|---|---|
| Movement send | Exact sequence, binding, command kind and actual dispatch time | A valid committed movement ACK retires sends through that sequence. Preserve D4.7 evidence on eviction. |
| Local interval | Ordered start and end, effective `dt`, control and its originating decision, generation, captured context and actual send reference when available | Keep the eligible steps needed after the authoritative instant within D4 and R-08. Acknowledging a send alone cannot establish a time boundary. |
| Authoritative reference | Applicable world tick, kinematics, normalized ACK, binding, obstacle revision and resource identity when available, and estimated local instant with timing quality | A newer applicable commit supplies a new starting state. Invalidate incompatible mappings on change of scope or timing discontinuity. |

Keep local decisions identifiable before dispatch. Distinguish sequence allocation, encoding, queueing, cancellation, local failure, successful transport send, subsequent network loss and confirmed consumption. The [current simulator](../../loci/network/protocol.lua#L45-L90) can discard or delay an encoded packet. Only a successful send establishes a movement for ACK validation. A later send cannot retroactively legitimize a suspect ACK. A canceled command cannot reappear through replay.

Use the [WAN-02 transmission boundary](wan-validation-spec.md#transmission-boundary) for both virtual and real UDP observations. A network copy shares the original send. A successful retry is a new transmission. Neither a trace ordinal nor downstream delivery proves movement consumption. Retain prior send evidence across suspension without carrying stale control into a new binding.

### Per-binding time estimate

Map ticks to the injected monotonic timeline using a reference tick and local instant for the same binding. With a known positive simulation rate in ticks per second, estimate local seconds as `t_ref + (tick - tick_ref) / tick_rate`. Compare and subtract [exact ticks](session-lifecycle-spec.md#d4-exact-identifiers) before converting a safely representable difference. Reject unusable differences. The [server timestamp](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1965) uses integer milliseconds per tick. At 30 Hz, 300 ticks produce 9,900 ms for 10 nominal seconds. Avoid accumulating this truncation or treating that timestamp as a synchronized clock.

Use eligible snapshot receipt times, validated RTT, correlated Pong ticks and prior observations. Distinguish original receipt from later processing and atomic commit. Half the corrected RTT may seed an estimate when appropriate. Asymmetry, jitter, batching and server scheduling limit its accuracy. Bound adjustments, reject inconsistent samples and reassess after pauses or rate changes. A single delayed packet cannot abruptly move the timeline. Freeze the estimator, quality criteria and adjustment bounds under [R-06](wan-validation-spec.md#temporal-reconciliation-evidence) before acceptance. Do not change the R-02 Pong floor, transport activity rules or session deadlines.

### Discrete alignment and common instant

For each eligible commit, start from its authoritative kinematics. Fix the comparison target at the local simulation instant of the pre-correction sample. Choose the first recorded local step boundary at or after the estimated snapshot instant. Equality has zero offset. Measure the offset separately from estimator uncertainty. For an instant at 60 ms inside a 50–66.67 ms step, select 66.67 ms and record about 6.67 ms. Do not replay the straddling step, split it or fabricate a historical `dt`.

Require a [model-supported alignment](#prc-01-temporal-alignment) of authoritative state to that boundary before applying complete eligible steps through the target. Do not silently assign an earlier position to a later instant. If safe alignment or a common target is unavailable, keep authoritative presentation and report unavailable coverage. Never extrapolate across an unknown hole, beyond the 500 ms horizon or through SLC-02 suspension. A retry must still satisfy the same timing and ownership checks. Charge attempted replay integrations to R-08, including alignment work that invokes the model.

At 90 world units/s a single step spans 3 units at 30 Hz or 1.5 at 60 Hz. Use these scales for calibration. Keep the full G3 error. Use actual durations at variable cadence.

### Authoritative continuity matrix

| Observation | Eligible reconstruction |
|---|---|
| Consumed movement, active authoritative velocity | Continue model-compatible motion from authoritative kinematics. Never reissue the consumed command. |
| Consumed movement, zero authoritative velocity | Respect rest or the applicable restriction. A held key alone cannot restart motion. |
| Lua refusal | Exclude [refused effects](#prc-02-asynchronous-gameplay-rejection) when proven. Retire the send only through the valid committed ACK. Preserve the authoritative result, including any independent motion. |
| Eligible later direction change | Apply the change at its recorded eligible step, preserving the original order. |
| Eligible later stop | Apply the stop once. Preserve model-specific deceleration. |
| Same-direction keepalive | Account for the send without adding a step or duration. |
| Redundant stop | Track the send without repeating a simulated stop effect. |
| Newer applicable snapshot with unchanged ACK | Rebuild from the new state and select the suffix again. Do not accumulate two reconstructions. |
| Suspect ACK | Apply SL-03 protection. No retirement or gap coverage from suspect evidence. |
| Confirmed contradiction | Enforce SLC-02 before further simulation or publication, including deferred work. |
| Model cannot reproduce continuity | Present authoritative state and record the reason. Never substitute another model. |

The SDK owns timing, eligibility and ordering. The model owns the physical meaning of continuation, including inertia, collisions and navigation. For example, at an aligned snapshot boundary with position 3 and continuing velocity 90 units/s, three eligible steps totaling 50 ms give 7.5. A pre-correction prediction of 10.5 at the same target gives error 3. The consumed direction is never invoked again.

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-01.1 · Time | Track actual send time, local intervals and estimated authoritative time independently. Use one bounded mapping per binding and policy 3 at step boundaries. |
| PR-01.2 · Dispatch | Separate local decisions and allocated sequences from actual sends and server consumption. Exercise delayed, canceled, failed and lost packets. |
| PR-01.3 · Isolation | Timing uncertainty alone cannot block admission or gameplay, change input revision, allocator, ACK eligibility or deadlines, refresh a watchdog, or cause recovery or failure callbacks. |
| PR-01.4 · Integration | Use each eligible interval once per reconstruction. Preserve original steps and all existing D4 and R-08 ceilings across the logical records and multiple commits. |
| PR-01.5 · Authority | Apply the continuity matrix. Respect forced displacement, death, stops, restrictions and refusals. Never restore a consumed command from held controls. |
| PR-01.6 · Recovery | Reassess insufficient timing when observations improve without fabricating a sequence gap or requiring ACK progress solely for timing. Preserve independent data gaps, work limits, isolation and session gates. |
| PR-01.7 · Evidence | Capture [timing evidence](wan-validation-spec.md#temporal-reconciliation-evidence) in R-05 and reconstruct eligibility, durations, alignment and common-instant error independently under R-06. |
| PR-01.8 · Generality | Apply the same timing and publication rules to both generic scenarios. Preserve model-specific continuation without game rules in transport or the evaluator. |

### SDK review PR-01 acceptance matrix

Use controlled monotonic time, independent expected trajectories and actual dispatch evidence. Compare against the unmodified G3 and R-06 criteria, including unavailable durations.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Held direction acknowledged before keepalive | Continue eligible authoritative motion without replaying the consumed direction. Check the 3 to 7.5 example and a stationary control. | PR-01.1, PR-01.5 |
| 02 · Several frames per send | Preserve every eligible duration and order, including variable cadence. | PR-01.1, PR-01.4 |
| 03 · Several sends in one frame | Account for each dispatch without creating additional simulation time. | PR-01.2, PR-01.4 |
| 04 · Different keepalive rates | With identical controls and authoritative trajectory, changing redundant send frequency leaves displacement unchanged. | PR-01.4 |
| 05 · Direction change after reference | Apply a later eligible turn at the recorded step. Check position and velocity at the common target. | PR-01.1, PR-01.5 |
| 06 · Stop and redundancy | One simulated transition, no extra time from retries. Check immediate rest and model-specific deceleration. | PR-01.4, PR-01.8 |
| 07 · Lua refusal | Retire the consumed send. A held key cannot override an authoritative restriction. | PR-01.5 |
| 08 · Same ACK on a newer tick | Rebuild once from the newer anchor without doubling movement or residuals. | PR-01.4, PR-01.5 |
| 09 · Delayed or reordered world | Preserve tick and ACK monotonicity. Distinguish reception from processing and prevent an outlier from shifting the mapping abruptly. | PR-01.1, PR-01.3 |
| 10 · Reference inside a step | Check before, at and after a boundary. Verify the measured offset and fallback when model alignment is unavailable. | PR-01.1, PR-01.7 |
| 11 · Variable-step acceleration | Reproduce the original R-08 split with captured context. Never merge steps or invent a partial integration. | PR-01.4, PR-01.8 |
| 12 · Truncated 30 Hz timestamp | Verify 300 ticks as 10 nominal seconds despite 9,900 ms. Repeat with adjacent large ticks above `2^53`. | PR-01.1 |
| 13 · Asymmetric RTT and jitter | Bound adjustments, expose uncertainty and verify fallback against the independently scheduled trace. | PR-01.3, PR-01.7 |
| 14 · Delayed, canceled or locally discarded move | No fictitious send. Contrast a successful send lost downstream. Check subsequent reference association. | PR-01.2 |
| 15 · Multiple snapshots per update | Select the correct suffix per commit and share one work budget. Record one eligible comparison per commit. | PR-01.4, PR-01.7 |
| 16 · Reference lost and restored | Recover with usable observations and intact data without new ACK, reconnect or new input revision. A real gap still blocks replay. | PR-01.3, PR-01.6 |
| 17 · Binding, epoch or model generation change | Reject incompatible results and references. A model switch alone preserves valid network accounting and timing. | PR-01.1, PR-01.6 |
| 18 · Contradiction during reconstruction | Suspend immediately under SLC-02. No stale publication, replay or command from the old attempt. Verify coverage and retained send accounting. | PR-01.5, PR-01.7 |

## PR-02 History during authoritative fallback

**Option B.2 and policy 2.** A game can keep sending movement while local prediction lacks a reliable starting state. If every new send extended the gap, continuous movement could keep prediction suspended indefinitely. Preserve the inputs needed to reconstruct later steps whenever their original context is available. Keep authoritative presentation until the whole reconstruction is eligible.

### Capture and integration

Apply [PRC-03 capture outcomes](#capture-outcomes) at the original update. Capture the ordered control decision, effective `dt`, model generation, external restrictions, configured forces and bounded immutable resources or resolvable versions. Use [PR-01](#send-history-and-simulation-time) to associate actual sends independently. A captured interval records an opportunity to integrate. It does not establish that a step ran or that a prediction was visible.

Derive velocity, displacement, steering, terrain under the reconstructed position and collision response from the applicable authoritative state, preceding reconstructed steps and preserved context. For example, preserve a versioned terrain map when possible. Sampling friction at a speculative position could select the wrong surface. Never recapture from the current world, invoke a retired model or integrate a second speculative trajectory to fill missing values.

With 101 acknowledged, a model switch loses continuity through 103. Capture eligible steps for 104 and 105 under the healthy new generation. ACK 102 leaves the gap open. ACK 103 covers it even if both later movements remain pending. If both steps satisfy PR-01 and every other condition, start at position 100 and velocity 10. Applying acceleration 100 units/s² over two 50 ms steps, updating velocity first, gives velocity 15 and position 100.75, then velocity 20 and position 101.75. Neither velocity was needed at capture time.

### Fallback eligibility matrix

Apply session and game restrictions first. The send column assumes the game independently permits the command. When no safe control decision is available, fail closed for that command. Accounting covers actual sends and validated retirement. The last column concerns speculative motion only. Eligible authoritative replication and observation continue independently.

| Condition | Gameplay sends | Send accounting | Capture for replay | Prediction publication |
|---|---|---|---|---|
| Normal scoped replay | Eligible | Yes | Original steps | Complete eligible result |
| D4.7 gap | Eligible | Yes | Reproducible suffix | Wait for coverage and intact suffix |
| Replay work exhausted | Eligible | Yes | Continue within capacity | Wait for complete retry |
| PR-01 timing insufficient | Eligible | Yes | Preserve eligible local steps | Wait for safe alignment |
| Required geometry unavailable | Subject to independent controls | Yes | Only with reproducible historical data | Wait for geometry and continuity |
| Model switch with a gap | Eligible | Yes | Healthy new generation only | Wait for coverage and intact suffix |
| Model isolated after failure | Subject to independent controls | Yes | Never invoke the isolated model | Require explicit valid registration and continuity |
| Prediction disabled | Eligible | Yes | No physics replay history | None |
| Legacy handler | Eligible | Yes | No handler replay | Eligible live path only |
| `LEGACY_UNSCOPED` | Eligible | No ACK-dependent queue | No ACK-dependent history | Eligible live mode under R-03 |
| `AWAITING_STATE` | None | Preserve eligible prior records | None | None |
| SLC-02 confirmed suspension | None | Preserve prior actual sends while binding lives | None | None |
| Retired binding | None | Release obsolete history | None | None |

The one eligible R-01.6 safety stop occurs before entering the wait and is accounted for if sent. [SLC-02](session-lifecycle-spec.md#slc-02-gameplay-availability) suppresses it on an unsafe binding. Preserve RF-01 rules on reactivation of a disabled or isolated model. A pending candidate cannot borrow the active binding's intervals.

### Concurrent causes and actual loss

Evaluate all applicable conditions together for each operation. Clearing one cause clears only its own restriction. For example, ACK 103 can cover a gap while historical geometry and a usable clock mapping are still missing. Recovering the geometry leaves timing unresolved. Recheck all conditions, including normal session and model eligibility, before reconstructing and publishing. These conditions introduce no new public state or callback.

For R-07.6 and R-08.4, distinguish temporary inability to use retained data from actual loss of required historical data. An intact interval awaiting a budget, a derived result, safe timing or access to a preserved version creates no new gap. Eviction, incompatible generation or irrecoverable required context extends the outstanding D4.7 bound only through the highest affected actual movement in this continuity. A new intact send cannot move that bound. A covering ACK alone cannot repair a missing suffix.

If no actual movement sequence identifies the loss, retain the affected local time range as unavailable. Never allocate a sequence or wait for an invented ACK. A reconstruction still requiring that range remains ineligible. Reassess against a fresh applicable anchor and its required suffix under PR-01. Keep any independent sequence gap until legitimately covered. Continuing loss of required data can keep prediction unavailable.

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-02.1 · Eligibility | Gate capture, integration and publication separately using the matrix. Continue eligible gameplay and authoritative presentation during prediction-only fallback. |
| PR-02.2 · Context | Capture trajectory-independent data at the original step. Resolve derived quantities from reconstructed state and historical resources. Never guess missing physics. |
| PR-02.3 · Intervals | Distinguish captured, integrated, discarded and published work. Preserve original step order and duration. Capture alone earns no R-06 coverage. |
| PR-02.4 · Concurrency | Track independent conditions cumulatively. Recheck all applicable gates as each clears. Preserve other restrictions across transitions, retries and model changes. |
| PR-02.5 · Gap | Advance the bound only on actual continuity loss. Keep missing time without a send distinct from the sequence bound. Require a usable anchor, applicable coverage and intact suffix. |
| PR-02.6 · Budgets | Charge retained steps immediately to existing D4 and R-08 interval, age and context limits, including shared resource lifetimes. Charge attempted replay integration when it runs, including abandoned work. |
| PR-02.7 · Session | Enforce SLC-02 before control-dependent capture, integration or speculative publication. Keep valid network accounting, independent timers and SL-02 revision semantics. Release obsolete data on retirement. |
| PR-02.8 · Evidence | Reconstruct [fallback evidence](wan-validation-spec.md#authoritative-fallback-evidence) under R-05 and R-06, including overlapping causes, gaps, recovery conditions and effective coverage. |

### SDK review PR-02 acceptance matrix

Exercise both generic scenarios. Compare the independently expected trajectory and actual sends with capture, integration, publication and coverage observations.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Switch with pending moves | Preserve sends and capture later eligible steps under the new generation. Never call the old model. | PR-02.1, PR-02.2 |
| 02 · Movements 101–105 | ACK 102 leaves the gap. ACK 103 permits an intact aligned suffix with all other gates satisfied. | PR-02.4, PR-02.5 |
| 03 · Continuous input | Continue sending and capturing reproducible steps. Recover with pending moves and no forced stop. | PR-02.1, PR-02.5 |
| 04 · Acceleration | Reproduce 100.75 then 101.75 from the authoritative starting velocity. Capture alone produces no displacement. | PR-02.2, PR-02.3 |
| 05 · Terrain friction | Cross a surface boundary. Resolve friction using reconstructed position and historical geometry. | PR-02.2 |
| 06 · External mutation | Change live restrictions and resources after capture. Replay with the originals and no new context call. | PR-02.2 |
| 07 · Irrecoverable context | Advance only through the highest affected actual movement. Repeat without a send and verify time unavailability without a fictitious ACK dependency. | PR-02.5 |
| 08 · Work exhausted | Preserve intact steps and recover on a later eligible update with the same ACK. | PR-02.4, PR-02.6 |
| 09 · Temporary timing uncertainty | Capture eligible intervals and resume on safe alignment without creating a gap. | PR-02.1, PR-02.5 |
| 10 · Temporary geometry loss | Recover when the original version becomes usable. A different current version cannot replace lost historical data. | PR-02.2, PR-02.5 |
| 11 · Model exception | No automatic calls to the isolated generation. Require explicit valid registration and all remaining gates. | PR-02.1, PR-02.4 |
| 12 · Disable and re-enable | Track scoped sends without physics replay while disabled. Resume only with safe continuity. | PR-02.1, PR-02.5 |
| 13 · Overlapping causes | Combine gap, geometry and timing. Vary clearance order. No partial clearance restores prediction. | PR-02.4, PR-02.8 |
| 14 · Capture at capacity | Test interval, age and context limits during fallback. Check bounded retention and shared replay work on recovery. | PR-02.6 |
| 15 · Enter `AWAITING_STATE` | Stop control-dependent capture and simulation. Check prior send records and the eligible pre-wait stop separately. | PR-02.7 |
| 16 · Confirm SLC-02 contradiction | Immediately block gameplay capture, integration and publication. Preserve actual sends and valid control traffic. | PR-02.7 |
| 17 · Epoch change | Release obsolete intervals, references and gap evidence. Never publish old motion on the successor. | PR-02.6, PR-02.7 |
| 18 · Independent coverage | Captured-only intervals earn no active duration. Later reconstruction cannot retroactively fill the outage. Recompute overlapping unavailable time once. | PR-02.3, PR-02.8 |

## PR-03 Reconstruction validity

**Option B.2 and policy 2.** A reconstruction may outlive the conditions that allowed it to start. During an R-01 repair, the same binding can leave and regain `READY` in one update with the same model and epoch. Comparing only final readiness would accept work from the previous playable period. Reuse the internal [SL-02 input revision](session-lifecycle-spec.md#sl-02-input-revision) to detect that interruption.

### Reconstruction identity

At selection, identify the active binding and its owner, effective model generation, current non-nil input revision, authoritative anchor, required history and context versions, and PR-01 comparison target. Keep this identity private and stable for the attempt. Compare the revision only for equality. A pending independent candidate does not acquire ownership of A. Use stable references or equivalent checks for the selected inputs without copying the world or rescanning unrelated history at every step.

Evaluate the identity together with [PR-02 eligibility](#fallback-eligibility-matrix) for the operation being attempted. An unchanged revision alone cannot authorize work after a model change, loss of context or replacement of the anchor. Prediction-only failures do not change the input revision. Data capture that remains eligible under PR-02 can continue independently of an abandoned reconstruction.

### Six validation points

| Checkpoint | Required check |
|---|---|
| 1 · Before starting | Check public control, current ownership, model health, anchor, usable history, timing and applicable budget. Bind the attempt to that selection. |
| 2 · Before calling consumer code | Check the corresponding capture or integration permission, binding, revision, model and required data. Never invoke an obsolete model. |
| 3 · After consumer code returns or throws | Check reentry, pending configuration changes, generation, revision and ownership before using returned data or applying further effects. Route errors under RF-01. |
| 4 · Between integrations | Stop on invalidation or a depleted work budget. Charge each attempted replay integration once. |
| 5 · Immediately before publication | Verify the full identity, unchanged required inputs, common target and all cumulative publication conditions. Publish only a complete result and its eligible residual once. |
| 6 · Before a later retry | Reevaluate eligibility and select the current anchor and required suffix afresh. Never resume an abandoned intermediate state. |

### Invalidation matrix

Apply changes at their logical transition. Discarding local work cannot reverse an authoritative commit. Where the table permits continuation, all other checks still apply.

| Event | Current reconstruction | Network history and next action |
|---|---|---|
| First suspect ACK | Reassess the applicable state without early suspension | Preserve sends and apply SL-03. A new anchor still supersedes its predecessor. |
| Second suspect ACK | Same eligibility check as the first | Preserve sends and suspect evidence. |
| Third qualifying contradiction | Immediately invalidate before further consumer effects | Enforce SLC-02. Preserve actual sends while A lives and wait for safe control. |
| Enter `AWAITING_STATE` | Invalidate | Retain eligible history and wait for an applicable state. |
| Return to `READY` with a fresh revision | Previous work stays invalid | Reassess compatible data for a new attempt. Never restore invalidated controls. |
| Effective model change | Invalidate | Preserve sends and apply RF-01 continuity checks. |
| Equivalent healthy registration | Preserve if eligible | Keep the same model generation and history. |
| Model isolated on failure | Invalidate | Preserve network progress. Require explicit valid reactivation. |
| Work budget exhausted | Discard partial output | Retain intact data for a later eligible attempt. |
| Required context lost | Invalidate | Apply PR-02 to the affected range and retain independent restrictions. |
| New applicable snapshot replaces the anchor | Invalidate work based on the prior state | Commit the valid ACK and select the new state, even with unchanged ACK. |
| Duplicate or stale snapshot | Preserve if eligible | Ignore obsolete state without changing the selected anchor. |
| Independent candidate B pending, A valid | Preserve A's eligible work | Keep ownership and histories separate. |
| B promoted | Invalidate A's work | Apply D2 and D4 continuity rules and synchronize B. |
| Disconnect or binding retirement | Invalidate | End obsolete work and release retired resources. |
| Presentation-only change | Preserve if eligible | A camera or zoom change leaves history intact. |

On invalidation, discard unpublished kinematics and residuals. Keep committed worlds, ACKs, baselines, timers, session transitions, eligible inputs and unresolved gaps under their existing owners. Release obsolete references when safe. A fresh budget alone cannot restore permission. If two attempts consume 600 and 300 replay integrations, discarding the second still leaves at most 124 of the initial 1,024 in that update.

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-03.1 · Ownership | Centralize identity and eligibility checks for default and custom reconstruction, including retries. Scope invalidation to the affected owner and dependencies. |
| PR-03.2 · Continuity | Reuse SL-02 internally across all six checkpoints. Reject work from a previous playable period even when the same binding and model recover within one update. |
| PR-03.3 · Suspension | On SLC-02 confirmation, block further control-dependent capture, integration, custom calls and speculative publication before consumer code observes the transition. |
| PR-03.4 · Reentry | Revalidate after `capture_context`, `simulate`, the live legacy handler and other relevant callbacks, including errors. Defer configuration under RF-01. Never replay a legacy handler or claim rollback of its external effects. |
| PR-03.5 · Authority | Abandon the speculative result independently of committed state, valid ACKs, baseline and legitimate lifecycle effects. Rebuild only from currently eligible data. |
| PR-03.6 · Cost | Charge all attempted replay integrations to the same R-08 update budget, including thrown, superseded and discarded work. No reset on reentry or handoff. |
| PR-03.7 · Precision | Avoid invalidation solely for a valid Pong, duplicate packet, presentation change, equivalent registration or independent candidate. Recheck actual dependencies. |
| PR-03.8 · Evidence | Record bounded [invalidation evidence](wan-validation-spec.md#reconstruction-invalidation-evidence) for independent verification. Keep causes internal without new public states, callbacks or connection failures. |

### SDK review PR-03 acceptance matrix

Use controlled transitions at the six checkpoints. Inspect invocation counts, ownership, authoritative state, speculative publication, residuals and actual work. Include transitions between commits within one update and reentry from consumer code.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Normal reconstruction | Complete all applicable checks and publish exactly one complete result. | PR-03.1, PR-03.5 |
| 02 · First two suspect ACKs | No early suspension or false retirement. Respect any independently replaced anchor. | PR-03.3, PR-03.7 |
| 03 · Third contradiction | Invalidate before further hooks, integration or publication. Preserve confirmed world progress. | PR-03.3, PR-03.5 |
| 04 · Same-update interruption | Leave and regain readiness on the same binding and model. Reject the old revision and permit a fresh eligible attempt. | PR-03.2 |
| 05 · Wait during work | Enter `AWAITING_STATE` and expose no stale result or residual. | PR-03.2, PR-03.5 |
| 06 · Change during `capture_context` | Discard obsolete capture output before integration. Recheck pending configuration on return. | PR-03.4 |
| 07 · Change during `simulate` | Reject the old result even when finite. Apply no later step under the superseded model. | PR-03.4, PR-03.6 |
| 08 · Equivalent registration | Preserve healthy generation and eligible work. | PR-03.7 |
| 09 · Exception after a successful step | Publish no partial result. Preserve charges and committed ACK. Check legacy reentry separately without replay. | PR-03.4–6 |
| 10 · Budget exhausted before suspension | Discard partial work. SLC-02 blocks the next attempt despite replenished budget. | PR-03.1, PR-03.3 |
| 11 · Invalidation after 900 calls | At the initial ceiling, allow at most 124 more replay integrations in the same update. | PR-03.6 |
| 12 · New anchor | Supersede old work and rebuild from the current commit even when its movement ACK is unchanged. | PR-03.1, PR-03.5 |
| 13 · Unrelated changes | Duplicate snapshot, valid Pong or visual change alone leaves eligible work intact. | PR-03.7 |
| 14 · Pending B | Keep A's ownership and eligible reconstruction while independent B waits. | PR-03.1, PR-03.7 |
| 15 · Promotion of B | Reject A's old work without writing kinematics, residuals or cleanup into B. | PR-03.1, PR-03.5 |
| 16 · Readmission with same ID | Disconnect and admit the same numeric ID again. No old result can reach the successor. | PR-03.2, PR-03.5 |
| 17 · Lost context and simultaneous restrictions | Apply PR-02. Clearing one cause cannot authorize invalid work or erase another gap. | PR-03.1, PR-03.5 |
| 18 · Independent audit | Reconstruct selected identities, invalidations, work charges, suppression, publication and later recovery from R-05 artifacts. | PR-03.8 |

## PR-04 Custom prediction model contract

**Option B.2, alternative 2 and policy 2.** Version 1 standardizes the kinematics that the SDK can reconstruct from an authoritative snapshot. Games supply their physics and bounded historical context. Movement authorization has a separate registration so the game can use it without local prediction. These are proposed SDK APIs for Block 2. They require no server, descriptor or replay format change.

### Registration and ownership

| Public call | Effect on valid registration | Effect of `nil` |
|---|---|---|
| `loci.set_prediction_model(model)` | Select the custom model exclusively under RF-01 | Restore the default model |
| `loci.set_prediction_handler(fn)` | Keep the existing live-only handler contract | Restore the default model |
| `loci.set_movement_policy(fn)` | Install the game's independent movement check | Remove that check and retain all SDK safeguards |

Both new setters return `true` for a valid registration or reset and `false, error_code` for invalid configuration. Validate before replacement, including a replacement requested during a callback. Preserve the previous valid configuration on failure. Keep registration errors local and sanitized. Apply effective changes at a safe boundary under [PR-03](#six-validation-points). Preserve the legacy setter signature and behavior. Neither model selection nor enabling, disabling or isolating prediction changes the movement policy. Changing policy alone cannot change model generation, input revision or historical decisions.

| Model field | Version 1 contract |
|---|---|
| `version` | Required integer `1`, independent of SDK, server, protobuf and replay versions |
| `simulate` | Required function with the isolated step contract below |
| `align` | Optional function for [positive boundary offsets](#optional-v1-alignment-function). Omission precludes custom alignment only |
| `capture_context` | Optional function. Omission supplies an empty context |
| `collision_mode` | Optional enum `"model"` (default), `"sdk"` or `"none"` |
| `predict_destination` | Optional boolean, default `false`. Opt into [PR-06 destination prediction](#destination-prediction-matrix) |

Reject unknown versions, unknown configuration keys including `can_move`, invalid field types and unsupported collision modes. Retain the validated function identities and effective settings independently of later writes to the caller's table. Include `align` identity and presence in the RF-01 comparison. Compare the effective destination flag too. Omission and explicit `false` are equivalent. A changed effective flag follows RF-01 without sending a new command. Equivalent healthy registration is a no-op. Explicit valid reactivation after isolation starts a healthy generation. Preserve RF-01 ownership of history, reentry and errors.

### Kinematics and control data

Use isolated, read-only inputs from the model's perspective. A custom step receives `state` and returns a fresh kinematic table with exactly four finite numeric fields, `x` and `y` in world units and `vx` and `vy` in world units per second. Preserve existing units per tick on the wire, public entities and legacy handler. Multiply by the applicable positive room rate on entry and divide on return to per-tick representations. Use the rate belonging to the anchor or recorded interval. Never rescale old steps from a later live rate. Without a reliable conversion, keep authoritative presentation under PR-01.

Use the original effective `dt` in seconds. Reject negative or non-finite durations before invoking game code. A send never manufactures a zero-duration simulation step. Persistent private physics state outside the four fields must be reconstructible from authoritative information and captured inputs to use v1. Do not hide speculative results in context.

| `input.kind` | Data and meaning |
|---|---|
| `"direction"` | Validated finite `dx`, `dy` as supplied, with model-specific normalization |
| `"destination"` | Finite target `x`, `y` in world units. See [PR-06](#pr-06-destination-movement) for authorization and prediction eligibility. |
| `"stop"` | Explicit neutral direction, including `send_move(0, 0)`. The model can decelerate |
| `"continue"` | Evolve existing authoritative motion without introducing a new command. Never transmit this as an intent |

Use [PR-01 continuity](#authoritative-continuity-matrix) to distinguish a new decision from continuation. A consumed direction cannot be replayed because a key remains held. A retransmission does not create an extra step.

### Capture and simulation callbacks

`capture_context(view, input, dt)` returns a bounded context table or explicit `nil, "unavailable"` under [PRC-03](#capture-outcomes). Call it once per eligible original interval, including eligible capture during [PR-02 fallback](#fallback-eligibility-matrix). Never call it during replay. Supply a call-scoped read-only view of the committed player and environment with exact `tick`, positive `tick_rate`, exact `entity_id`, readable `properties` and, when available, `geometry_version` and the [opaque `view.geometry` reference](#geometry-access-and-lifetime). Keep live entities, credentials and mutable world references out of retained data. Use bounded copies or scoped reads and SDK-managed immutable resource references with verifiable size and lifetime. A version alone cannot replace inaccessible historical data.

Capture only trajectory-independent data. Follow [PRCC-02 classification](#historical-data-classification) when the original input guides selection. Apply R-08 validation and budgets before retention. Distinguish temporarily inaccessible preserved resources from invalid or irrecoverable required data under PR-02. A malformed or oversized context is diagnosed under R-08. A thrown capture error invokes RF-01 isolation. Neither case authorizes guessing missing data.

`simulate(state, input, dt, context)` uses the same deterministic function for live and historical integration. Resolve trajectory-dependent quantities using only these arguments. Supply no replay flag. Forbid live world reads, time, uncontrolled randomness, I/O, external writes and gameplay or audiovisual effects. Validate the entire returned state before use. Protect capture, simulation and optional alignment with `pcall` and apply PR-03 after each call. Throws and invalid kinematic results isolate the model under RF-01. Protected calls cannot undo external side effects or guarantee purity of arbitrary Lua functions.

### Movement policy and collision ownership

The independent `fn(view, input)` registered with `loci.set_movement_policy(fn)` must return a boolean. Use the current scoped view for live movement authorization, including ordinary explicit stops, applicable keepalives, redundant stops and deferred sends. First enforce session, ownership and sequence safety. Check policy before command side effects and recheck at later dispatch. Never replay policy calls as historical physics. Record the original eligible decision and capture any required external constraints separately.

Only `true` permits an otherwise eligible command. Denial blocks the command locally. On exception or non-boolean return, block the affected command and diagnose locally. Revalidate ownership and pending changes after the call. Do not synthesize a server rejection, isolate an unrelated simulation model or substitute a permissive default on failure. The SDK's one pre-wait safety stop follows [R-01.6](session-lifecycle-spec.md#r-01-world-progress) independently of ordinary consumer commands. SLC-02 always suppresses it on an unsafe binding.

Preserve default and legacy velocity and restriction conventions. Custom models own velocity on the next eligible integration. Disable immediate default velocity for custom and disabled prediction. No model can bypass the SDK's session or prediction gates. With prediction disabled or isolated, authorized gameplay and the independent policy remain available.

| `collision_mode` | Resolution per eligible custom step |
|---|---|
| `"model"` | The model owns collision response. The SDK adds no second pass |
| `"sdk"` | The model leaves compatible obstacle response to one SDK pass using the applicable historical geometry. Apply PR-02 when required geometry is unavailable |
| `"none"` | Both paths omit local collision response. Server authority remains intact |

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-04.1 · Version | Validate the closed v1 model configuration and separate movement policy before replacement. Preserve prior selections on invalid registration and follow RF-01 on equivalent or renewed registrations. |
| PR-04.2 · Units | Enforce four finite kinematic fields, world units, seconds and historical rate conversion. Preserve wire, public entity and legacy conventions. |
| PR-04.3 · Isolation | Keep validated registrations, arguments, captured data and returned kinematics independent of caller mutation. Bound resource ownership and release under R-08. |
| PR-04.4 · Context | Capture external inputs once. Derive physical results during simulation under PR-02. Never recapture the live world, carry hidden speculative state or branch on replay. |
| PR-04.5 · Physics | Respect all four input kinds. Keep custom velocity under model control. Integrate once per eligible step and honor the selected collision owner in both paths. |
| PR-04.6 · Authorization | Apply the independent policy across prediction modes, retries and fallback. Fail closed for the affected command and preserve R-01.6 and SLC-02 safety rules. |
| PR-04.7 · Validation | Validate arguments, durations, configuration, context limits and output. Protect callbacks and apply PR-03 ownership checks. Distinguish policy failure, data loss and RF-01 model isolation. |
| PR-04.8 · Consumers | During implementation publish both README versions, `AI_REFERENCE.md` and two standalone examples. Verify the extracted package using [contract evidence](wan-validation-spec.md#custom-model-contract-evidence) without Arena dependencies. |

### SDK review PR-04 acceptance matrix

Exercise both Lua runtimes and both descriptors. Compare independent trajectories, actual sends, handler order, simulation calls and publication. Use the existing legacy suite as a compatibility control.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Valid v1 | Register a valid minimal model. Observe success, default model-owned collisions and exclusive selection. | PR-04.1 |
| 02 · Unknown version | Return a local failure and preserve the healthy generation and policy. | PR-04.1 |
| 03 · Missing simulation | Reject absent or non-function `simulate` before replacement. | PR-04.1, PR-04.7 |
| 04 · Unknown configuration | Reject misspelled keys, embedded `can_move` and invalid collision modes. Preserve the previous model. | PR-04.1 |
| 05 · Caller mutation | Change the model table after registration and mutate returned tables after use. No saved function or historical result changes. | PR-04.3 |
| 06 · Equivalent registration | Preserve healthy work and generation. Contrast explicit reactivation after isolation. | PR-04.1 |
| 07 · Reset | Restore default physics with `nil` without clearing policy. Remove policy independently without replacing physics. | PR-04.1, PR-04.6 |
| 08 · Rates and units | At 30 and 60 Hz convert 3 units/tick to 90 and 180 units/s respectively. Round-trip values and replay older steps after a rate change. | PR-04.2 |
| 09 · Direction and stop | Preserve non-unit direction components. Explicit zero input means stop. A send creates no extra step. | PR-04.5 |
| 10 · Continuation | Evolve compatible authoritative velocity without repeating consumed input or sending a new command. | PR-04.5 |
| 11 · Destination | Preserve target coordinates. Verify PR-06 transitions with and without model opt-in. | PR-04.5 |
| 12 · Optional capture | Supply usable empty context without a capture function. | PR-04.4 |
| 13 · Changed environment | Mutate live properties and geometry after capture. Use preserved data with no recapture or duplicated effects. | PR-04.3, PR-04.4 |
| 14 · Invalid context | Distinguish oversized or invalid data, temporary loss of access and a thrown capture error. Verify R-08 accounting and RF-01 isolation. | PR-04.3, PR-04.7 |
| 15 · Acceleration | Sending direction does not set custom velocity to maximum. Verify successive integrated values and reject invalid durations. | PR-04.2, PR-04.5 |
| 16 · Deceleration | Distinguish explicit braking from continuation and preserve original steps. | PR-04.4, PR-04.5 |
| 17 · SDK collision | Use the correct historical obstacle version and one SDK response per applicable step. | PR-04.5 |
| 18 · Model collision | Resolve in the model without an additional SDK response. | PR-04.5 |
| 19 · No local collision | Verify no response from either local path and preserve server correction. | PR-04.5 |
| 20 · Movement restriction | Deny initial movement and applicable retries, including delayed dispatch after a policy change. Check legacy and disabled modes. | PR-04.6 |
| 21 · Policy failure | A throw or non-boolean blocks the affected command with a local diagnostic. Check ordinary neutral input, the independent R-01.6 stop and SLC-02 suppression. | PR-04.6, PR-04.7 |
| 22 · Simulation failure | Reject exceptions and non-finite or malformed state. Isolate the model while permitted gameplay and policy remain usable. | PR-04.6, PR-04.7 |
| 23 · Reentry | Change configuration or ownership during capture, integration and policy checks. Reject stale effects under PR-03. | PR-04.7 |
| 24 · Two generic games | Verify the same v1 API for directional motion and acceleration/deceleration in the extracted SDK. Check examples and reference material without Arena. | PR-04.8 |

## PR-05 Physical state and visual smoothing

**Option B.2, alternative 2 and policy 3.** Refine [ADR 0001](../adr/en/0001-client-side-prediction-and-snapshot-interpolation.md) by separating the state received from the server, the result of local integration and the position presented to the game. If a visual correction moves a player across an obstacle or terrain boundary, feeding that position into the next step can change the physical trajectory. Three logical representations require no duplication of the complete entity or new public getters.

### State ownership and public fields

| Representation | Source and permitted writes | Public behavior |
|---|---|---|
| Authoritative | Only an applicable atomic world commit, including a merged delta or completed assembly, supplies position and velocity together | `server_x`, `server_y`, `server_vx`, `server_vy` mirror the last committed values |
| Simulated | Private eligible integration or complete reconstruction from authoritative kinematics under PR-01 through PR-04 | `vx`, `vy` expose eligible physical velocity in units per tick, using authoritative velocity during fallback when available |
| Presented | Eligible simulated position plus a visual offset, or a server-based presentation during fallback | `x`, `y` remain the position consumers draw. Offset decay adds no physical velocity |

Keep private authoritative data isolated from writes to public fields. The [v0.6.9 fallback](../../loci/netcode/prediction.lua#L188-L221) advances server coordinates. Any permitted extrapolation must instead use separate presentation data within the existing horizon and session gates. The [snapshot buffer](../../loci/netcode/buffer.lua#L8-L20) must record all four kinematic components from the same committed state for every entity. Never combine server position with locally predicted velocity.

In replay-capable modes, external clamps, camera transforms, public coordinate writes and smoothing never seed the next physical step. Preserve the [live-only legacy handler](#r-07-prediction-modes) and its authorized entity mutations in the existing call order. Never replay the handler or copy its mutations into committed data. Keep PR-04 model velocities in units per second at the custom boundary.

### Correction matrix

After PR-03 validation, measure the Euclidean distance between the pre-correction simulation and the reconciled position at the same PR-01 instant, before presentation effects. Commit the complete eligible physical correction immediately. Use the [existing configurable defaults](../../loci/init.lua#L44-L46) of `reconciliation_threshold = 2` and `snap_threshold = 50` in world units and `error_decay_rate = 15` per second. Apply the following boundaries to the configured values. Explicit discontinuities and invalid work take precedence over ordinary distance bands.

| Condition | Visual treatment |
|---|---|
| Physical error at most 2, including equality | Create no new offset. Continue decay of any still-valid offset. |
| Physical error above 2 and at most 50 | Rebase the offset from the prior SDK presentation to the corrected simulated position. |
| Physical error above 50 | Present the corrected position immediately and clear the offset. |
| Identified teleport or respawn | Present the new position immediately and clear the offset regardless of distance. |
| Incomplete or invalidated reconstruction | Publish neither the result nor its correction. Apply the fallback rules independently. |
| No reliable common instant | Use authoritative fallback without fabricating a physical error sample. |

For a moderate correction, replace the offset with `previous_visual - corrected_simulated` at the transition. Use the SDK's presentation before external game clamps. If the resulting offset magnitude exceeds the snap threshold, snap immediately, clear it and record the separate cause. Never add the old offset twice. For example, previous simulation 100 and offset +4 mean presentation 104. A correction to 97 needs offset +7.

Advance `offset = offset * exp(-error_decay_rate * dt)` componentwise for elapsed visual seconds, then present `simulated + offset`. Multiple commits can rebase against the current presentation but must advance the visual clock only once for the elapsed duration. For simulation corrected from 110 to 100, offset +10 and velocity 90 units/s, 50 ms of uniform motion give simulation 104.50, offset about 4.72 and presentation about 109.22. Collision and terrain evaluation use 104.50.

### Visual continuity across transitions

Retain a bounded visual transition only when the same entity, valid reference and compatible presentation survive. When changing the presentation source, recompute any permitted offset from the last valid presentation and the new source. Apply the same magnitude limit and decay. If continuity cannot be established, clear the offset. This transition grants no permission to capture, predict, replay or count prediction coverage.

| Transition | Offset disposition |
|---|---|
| Ordinary reconstruction | Apply the correction matrix once. |
| New applicable snapshot in the same continuity | Reassess and rebase when required. |
| Duplicate or obsolete snapshot | No new correction or extra decay. |
| Work exhaustion alone | Permit a bounded transition to server-based presentation. |
| Temporary timing uncertainty | Permit the same transition without a new physical comparison. |
| History gap | Recheck continuity before transitioning to the authoritative view. |
| Model switch | Discard obsolete physical results. Reassess visual continuity separately. |
| Model isolation | Discard invalid output and select a safe authoritative presentation. |
| Player missing in `AWAITING_STATE` | Clear the offset. |
| Stall loses its valid reference | Clear when continuity is lost. |
| SLC-02 confirmed suspension | Immediately clear local speculative correction. Continue eligible authoritative observation. |
| Different binding promoted | Clear before exposing the successor. |
| Epoch change | Clear even when the numeric player ID is unchanged. |
| Disconnect | Release presentation state. |
| Identified teleport or respawn | Clear immediately. |
| Safe control restored | Reassess the new reference. Never resurrect an obsolete offset. |

### Coordinate responsibilities

| Consumer or operation | Coordinate source |
|---|---|
| Rendering | Presented position |
| Camera | Presented position, with game-specific transforms downstream |
| Movement animation | Eligible physical velocity, excluding visual decay |
| Local prediction | Simulated state in replay-capable modes |
| Predicted collision and terrain | Simulated state and the applicable historical context |
| Reconciliation | Authoritative anchor and simulated trajectory |
| Snapshot buffer | Committed authoritative position and velocity |
| R-06 physical error | Pre-correction simulation and authoritative reconstruction at a common instant |
| Existing public proximity queries | Presented positions, preserving [radius query behavior](../../loci/entity.lua#L188-L201) |
| `send_action_at_position()` | Preserve the [visible origin for aiming](../../loci/init.lua#L304-L311) while enforcing gameplay gates. Consumers can supply an explicit direction via `send_action_direction()` |
| Definitive range and hit validation | Server simulation |

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-05.1 · Authority | Protect committed kinematics from prediction, extrapolation, visual decay and external mutation. Publish server mirrors only from valid commits. |
| PR-05.2 · Integration | Keep presentation out of replay-capable integration, reconstruction, collision and terrain decisions. Preserve the live-only legacy path. |
| PR-05.3 · Buffer | Store one consistent authoritative transform per entity and commit, including deltas and reassembled snapshots. Partial worlds supply none. |
| PR-05.4 · Smoothing | Apply the correction matrix once per valid result. Rebase without doubling prior offsets. Enforce the magnitude limit and advance decay once per elapsed visual interval. |
| PR-05.5 · Compatibility | Preserve public coordinates, physical velocities, existing query and aiming semantics and per-second conversion at the custom boundary. Add no getters. |
| PR-05.6 · Transitions | Apply PR-03 invalidation and the continuity matrix together. Never transfer an incompatible offset across a model, owner, epoch or control transition. |
| PR-05.7 · Measurement | Audit [physical and visual evidence](wan-validation-spec.md#physical-and-visual-evidence) independently. Keep raw G3 errors and R-06 coverage independent of smoothing and presentation limits. |
| PR-05.8 · Generality | Leave camera, map-specific clamps and effects to consumers. Verify independent simulation in both generic scenarios with different presentation settings. |

### SDK review PR-05 acceptance matrix

Use controlled world commits, original steps and independent physical and presentation observations. Test the default boundaries below and repeat with configured thresholds. Include both Lua runtimes and descriptors.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Prediction after commit | Integrate and mutate public fields without changing the committed reference or feeding external clamps into replay. | PR-05.1, PR-05.2 |
| 02 · Extrapolated fallback | Only the presentation copy advances. Server mirrors and authoritative velocity remain unchanged. | PR-05.1 |
| 03 · Snapshot buffer | With different predicted velocity, verify all four authoritative components on full, delta and fragmented commits. No partial record. | PR-05.3 |
| 04 · Below lower threshold | Correct physics without creating a new offset. Keep eligible prior decay. | PR-05.4 |
| 05 · Exactly 2 | Use the inclusive lower band. Check an existing residual and an initially zero offset. | PR-05.4 |
| 06 · Moderate correction | Reproduce the 110 to 100 example over 50 ms and verify physical and visual positions separately. | PR-05.4, PR-05.7 |
| 07 · Exactly 50 | Smooth with zero prior offset. Check the independent magnitude guard with a prior offset. | PR-05.4 |
| 08 · Above 50 | Snap to the corrected position, clear the offset and record the cause. | PR-05.4, PR-05.7 |
| 09 · Successive corrections | Rebase 104 against 97 to obtain +7. Exercise accumulated offset above the guard. | PR-05.4 |
| 10 · Multiple commits per update | Apply eligible corrections without advancing visual time repeatedly. Duplicates add no correction. | PR-05.4 |
| 11 · Different frame rates | For the same elapsed time and correction, compare exponential decay within declared numeric tolerance at fixed and variable cadence. | PR-05.4 |
| 12 · Wall collision | Vary the visual offset across a wall. The physical collision decision remains identical. | PR-05.2 |
| 13 · Terrain friction | Vary smoothing and display clamps. Reconstruct the same physical trajectory using the same terrain version. | PR-05.2, PR-05.8 |
| 14 · Stationary correction | Visual convergence never creates physical velocity or a movement command. | PR-05.5 |
| 15 · Replay saturation | Present authoritative fallback with no partial result, false coverage or smoothing of incomplete motion. | PR-05.6, PR-05.7 |
| 16 · Model change or failure | No old physical output reaches the new generation. Permit only a validated visual transition. | PR-05.6 |
| 17 · Suspension and recovery | Clear speculative correction under SLC-02. Compare a missing player and a stalled reference. No stale offset returns. | PR-05.6 |
| 18 · Ownership discontinuity | Change binding or epoch, disconnect, teleport and respawn. Verify clearance even on ID reuse and small displacement. | PR-05.6 |
| 19 · Legacy and public queries | Check authorized handler mutations, position and velocity units, visible radius queries and aim origin. Preserve server authority. | PR-05.2, PR-05.5 |
| 20 · Independent audit | With identical physics and inputs, change smoothing, zoom and presentation limits. Physical G3 results and coverage remain identical. Audit visual effects separately. | PR-05.7, PR-05.8 |

## PR-06 Destination movement

**Option B.2, API alternative 1, prediction alternative 2 and delivery policy A.** A destination is a discrete decision. A delayed directional keepalive or redundant stop with a newly allocated sequence could supersede it on the server. Give one local movement decision exclusive ownership of future movement sends. Keep the [server's navigation rules](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0013-server-authoritative-destination-steering-and-navigation.md) and the shared movement ACK unchanged.

### Public destination API and delivery

`loci.send_move_to_position(x, y)` accepts absolute world coordinates. Return `true` for local acceptance for dispatch, including eligible queued work. Return `false, error_code` for invalid or out-of-range coordinates, unavailable gameplay, policy denial or a locally known submission failure. Keep `loci.send_move(dx, dy)` compatible. Validate both coordinates and authorization before replacing the current decision. A synchronous failure preserves the previous eligible decision. A later cancellation, loss or remote refusal cannot retroactively change a return value or reactivate obsolete work.

Require finite numbers in the inclusive I16F16 range from −32,768 through `2147483647 / 65536`. Encode each component as `math.floor(value * 65536)` using the [existing conversion convention](../../loci/entity.lua#L14-L22). Reject overflow before encoding. Never clamp to a map or infer map bounds. Use the [absolute target on the wire](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L29-L32) and its decoded value for the simulated target.

Submit at most one `MoveToPositionIntent` per accepted decision. No automatic destination retry, periodic keepalive, replay send or synthesized directional stop on selection. A subsequent deliberate selection, including the same target, is a new decision. Loss can leave the previous server movement active. Record that outcome and allow the game to decide again. A fresh sequence could [reset waypoints](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/physics/navigation.rs#L36-L40) and repeat game logic. Same-sequence retry remains a future reliability question outside Block 2.

Both movement kinds use [one server sequence order](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L994-L1040). An ACK covers consumption, including Lua refusal. It cannot prove navigation started, remains active or reached the target. A game can [reject or omit its navigation handler](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/scripting/engine.rs#L423-L451). Route [actual eligible rejections](#rejection-processing-matrix) under R-04 without fabricating a result from velocity, ACK or silence.

### Movement decision ownership

The private modes `IDLE`, `DIRECTIONAL`, `DESTINATION` and `STOPPING` describe local intent only. Keep one identity for the current decision per binding, separate from wire sequence, epoch, transport owner, model generation and SL-02 revision. A new accepted decision supersedes previous unsent work even within one update. Keepalives and redundant stops belong to the decision that armed them. Give each actual send a distinct sequence. Recheck ownership, [policy](#movement-policy-and-collision-ownership) and session gates after callbacks and before dispatch, including delayed simulator work and retransmission after incapacitation.

| Prior mode | Decision or event | Local result |
|---|---|---|
| `IDLE` | Direction | Enter `DIRECTIONAL` and enable eligible directional keepalives. |
| `IDLE` | Destination | Enter `DESTINATION` and submit once. |
| `DIRECTIONAL` | New direction | Replace the direction and cancel obsolete work. |
| `DIRECTIONAL` | Destination | Cancel directional keepalives and deferred recovery sends. Enter `DESTINATION`. |
| `DIRECTIONAL` | Explicit stop | Enter `STOPPING` with bounded redundancy. |
| `DESTINATION` | Direction | Supersede the target and enter `DIRECTIONAL`. |
| `DESTINATION` | New destination | Replace the target, cancel the previous unsent request and submit once. |
| `DESTINATION` | Explicit stop | Enter `STOPPING` even when local direction is already zero. |
| `STOPPING` | Direction | Cancel remaining stop sends and enter `DIRECTIONAL`. |
| `STOPPING` | Destination | Cancel remaining stop sends and enter `DESTINATION`. |
| Any | Invalid or locally refused decision | Preserve the prior decision while independently eligible. |
| Any | SLC-02 suspension | Invalidate live control and pending movement work immediately. |
| Any | Binding retirement | Release the retired decision and its work. |

Use `loci.send_move(0, 0)` for an explicit stop. Preserve [ADR 0003](../adr/en/0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) defaults of a 100 ms directional keepalive and up to three stop sends including the first, at least 30 ms apart within 500 ms. Return to `IDLE` when the current stop work ends. Ordinary idle neutral input arms no unnecessary retries. Preserve the fresh neutral exception after recovery under SL-02 and SLC-02. The R-01.6 internal stop remains a single directional safety attempt.

Supersession cancels future effects of an old decision. Preserve actual sends, ACK evidence and eligible historical steps needed before the transition under D4 and PR-01. Never reissue those steps as live controls. Apply PR-03 if a change invalidates the selected inputs or target. A modality change alone cannot advance the input revision, invent a history gap or authorize stale publication.

### Destination prediction matrix

| Active path | Destination behavior |
|---|---|
| Custom model, field omitted | Use authoritative presentation. |
| Custom model, `predict_destination = false` | Use authoritative presentation. |
| Custom model, `predict_destination = true` | Allow eligible isolated destination simulation under PR-01 through PR-05. |
| Default model | Use authoritative presentation without local steering. |
| Legacy handler | Use authoritative presentation without directional handler calls for the destination. |
| Prediction disabled | Use authoritative presentation without input integration. |

The independent movement policy still sees `input.kind = "destination"`. With no prediction opt-in, do not invoke model capture or integration for that target. Keep authorized sends and applicable network accounting. When returning to another modality, recheck actual continuity under PR-02. Never reconstruct a missing navigation path from the old directional vector.

An opted-in model uses the original eligible decision and reproducible context. Once consumed, never reapply the target as a new command. Use `"continue"` only when the applicable authoritative state and historical context support it. Standard snapshots do not guarantee the target, waypoints or arrival tolerance. If these are necessary and unavailable, present authoritative motion. Keep `LEGACY_UNSCOPED` on R-03 positional correction without ACK-driven replay in every mode.

### Movement recovery matrix

| Event | Directional control | Destination control |
|---|---|---|
| Prediction-only fallback | Preserve eligible sends. | Present authoritative movement without resending. |
| Replay work exhausted | Preserve intact history. | Preserve eligible history and actual sends. |
| `STATE_STALLED` | Apply R-01.6 when eligible. | Never synthesize a directional stop. |
| `PLAYER_MISSING` | Suspend control. | Suspend control. |
| Confirmed contradiction | Cancel pending movement work. | Cancel pending movement work. |
| Control restored | Require fresh sampling. | Require a fresh game decision before any new destination send. |
| Proven same-epoch rejoin | Preserve eligible accounting. | Preserve eligible accounting without reissuing a target. |
| Rebind or new epoch | Invalidate obsolete work. | Invalidate obsolete work. |
| Disconnect | Release control state. | Release control state. |

A server may still be navigating after control returns. Present that progress without inferring a new destination or a neutral command from the change in revision. An explicit fresh stop remains subject to normal eligibility.

| Requirement | Implementation boundary and evidence |
|---|---|
| PR-06.1 · Modes | Centralize decision ownership and the transition matrix. Preserve the directional API and expose the validated single-send destination API. |
| PR-06.2 · Dispatch | Invalidate obsolete keepalives, delayed sends, recovery sends and redundant stops before they can acquire a new sequence or reach the socket. Recheck the owner at dispatch. |
| PR-06.3 · History | Share D4 ordering, limits, SL-03 protection and actual-send evidence across both movement kinds. Preserve prior eligible history independently of live ownership. |
| PR-06.4 · Authority | Distinguish local acceptance, transport delivery, consumption, Lua outcome and arrival. Preserve R-04 rejection scope. Never infer success or retry from an ACK. |
| PR-06.5 · Policy | Enforce independent authorization on eligible destinations, changes, explicit stops and applicable retries. A locally rejected change cannot displace an eligible prior decision. |
| PR-06.6 · Prediction | Default to authoritative navigation. Require explicit v1 opt-in for destination prediction and preserve PR-01 through PR-05, including physical and visual isolation. |
| PR-06.7 · Profiles | Exercise `SCOPED_ID`, `SCOPED_NAME` and `LEGACY_UNSCOPED`. Keep legacy positional correction without an ACK queue. Apply SLC-02 and the recovery matrix to every profile where applicable. |
| PR-06.8 · Evidence | Supply standalone keyboard, click and mixed-control examples during implementation. Verify [movement decision evidence](wan-validation-spec.md#movement-decision-evidence) and real v0.7.1 UDP behavior without Arena. |

### SDK review PR-06 acceptance matrix

Check actual sends and consumer-visible outcomes independently. Use controlled delays and loss, including supersession within one update. Repeat the ordering, Lua and modality controls over real UDP against v0.7.1.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Valid target | Verify absolute target bytes and one dispatch without keepalive. Contrast immediate failure with accepted delayed work. | PR-06.1, PR-06.4 |
| 02 · Negative and fractional coordinates | Compare both fixed-point components to independently computed floor values, including a negative fraction between grid points. | PR-06.1 |
| 03 · Coordinate endpoints | Encode the minimum and maximum exactly without overflow. | PR-06.1 |
| 04 · Invalid target | Reject non-numbers, NaN, infinities and out-of-range coordinates before changing control or sending. | PR-06.1, PR-06.5 |
| 05 · Direction to destination | No old directional keepalive or post-incapacitation resend survives. | PR-06.2 |
| 06 · Stop to destination | A target supersedes all unsent stop retries. No newer automatic zero cancels it. | PR-06.2 |
| 07 · Destination to direction | Send the new direction and prevent target revival. Verify server behavior with the controlled Lua game. | PR-06.1, PR-06.8 |
| 08 · Replacement target | Only the latest decision owns pending work. Preserve earlier actual sends in history. | PR-06.2, PR-06.3 |
| 09 · Explicit stop after destination | Arm bounded stop redundancy despite a zero local vector. Verify sequences and timing. | PR-06.1, PR-06.3 |
| 10 · First stop lost | Deliver a permitted redundant stop and observe server navigation stop. | PR-06.2, PR-06.8 |
| 11 · Destination lost | No SDK retry or false confirmation. Observe whether the server continues the prior movement. | PR-06.4 |
| 12 · Old direction delivered late | After a newer destination is consumed, the server discards the delayed lower sequence. | PR-06.3, PR-06.8 |
| 13 · Old destination delivered late | After a newer stop is consumed, delayed lower-sequence navigation cannot restart. | PR-06.3, PR-06.8 |
| 14 · Local delay and supersession | Cancel queued movement before dispatch. Do not fabricate send or ACK evidence. | PR-06.2, PR-06.3 |
| 15 · Lua rejection | Retire a consumed target using its valid ACK. Deliver only a validated rejection under R-04. | PR-06.4, PR-06.8 |
| 16 · Missing navigation handler | From rest observe no target-driven motion or fabricated success, even with a covering ACK. | PR-06.4 |
| 17 · Policy refusal | Preserve eligible prior control and its work. Recheck denial on deferred dispatch without reviving superseded work. | PR-06.5 |
| 18 · Default and legacy | Use server-based presentation and never substitute directional steering. | PR-06.6 |
| 19 · Custom model without opt-in | Check absent and false flags. No destination capture or simulation call. Reject a non-boolean flag before replacement. | PR-06.6 |
| 20 · Opted-in model | Reproduce eligible target motion with preserved context. Verify post-ACK continuation and fallback when historical data is insufficient. | PR-06.6 |
| 21 · Stall during navigation | Send no synthetic directional safety stop. Compare an eligible directional stall. | PR-06.7 |
| 22 · SLC-02 suspension | Block destination, direction and stop, including already deferred work. Preserve actual-send accounting. | PR-06.2, PR-06.7 |
| 23 · Recovery and continuity | No automatic target after restored control, same-address rejoin or epoch change. Verify history preservation or retirement by scope. | PR-06.3, PR-06.7 |
| 24 · Independent profile audit | Reconstruct decision order and applicable ACK behavior across all three profiles and both descriptors. Verify packaged examples. | PR-06.7, PR-06.8 |

## PRC-01 Temporal alignment

**Option B.2, alternative 2 and policy 2.** A server tick and a client step can have different phases even at commensurate rates. A model that can replay whole steps may be unable to evolve an authoritative state over part of one. The SDK selects the time span. The model decides whether its physics can reproduce that span. Keep [PR-01 boundary selection](#discrete-alignment-and-common-instant) and the original `simulate` contract intact.

### Alignment eligibility and cost

First enforce the profile, model, control, timing and history gates. For an eligible attempt fix the estimated authoritative instant `t`, first recorded boundary `b` at or after it and common target `T` under PR-01. Require `t ≤ b ≤ T` and an eligible, continuous path through `T`. Compute `delta_seconds = b − t` separately from the sum of the complete steps after `b`. Subtract exact ticks before conversion. Document and freeze any numerical equality tolerance at floating-point representation precision. Keep it independent of jitter and estimator uncertainty. Never round a real offset to a convenient boundary.

| Situation | Action | Alignment integrations charged |
|---|---|---:|
| Exact boundary, `b = t` | Start the eligible suffix from the authoritative state | 0 |
| Positive offset within the recorded remainder, at most 50 ms, total span at most 500 ms and all prerequisites satisfied | Attempt alignment once before the complete suffix | 1 |
| Offset exceeds either bound, target precedes the boundary or total span `T − t` exceeds 500 ms | Use authoritative fallback without clamping or changing the target | 0 |
| Missing capability, insufficient evidence, unavailable prerequisite or exhausted budget before entry | Defer reconstruction under PR-02 and R-08 | 0 |
| Old handler, disabled prediction or `LEGACY_UNSCOPED` | Preserve the existing path without ACK-dependent reconstruction | 0 |

The initial 50 ms ceiling is inclusive and subject to R-06 calibration. It never extends the 500 ms horizon. At `t = 60 ms` in a 50–66.67 ms interval, align by about 6.67 ms, then use only the complete eligible steps starting at 66.67 ms. At 90 units/s in free uniform motion this advances about 0.6 units. Never split, repeat or shorten a recorded step. Alignment creates no decision, send, sequence, interval, recapture or new ACK evidence.

### Optional v1 alignment function

`align(state, delta_seconds, context)` receives isolated authoritative `x`, `y`, `vx`, `vy` in [PR-04 units](#kinematics-and-control-data), a positive duration in seconds and the preserved, trajectory-independent context of the interval containing `t`. Use its applicable historical rate and [temporally compatible geometry](#geometry-compatibility-matrix). An empty context is valid when sufficient. Apply [PRC-03 accounting](#context-representation-and-accounting) to the 4 KiB individual limit including reference costs and the 256 KiB aggregate including each shared payload once. Never query current controls, live world or movement policy, and never pass a fresh input. Apply [PRCC-02](#context-reuse-matrix) to avoid initiating command effects through retained parameters. An unresolved discrete event, such as a change in restrictions between `t` and `b`, prevents alignment. Preserve all PR-06 destination gates.

Use the PR-04 purity, protection and [collision rules](#movement-policy-and-collision-ownership). With `"model"` the model resolves collisions, with `"sdk"` the SDK performs one compatible historical pass on a successful result, and with `"none"` both omit local response. The default SDK path provides internal uniform continuation where compatible with authoritative motion, restrictions and collision data. No custom path implicitly calls `simulate` or substitutes default physics.

| Outcome | Required disposition |
|---|---|
| Fresh table with exactly four finite kinematic fields | Validate ownership and collision result, then process complete eligible steps. Only the entire reconstruction can be published. |
| Optional `align` absent when needed, or explicit `nil, "unavailable"` | Present authoritative state. Preserve healthy registration and intact data. Retry only on a fresh eligible attempt. |
| Exception or other invalid result, including bare `nil`, aliases and non-finite values | Apply RF-01 isolation to the offending generation. Discard partial output. |
| Required preserved context temporarily inaccessible or incompatible for this attempt | Block under PR-02. Only actual loss of required history creates or extends a D4.7 gap. |
| Invalidation during alignment or insufficient remaining work for the suffix | Discard unpublished work. Preserve charges and committed facts. Recheck all gates before any retry. |

Apply [all six PR-03 checkpoints](#six-validation-points) to the complete attempt, including before and after protected alignment and before further integration. Reentry cannot authorize stale publication. Process a fault against its originating generation without isolating a replacement. A refusal alone causes no gap, model isolation, input revision, session failure or reconnect. A new attempt starts from the current eligible anchor.

| Requirement | Implementation boundary and evidence |
|---|---|
| PRC-01.1 · Capability | Validate optional `align` on v1 registration, retain function identity and apply RF-01 on effective changes. Preserve valid models that omit it. |
| PRC-01.2 · Separation | Align at most once per attempt, only for a positive eligible offset. Preserve complete historical steps and consumed decisions. |
| PRC-01.3 · Context | Use only historical data scoped to the containing interval. Distinguish unavailable capability, resource access, history loss and model failure. |
| PRC-01.4 · Cost | Charge every entered alignment once against the shared 1,024 replay integrations per update, including refusal, exception and discarded work. No refund or separate allowance. |
| PRC-01.5 · Validity | Apply PR-03, RF-01 and SLC-02 across callbacks, retries and publication. Preserve authoritative commits and block stale physical and visual effects. |
| PRC-01.6 · Physics | Use PR-04 units, a validated isolated result and the configured collision owner. Forbid second integration and duplicate collision response. |
| PRC-01.7 · Precision | Enforce exact tick subtraction, numerical equality, remainder, 50 ms ceiling, common target and inclusive 500 ms total horizon without clamping. |
| PRC-01.8 · Evidence | Recompute [alignment evidence](wan-validation-spec.md#temporal-alignment-evidence) for both generic models. Preserve G3 error, R-06.4 time coverage and sample requirements. |

### SDK review PRC-01 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Exact boundary | Use large exact ticks and a boundary tie. Invoke no alignment and charge zero. | PRC-01.2, PRC-01.7 |
| 02 · Inside a step | At 60 ms in 50–66.67 ms, align once by about 6.67 ms. Start the full suffix at 66.67 ms. | PRC-01.2, PRC-01.7 |
| 03 · Phase offset | With ticks 5 ms after every second 60 Hz boundary at 30 Hz, handle each eligible 11.67 ms offset without systematic fallback. | PRC-01.7, PRC-01.8 |
| 04 · Non-integer ratio | At 30 and 144 Hz with common origin, distinguish 60 exact and 240 interior instants per 300 consecutive ticks. | PRC-01.2, PRC-01.7 |
| 05 · Variable cadence | Preserve each original duration. Reject holes, unresolved discrete events and a boundary past the target. | PRC-01.2, PRC-01.3 |
| 06 · Uniform motion | Compare default and directional reference motion at 90 units/s with an independent solution. Preserve authoritative rest and restrictions. | PRC-01.6 |
| 07 · Acceleration | Compare a second model with its own acceleration and deceleration oracle. Never force uniform continuation. | PRC-01.6, PRC-01.8 |
| 08 · Below ceiling | Exercise a real positive offset near zero and one just below 50 ms. Distinguish both from floating-point ties. | PRC-01.7 |
| 09 · At ceiling | Permit 50 ms with sufficient remainder and a 450 ms suffix. Refuse a longer total span. | PRC-01.7 |
| 10 · Above ceiling | Refuse just over 50 ms even in a longer recorded interval. No call, charge or clamp. | PRC-01.4, PRC-01.7 |
| 11 · Optional registration | Omission works at exact boundaries and falls back for positive offsets. Reject wrong types atomically and preserve equivalent identities. | PRC-01.1 |
| 12 · Explicit refusal | Return `nil, "unavailable"`. Charge one, preserve health and recover on a later eligible reconstruction. | PRC-01.3, PRC-01.4 |
| 13 · Fault | Exercise throws, bare `nil`, alias, extra field and non-finite output. Charge each attempt and isolate its generation. | PRC-01.4, PRC-01.5, PRC-01.6 |
| 14 · Historical geometry | Change live geometry. Use the retained version within budget, block temporary loss of access and track irreversible loss separately. | PRC-01.3 |
| 15 · Collision ownership | Exercise all three modes with an obstacle. Check the selected response count and absence of duplicate displacement. | PRC-01.6 |
| 16 · Consumed input | Include Lua refusal and a held direction. Preserve independent motion without replaying input, recapturing context or issuing commands. | PRC-01.2, PRC-01.3 |
| 17 · Reentrant replacement | Change the registered function during alignment. Discard obsolete output and verify the new generation and unchanged network accounting. | PRC-01.1, PRC-01.5 |
| 18 · Suspension | Trigger SLC-02 during alignment. Suppress suffix and publication even after same-update restoration. Revalidate before retry. | PRC-01.5 |
| 19 · Shared budget | After 1,023 charges allow one alignment. If a further step is required, publish nothing and refuse further integrations this update. | PRC-01.4, PRC-01.5 |
| 20 · Independent audit | Reconcile both generic models across all four artifacts. Check offset, costs, causes, error and time coverage with retries and unavailable samples. | PRC-01.8 |

## PRC-02 Asynchronous gameplay rejection

**Option B.2, alternative 2 and policy B.** The [server records the movement sequence](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L994-L1064) before invoking game logic. A [rejection response](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L607-L633) identifies the command and carries a zero movement ACK. UDP can deliver either the response or a covering snapshot first, or lose either one. A later movement can also overtake an earlier one. A covering ACK alone cannot distinguish acceptance, refusal and an earlier send skipped by ordering.

### Independent evidence and ownership

Use [bounded gameplay response correlations](session-lifecycle-spec.md#gameplay-response-correlation) independently of D4 pending movements. A validated rejection proves refusal of one actual send. Only a valid ACK in an applied snapshot retires covered movements on scoped paths. The current PR-06 decision owns future dispatch. Keep these three responsibilities separate even when the same decision has several wire sequences.

For example, if direction 101 is refused before its ACK, preserve the pending send and exclude effects that rely on 101. If a snapshot covering 102 has already reconciled both sends, a first correlated refusal of 101 may still notify the game. It cannot undo the snapshot or cancel 102. Once recorded, the exclusion follows the affected history for as long as needed under D4 and R-08. Removing a response correlation cannot make refused work eligible again.

### Selective reconstruction and future sends

Identify affected live effects, retained inputs and dependent results, including collisions and subsequent trajectory calculations. Invalidate affected speculative output immediately under [PR-03](#six-validation-points), including work in flight or awaiting publication. Preserve eligible later decisions, recorded durations and independent authoritative motion. A refused keepalive does not erase an earlier accepted direction. A later send cannot retroactively authorize the refused trajectory. Check [context reuse](#context-reuse-matrix) before deriving effects from retained inputs. Never convert a retransmission into an extra physics step.

On eligible scoped replay paths rebuild only from an applicable authoritative anchor with a reproducible suffix. Apply PR-01, PRC-01 and the shared R-08 budget. Never subtract a guessed displacement, infer the server processing tick from response receipt, replace a refusal with a stop or replay a refused input. Keep [required historical resources](#geometry-access-and-lifetime) for eligible continuation independently of response correlation. When attribution, timing or context is insufficient, present authoritative state under [PR-02](#fallback-eligibility-matrix) until all gates pass. Refusal alone creates no D4.7 gap. Reassess presentation under PR-05 without a second correction for work already reconciled. Preserve live-only and disabled paths and R-03 positional correction without invoking a legacy handler during reconstruction or creating an unscoped ACK queue.

Keep [PR-06 ownership](#movement-decision-ownership). A rejection cannot arm, accelerate or replenish retries. Preserve the ordinary 100 ms directional cadence, suppression during incapacitation and eligible recovery send. Preserve only the remaining stop allowance of up to three sends including the first, at least 30 ms apart within 500 ms. Keep R-01.6 single-attempt and destinations single-send. Recheck the applicable policy, ownership and session gates at dispatch. Never revive superseded work, resample controls or advance the input revision solely because of a refusal.

### Rejection processing matrix

For each row apply RF-02 expiry and SL-01 credit independently. “Once” requires a first eligible response for a real send of the current binding and refers to `on_intent_rejected(reason)`. Local suppression never synthesizes that callback.

| Event | Network accounting | Prediction and control | Notification |
|---|---|---|---|
| Valid rejection before covering ACK | Keep pending send | Exclude attributable effects | Once |
| Covering ACK after refusal | Retire covered sends | Reconcile normally | No extra event |
| Covering ACK before refusal | Preserve retirement | No repeat correction of reconciled work | Once if still correlated |
| Refusal of a superseded decision | Preserve records | Keep current decision | Once |
| Refusal of an older keepalive | Preserve other sends | Do not veto the entire decision | Once |
| Destination refused | Await coverage if pending | Stop dependent speculation without resending | Once |
| Stop refused | Await coverage if pending | Do not assume rest or restart redundancy | Once |
| Non-movement action refused | No movement change | No automatic physics change | Once |
| Response lost | Retire only by valid ACK | Use authoritative reconciliation | None inferred |
| Duplicate response | No change | No change | None |
| Expired, evicted or unproven correlation | No change | No change | Bounded diagnostics only |
| Wrong peer, room, epoch or envelope | No change | No change | None |
| Prior send refused during SLC-02 | Preserve eligible accounting | Keep control suspended | Once under R-04 |
| Admission rejection | Apply D2 and D3 | Preserve unrelated active session | Route under R-04 |
| Asynchronous `error:` | No retirement | Preserve last valid state | Separate diagnostic |
| Local policy denial | No new send | No authorized effect | No remote rejection |

| Requirement | Implementation boundary and evidence |
|---|---|
| PRC-02.1 · Correlation | Bound gameplay correlations independently of retirement to 256 entries and 2 s per binding. Consume each response at most once. |
| PRC-02.2 · Validation | Validate ownership, peer, category, exact matching sequences, scope and envelope before effects. Separate admission, gameplay and diagnostics. |
| PRC-02.3 · Accounting | Never use refusal to advance ACKs, allocation, baselines, RTT, world progress or gap coverage. Apply SL-01 credit separately. |
| PRC-02.4 · Attribution | Exclude effects of the refused send and invalidate dependent results. Preserve independently eligible later inputs and authoritative motion. |
| PRC-02.5 · Reconstruction | Use a valid anchor, intact eligible steps and PRC-01 within R-08 or fall back under PR-02. Do not invent a processing instant or repeat a correction. |
| PRC-02.6 · Dispatch | Preserve decision ownership, policy, ADR 0003 recovery and stop limits, single-send destinations and SLC-02 suspension. |
| PRC-02.7 · Delivery | Commit internal effects and consume correlation before protected callback delivery. Revalidate PR-03 and R-04 ownership after reentry or failure. |
| PRC-02.8 · Evidence | Independently audit [rejection evidence](wan-validation-spec.md#gameplay-rejection-evidence), retirement, invalidation, fallback and coverage. Never infer policy from free-form text or score a response as a snapshot. |

### SDK review PRC-02 acceptance matrix

Exercise applicable cases on both runtimes and descriptors, across supported profiles, with default and custom models, live-only handler and disabled prediction. Observe actual wire sends and consumer-visible state inside handlers.

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Rejection first | Exclude dependent motion now. Keep the send pending until a valid covering snapshot. Credit and notify once. | PRC-02.1, PRC-02.3, PRC-02.4 |
| 02 · ACK first | Retire first, then notify once while correlated. No second correction. | PRC-02.1, PRC-02.5 |
| 03 · Higher ACK first | Apply ACK 102 before refusal of 101. Preserve the committed trajectory and decision 102. | PRC-02.3, PRC-02.4 |
| 04 · Lost rejection | Reconcile on a covering snapshot alone. Neither infer a refusal nor require the response for recovery. | PRC-02.3, PRC-02.5 |
| 05 · Duplicate | Repeat before and after retirement. No repeated callback, timer credit, invalidation or retention extension. | PRC-02.1, PRC-02.7 |
| 06 · Missing proof | Exercise unsent, expired, evicted and consumed entries. No gameplay effect or timer credit. | PRC-02.1, PRC-02.2 |
| 07 · Direction to direction | Refuse the first direction after replacement. Preserve the new direction and future sends. | PRC-02.4, PRC-02.6 |
| 08 · Direction to destination | Preserve the new single-send target. Never revive old keepalives. | PRC-02.6 |
| 09 · Destination to direction | A late refusal cannot cancel the new direction or resend the old target. | PRC-02.4, PRC-02.6 |
| 10 · Older keepalive | Refuse one redundant send after another send of the same decision. Preserve independent motion without adding a step. | PRC-02.4, PRC-02.6 |
| 11 · Stop refused | Preserve remaining authorized stop attempts only. Verify timing, total cap and single safety stop. | PRC-02.6 |
| 12 · Incapacitation | Suppress ineligible sends and allow normal recovery without another key press or immediate rejection retry. | PRC-02.6 |
| 13 · Independent motion | Preserve authoritative velocity despite a refused command. Verify a refused action and local policy denial separately. | PRC-02.2, PRC-02.4 |
| 14 · Dependent trajectory | Recompute acceleration and collisions from the anchor. Retain eligible later steps without subtracting a guessed displacement. | PRC-02.4, PRC-02.5 |
| 15 · Predicted destination | With `predict_destination = true` exclude refused target effects. Preserve unrelated motion and verify one wire send. | PRC-02.4, PRC-02.6 |
| 16 · Timing unavailable | Fall back without deriving a tick from receipt or manufacturing a gap. Resume only with safe timing and continuity. | PRC-02.5 |
| 17 · In-flight work | Invalidate affected replay or alignment during reentry. Discard stale output, preserve work charges and authoritative commits. | PRC-02.5, PRC-02.7 |
| 18 · Exhausted work | Preserve intact eligible history and exclusion across a later retry. Never publish partial results. | PRC-02.5 |
| 19 · Invalid scope | Vary source, room, epoch, envelope sequences, token, ID and ACK. Reject contradictions before effects. | PRC-02.2, PRC-02.3 |
| 20 · Concurrent admission | A remains active while B is pending. Route a correlated rejection once, including borrowed sockets. Separate unbound admission and `error:`. | PRC-02.2, PRC-02.7 |
| 21 · Suspension | Notify an eligible prior refusal under SLC-02. Preserve suspension and prevent stale control after restoration. | PRC-02.6, PRC-02.7 |
| 22 · Handler behavior | Test missing, throwing and reentrant handlers including replacement and disconnect. Observe committed effects before dispatch and no stale follow-up. | PRC-02.7 |
| 23 · Independent bounds | Exercise 255, 256 and 257 mixed sends and ages just below, at and above 2 s. Verify no reopened credit, lost exclusion or artificial gap. | PRC-02.1, PRC-02.3 |
| 24 · WAN audit | Reconstruct loss, duplication, reordering, fallback and time coverage for both generic models across all four artifacts. | PRC-02.8 |

## PRC-03 Historical context and geometry

**B.2 capture, alternative 2 for continuity, option B for storage and policy B for access.** A later world cannot supply a missing observation from an earlier interval. The model declares whether it can capture the required external inputs. The SDK determines which data was actually preserved and owns the lifetime of shared immutable geometry. Keep the model v1 interface independent of any game.

### Capture outcomes

Call `capture_context(view, input, dt)` once per eligible original interval when registered. Accept a bounded table or exactly `nil, "unavailable"`. A missing callback supplies an empty context. A missing return from a registered callback is invalid. Do not infer a speed, restriction, terrain or other required value from a later update. Keep authorized gameplay and network accounting independent of prediction availability.

| Capture or resource outcome | Model | History and required action |
|---|---|---|
| Callback omitted | Healthy | Supply empty context. Verify independent prerequisites such as SDK collision geometry. |
| Valid table | Healthy | Retain isolated data and allow otherwise eligible integration. |
| Valid empty table | Healthy | No additional model dependencies declared. Keep SDK gates. |
| `nil, "unavailable"` | Healthy | Do not integrate with guessed data. Assess missing required history under PR-02. |
| Bare `nil` or no return | Healthy, contract diagnostic | Reject invalid context under R-08. |
| Invalid return type or discriminator | Healthy, contract diagnostic | Reject invalid context under R-08. |
| Cyclic table | Healthy, contract diagnostic | Reject before retention. |
| Function or arbitrary mutable reference | Healthy, contract diagnostic | Reject before retention. |
| Individual cost above 4 KiB | Healthy | Reject over-budget capture and account for required loss. |
| Aggregate cost would exceed 256 KiB | Healthy | Enforce the ceiling before retention. Record actual loss separately from saturation. |
| Capture throws | Isolate offending generation | Discard incomplete data and apply RF-01. |
| Reentry invalidates capture | Recheck effective configuration | Discard stale results, release provisional references and reassess continuity under PR-03. |
| Preserved resource temporarily inaccessible | Healthy | Retain intact history and retry reconstruction only when eligible. |
| Required historical resource permanently lost | Healthy | Record the affected gap under PR-02 and D4.7. |
| Foreign, forged or expired handle | Healthy, contract diagnostic | Reject invalid data. Never resolve by matching version alone. |

For every failed capture or lost resource, apply [PR-02 actual loss](#concurrent-causes-and-actual-loss) to required data. Missing an original observation that cannot be reproduced leaves a gap even if its source recovers on the next update. Mark the highest affected actual movement where applicable. With no identifying send retain the unavailable local time range until an applicable anchor and its entire required path no longer need it. Never manufacture an ACK dependency. Preserve other gaps independently. Continue eligible new captures during fallback.

An explicit refusal from [`align`](#optional-v1-alignment-function) leaves preserved inputs intact. An explicit capture refusal cannot authorize later recapture. Retry integration only from preserved inputs. Invalid capture data follows R-08, while thrown callbacks and invalid kinematic outputs follow RF-01. Evaluate staleness and generation before applying any result. No failure here alone authorizes a new session, revision or synthetic gameplay rejection.

### Geometry access and lifetime

| v1 surface | Contract |
|---|---|
| `view.geometry_version` | Applicable obstacle version when known. Metadata alone cannot reconstruct the resource. |
| `view.geometry` | Opaque SDK reference to applicable, complete, reproducible geometry during capture, or `nil` when unavailable. Return it inside the context to retain the dependency. |
| `geometry:count()` | Number of historical obstacles. Zero means a known empty resource. |
| `geometry:get(index)` | Read an isolated obstacle descriptor at a valid one-based index in stable order for that resource. |

For example, a game requiring geometry can return `{ speed = speed, geometry = view.geometry }` after validating both inputs, or `nil, "unavailable"` when either is missing. Read `context.geometry` during `simulate` and `align`. Preserve the same resource identity and ordering in all eligible invocations. Expose historical values using the [SDK obstacle conventions](../../loci/obstacle.lua#L95-L141), including exact ID, shape, world coordinates and dimensions, collision attributes and isolated captured properties. A descriptor write cannot affect the resource, other reads or public obstacles. Reject out-of-range access without exposing unrelated data.

Only SDK-issued references from the applicable capture may enter retained context. Limit reads to the authorized callback invocation. A saved handle cannot access another invocation, keep a resource alive or resolve to the current world. Issue scoped access to the same retained data on each legitimate invocation. Expose no consumer-controlled retain, release or general resource registry. A mutable live obstacle or a consumer-supplied version number cannot substitute for a reference.

Bind each immutable resource to its owning continuity and actual complete revision. Distinguish new resources across version wrap, unversioned replacements, clears and changed bindings even when numeric values coincide. Share the resource across intervals, including implicit dependencies of default or `"sdk"` collision handling. Keep collision ownership under PR-04. A model that needs no geometry need not capture it. Never treat incomplete obstacle repair as a known empty version. Observe [session geometry rules](session-lifecycle-spec.md#historical-geometry-ownership) and [PRCC-01 dependency tracking](#evidence-and-dependency), including reads whose only retained result is a scalar.

Acquire references only within budget and retain required resources through the final eligible interval or active attempt using them. On rollback, invalidation, eviction, model change, promotion or retirement, release each obsolete claim once. Protect active reads until callback exit without allowing stale publication. Drop historical ownership at the last release independently of Lua garbage collection. Replacing live geometry does not mutate preserved geometry. If preservation becomes impossible, invalidate affected work and record actual loss. Do not evict the active world to repair prediction.

### Context representation and accounting

Preserve plain, bounded data by value. Validate finite numeric values, booleans, strings, keys and nested tables with deterministic traversal and size checks. Reject cycles, closures, live objects, mutable external aliases and structures whose size or contents cannot be verified. Handle SDK geometry references explicitly. Before implementation document a reproducible sizing rule for keys, values, table structure, individual references and shared payloads. Bound validation itself and check projected occupancy before committing data. Measure actual Lua heap separately on both runtimes.

| Charge | Inclusive ceiling and ownership |
|---|---|
| Individual context | 4 KiB for owned data and the cost of each reference. Do not duplicate the shared payload in this charge. |
| Historical aggregate | 256 KiB per binding for all retained individual costs plus each distinct historical resource payload once while referenced, including SDK-managed collision data. |
| Other limits | Preserve D4's 256 movements, 2 s and 500 ms, R-08's 512 intervals and 1,024 replay integrations per update, and PRC-01's 50 ms offset. |

For example, 120 contexts charged at 256 bytes each including references occupy 30 KiB. One shared 32 KiB resource brings the aggregate to 62 KiB. Keeping two such revisions brings it to 94 KiB. Releasing the last claim on the first revision removes 32 KiB from that total if individual costs remain unchanged. A required resource that cannot fit by itself precludes dependent reconstruction. Preserve authoritative play and diagnose the cause. A successful [D3.6 assembly](session-lifecycle-spec.md#d3-deadlines-and-capacity) does not guarantee historical capacity.

Apply [PR-03 checkpoints](#six-validation-points) and SLC-02 to capture, resource access and publication. A positive PRC-01 offset requires the containing interval's preserved inputs even though its step is skipped. An exact boundary alone requires no preceding context for alignment. Under [PRC-02](#selective-reconstruction-and-future-sends) exclude refused effects without discarding trajectory-independent data still needed for valid continuation. Reevaluate every dependency against the new path. Never reuse a result derived from a refused trajectory or obtain replacement data from the live world.

| Requirement | Implementation boundary and evidence |
|---|---|
| PRC-03.1 · Results | Accept a valid table or explicit `nil, "unavailable"`. Distinguish omitted callback, missing return, invalid data and exception. |
| PRC-03.2 · Capture | Capture once per eligible original interval. Prohibit retrospective capture, guessed defaults and live reads during reconstruction. |
| PRC-03.3 · Continuity | Distinguish missing original data, temporary inaccessibility of preserved data, permanent loss and exhausted work. Keep sequence and time gaps independent. |
| PRC-03.4 · Representation | Isolate retained data and validate structure, size, types and authorized references deterministically under R-08. |
| PRC-03.5 · Ownership | Scope immutable geometry to binding, identity and revision. Protect reads, replacements and last release across invalidation and retirement. |
| PRC-03.6 · Capacity | Enforce individual and aggregate accounting without multiplying or hiding shared bytes. Measure Lua 5.1 and LuaJIT heap separately. |
| PRC-03.7 · Integration | Enforce PR-03, PRC-01, PRC-02, RF-01 and SLC-02 across capture, access, alignment, replay, discard and publication. |
| PRC-03.8 · Evidence | Verify [historical context evidence](wan-validation-spec.md#historical-context-evidence) independently for both generic models, including recovery, coverage, memory and repeated runs. |

### SDK review PRC-03 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Callback omitted | Supply an empty context. Check SDK collision prerequisites independently. | PRC-03.1 |
| 02 · Valid capture | Mutate original nested data and returned descriptors. Preserved values and other reads remain unchanged. | PRC-03.2, PRC-03.4 |
| 03 · Explicit refusal | Return `nil, "unavailable"`. Preserve model health and gameplay, use authoritative fallback and assess actual loss. | PRC-03.1, PRC-03.3 |
| 04 · Missing return | Distinguish bare `nil` and fall-through from explicit refusal and omission. Diagnose invalid data without isolation. | PRC-03.1 |
| 05 · Invalid structure | Reject wrong types, invalid discriminator, functions, cycles and unauthorized references before retention. | PRC-03.4 |
| 06 · Capture exception | Isolate only the originating generation, release partial claims and preserve network accounting. | PRC-03.1, PRC-03.7 |
| 07 · Missing capture with send | Mark only actual affected sequence coverage. Later intact sends cannot extend the gap. | PRC-03.3 |
| 08 · Missing capture without send | Retain the unavailable range. Require no invented ACK, including when the anchor falls inside that range. | PRC-03.3, PRC-03.7 |
| 09 · Later source recovery | Capture the next eligible interval once. Never backfill the missing observation with a later value. | PRC-03.2, PRC-03.3 |
| 10 · Temporary access failure | Preserve the same resource and retry when available without creating a gap or requiring new ACK progress solely for access. | PRC-03.3, PRC-03.5 |
| 11 · Permanent loss | Invalidate affected work. Neither a different resource nor a matching numeric version can repair missing data. | PRC-03.3, PRC-03.5 |
| 12 · Recovery | Exercise insufficient and covering ACKs, unusable timing and incomplete suffix. Resume only with every required gate satisfied. | PRC-03.3, PRC-03.7 |
| 13 · Shared geometry | Retain one resource across many intervals. Verify stable order and one payload charge despite repeated reads. | PRC-03.5, PRC-03.6 |
| 14 · Version replacement | Replace V7 with V8, change live obstacle order and replay V7. Repeat across successive revisions, wrap and unversioned replacement. | PRC-03.2, PRC-03.5 |
| 15 · Empty versus unavailable | Verify a complete clear returns count zero. Incomplete or unknown data cannot prove an empty world. | PRC-03.1, PRC-03.5 |
| 16 · Invalid reference | Reject forged, stale and cross-binding handles. Check invalid indices and attempted access after callback exit. | PRC-03.4, PRC-03.5 |
| 17 · Individual ceiling | Test 4,095, 4,096 and 4,097 bytes including reference cost. Accept through the inclusive limit only. | PRC-03.4, PRC-03.6 |
| 18 · Aggregate ceiling | Test 262,143, 262,144 and 262,145 bytes including shared versions. Refuse excess before retention and test one oversized resource. | PRC-03.6 |
| 19 · Last release | Hold an active read across retirement of an interval. Release exactly once after the final user and reclaim capacity without waiting for garbage collection. | PRC-03.5, PRC-03.6 |
| 20 · Lifecycle | Switch models, rejoin with proven continuity, replace epoch and disconnect. Preserve only eligible resources and release obsolete claims. | PRC-03.5, PRC-03.7 |
| 21 · Reentry or suspension | Invalidate capture during a callback. Discard provisional work, prevent stale effects and check same-update restoration. | PRC-03.7 |
| 22 · Alignment and simulation | Verify the containing context for a positive offset and each original context for complete steps. Test exact boundaries and collision ownership. | PRC-03.2, PRC-03.7 |
| 23 · Selective rejection | Refuse an input with geometry-dependent effects. Rebuild from preserved data or fall back, including a rejection during alignment. | PRC-03.3, PRC-03.7 |
| 24 · WAN audit | Recompute capture counts, memory, reference release, gaps, recovery and coverage across repeated runs of both generic models. | PRC-03.6, PRC-03.8 |

## PRCC-01 Temporal geometry compatibility

**Option B.2, alternative 2, dependency policy B and recovery policy 2.** Check whether the preserved geometry applies to each dependent part of the trajectory. Keeping both V7 and V8 available proves neither the boundary between them nor permission to replace one with the other. Preserve the v0.7.1 wire contract, PRC-01 limits and R-06 criteria.

### Evidence and dependency

Start with the applied [world tick and obstacle version](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L133-L152) and the owning continuity. A complete embedded obstacle list can supply the resource directly. For compact snapshots resolve the applicable complete revision under [session ownership](session-lifecycle-spec.md#historical-geometry-ownership). Preserve exact ticks, modular version ordering and PRC-03 identity, including clears, wrap and unversioned replacements. Unknown identity cannot be inferred from a coincident number.

A chunk supplies versioned data. Its [envelope tick](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L90-L99) identifies transmission. The server can [resend current geometry](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L953-L974) and send chunks [before simulation](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L684-L718) and [after simulation](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/game_loop/tick.rs#L837-L865) in one tick. Delivery order, local completion time and the active map alone cannot date activation. Two snapshots with different versions can bound a change without identifying its exact boundary.

Allow continuation from the last compatible reference within the existing horizon while there is no contradictory evidence. Do not require future snapshots for every predicted step. A known change whose possible effective times overlap a dependent span blocks that span until resolved. Cross versions only when authoritative evidence and PR-01 timing establish the applicable resources on both sides of an existing step boundary. Require the same boundary for all plausible transition times under the frozen timing criteria. If v0.7.1 cannot establish it, wait for an applicable anchor that no longer requires the ambiguous span. Never infer a transition from numerical proximity or split a step.

Determine dependency at original capture and retain it with the interval. Include enabled default obstacle response, `collision_mode = "sdk"`, model-required geometry, retained references and geometric data derived during capture. Track scoped geometry reads even if only a scalar survives in context. A derived value retains its source identity and dependency. Apply PRC-03 accounting to resources actually retained. Neither `"model"` nor `"none"` alone establishes independence. Allow proven geometry-independent work through this check. If independence is uncertain, require compatibility. Recheck [effective input and context](#validation-before-reuse) after refusals and mode changes. No new registration field is required. Preserve R-07 live-only, disabled and unscoped paths.

### Geometry compatibility matrix

Apply these rows to required spans after session and ownership checks. Any blocked dependent span prevents publication of the entire reconstruction. A compatible row grants no exemption from other gates.

| Reference | Required history or observation | Disposition |
|---|---|---|
| V7 | Complete applicable V7 | Allow compatible work. |
| V8 | V7 for a span already governed by V8 | Fall back. Preserve both resources as applicable. |
| V7 | V8 without a proven transition boundary | Fall back. |
| V7 | V7 to V8 at a proven eligible boundary | Use each preserved resource on its own side. |
| V7 | Change inside an indivisible step | Fall back without splitting the step. |
| V8 | V8 assembly incomplete | Await the required resource. |
| V8 | Preserved V8 temporarily inaccessible | Retain history and wait for access. |
| V8 | Required V8 irrecoverably lost | Apply PR-02 and D4.7. |
| V8 | New compatible anchor and suffix, same ACK | Permit recovery if all gates pass. |
| V8 | V7 recorded, proven independent model and span | Allow otherwise eligible work. |
| V8 | V7 terrain dependency with `collision_mode = "none"` | Fall back. |
| V8 | Complete, explicitly empty V8 | Allow compatible work with zero obstacles. |
| V8 | Missing chunks without proof of an empty resource | Await evidence. |
| V7 | V7 preserved, newer revision known with ambiguous timing over the span | Block dependent work. |
| Same version number | Resource from another binding | Reject reuse. |
| `u32::MAX` | Version `1` after wrap | Apply modular ordering and verify transition timing separately. |
| Embedded geometry | Complete and identifiable matching historical revision | Allow compatible work. |
| Any | SLC-02 suspension | Block prediction regardless of geometry. |

### Validation and recovery

Before entering model code check all dependencies identifiable in the selected path. For a positive [PRC-01 offset](#alignment-eligibility-and-cost) validate the original containing context over the remaining span. At an exact tie skip alignment and still validate every required complete step. For example, a V8 anchor at 60 ms in a V7-dependent 50–66.67 ms step cannot authorize the 6.67 ms call merely because it fits the 50 ms ceiling. Charge zero for a call prevented before entry. Never substitute live geometry, rewrite context or recapture.

Revalidate at the [six PR-03 checkpoints](#six-validation-points), including after reentry, version changes and PRC-02 selective invalidation. If compatibility fails during integration, discard all unpublished physical and visual output. Charge attempted work once against R-08. Preserve applicable world commits, ACKs, refusal exclusions and intact PRC-03 references. Retry from a freshly selected eligible path. Keep the 500 ms total horizon and 1,024 shared integrations per update.

| Internal reason | Condition | Clearance |
|---|---|---|
| `geometry_pending` | Required complete resource or access to its preserved data is pending | Recheck after valid assembly or restored access to the same resource. |
| `geometry_alignment_unavailable` | Data exists but temporal applicability is unproven or contradicted | Require sufficient evidence or a new compatible reference and suffix. An unchanged movement ACK is sufficient when no independent gap requires progress. |
| `geometry_history_lost` | Required original information was never preserved or was irreversibly lost | Apply [PR-02 sequence or time coverage](#concurrent-causes-and-actual-loss), then recheck the entire path. |

Track coincident causes independently. Neither temporary blocking nor temporal mismatch alone creates a D4.7 gap. A completed repair cannot restore a missing original capture. Reevaluate against each new applicable anchor, even when the ACK is unchanged. These private reasons introduce no connection state, terminal code, callback or independent retry timer.

| Requirement | Implementation boundary and evidence |
|---|---|
| PRCC-01.1 · Anchor | Bind the applied tick, obstacle version and actual complete geometry identity to the authoritative reference and its continuity. |
| PRCC-01.2 · Proof | Require authoritative timing evidence for transitions. Distinguish activation from transmission, receipt and assembly. |
| PRCC-01.3 · Dependency | Track per-interval SDK and model dependencies, including derived values and capture reads. Exempt only demonstrably independent work. |
| PRCC-01.4 · Spans | Check positive alignment separately from every full step, including zero-offset attempts. Preserve original boundaries. |
| PRCC-01.5 · Integrity | Preserve immutable historical resources and context. Prohibit substitution, recapture and invented transitions. |
| PRCC-01.6 · Recovery | Distinguish pending access, incompatible timing and real loss. Permit compatible recovery without artificial ACK progress. |
| PRCC-01.7 · Atomicity | Precheck the path and apply PR-03, PRC-02, PRC-03, R-08 and SLC-02 through integration, discard and publication. |
| PRCC-01.8 · Measurement | Independently verify [geometry transition evidence](wan-validation-spec.md#geometry-transition-evidence), both recovery times and R-06 coverage in all three groups. |

### SDK review PRCC-01 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Stable revision | Match anchor, binding and complete historical resource. No extra fallback under stable geometry. | PRCC-01.1, PRCC-01.3 |
| 02 · Newer anchor | V8 anchor with dependent V7 history blocks reconstruction even with both resources present. | PRCC-01.1, PRCC-01.5 |
| 03 · Newer context | V7 anchor and V8 interval without a proven boundary cannot establish continuity. | PRCC-01.2, PRCC-01.4 |
| 04 · Proven transition | With controlled authoritative boundary evidence apply V7 and V8 at the original boundary. Remove that proof and verify fallback. | PRCC-01.2, PRCC-01.4 |
| 05 · Change inside step | Never split, truncate or retime the affected step. Discard incomplete results. | PRCC-01.4, PRCC-01.7 |
| 06 · Retransmission | Resend a revision at a later tick. Neither retransmission nor receipt dates activation. | PRCC-01.2 |
| 07 · Chunks first | Complete a new resource before the snapshot arrives. Do not retroactively replace the selected historical version. | PRCC-01.1, PRCC-01.5 |
| 08 · Snapshot first | Commit the world normally. Block dependent prediction until complete data and compatibility are established. | PRCC-01.1, PRCC-01.6 |
| 09 · Impaired delivery | Drop, duplicate and reorder chunks across revisions. Check repair scope, stale exclusion and independent timing. | PRCC-01.2, PRCC-01.6 |
| 10 · Empty world | A complete clear permits zero obstacles. Missing chunks cannot establish a clear. | PRCC-01.1 |
| 11 · Version wrap | Order `u32::MAX` and `1` modularly without inferring the activation boundary. | PRCC-01.1, PRCC-01.2 |
| 12 · Numeric collision | Reject equal version numbers from unrelated bindings or epochs. | PRCC-01.1, PRCC-01.5 |
| 13 · Positive offset | Block the incompatible 6.67 ms example before alignment. Verify zero calls and charges. | PRCC-01.4, PRCC-01.7 |
| 14 · Exact tie | Skip alignment, detect an incompatible full step in advance and prevent partial publication. | PRCC-01.4, PRCC-01.7 |
| 15 · Late invalidation | Invalidate after alignment and completed steps. Retain integration charges and discard unpublished output. | PRCC-01.7 |
| 16 · Same ACK | Use a newer compatible anchor with unchanged ACK. Recover if no other condition blocks the path. | PRCC-01.6 |
| 17 · True loss | Lose a required resource permanently. Exercise both sequence and time gaps and require intact remaining data. | PRCC-01.5, PRCC-01.6 |
| 18 · Selective refusal | Reject one send across a geometry change. Preserve unrelated decisions and revalidate the resulting trajectory. | PRCC-01.3, PRCC-01.7 |
| 19 · Independent model | Change geometry during proven independent movement. Preserve prediction subject to the other gates. | PRCC-01.3 |
| 20 · Derived terrain | With `"none"` retain only a scalar derived from a geometry read. Verify that its dependency still blocks incompatible use. | PRCC-01.3, PRCC-01.5 |
| 21 · SDK collisions | Enforce historical geometry even with empty custom context. Resolve each eligible collision once. | PRCC-01.3, PRCC-01.4 |
| 22 · Delivery variants | Exercise embedded and versioned obstacles with full and delta snapshots where supported. Check identical compatibility decisions for equivalent evidence. | PRCC-01.1, PRCC-01.2 |
| 23 · Reentry and suspension | Trigger SLC-02 during dependent work and restore control. Prevent stale calls, output and reference leaks across retry. | PRCC-01.6, PRCC-01.7 |
| 24 · WAN audit | Reconstruct both recovery clocks and time coverage for stable, controlled and frequent changes with both generic models. | PRCC-01.8 |

## PRCC-02 Context reuse after input changes

**Option B.2, alternative 2 and policy A.** An observation can be independent of position yet encode a command that the server refused. The SDK selects the effective input and the eligible spans. The model interprets the historical data and applies only the effects authorized for that use. Preserve the v1 signatures and the existing Lua table format.

### Historical data classification

`capture_context(view, input, dt)` may use the original input to select external observations. Each capture must support the uses applicable to that interval, including eligible original simulation, authoritative continuation and any supported alignment. It need not cover arbitrary future commands. Preserve the original interval, decision, generation, duration and dependencies independently of which effects remain eligible. These categories describe semantics and do not introduce required table keys.

| Data category | Example | Use in reconstruction |
|---|---|---|
| External condition | Gravity, speed limit or acceleration rate | Preserve the historical parameter. Compute its effect at integration. |
| Authoritative restriction | Active slowdown or incapacitation | Respect its established validity for the span, independently of a refused request. |
| Historical resource | Immutable obstacle geometry | Apply PRC-03 lifetime and PRCC-01 compatibility rules. |
| Mode parameter | Steering speed or braking strength | Use only for an applicable operation. Possession of a parameter cannot activate the mode. |
| Command-dependent effect | Requested acceleration or impulse | Derive from the effective eligible input. Never bake the requested effect into unconditional motion. |
| Speculative result | Predicted velocity, collision or future position | Recompute from the current reconstruction. Exclude from captured facts. |
| Trajectory-dependent quantity | Friction under the reconstructed position | Derive from reconstructed state and compatible historical data. |
| Refused command effect | Bonus conditional on a denied request | Exclude the effect. Preserve any separately proven authoritative bonus. |

For example, capture an available acceleration rate. During `simulate(state, input, dt, context)` derive directional acceleration from that rate and the eligible direction. A stored acceleration already multiplied by the original direction must never drive `"continue"`. Continue independent inertia, friction and authoritative forces as appropriate. A parameter already reflected in authoritative velocity cannot justify applying its initiating impulse again.

### Context reuse matrix

Use [PR-01 continuity](#authoritative-continuity-matrix) and [PRC-02 attribution](#selective-reconstruction-and-future-sends) to select the effective operation. Supersession changes future ownership. It does not retroactively erase eligible earlier intervals. Preserve time even when excluding an effect. If the remaining motion cannot be reproduced, keep authoritative presentation under PR-02.

| Operation or event | Available context | Required treatment |
|---|---|---|
| Original input remains eligible | Valid original observations | Simulate the eligible step normally. |
| Consumed direction with active velocity | Valid external conditions | Continue independent motion without reissuing the direction. |
| Consumed direction at rest | Valid external conditions | Respect rest or the applicable restriction. Held controls alone cannot restart motion. |
| Direction refused | Direction-dependent acceleration | Suppress that acceleration. |
| Destination refused | Navigation parameters | Never restart the refused route. |
| Stop refused | Braking parameters | Do not assume authorized braking or rest. |
| Keepalive refused | Independent earlier movement | Preserve proven continuity without introducing a step. |
| Decision superseded | Earlier context still applicable | Preserve eligible past intervals and cancel obsolete future work. |
| Later decision | Its own captured context | Use that context at its recorded interval. |
| Mode changes | Distinct contexts | Never carry a prior mode's effects into the new decision automatically. |
| Independent authoritative effect | Reproducible external conditions | Preserve the effect once even after refusal. |
| Purely speculative effect | Depends on a refused decision | Exclude it and recompute dependent results. |
| Temporal alignment | Compatible continuation data | Evolve authoritative motion without introducing a command. |
| Alignment impossible | Insufficient alignment capability | Apply PRC-01 unavailability. Preserve intact history. |
| Geometry-derived data | Temporally incompatible source | Apply PRCC-01 even when only a scalar remains. |
| Required original context missing | Actual historical loss | Apply PRC-03 and PR-02 sequence or time coverage. |
| Rejection during integration | Affected work in flight | Invalidate under PR-03 and retain charges. |
| SLC-02 suspension | Any context | Block control-dependent integration and speculative publication. |

### Validation before reuse

Select the effective input before evaluating the corresponding effects. Recheck the containing context for [alignment](#optional-v1-alignment-function) and each complete step against [geometry evidence](#evidence-and-dependency). Excluding a refused command does not prove independence from previously read geometry. When the remaining dependency is uncertain, require compatibility. If a known prerequisite fails before entry, apply PR-02 without calling the model or charging an integration. Resolution of a geometry condition cannot restore a refused effect.

Keep the original context immutable. Never recapture, merge decisions, substitute live data, infer a stop from refusal or apply the current policy retrospectively. The SDK checks identity, recorded dependencies and eligibility. Only the model can determine the meaning of its private fields. Document and test this contract for each game. The SDK cannot verify arbitrary Lua semantics by inspecting field names.

Use `nil, "unavailable"` at original capture under PRC-03 when required inputs cannot be preserved, or at `align(state, delta_seconds, context)` under PRC-01 when the model cannot safely continue over the offset. Keep `simulate` strict. Every authorized call must return a fresh valid four-field kinematic state, including for `"continue"`. An exception, malformed result or `nil, "unavailable"` from `simulate` invokes RF-01 isolation. A model unable to meet this guarantee must change its capture strategy or avoid unsupported prediction. Do not add a context adapter, another refusal channel or a new fallback reason.

Apply all [PR-03 checkpoints](#six-validation-points) to changed eligibility, reentry and restoration. Preserve committed state, ACKs, other decisions, historical ownership and work already charged. Never publish partial results, reuse a stale correction or resume invalidated effects after control returns.

| Requirement | Implementation boundary and evidence |
|---|---|
| PRCC-02.1 · Signatures | Preserve capture, simulation and alignment signatures. Separate input-guided selection of data from activation of effects. |
| PRCC-02.2 · Classification | Distinguish external facts, mode parameters, conditional effects and trajectory-dependent results. Capture only reproducible historical inputs. |
| PRCC-02.3 · Eligibility | Derive command effects from the effective eligible input. Preserve independent authoritative effects without duplication. |
| PRCC-02.4 · Exclusion | Prevent refused effects during continuation, alignment, replay and control recovery. |
| PRCC-02.5 · Ownership | Preserve interval identity, original duration, order and context across supersession. Use each later decision's own data. |
| PRCC-02.6 · Failure | Preserve PRC-01 and PRC-03 unavailability, strict simulation output and RF-01 isolation. |
| PRCC-02.7 · Validity | Apply PR-03, PRCC-01, R-08 and SLC-02 throughout reuse. Prohibit recapture, retroactive mutation and partial publication. |
| PRCC-02.8 · Equivalence | Use [independent paired traces and negative controls](wan-validation-spec.md#context-reuse-evidence) for both generic models. Keep raw context out of evidence. |

### SDK review PRCC-02 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Input-guided capture | Select relevant external parameters once using the original input. Verify eligibility separately at integration. | PRCC-02.1, PRCC-02.2 |
| 02 · Empty context | Continue reproducible independent motion without mandatory custom fields or a new callback. | PRCC-02.1 |
| 03 · Directional acceleration | Use the recorded rate with the effective direction only. Withhold the requested acceleration on continuation. | PRCC-02.2, PRCC-02.3 |
| 04 · Independent modifier | Preserve an authoritative bonus once. Exclude a denied request for an additional bonus. | PRCC-02.2, PRCC-02.3 |
| 05 · Missing original observation | Exercise explicit capture unavailability. Track required loss under PRC-03 without recapture or automatic isolation. | PRCC-02.6, PRCC-02.7 |
| 06 · Refused direction | No residual acceleration. Preserve a later eligible command and its original interval. | PRCC-02.3, PRCC-02.4 |
| 07 · Refused destination | Never restart navigation from stored steering data, including during recovery. | PRCC-02.4 |
| 08 · Refused stop | Avoid command-dependent braking. Preserve applicable independent deceleration. | PRCC-02.3, PRCC-02.4 |
| 09 · Refused keepalive | Preserve prior independent motion, original duration and eligible later sends. | PRCC-02.4, PRCC-02.5 |
| 10 · Mode replacement | Preserve eligible earlier steps. Use the new decision's own context and authorize no obsolete future work. | PRCC-02.5 |
| 11 · Moving continuation | Evolve independent authoritative velocity without another impulse or send. | PRCC-02.3, PRCC-02.4 |
| 12 · Resting continuation | A previously held direction cannot override rest or a restriction. | PRCC-02.4 |
| 13 · Positive alignment | Preserve external forces without initiating command-dependent effects or applying an authoritative impulse twice. | PRCC-02.1, PRCC-02.4 |
| 14 · Alignment unavailable | Charge the entered call and preserve intact data and model health. Retry only with eligible inputs. | PRCC-02.6, PRCC-02.7 |
| 15 · In-flight invalidation | Exercise rejection, reentry and SLC-02 suspension. Discard stale effects even after restoration in the same update. | PRCC-02.4, PRCC-02.7 |
| 16 · Incompatible geometry | Retain a terrain-derived scalar across refusal. Block incompatible reuse under PRCC-01 and preserve the exclusion after recovery. | PRCC-02.2, PRCC-02.7 |
| 17 · Acceleration and collision | Recompute the corrected path and collision once against compatible historical geometry. Never reuse an earlier collision result. | PRCC-02.3, PRCC-02.5, PRCC-02.7 |
| 18 · Strict simulation | Verify RF-01 isolation for malformed kinematics, an exception and explicit unavailability returned by simulation. | PRCC-02.6 |
| 19 · Paired reference | After refusal, compare reconstructed motion with absence of the refused effect. Detect a deliberately leaked effect in an isolated negative control. | PRCC-02.3, PRCC-02.8 |
| 20 · WAN audit | Recompute both generic scenarios, common-instant error, coverage, suppression and recovery independently across all four artifacts. | PRCC-02.7, PRCC-02.8 |

## R-07 Prediction modes

Option B, variant B.2 extends ADR 0001. This is SDK-local reconciliation. Keep server v0.7.1, protobuf and `.loci` unchanged. Document the [PR-04 model and independent policy](#registration-and-ownership) in SDK usage material during implementation. Arena remains an independent Block 3 consumer.

| Mode | Normal update | Reconciliation in `SCOPED_ID` and `SCOPED_NAME` |
|---|---|---|
| Default | SDK kinematics | Replay eligible intervals with the same model. |
| `set_prediction_handler(fn)` | Existing callback on the local entity | Apply ADR-0001 positional correction. Never replay the callback or substitute default physics. |
| `set_prediction_model(model)` | Custom model on isolated state | Replay with the same model and each interval's preserved context. |
| Prediction disabled | Server-based presentation | No integration or replay of local inputs. |

Apply the [PR-06 matrix](#destination-prediction-matrix) to destination movement in every mode. Prediction mode is independent of the transport profile. Scoped profiles retain D4 ACK validation, retirement and history limits even with the old handler. In `LEGACY_UNSCOPED`, preserve R-03 positional correction in all modes without ACK-dependent history. Only the active mode may integrate an interval. Apply RF-01 to selection, replacement and fault isolation.

Under the [WANC-01 scenario and prediction matrix](wan-validation-spec.md#scenario-and-prediction-matrix), verify the default 30 Hz reference and the 60 Hz custom acceleration model independently at every G5 level. The latter uses 120 world units/s (2 units/tick), PRC-01 alignment and PRC-03/PRCC-02 history. Preserve enabled transport repair in every mode. Apply PRCC-01 by actual dependency. A model independent of geometry need not suspend solely for assembly. Legacy handler and disabled modes retain applicable functional and negative controls outside the primary statistical populations.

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

Each entered [alignment](#alignment-eligibility-and-cost) uses one replay integration from this same per-update budget.

### Why the budgets are independent

For a steady client rate `f` over retention window `T`, estimate the number of intervals as `ceil(f × T)`. The table assumes one integration per update and no early retirement. Variable rates require counting actual intervals. A server tick rate of 30 Hz does not constrain the number of client updates.

| Client updates/s | Intervals in 2 s | Occupancy at the initial ceiling |
|---:|---:|---:|
| 30 | 60 | 11.7% |
| 60 | 120 | 23.4% |
| 120 | 240 | 46.9% |
| 144 | 288 | 56.3% |
| 240 | 480 | 93.8% |

At 240 updates/s, 2 s of continuous simulation produce 480 intervals. With 512 occupied intervals, the aggregate budget allows an average of 512 bytes per interval with its own context. The update ceiling accommodates two 512-step reconstructions only if no other replay work, including alignment, consumes that budget. These calculations explain the starting values. Actual cost depends on the model, retained references and runtime.

Apply [PRC-03 sizing and lifetime rules](#context-representation-and-accounting) to both context limits. The individual ceiling rejects a single outsized context. Repeated valid captures can still reach the aggregate ceiling first. Reference lifetimes and Lua object overhead require actual heap measurements. Multiple snapshots delivered in one update share the work ceiling, even across a model switch. A call count bounds integrations, while CPU time depends on the model.

### Why the original steps matter

For `v ← v + a × dt`, then `x ← x + v × dt`, start at rest at zero with acceleration 100 world units/s². After 50 ms velocity is 5 and position is 0.25. After the second 50 ms velocity is 10 and position is 0.75. Combining them into 100 ms gives the same velocity and position 1.00. Automatic merging would change the reconstructed trajectory. A fixed local rate would also change the timing supplied to existing games.

### Retention and publication

Apply [PR-02](#concurrent-causes-and-actual-loss) to distinguish lost historical data from temporarily blocked access. Apply [PR-03](#six-validation-points) before retrying or publishing. Include captured steps awaiting integration in retention limits.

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

Option B, variant B.2 and policy B. Preserve D4 network accounting independently of R-07 prediction mode. R-08 ceilings still apply across local changes. Model isolation is a local prediction condition, separate from the four connection states and nine R-04 failure codes. Apply the [invalidation matrix](#invalidation-matrix) to reentrant changes and calls into game code. Model isolation leaves the [independent movement policy](#movement-policy-and-collision-ownership) in effect.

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

**Recovery example.** Apply the [fallback eligibility matrix](#fallback-eligibility-matrix) throughout. With 101 acknowledged, switching models invalidates pending intervals through 103. Continue tracking valid new-generation movements 104 and 105. ACK 102 leaves prediction suspended. ACK 103 permits replay of the intact eligible suffix 104–105 from an applicable state. Another loss can advance the required bound. When only computation runs out, R-08.4 permits retry without advancing that bound. Reject invalid or excessive context and mark a gap only where required data is lost. Suspend geometry-dependent prediction until the required geometry and continuity are available. Neither condition alone isolates the model as a throwing function would.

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
