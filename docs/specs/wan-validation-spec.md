# WAN validation and telemetry

**Accepted for Phase 7, Block 2 · Implementation pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0008](../adr/en/0008-reusable-wan-validation-and-evidence-integrity.md) · [ADR 0009](../adr/en/0009-client-determinism-boundary-and-reproducibility.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this protocol to calibrate the SDK and evaluate a frozen candidate. Run the generic workloads without Arena. The [delivery plan](phase7-block2-sdk-wan-plan.md#acceptance-matrix) retains the server handoff and K1–K8. Treat published server v0.7.1 and the clean SDK package as integration inputs.

[D5](#d5-wan-acceptance) · [R-05](#r-05-evidence-integrity) · [R-06](#r-06-measurement-protocol) · [WAN-01](#wan-01-independent-evaluation) · [WAN-02](#wan-02-reproducible-network-simulation) · [WAN-03](#wan-03-sampling-and-eligibility) · [WAN-04](#wan-04-controlled-recovery-episodes) · [WAN-05](#wan-05-execution-and-promotion) · [WANC-01](#wanc-01-validation-applicability) · [WANC-02](#wanc-02-verdict-hierarchy) · [WANC-03](#wanc-03-experiment-candidate-and-execution-identity) · [WANC-04](#wanc-04-requalification-and-evidence-reuse) · [WANC-05](#wanc-05-resuming-interrupted-acceptance)

Requirement and matrix identifiers belong to the SDK review. Server review numbers are local to the linked server documents. Acceptance cases describe work to verify during implementation.

## D5 WAN acceptance

Option B separates mandatory correctness, empirical thresholds and diagnostics. The implementation must satisfy the contractual limits from the outset. Calibrate the initial empirical thresholds below, document any changes with evidence and obtain approval before freezing the acceptance configuration. All measurements and test results remain pending.

**G1 · Functional correctness.** Require 100% of the existing SDK suite (migrating legacy fixtures that relied on unconfirmed snapshot restore, uncorrelated credential acceptance, or monkey-patching global `math.random()` to match the new admission and ADR 0009 contracts while preserving full coverage) and K1–K8 to pass. Fail on any wrong identity, cross-room or cross-epoch contamination, partial snapshot commit, tick or ACK regression, incorrect or repeated callback, replay of consumed input, credential disclosure, runtime failure or breach of decisions 2–4. Exercise these guarantees throughout the applicable fault scenarios, including stress.

For the [SL-02 cases](session-lifecycle-spec.md#sdk-review-sl-02-acceptance-matrix) use a generic change-only consumer. In R-05 evidence distinguish requests to resample from actual fresh sends, safety stops and SDK retries. Record revision changes by local observation ordinal without exporting opaque values. Include recovery within one update and across updates. Reserve Arena integration for Block 3.

For [SL-03](session-lifecycle-spec.md#sdk-review-sl-03-acceptance-matrix) pair controlled commits with a live UDP run against v0.7.1. Hold a real movement from the previous client, preserve its source address across simulated process restart and release it only after the R-02 floor is committed. Verify the intervening future ACK on distinct ticks. Rebind from a distinct address and match the first fresh movement send to the new epoch's authoritative ACK. Correlate actual sends and commits in `events.csv` and `telemetry.csv` with the SL-03.7 fields, local bounds and callback outcomes. Reconstruct the streak, operation count and rearming independently. Preserve exact decimal values without storing credentials. A socket change, readiness or visible displacement alone cannot prove server consumption.

**G2 · Network profiles and G3 · Correction limits.** Values for jitter, loss and reordering apply independently in each direction. The table lists nominal round-trip time and the base delay to inject on each leg. Measure effective RTT. Stress also exercises loss bursts and 6.2 s outages. Distinguish link interruption from an application pause. Apply the [WAN-02 impairment semantics](#impairment-semantics).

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

**G5 · Execution levels.** Each row applies per runtime and configuration selected for the suite. Durations are simulated. Measure wall-clock cost separately for CI planning. Apply the [WAN-05 promotion matrix](#validation-stages-and-promotion-matrix) independently of G5 run counts.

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

## R-05 Evidence integrity

Options B and B.1 extend D5.7. Keep the [production ring](../../loci/telemetry/stats.lua#L97) and provide a separate, optional incremental collector for the headless suite. Fix the [existing exporter](../../loci/telemetry/exporter.lua#L8-L77) in the same work item.

| Parameter | Initial value |
|---|---:|
| Circular production history | 18,000 records (default; configurable via `max_csv_rows` / `set_max_csv_rows`) |
| Maximum records per QA batch | 256 |
| Maximum serialized bytes per batch | 256 KiB |
| Maximum flush interval | 1 s simulated |
| Lost records, collector duplicates or silent write failures | 0 |

**Planning evidence.** At the SDK baseline, a Lua 5.1 export of 9,000 synthetic samples retained rows 1,801–9,000. At 18,000 it retained 10,801–18,000. A write control against a full device failed while the exporter returned a path and count. [Current snapshot telemetry](../../loci/init.lua#L404-L422) also precedes stale-tick rejection. A received packet, a committed state and an eligible correction can have different counts. Repeat these checks against the implementation.

| Requirement | Implementation boundary and evidence |
|---|---|
| R-05.1 · Production export | Preserve the 18,000-row default ring (amended from 7,200 under Issue #45 / Card #174; lazily allocated, FIFO wrap, configurable), HUD, F4, quit deduplication (`csv_dirty`), and public API. Check actual output results including delayed failures at flush or close. Cover native I/O and the LÖVE fallback. Keep `csv_dirty = true` on write failure and surface errors through the existing failure path without success messages. |
| R-05.2 · Optional QA collection | Attach an internal, injectable collector at actual SDK observation points. Keep production independent of QA files and preserve identical simulation outcomes with capture disabled or enabled on the same controlled trace. |
| R-05.3 · Batches | Bound each batch at 256 records and 256 KiB of serialized data. Flush at the first limit, at most 1 s of simulated time with pending data, and at finalization. Flush before a row would overflow. Treat a record that cannot fit safely as an explicit collection failure. Keep one continuous file per series. |
| R-05.4 · Sampling | Assign contiguous collection ordinals per series, independent of server ticks, before buffering. Distinguish datagrams, snapshot commits, correlated Pong measurements, reconciliation and recovery. Count real duplicates and reordering in transport data without inventing additional commits or RTT samples. |
| R-05.5 · Integrity | Reserve an exclusive run directory. Check open, write, flush, close, readback and final publication of temporary `.partial` files. Compare produced, written and reread counts per series and verify ordinal continuity, record shape and aggregates. Never overwrite a previous run or accept an incomplete set. |
| R-05.6 · Verdict | Issue `PASS` only for complete valid evidence meeting the criteria, `FAIL` for complete valid evidence of a failed criterion and `INVALID` for missing, insufficient, truncated, interrupted or inconsistent evidence. Preserve observed failures even if integrity fails. Both adverse outcomes block required CI. The supervising runner must detect missing completion independently of the writer. |
| R-05.7 · Measurement | Account separately for simulated elapsed time, real processing time and collector overhead including I/O. Compute complete-run statistics without retaining all rows during simulation. Preserve exact decimal uint64 fields, explicit unavailable metrics under R-03, and sanitized outputs including temporary files and errors. |
| R-05.8 · Reproduction | Execute the matrix below. Independently recompute totals, maxima, percentiles and verdict from the collected data and the frozen methodology. Check seed isolation and agreement across all four artifacts. |

**Per-run publication.** Apply the [WAN-01 origin and publication rules](#origin-and-publication). Keep each stream incremental. Finalize and verify the two CSV files before reporting completion. Publish the validated summary and use `results.json` as the last completion record. The runner checks all four artifacts for a completed run. A write failure can leave no readable verdict. A missing or inconsistent completion record must yield `INVALID` in the runner even in that case. Retain whatever diagnostic data was written safely.

| Final file | Required contents |
|---|---|
| `summary.md` | Human-readable profile, revisions, seed, outcome, passed and failed criteria, percentiles, maxima and integrity report. |
| `results.json` | Format version, effective configuration, runtime, descriptor, exact revisions, commands, parameters, seeds, fault schedule references, counts by series, aggregates, completion status, verdict and causes. |
| `telemetry.csv` | Ordered numerical samples with collection ordinal, type, monotonic time, tick where available, valid RTT and jitter, pre-smoothing correction, history occupancy, interpolation delay, prediction availability and queue occupancy. Include R-08.7 update and history samples. |
| `events.csv` | Ordered, timed records of fault injection and actual delivery, admission, resume, state transitions, drops, fragment handling, keyframe and obstacle recovery, synchronization loss, callbacks and terminal outcomes. Include RF-02.7 deadline decisions, R-08.7 resource events, ordinals and scope sufficient for correlation without secrets. |

### SDK review R-05 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 17,999, 18,000 and 18,001 source records | Production retains the most recent 18,000 at most, in order (and custom limits such as 7,200 wrap identically). QA preserves every record, including the first. | R-05.1, R-05.4 |
| 20,000 records across ring wraps | Verify full QA series and high errors deliberately placed at the start. Production first retained ordinal is 2,001 with `csv_dropped == 2,000`. | G5, D5.7 |
| Record, byte and simulated-time boundaries | Test below, at and above each limit independently. End with an incomplete batch. Verify no unbounded queue, hidden loss or duplicate write. | R-05.3, D5.6 |
| Fragments, reordering, duplicate packets and Pongs | Count each observation in the appropriate population. One committed snapshot cannot produce multiple corrections due to transport duplication. | K2, G4 |
| Unavailable legacy measurements and large ticks | Preserve unavailable versus measured zero and adjacent uint64 values beyond double precision through export and readback. | D4.3, R-03.7 |
| Unwritable path, full device, failed flush or close | Production never reports false success. QA reports `INVALID` through the runner even if the writer cannot persist the verdict. | R-05.1, R-05.6 |
| Truncation, dropped or repeated ordinal, malformed row | Detect corruption even when the total row count matches. Preserve diagnostics and reject the run as `INVALID`. | R-05.5, R-05.6 |
| Interrupted run or publication error | Stop during capture and between file publications. Missing completion or a partial set cannot pass. Retain recoverable evidence. | R-05.5, R-05.6 |
| Consecutive seeds and repeated run identifiers | Reset counts, timers and aggregates. No shared output, overwrite or accidental reuse of a prior verdict. | D5.3, R-05.5 |
| Collector overhead under saturation | Compare identical simulated traces with and without collection. Measure peak batch usage and elapsed I/O separately from SDK processing. | D5.6, R-05.7 |
| Valid success, valid regression and insufficient evidence | Independently recompute outcomes `PASS`, `FAIL` and `INVALID`. Only the first permits mandatory acceptance. Review final and partial artifacts for secret leakage. | G1, K6, D5.7 |

## R-06 Measurement protocol

Option B. Keep G1, evidence integrity, measurement rules, minimum counts, required configurations, finite recovery and UDP integration mandatory. Calibrate G3, coverage, recovery targets and resource budgets. Stress visual quality and coverage, host performance and real UDP latency are diagnostic. Keep contractual checks active during stress and warm-up.

A trial can have few corrections simply because prediction was unavailable. Check temporal coverage independently of the error distribution. A complete failed trial and a trial with missing evidence both block acceptance. Keep their causes distinct.

For example, a residual of six world units at a reference speed of three world units per tick corresponds to two ticks, or about 66.67 ms at 30 Hz. Use the scenario reference even at a stop. In a sorted series of 3,450 samples, the nearest-rank P95 uses the 3,278th observation. Aggregate raw independent repair episodes within their own population, never per-seed percentiles.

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

**Recovery clocks.** Record `t_fault`, `t_detected`, `t_request` (first actual request), `t_link_restored` and `t_recovered` or terminal failure. Report detection and first-request delay relative to the fault, total outage `t_recovered − t_fault` and primary recovery time `t_recovered − t_link_restored`. For isolated loss use the scheduled drop as restoration. Natural recovery may have no request. Preserve that absence. Stop timing only on a usable atomic world for keyframes or complete expected geometry for obstacles. In both Full and Extended require keyframe P95 ≤ 1 s and geometry P95 ≤ 1.5 s. Smoke P95 is diagnostic. Apply [WAN-04 episode accounting](#episode-accounting-and-verdicts) and the [eight recovery instants](#episode-clocks-and-completion). Keep D3's 5 s and six sends from each repair's own start across restoration. Record persistent outage as a separate bounded-failure test. Distinguish infrastructure failure from failed recovery.

**Execution matrix.** Smoke and full each require all four combinations of Lua 5.1 and LuaJIT with `.proto` and `.pb`. Extended requires Lua 5.1 with `.proto` and LuaJIT with `.pb` at minimum for calibration and release, plus other combinations affected by changes to loaders or runtimes. Full is mandatory before implementation merge. The table below gives ordinary totals per scenario across five profiles and the required configurations. Run both [WANC-01 scenarios](#scenario-and-prediction-matrix) independently at every level. Budget separately for recovery, compatibility, saturation, additional scenarios and D5.5 real UDP runs. The repair minima below apply separately to each [WAN-04 explicit repair population](#episode-populations). Budget directed controls separately. The ordinary sample minima below apply to the SDK reference scenario. Apply [WAN-03 feasibility and calibration](#feasibility-before-acceptance) to every scenario.

| Suite | Measured time after warm-up | Nominal ticks at 30 Hz | Minimum ordinary samples per run | Minimum episodes per repair type and applicable profile/configuration | Main runs / simulated time |
|---|---:|---:|---:|---|---|
| Smoke | 25 s | 750 | 300 | 3 (diagnostic P95) | 60 / 30 min |
| Full | 115 s | 3,450 | 1,000 | 100 | 400 / 13 h 20 min |
| Extended | 295 s | 8,850 | 3,000 | 250 | 500 / 41 h 40 min minimum |

Keep calibration seeds separate from blind acceptance. When a threshold changes, retain the previous results, record the rationale and approval, then freeze a new set before evaluation. The [session specification](session-lifecycle-spec.md#d3-deadlines-and-capacity) defines the D3.7 polling and queue budgets. The [prediction specification](prediction-reconciliation-spec.md#r-08-replay-budgets) defines the separate R-08 replay ceilings. Use their frozen values when calibrating capacity. Keep the R-05 collector's byte and count limits independent of both.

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

### Temporal reconciliation evidence

For the [18 PR-01 cases](prediction-reconciliation-spec.md#sdk-review-pr-01-acceptance-matrix), use the existing bounded R-05 artifacts. In `events.csv` correlate sanitized binding and generation, decision and actual send, tick and ACK, original receipt, processing and commit, reference tick and local instant, rate, RTT observation and mapping changes. Record estimate availability and quality, chosen step boundary, offset, comparison target, selected interval identifiers and durations, and any suppression or fallback cause. Preserve exact identifiers and omit raw model contexts. Distinguish local cancellation from loss after dispatch.

In `telemetry.csv` retain the reconstructed duration and both positions at the common instant before smoothing for each eligible sample. Preserve unavailable time by cause. Under R-06 use frozen inputs and recorded steps to recompute selection, duration, offset, residual and coverage independently. A retry against the same commit cannot add a second sample. Compare estimated timing with controlled ground truth where available. Never score misaligned states, deduct the offset from G3 error or record zero for an unavailable comparison. Missing required evidence remains `INVALID`.

Calibrate adjustment bounds, quality criteria and alignment on both generic scenarios at fixed and variable rates, including asymmetry, jitter, delayed processing, pauses and cadence changes. Freeze the method before blind acceptance. Report error and unavailable coverage in `results.json` and `summary.md` under the existing G3 and R-06 thresholds. Keep the current four artifacts and budgets.

### Authoritative fallback evidence

For the [18 PR-02 cases](prediction-reconciliation-spec.md#sdk-review-pr-02-acceptance-matrix) link sanitized binding, generation and interval identifiers to the PR-01 records. In `events.csv` distinguish capture, attempted and completed integration, discarded work and publication. Record cause entry and clearance independently, the outstanding sequence bound, any unavailable time range without a send, and the anchor, suffix and conditions used for recovery. Record resource identifiers without raw game data.

In `telemetry.csv` retain counts, occupancy peaks, active and unavailable durations and concurrent causes. Recompute R-06.4 coverage from the independent eligibility schedule. Capture alone earns no active time. Replaying a step later cannot retroactively credit fallback time or multiply coverage. Preserve each cause's duration and use the union of overlapping outages within expected activity for total unavailable time. For example, a gap over 0–80 ms and missing geometry over 50–100 ms block 100 ms in total when the entire period is eligible. Verify counts, causes, durations and coverage in `results.json` and `summary.md` with the existing R-05 limits and verdict rules.

### Reconstruction invalidation evidence

For the [18 PR-03 cases](prediction-reconciliation-spec.md#sdk-review-pr-03-acceptance-matrix) link attempts to PR-01 timing and PR-02 fallback observations in R-05 `events.csv`. Use sanitized local ordinals for the operation, binding, owner, model generation, playable period, selected anchor and required history. Record the target, relevant checkpoint, invalidation cause, discarded or published outcome and any later retry. Keep the public revision opaque. Never serialize its value or raw consumer data.

Use `telemetry.csv` to reconcile attempted replay integrations per update, including work discarded after exceptions, reentry or handoff. Under R-06 independently reconstruct eligibility from transitions, verify the absence of stale publication and check committed ACKs and baselines separately. Verify that unrelated changes preserve eligible work. Reconcile causes, counts, recovery and cost with `results.json` and `summary.md` within the existing evidence limits.

### Custom model contract evidence

Run the [24 PR-04 cases](prediction-reconciliation-spec.md#sdk-review-pr-04-acceptance-matrix) with the extracted SDK on both runtimes and descriptors. Include the legacy handler, disabled prediction, a directional reference and a second acceleration and deceleration game. Use independent expected positions and velocities in declared units. Verify both examples and the public API documentation against the package.

In R-05 `events.csv` correlate sanitized registration, model version and generation, independent policy outcome, input kind, actual sends, callback phase, collision owner, geometry version and suppression or isolation cause. Record callback counts, applicable rates, steps and common-instant observations in `telemetry.csv`. Exclude raw contexts, game properties and callback errors. Under R-06 recompute conversions, collision counts, authorization and replay results independently. Check `results.json` and `summary.md` within existing limits. A local policy denial is distinct from a server rejection.

### Physical and visual evidence

Run the [20 PR-05 cases](prediction-reconciliation-spec.md#sdk-review-pr-05-acceptance-matrix) with identical physical inputs and controlled presentation changes. In R-05 `telemetry.csv` record the common-instant pre-correction and reconciled positions, raw physical error, presented position, offset magnitude and elapsed visual time. Track convergence duration, authoritative fallback and coverage separately. In `events.csv` correlate eligible commits and invalidations with discarded corrections, offset rebases, visual limits, forced displacements and hard snaps by cause, including the accumulated-offset guard.

Under R-06 independently recompute G3 from physical samples before smoothing or clamps. Reconstruct visual decay and convergence from the configured thresholds, rate and elapsed intervals. Count each elapsed interval once, including updates with multiple commits. Verify snap causes against the scenario and flag unwarranted snaps even when the offset guard triggered. Never give active prediction credit for visual convergence during fallback. Check both sets of results in `results.json` and `summary.md` under the existing R-05 limits.

### Movement decision evidence

For the [24 PR-06 cases](prediction-reconciliation-spec.md#sdk-review-pr-06-acceptance-matrix) use standalone keyboard, click and mixed-control traces. In R-05 `events.csv` correlate sanitized owner and decision ordinals, mode changes, policy outcomes, cancellation, scheduling, actual dispatch, loss, observed delivery, committed movement ACKs and validated rejections. Record prediction opt-in and fallback separately. Keep expected targets in controlled fixtures. Avoid exporting raw user inputs, game data or credentials.

Verify switches between modalities, ordering and Lua outcomes against v0.7.1 over real UDP. Use [the two server ordering controls](https://github.com/Loci2D/loci2d/blob/v0.7.1/tests/move_sequence_ordering_test.rs#L228-L360) and controlled Lua games with acceptance, refusal and an absent navigation handler. Distinguish pre-dispatch cancellation from lower-sequence delivery after a newer command. Observe actual server motion, remaining movement after lost destinations and stop consumption independently of client presentation and ACKs.

Under R-06 reconcile command, retry and cancellation counts against `telemetry.csv`, `results.json` and `summary.md`. Exercise both runtimes and descriptors across the R-03 profiles with appropriate peers or fixtures. Keep the unscoped path free of movement ACK dependencies. Report injected destination loss separately from SDK drops. A lost request never proves a modality change on the server.

### Temporal alignment evidence

Run the [20 PRC-01 cases](prediction-reconciliation-spec.md#sdk-review-prc-01-acceptance-matrix) with alignment-capable directional and acceleration/deceleration references. Exercise omission and refusal separately. Calibrate the 50 ms ceiling and numerical tie rule before acceptance. Use a 30 Hz server with clients at 30, 60, 120, 144 and 240 Hz and variable cadence. Sweep phases of 0, 1, 5 and 10 ms plus near-boundary instants. Include asymmetry, batching, stops, restriction changes and collisions. Freeze the clocks, phase convention, model inputs and expected activity independently of SDK output.

In R-05 `events.csv` correlate each sanitized commit and attempt with the estimated instant, containing interval, boundary, target, requested offset, capability, outcome, cause and charge. Separate exact anchors, required alignments, entered calls, completions, refusals and discarded work. In `telemetry.csv` retain work totals, unavailable durations by cause and physical error at the boundary against independent ground truth where available. Reconstruct the alignment and suffix independently. Reconcile counts, costs and distributions with `results.json` and `summary.md` within the existing limits.

Alignment success rates are diagnostic. Preserve the full common-instant G3 residual before smoothing and the applicable ordinary sample minimum (1,000 per Full reference run). No zero imputation, subtraction of alignment error, duplicate samples for retries or retroactive coverage. Apply R-06.4 to eligible simulated time, counting overlapping outages once. For 115 fully eligible seconds, the initial LAN, light, nominal and adverse floors allow at most 1.15, 2.30, 5.75 and 11.50 seconds of unavailability respectively. Recompute from actual expected duration for other schedules. Missing required evidence is `INVALID`.

### Gameplay rejection evidence

Run the [24 PRC-02 cases](prediction-reconciliation-spec.md#sdk-review-prc-02-acceptance-matrix) with deterministic delivery schedules and real UDP against v0.7.1. Use controlled Lua refusals and independent server observations to distinguish a lost response, a skipped send, a refusal and normal consumption. Reverse delivery order and inject loss and duplicates. Include both generic models and applicable positional and disabled controls. Verify scoped ownership across replacement and ambiguous unscoped traffic separately.

In R-05 `events.csv` link sanitized binding, decision, exact send identity and category to actual dispatch, receipt, processing, correlation expiry or eviction, one-use consumption, watchdog credit, callback order, committed ACK, affected intervals and subsequent dispatch. Record causes without free-form text, secrets or raw context. In `telemetry.csv` report correlation occupancy and age separately from pending history, invalidations, attempted replay cost, unavailable durations and recovery. Verify the [independent limits](session-lifecycle-spec.md#gameplay-response-correlation) including churn across repeated saturation.

Reconstruct attribution, ownership, corrections and eligible time outside the SDK. Reconcile `results.json` and `summary.md` against the two traces within existing R-05 bounds. A rejection supplies neither RTT nor a G3 sample. Count eligible snapshot comparisons only once, retain refused-motion outcomes and apply R-06.4 to the union of outages within independently expected activity. A refusal cannot retroactively redefine eligibility. Preserve the existing verdict and evidence rules.

### Historical context evidence

Run the [24 PRC-03 cases](prediction-reconciliation-spec.md#sdk-review-prc-03-acceptance-matrix) with the extracted package on Lua 5.1 and LuaJIT and both descriptors. Use both generic models, known empty and missing geometry, successive complete versions, temporary access failure and actual loss. Change live data after capture. Check callback scope, historical obstacle order, alignment across version transitions and a refusal during reconstruction. Include variable cadence, saturation, reentry, replacement and repeated teardown.

In R-05 `events.csv` link sanitized interval, binding, generation and resource identifiers to capture outcome, acquisition, invalidation, release, final release, affected send or time range and recovery anchor. Distinguish lost data from blocked access, unavailable alignment, refusal of a gameplay command and exhausted work. Export no raw context, geometry, properties, handles or callback text. In `telemetry.csv` track individual costs, shared bytes by distinct retained resource, intra-update aggregate peaks, live claims, heap peaks, fallback durations and replay work. Separate active geometry and pending assembly from historical charges.

Freeze the [sizing rule](prediction-reconciliation-spec.md#context-representation-and-accounting) and fixture sizes before acceptance. Recompute occupancy from independent inputs and lifetime events, including short-lived peaks and the final release without relying on garbage collection. Check the 62 and 94 KiB examples and both byte boundaries. Reconcile counts, causes, recovery, heap measurements and R-06.4 time coverage with `results.json` and `summary.md` under existing R-05 limits. A capture, blocked attempt or retry cannot earn extra coverage or generate a new G3 sample.

### Geometry transition evidence

Run the [24 PRCC-01 cases](prediction-reconciliation-spec.md#sdk-review-prcc-01-acceptance-matrix) for both generic models. Freeze independent geometry changes, authoritative ticks, delivery schedules, dependencies and expected movement windows before scoring. Use controlled boundary evidence for the positive transition case. Keep the evaluator's ground truth private from the SDK. Exercise ambiguous transitions over published v0.7.1 UDP without assuming the protocol supplies an activation timestamp.

| Geometry workload | Purpose | Acceptance treatment |
|---|---|---|
| Stable geometry | Detect needless blocking with steady movement and no version change | Preserve all applicable profile gates. |
| Controlled transitions | Vary timing, order, loss, repair, clear, wrap and dependency, including values derived from geometry | Require compatibility, atomicity and recovery checks. Apply existing quality and coverage gates to required runs. |
| Frequent changes | Measure repeated revision churn, resource pressure and outage sensitivity | Initially diagnostic for calibration of empirical performance. Keep evidence integrity, resource bounds and functional invariants mandatory. |

In R-05 `events.csv` correlate sanitized binding, snapshot tick and revision, historical resource identity, capture dependency, chunk transmission and delivery, assembly, timing evidence, selected spans, causes, invalidations and resumed publication. In `telemetry.csv` retain offset, charged work, blocked duration by cause and total outage. Recompute the [compatibility matrix](prediction-reconciliation-spec.md#geometry-compatibility-matrix) from evidence available to the SDK at each decision. Check the actual physical outcome against the independent scenario as well.

Keep the R-06 obstacle recovery endpoint at complete expected geometry. Separately record when dependent prediction becomes available again through a complete eligible publication. Use the same fault and link restoration references where applicable. Report any delay after assembly, independent blockers, natural recovery without a request and episodes with no prediction interruption separately. A new anchor can restore compatibility with an unchanged ACK. Never stop the prediction clock solely because assembly finished or count a retry as another G3 sample.

Verify both timelines and R-06.4 coverage independently in `results.json` and `summary.md`. Count the union of outages within the frozen eligible schedule. For example, twelve disjoint 100 ms pauses in 115 eligible seconds leave about 98.96% coverage, below the initial LAN floor. Keep the full precision for verdicts. Preserve the existing four artifacts, thresholds, sample minima, repair deadlines, G5 totals and verdict rules. Budget focused calibration separately.

### Context reuse evidence

Run the [20 PRCC-02 cases](prediction-reconciliation-spec.md#sdk-review-prcc-02-acceptance-matrix) with both generic models on the extracted package, both runtimes and both descriptors. Freeze the independent physics reference, tolerance, eligibility schedule and comparison instants before acceptance. Keep the same authoritative starting state, original step durations, external forces, restrictions, applicable historical geometry and later eligible decisions in each pair.

| Controlled trace | Independent expectation |
|---|---|
| A · Correlated rejection | Exclude only the refused effect while preserving elapsed time and independent motion. |
| B · Effect absent | Evolve the same intervals without that effect. Keep later commands at their original instants. |
| Negative control | Deliberately leak the refused effect through retained context in an isolated fixture. The evaluator must detect the resulting divergence. |

Once the refusal is known, compare the reconstructed positions and velocities at each eligible common instant before smoothing, including intermediate steps so a later collision cannot hide a transient error. Live predictions before delivery may differ. Retain those observations for ordinary G3 and coverage rules without retroactively changing them. A late refusal of already reconciled work cannot trigger a second correction for the test. Require A and B to match each other and the independent reference when the command has no other authoritative effect. Compare wire activity, callbacks, ACKs and work charges against their own trace expectations. A refusal may legitimately change those observations. Check unavailable comparisons and expected fallback separately. An unintended refusal to simulate cannot earn an equivalence pass.

For example, start at position 0 with velocity 10 units/s and two 50 ms steps, updating velocity before position. Exclude a refused acceleration of +100 units/s², then apply an eligible −100 units/s². Both valid traces yield `(x, vx) = (0.50, 10)` then `(0.75, 5)`. Leaking the first acceleration yields `(0.75, 15)` then `(1.25, 10)`. Detect the negative control independently and exclude its synthetic trajectory from ordinary G3 and coverage populations. Failure to detect it fails the functional check. Missing required evidence remains `INVALID`.

Repeat with direction, braking, deceleration, navigation, terrain changes, collisions and independent authoritative modifiers. For incompatible geometry, first verify the required fallback and absence of partial publication. Compare equivalent motion only once both paths are eligible, with the refusal still excluded. Keep a separate compatible run where the leaked effect is observable. Exercise [PRCC-01 compatibility](prediction-reconciliation-spec.md#geometry-compatibility-matrix) before and after rejection and on retry. In R-05 `events.csv` correlate sanitized pair, interval, decision, effective input kind, operation, resource identity, invalidation and publication. In `telemetry.csv` preserve kinematics, work and active or unavailable time. Keep raw contexts, properties and callback payloads out of all artifacts. Verify `results.json` and `summary.md` independently with the existing R-06 rules. Intermediate QA comparisons never create extra G3 samples or coverage.

### Movement ACK evidence

Run the [SL-05 matrix](session-lifecycle-spec.md#sdk-review-sl-05-acceptance-matrix) on Lua 5.1 and LuaJIT with the actual loader, one descriptor path accessible per fresh process. Repeat from the extracted SDK outside the checkout. Record the runtime, loaded descriptor identity, decoder mode, peer profile and capability mask. Use independent wire bytes for omitted zero, explicit zero, positive controls, adjacent large values and the unsigned maximum. Use historic schemas to generate peer fixtures only, except deliberate stale-local negative controls. Verify both loader paths reject incompatible structures before sending.

In the existing R-05 artifacts record availability separately from exact decimal ACK values. Preserve an available zero and exclude unavailable samples from ACK statistics. Correlate fragment acceptance or rejection, SL-01 activity, atomic commits, SL-03 streak changes and actual retirement by scoped ordinal. Check candidate failure and unrelated codec settings. Runtime and loader combinations are execution dimensions of the same 16 cases.

### Exceptional recovery evidence

For [SLC-01](session-lifecycle-spec.md#slc-01-exceptional-rebind-precedence) link the recovery type and owner, originating binding, incident and candidate by sanitized identifiers in R-05 `events.csv`. Record contradiction confirmation, first actual candidate dispatch, last eligible activity on A, both absolute deadlines, processing times, expired causes, selected cause, candidate survival or cancellation, suppression reason for any competing recovery and the terminal outcome. Preserve send counts, promotion and closure events without logging credentials.

Under R-06 reconstruct both deadlines from the original observations, compare them before looking at processing order and replay ownership changes. Distinguish an exact tie from two deadlines first noticed in the same update. Check that A's activity never renews B, surviving B retains its remaining budget, and an expired incident cannot start an ordinary recovery. Verify the [16 cases](session-lifecycle-spec.md#sdk-review-slc-01-acceptance-matrix), including late remote transfer, reversed timer enumeration and independent post-promotion deadlines. Keep SL-04 admission statistics separate from exceptional attempts.

### Gameplay suspension evidence

For the [18 SLC-02 cases](session-lifecycle-spec.md#sdk-review-slc-02-acceptance-matrix), use a generic consumer. Record operational state separately from public gameplay eligibility. In the existing R-05 artifacts correlate sanitized binding, cause, suspension start and duration, blocked attempts by category, canceled sends, suppressed stops, authoritative commits, revision transitions and first fresh movement consumed. Keep evidence bounded under R-05. A blocked call creates no movement send or simulated interval. Account for suspended time explicitly when reporting prediction coverage.

In the live v0.7.1 run measure authoritative position and velocity before, during and after transfer independently of local prediction. Report any continued movement and its duration or the observation bound if still moving. Verify consumption by a committed ACK tied to a real new-epoch movement. Separately verify the actual effect in a directional scenario with no external forces or movement restrictions, including a lost first neutral packet. Neither a hidden player nor the epoch transition proves a stop. Use this evidence to assess any need for server changes.

### Exceptional notification evidence

For the [18 SLC-03 cases](session-lifecycle-spec.md#sdk-review-slc-03-acceptance-matrix), correlate the existing recovery and suspension records in R-05 `events.csv` by sanitized incident, owner and generation. Record private purpose separately from public classification. Capture logical transition time, processing and dispatch times, event order, actual loss, candidate eligibility at loss and dispatch, restoration due and consumed, and the public code and context where applicable. Distinguish suppressed events, absent handlers, successful delivery, protected errors and reentry using bounded categories. Record public readiness and revision ordinal before handler entry and the consumer's resampling count after update.

Under R-06 reconstruct expected events from deadlines, ownership and committed worlds independently of handler output. Compare counts, ordering, live flags and suppression reasons, including exact ties, unequal accumulated expirations and cancellation. Verify that no new automatic window or blocked gameplay datagram appears. Keep the existing artifact limits, redaction and incomplete-evidence rules. Never export credentials, raw handler errors or mutable game data.

### Automatic reconnect evidence

For [SL-04](session-lifecycle-spec.md#sl-04-automatic-reconnect-window), record the last eligible transport activity, `t_fault`, logical watchdog deadline, `t_detected`, actual send times and ordinals, `t_link_restored`, confirmation and first restored `READY` or terminal failure. In R-05 `events.csv` distinguish scheduled, dispatched, dropped and processed work. Record pauses and detection lateness. An application pause without link failure has no link-restoration timestamp. Preserve missing events and the sanitized operation and binding identifiers.

Reconstruct the watchdog decision, backoff, latest response correlation, remaining margin, send count, promotion and subsequent deadlines independently. Use the actual trace for verdicts and compare with the nominal schedule only under its stated assumptions. Keep automatic admission and restoration separate from the R-06.5 keyframe and obstacle repair P95 populations. Retain evidence of early termination under R-05.6. An external cutoff with incomplete evidence yields `INVALID` and cannot substitute for an SDK timeout.

Record server configuration and correlate client observations with server-side activity, grace entry or expiry, binding transfer, epoch and identity in the existing artifacts. Distinguish active rejoin, active rebind, grace resume, fresh admission and failure. Use event order and scoped identifiers across processes without subtracting timestamps from unrelated monotonic clocks. Exercise both continuous updates with loss in both directions and paused updates with controlled delivery. Keep durations configurable.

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

## WAN-01 Independent evaluation

**B.2, language alternative 2, policy 2 and artifact option B.** Files can agree on the wrong result if every calculation starts from the same SDK decision. Check structural integrity, arithmetic and contractual behavior separately. Use minimal independent references for observable contracts. Keep the SDK under test in Lua 5.1 or LuaJIT. Run the evaluator in a separate Python process for QA only, preferring the standard library where sufficient. The distributed game needs no Python dependency.

### Responsibilities and boundaries

| Component | Owns |
|---|---|
| Frozen scenario | Initial conditions, commands, independent eligibility, external events, physical reference and tolerances |
| Runner | Configuration, isolation, controlled clock, execution and observations at consumer and peer boundaries |
| Simulator | Directional transmission, impairment, actual delivery and ordering records |
| Candidate SDK | Production decisions, internal observations, resource counters and public behavior |
| Collector | Bounded, ordered capture from identified producers and R-05 integrity checks |
| External evaluator | Contract-specific reconstruction, comparisons, metrics and per-run verdict |
| Supervising runner | Evaluator qualification, independent completion and consistency checks, expected population and acceptance |

Use the frozen inputs directly. Keep expected answers private from the candidate. Never import production decision logic or use Arena as a reference. Share declarative wire definitions, trace formats and units where needed. Independently establish expected behavior from the contract, controlled inputs, actual delivery and peer observations. Use small references for scope and deadlines, ACK progression, eligible steps, scenario physics, coverage and statistics. No second general-purpose SDK is required.

### Evidence authority matrix

| Question | Independent evidence or reference | Candidate observation to check |
|---|---|---|
| Requested command | Frozen scenario and consumer invocation | Call received |
| Expected authorization | Controlled policy rules and independent session gates | Policy result and side effects |
| Actual send | Successful transport handoff observed at the boundary | Dispatch record |
| Loss and delay | Simulator schedule and applied impairments | Observed consequences |
| Datagram delivery | Simulator or proxy delivery and clock | Receipt and processing |
| Player identity | Controlled peer or independently observed server binding | Local player selected |
| Room and epoch | Validated wire envelopes and reference session | Active binding |
| Movement consumption | Peer observations and applicable committed snapshot ACK, respecting D4 scope | Normalized ACK and retirement |
| Watchdog activity | Reconstructed SL-01 novelty, scope and timeliness | Granted credit and resulting deadline |
| Deadline | Injected clock, antecedent events and RF-02 precedence | Expiry and transition processed |
| Callback | Expected transition plus independent observation at the registered consumer | Actual callback, arguments, order or suppression |
| Control available | Reconstructed session, suspension and restoration | Public getters and sends |
| Geometry applicability | Authoritative revisions, transition evidence and controlled resource history | Resource selected under PRCC-01 |
| Eligible intervals | Original steps, commands, actual sends, applicable ACKs and refusals | SDK suffix and selected operation |
| Expected kinematics | Independent physics for each generic fixture | Integrated state before smoothing |
| Expected coverage | Frozen eligibility windows or independent scenario callback | Observed active time and reported coverage |
| Transport RTT | Correlated boundary observations and server hold | SDK sample and reported RTT |
| Work and memory | Instrumented acquisitions, releases and attempts, independent occupancy reconstruction and heap measurements | Counters, high-water marks and budget decisions |
| Percentiles and metrics | Recomputed populations, exact counts, durations and frozen formulas | Reported aggregates |
| Verdict | Frozen criteria, trusted observations and supervisor checks | Published outcome and causes |

Specify the observable boundary for each assertion. If an internal event requires instrumentation, reconcile it against independently known inputs, consequences and conservation of counts where possible. Identify limits of observation. Never let an SDK label certify itself. For real UDP, distinguish observed peer behavior from simulator ground truth. A covering ACK alone cannot distinguish acceptance, refusal and a skipped earlier command. Missing required proof cannot produce a pass.

### Origin and publication

Keep the [four R-05 artifacts](#r-05-evidence-integrity). Use the existing `events.csv` and `telemetry.csv` for the independent observations and SDK reports. Bind origin at the observing adapter, for example `scenario`, `network`, `peer`, `consumer` or `sdk`. A candidate-supplied label cannot promote an SDK record to a trusted source. Preserve contiguous ordinals per series. Include record type, sanitized run and scope identities, observation time and clock domain, and applicable causal links to the originating decision, send, datagram, tick, interval, attempt or callback. Preserve exact decimal identifiers and distinguish absent values from zero.

Correlate the two series through stable event identities and explicit ordering for ties. Do not infer cross-stream order from equal timestamps, file order or unrelated monotonic clocks. Reconcile independent producer counts and expected events before accepting ordinal continuity. Distinguish an observed missing action from a broken observer. Retain the original observations unchanged, without credentials, raw context, opaque revisions or arbitrary callback text.

After R-05 finalization of both streams, recompute expectations and metrics externally. Publish `summary.md` and finally `results.json` with the evaluated result and causes. Check both reports against the independent reconstruction. The supervising runner must detect absent or inconsistent completion even when no verdict file can be written. Keep suite completeness separate from the result of any one run. Preserve failed attempts. No additional mandatory per-run file is introduced. Reconcile completed runs and missing obligations in the [three suite files](#suite-artifacts-and-verdicts).

### Verdict matrix

| Observation | Required outcome |
|---|---|
| Complete trustworthy evidence and all mandatory criteria satisfied | `PASS` |
| Complete evidence establishes incorrect SDK behavior | `FAIL` |
| SDK reports full coverage but independent evidence proves a wrong calculation or a missed floor | `FAIL` |
| Consumer observes an unauthorized callback | `FAIL` |
| Intact consumer observer proves a required callback was omitted | `FAIL` |
| Consumed input selected for replay | `FAIL` |
| Mandatory invariant violated under stress | `FAIL` |
| Collector loses a required record | `INVALID` |
| Truncated stream or inconsistent ordinals | `INVALID` |
| Effective configuration differs from the approved frozen configuration | `INVALID` |
| Required independent reference unavailable | `INVALID` |
| Published report contradicts correctly reconstructed results through a publication error | `INVALID` |
| Evaluator misses a known negative control | `FAIL` its qualification and block dependent acceptance |
| Proven functional defect plus compromised mandatory evidence | `INVALID` for the run, retaining the observed defect |

Distinguish an incorrect metric produced by the SDK from corruption of the evaluation report. A trustworthy report of an SDK defect is a valid failure. An untrustworthy publication cannot certify any result. Only `PASS` clears mandatory acceptance. Apply [WANC-02 precedence](#precedence-and-dependencies) after classifying the source of missing values.

### Evaluator negative controls

Use isolated short traces with predetermined expected outcomes. An injected defect counts as detected only when the evaluator identifies the intended discrepancy and classification. Reject an evaluator that accepts a bad fixture or fails an unrelated check instead. Pair controls with valid traces to prevent rejection of everything. Keep synthetic failures outside ordinary quality populations.

| Control | Controlled defect | Required detection |
|---|---|---|
| NC-01 | Hide 2 s of outage by shrinking 115 fully eligible LAN seconds to 113 | Recompute `100 × 113 / 115` from the independent schedule. About 98.26% violates the 99% floor despite internally consistent reports. |
| NC-02 | Retire a movement before a valid applied ACK covers it | Reconstruct actual sends, scope and valid commits. Reject early retirement. |
| NC-03 | Credit a duplicate fragment | Recompute novelty and catch the unwarranted watchdog extension. |
| NC-04 | Omit a required terminal notification while the consumer observer remains healthy | Reconstruct the transition and detect the missing callback. |
| NC-05 | Use dependent V7 geometry with an incompatible V8 anchor | Reject the reconstruction using PRCC-01 evidence. |
| NC-06 | Leak refused acceleration through retained data | Use the [PRCC-02 paired reference](#context-reuse-evidence) to expose the physical divergence. |
| NC-07 | Publish an artificially low P95 with the original samples intact | Recompute the nearest rank and invalidate the inconsistent report. |
| NC-08 | Drop a known event before assigning its collection ordinal | Detect incomplete capture through independent source counts or causal evidence despite gap-free ordinals. |

| Requirement | Implementation boundary and evidence |
|---|---|
| WAN-01.1 · Separation | Separate scenario, runner, simulator, candidate, capture, evaluation and supervision. Keep expected results outside candidate decisions. |
| WAN-01.2 · Authority | Apply the authority matrix. A candidate decision cannot supply its own sole reference. Document instrumentation limits. |
| WAN-01.3 · Evaluator | Run independent Python references outside the SDK without production decision routines or Arena dependencies. |
| WAN-01.4 · Provenance | Preserve the four R-05 files, trusted origins, series ordinals, causal links, clock domains, exact values and sanitized scope. |
| WAN-01.5 · Reconstruction | Independently derive eligibility, deadlines, consumption, interval selection, availability, physical expectations, metrics and verdicts. |
| WAN-01.6 · Classification | Apply the verdict matrix to valid regressions, infrastructure faults and insufficient proof. Preserve observed defects. |
| WAN-01.7 · Controls | Qualify the evaluator with all eight negative controls and their positive counterparts, including omission before numbering. |
| WAN-01.8 · Generality | Preserve R-05 bounds and R-06 guarantees. Verify equivalent SDK behavior with collection enabled and disabled in both generic models. |

### SDK review WAN-01 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Independent success | Reconstruct a valid run from distinct producers and frozen references. Verify all four artifacts and successful completion. | WAN-01.1, WAN-01.2, WAN-01.3 |
| 02 · Missing source | Remove a required external reference. Report `INVALID` even when candidate totals agree. | WAN-01.2, WAN-01.6 |
| 03 · False origin | Supply an SDK record claiming peer origin. Prevent promotion and reject unproven evidence. | WAN-01.2, WAN-01.4 |
| 04 · Equal times | Reverse collection order for simultaneous observations. Preserve their actual causal order across streams. | WAN-01.4, WAN-01.5 |
| 05 · Exact IDs | Distinguish adjacent uint64 values above double precision across both CSVs, reference and reports. | WAN-01.3, WAN-01.4 |
| 06 · Runtime parity | Use the same frozen configuration and directional schedule on Lua 5.1 and LuaJIT. Compare each to the reference. | WAN-01.3, WAN-01.8 |
| 07 · Duplicate activity | Detect NC-03 and verify the correct watchdog deadline. | WAN-01.5, WAN-01.7 |
| 08 · Wrong expiry | Detect incorrect RF-02 precedence for exact ties and distinct overdue deadlines. | WAN-01.5 |
| 09 · Missing notification | Detect NC-04 as a valid failure. Disable observation separately and require invalid evidence. | WAN-01.6, WAN-01.7 |
| 10 · Wrong callback scope | Catch an event delivered for the wrong binding or with incorrect public context. | WAN-01.2, WAN-01.5 |
| 11 · Early retirement | Detect NC-02 on an inapplicable ACK and verify a valid covering snapshot separately. | WAN-01.5, WAN-01.7 |
| 12 · Rejection as ACK | Reject retirement based on a response while preserving legitimate notification and SL-01 credit. | WAN-01.2, WAN-01.5 |
| 13 · Inflated coverage | Detect NC-01 with intact ordinals and independently scheduled eligibility. | WAN-01.5, WAN-01.7 |
| 14 · Replayed command | Detect reapplication of consumed input even when the SDK reports a consistent suffix. | WAN-01.2, WAN-01.5 |
| 15 · Time mismatch | Detect position comparisons at different simulation instants before accepting G3 statistics. | WAN-01.5 |
| 16 · Geometry mismatch | Detect NC-05 and verify a matching-resource control. | WAN-01.5, WAN-01.7 |
| 17 · Residual command effect | Detect NC-06 against the independent physical reference. | WAN-01.5, WAN-01.7 |
| 18 · Partial publication | Catch output published after invalidation or exhausted work. Reconcile spent integrations separately. | WAN-01.2, WAN-01.5 |
| 19 · Incorrect percentile | Detect NC-07 with original samples intact. Distinguish incorrect candidate statistics from a corrupt report. | WAN-01.6, WAN-01.7 |
| 20 · Silent collector omission | Detect NC-08 without relying on ordinal gaps. Require `INVALID`. | WAN-01.4, WAN-01.7 |
| 21 · Proven regression | Complete evidence of an SDK defect must yield `FAIL`, including mandatory stress checks. | WAN-01.6 |
| 22 · Mixed faults | Preserve the observed functional defect while invalidating the run for damaged required evidence. | WAN-01.6 |
| 23 · Missed control | Make an evaluator accept a known defective trace. The supervising runner must fail qualification and block dependent acceptance. | WAN-01.1, WAN-01.7 |
| 24 · Observer effect | Compare independent observations with capture enabled and disabled for both models. Preserve decisions, wire behavior, callbacks and physics under identical simulated conditions. Check costs separately. | WAN-01.1, WAN-01.8 |

## WAN-02 Reproducible network simulation

**B.2, datagram alternative 2, scheduling policy 2 and profile option B.** Freeze the network inputs independently of the SDK. The [development uplink](../../loci/network/protocol.lua#L45-L90) can drop work before a socket send. Both it and the [downlink](../../loci/network/transport.lua#L81-L118) use the global random stream. A seed alone cannot isolate the network from the game or the opposite direction.

**Planning evidence.** On the Lua 5.1 baseline with seed 2071, consume one game draw and call the downlink delay function at 50 ± 15 ms. The observed delay changed from 63.68 ms to 42.73 ms when either another game draw or an uplink jitter draw intervened. Disabled uplink simulation preserved the first result. These values illustrate coupling on that host. They are not portable golden values.

### Execution modes

| Mode | Responsibility | Evidence boundary |
|---|---|---|
| Virtual datagram transport | Accelerated headless runs with controlled clocks, peers and exact timing | Observe successful handoff, network events, delivery to the receiving queue and actual processing separately. |
| Independent UDP proxy | Extracted SDK with published v0.7.1 in single-room and RoomManager modes | Correlate socket results, proxy ingress and egress, observed peer effects and processing. Preserve or change the server-visible source address as the scenario requires. |
| Existing SDK simulator | Local development and isolated tests of local queues and failures | Preserve existing public options. Disable internal impairments during external acceptance to avoid applying them twice. |

Use a common versioned trace contract in both QA modes. The proxy cannot prove receipt by the peer merely by forwarding a datagram. Record host timing and traffic differences separately from the virtual reference. Keep the acceptance machinery outside the distributed SDK. The link operates on opaque encoded datagrams. Adapters own protocol correlation, without exporting secrets or raw payloads.

### Transmission boundary

| Event | Effective sends | Network consequence |
|---|---:|---|
| Sequence allocation, encoding failure or pending local work | 0 | No transmission ordinal |
| Cancellation, local discard or failed transport handoff | 0 | No network loss or in-flight packet |
| Successful socket send or equivalent virtual acceptance | 1 | Assign one original transmission ordinal |
| Accepted then lost | 1 | Preserve send history and record downstream loss |
| Accepted then delayed or reordered | 1 | Preserve the original send time and actual arrival order |
| Accepted then duplicated | 1 | Trace copies independently under the original ordinal |
| Subsequent successful application retry | 1 additional | Assign a new ordinal even for identical bytes |

Apply this boundary to every datagram, including individual keyframe fragments, obstacle chunks and control traffic. With independent loss probability `p`, six required datagrams have probability `1 − (1 − p)^6` of at least one loss before repair. At 5% that is about 26.49%. Dropping complete messages at 5% would understate recovery pressure.

Local cancellation affects only unsent work. Closing a socket, replacing a session, changing epoch or suspending control cannot recall accepted traffic. Preserve its original route and send evidence. A closed destination may prevent receipt. Record that outcome separately. Never transfer a packet to a replacement owner by changing its recorded scope. Apply [PR-01](prediction-reconciliation-spec.md#send-history-and-simulation-time) and D4 when deciding ACK applicability. A successful send alone proves no server consumption.

### Frozen directional schedules

Generate schedules before execution. Freeze the generator version, parameters, scenario, link topology, rate, seed and schedule with R-06. Key ordinal decisions independently by link, direction, fault kind and original transmission ordinal. Use the external clock for timed episodes. A copy shares its original ordinal. A missing or extra send must remain visible within its flow and leave other streams unchanged. Never realign the trace to SDK decisions, protocol sequences or movement IDs. Do not draw from `math.random()` during acceptance replay. Replay the same inputs across runtimes and loaders even if actual traffic differs.

| Trace fields | Meaning |
|---|---|
| `trace_version`, `scenario_id`, `seed` | Reproducible frozen input identity |
| `link_id`, `direction` | Controlled route and client-to-server or server-to-client direction |
| `transmission_ordinal`, `copy_id` | Independent original and copy identity within the flow |
| `fault_kind` | Ordinary impairment or explicit episode, with separate causes for concurrent decisions |
| `scheduled_time`, `observed_time` | Intended and observed instants with event type, unit and clock domain |

Retain the schedule as a versioned input. Correlate applied decisions, actual sends, copies, losses, pending traffic and observations in the four [R-05 artifacts](#r-05-evidence-integrity) under [WAN-01](#origin-and-publication). Record planned and actual counts separately. Report exhausted or missing required trace data as `INVALID`. A proven SDK divergence under a correctly executed schedule remains a functional finding.

Use a controlled monotonic timeline. Preserve sub-tick precision and compare absolute deadlines before rounding reports. Resolve simultaneous network deliveries in frozen link, direction, transmission and copy order. Preserve causal order for events created at that instant. Apply [RF-02](session-lifecycle-spec.md#rf-02-deadline-precedence) at SDK processing time, including strict expiry at equality and chronology after a pause. Network tie ordering cannot override session deadlines.

### Impairment semantics

Keep all [G2 profile values](#d5-wan-acceptance). Apply the following semantics independently in each direction. Calibrate and freeze additional parameters before blind evaluation.

| Condition | Rule |
|---|---|
| Latency | Inject the one-way base on each leg. Measure observed RTT separately. |
| Jitter | Add a uniform offset within the signed G2 range. Record natural order changes. |
| Ordinary loss | Independently drop each accepted original at the configured probability for its direction. |
| Explicit reordering | Independently select additional holds on surviving traffic using G2. Initially use a uniform 1–3 scenario tick intervals, about 33.33–100 ms at 30 Hz. Count holds and actual inversions separately. |
| Duplication | Inject identified copies in directed scenarios. Add no standing G2 duplication rate. |
| Loss burst | Schedule a distinct episode. Preserve the ordinary loss decisions and attribute each actual drop once. |
| Link interruption | For 6,200 ms drop transmissions entering the affected link during `[start, end)`. Preserve already in-flight traffic unless the trace explicitly drops it. Client updates and the server continue. |
| Application pause | For a separate 6,200 ms stop client processing while external time, the peer and the link continue. Model bounded receive buffering. Observe accumulated expirations on resume. |

Keep the SDK's [D3.7 budgets](session-lifecycle-spec.md#d3-deadlines-and-capacity) across both sockets separate from simulator storage, host buffers and R-05 collection. Bound and record each. Distinguish intended link loss, destination unavailability, SDK drops and instrumentation failures. No simulator overflow may masquerade as an injected or SDK drop.

### Simulator qualification

Before trusting a baseline or acceptance run, independently replay small known schedules with successful and defective controls. Verify both directions, event ordering, original and copy identities, applied faults and terminal accounting. At a fixed cutoff reconcile originals plus generated copies with delivered, dropped and still pending datagrams at the same boundary. Separately account for processing and peer effects. Verify that a deliberately broken schedule or count fails qualification and blocks dependent acceptance. Use WAN-01 verdicts for runs. A compromised simulator yields `INVALID`. Complete evidence of an SDK violation yields `FAIL`. Require every mandatory criterion for `PASS`.

| Requirement | Implementation boundary and evidence |
|---|---|
| WAN-02.1 · Separation | Preserve development options. Use independent virtual transport and live UDP proxy for their respective QA obligations. |
| WAN-02.2 · Single impairment layer | Disable SDK degradation during external acceptance. Test local failures and queues separately. |
| WAN-02.3 · Handoff | Apply the transmission boundary per encoded datagram. Count actual sends independently of attempts, copies and consumption. |
| WAN-02.4 · In-flight ownership | Preserve accepted traffic, route and evidence across local cancellation, closure, rebind and suspension. |
| WAN-02.5 · Time and schedules | Freeze independent directional schedules, impairment semantics and stable ordering. Preserve RF-02 and distinguish pause from outage. |
| WAN-02.6 · Capacity | Separate SDK, link, host and collector budgets. Attribute losses and invalidate compromised evidence. |
| WAN-02.7 · Qualification | Verify known outcomes, fault attribution, conservation and negative controls independently before accepting results. |
| WAN-02.8 · Reuse | Keep the link protocol-agnostic. Exercise both generic models, runtimes, loaders and required real UDP routes without Arena. |

### SDK review WAN-02 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Runtime parity | Replay a frozen schedule on Lua 5.1 and LuaJIT. Unrelated game random draws cannot change impairments. | WAN-02.1, WAN-02.5 |
| 02 · Loader parity | Replay the same controlled traffic with text and binary descriptors. Verify one impairment layer and the same decisions. | WAN-02.2, WAN-02.8 |
| 03 · Direction isolation | Vary uplink activity without consuming downlink decisions. Check jitter and explicit holds independently. | WAN-02.5 |
| 04 · Extra send | Add a send on one link. Expose the divergence without shifting unrelated flows or realigning the trace. | WAN-02.3, WAN-02.5 |
| 05 · Encoding failure | Allocate a sequence and fail encoding. Observe no handoff or network ordinal. | WAN-02.3 |
| 06 · Local cancellation | Cancel delayed work before dispatch in an isolated development queue test. Preserve zero sends. | WAN-02.2, WAN-02.4 |
| 07 · Transport failure | Reject a local send. Verify no fictitious downstream loss or eligible movement send. | WAN-02.3 |
| 08 · Downstream loss | Accept and then drop a movement. Preserve one send without inventing consumption. | WAN-02.3, WAN-02.7 |
| 09 · Natural inversion | Force jitter alone to invert delivery. Record no explicit hold. | WAN-02.5 |
| 10 · Directed hold | Verify additional delay, an actual inversion and a separate hold without inversion. | WAN-02.5, WAN-02.7 |
| 11 · Duplicate | Deliver two copies of one send. Reconcile identities and prevent duplicate SDK effects. | WAN-02.3, WAN-02.7 |
| 12 · Lost fragment | Drop one required fragment. Prevent partial commit and verify subsequent recovery. Repeat with geometry chunks. | WAN-02.3, WAN-02.8 |
| 13 · Epoch replacement | Deliver old traffic after an epoch change. Preserve its route and exclude stale effects. | WAN-02.4 |
| 14 · Rebind | Hold a move across rebind. Observe the old source and new binding independently over UDP. | WAN-02.1, WAN-02.4 |
| 15 · Late rejection | Deliver a rejection after replacement. Verify original scope and callback eligibility. | WAN-02.4 |
| 16 · Stop in transit | Suspend after a stop was accepted. Retain the datagram and cancel only unsent stale retries. | WAN-02.3, WAN-02.4 |
| 17 · Link outage | Exercise 6,200 ms including both edges, prior traffic and an explicit in-flight drop variant. Check bursts separately. | WAN-02.4, WAN-02.5 |
| 18 · Application pause | Pause for 6,200 ms with continued peer traffic. Verify bounded buffering, chronological expiry and no retry backlog. | WAN-02.5, WAN-02.6 |
| 19 · Deadline tie | Deliver before, at and after expiry with tied packets. Preserve RF-02 regardless of incidental table order. | WAN-02.5 |
| 20 · Two sockets | Saturate both transports. Verify shared D3.7 limits, timer progress, fairness and drop attribution. | WAN-02.6 |
| 21 · Trace divergence | Inject an incorrect network decision. Fail qualification or invalidate a compromised run. Contrast a proven SDK regression. | WAN-02.5, WAN-02.7 |
| 22 · Simulator saturation | Exhaust link capacity unexpectedly. Require explicit infrastructure evidence and block acceptance. | WAN-02.6, WAN-02.7 |
| 23 · Published UDP | Use the extracted package against v0.7.1 in single-room and RoomManager modes. Check source routing and independently observed effects. | WAN-02.1, WAN-02.8 |
| 24 · Cross-game reuse | Change rate, scale and motion for the second generic model. Reuse the link and qualification controls without game-specific branches. | WAN-02.7, WAN-02.8 |

## WAN-03 Sampling and eligibility

**B.2, alternative 2 and policy 2.** A long period of active prediction can hide missed comparisons. A large sample count can hide long periods without prediction. Require the applicable absolute minimum, complete measurement of independently eligible commits, the applicable time coverage floor and intact evidence together. Keep the [R-06](#r-06-measurement-protocol) G3 limits, nearest-rank statistics, warm-up, suite durations and independent recovery populations.

### Feasibility before acceptance

Freeze the suite, profile, scenario, model, runtime, descriptor, seed, simulation rate, replication schedule and phase, measurement window, eligibility rules, forced events, exclusions and thresholds before the run. Check the maximum possible number of distinct ordinary comparisons against the approved minimum using the actual replication opportunities in that window. Account for planned inactivity and special events. Neither client frames nor nominal simulation ticks guarantee an opportunity. Reject an impossible configuration as `INVALID` before execution. A feasible upper bound does not guarantee sufficient measurements.

| Reference suite | Measured after 5 s warm-up | Minimum ordinary samples | Example upper bound at 10 replications/s | Feasible at that bound with reference minimum |
|---|---:|---:|---:|---|
| Smoke | 25 s | 300 | 250 | No |
| Full | 115 s | 1,000 | 1,150 | Yes |
| Extended | 295 s | 3,000 | 2,950 | No |

The example assumes one comparison per replication with no losses or exclusions. Keep the reference minima at 30 Hz. Other scenarios, including GEN7, must declare, calibrate, approve and freeze their own absolute minima and time coverage floors using the same evaluator. Initially retain 5 s of warm-up. Never derive a passing threshold from observations of the candidate. Keep functional and resource checks active during warm-up. Preserve the diagnostic scope of stress quality and time coverage, with mandatory evidence, applicable sample minima and correctness checks.

### Independent populations

Use one fixed post-warm-up measurement window per run. Match opportunities and observations by sanitized scope, generation and authoritative update identity. Retain the opportunity, receipt, commit and comparison times separately. Freeze window attribution before execution and reconcile boundary crossings explicitly. Never extend the window to recover missing samples.

| Population | Counting rule |
|---|---|
| `N_expected` | Distinct authoritative replication opportunities from the frozen scenario and independent peer reference, before network loss. |
| `N_committed` | Distinct new, valid, atomically applied authoritative updates matched to those opportunities. Reconcile unmatched traffic separately. |
| `N_eligible` | Matched commits for which the independent reference requires an ordinary common-instant comparison under the session and prediction contracts. |
| `N_measured` | Eligible commits with one valid physical comparison at that instant before smoothing, including genuine zero residuals. |

Verify `0 ≤ N_measured ≤ N_eligible ≤ N_committed ≤ N_expected` by identity as well as by count. A missing required commit is observable against the peer and delivery evidence even if all remaining commits were measured. A wrongful SDK refusal, fallback or omission cannot excuse itself. Check expected behavior independently under [WAN-01](#evidence-authority-matrix).

| Indicator | Computation and decision |
|---|---|
| Commit availability | `C_commit = 100 × N_committed / N_expected` is initially diagnostic by profile. Investigate delivery, assembly and application separately. Mandatory protocol violations still fail. |
| Measurement completeness | `C_measurement = 100 × N_measured / N_eligible` must be 100% for mandatory ordinary comparisons. Compare exact identity sets and counts before rounding. |
| Time coverage | `C_time = 100 × T_active_during_eligible / T_expected` uses independent simulated durations under R-06.4. Keep the reference floors of 99%, 98%, 95% and 90% for LAN, light, nominal and adverse respectively. Count the union of overlapping outages once. |

Apply the absolute minimum to `N_measured` per required run. For example, 1,000 valid comparisons from 1,001 eligible commits meet the Full reference count but miss completeness. Conversely, 999 of 999 meet completeness but cannot support Full acceptance. Never report a zero denominator as zero error or 100% coverage. Mark a predeclared inapplicable metric unavailable. A missing required population or denominator blocks acceptance.

### Eligibility matrix

| Observation | Ordinary G3 sample | Independent treatment |
|---|---|---|
| New eligible commit with a valid common-instant comparison | One | Include the pre-smoothing residual even when exactly zero. |
| Isolated fragment | None | Retain transport evidence. Only an atomic commit can qualify. |
| Duplicate snapshot | None | Preserve duplication evidence without increasing commit counts. |
| Stale tick | None | Check correct rejection. |
| Warm-up commit | Outside the measured population | Retain evidence and enforce invariants. |
| Predeclared teleport | Separate | Verify the scheduled displacement. |
| Declared respawn or knockback | Separate | Validate the cause independently. |
| Retry of the same commit | No extra sample | Charge work separately. Do not erase a missed obligation. |
| Legitimately unavailable alignment | Unavailable | Record the independent cause and impact on time coverage. |
| Legitimate authoritative fallback | Unavailable | Debit eligible unavailable time. |
| SLC-02 suspension | Unavailable | Record cause and duration within independently eligible windows. |
| Incompatible geometry | Unavailable | Apply PRCC-01 and track restoration separately. |
| Required comparison omitted by the SDK | Missing, still eligible | Intact observations proving omission yield `FAIL`. |
| Collector loses a required observation | Unproven | Compromised evidence yields `INVALID`. |
| Comparison at different physical instants | Rejected | A proven SDK violation yields `FAIL`. |

For each stage reconcile included and excluded identities with one primary disposition and all concurrent causes. Keep the same exclusion from reducing a population twice. Preserve overlapping durations by cause without summing them for total downtime. A later successful retry cannot retroactively credit availability. Do not pool ordinary measurements across seeds, profiles, scenarios, models, runtimes or descriptors. R-06.5 pooling applies only to its dedicated repair populations.

In the four [R-05 artifacts](#r-05-evidence-integrity) correlate opportunities, commits, measurement obligations, exclusions and durations with the [WAN-02 trace](#frozen-directional-schedules). Recompute all counts, ratios and verdicts externally. Complete evidence of incorrect SDK behavior yields `FAIL` even when that behavior prevented a required comparison. Insufficient statistical evidence without a proven violation, an impossible configuration or compromised observation yields `INVALID`. Preserve observed defects when integrity also fails. Never select favorable retries, silently discard a seed or extend a run. Retain all attempts and apply R-06 change control for recalibration.

| Requirement | Implementation boundary and evidence |
|---|---|
| WAN-03.1 · Freeze | Fix the independent opportunity schedule, measured window, eligibility, special events and configuration before execution. |
| WAN-03.2 · Minima | Retain reference sample minima. Approve scenario-specific calibration separately without changing the evaluator. |
| WAN-03.3 · Feasibility | Check the maximum possible measured population at the configured replication cadence before each acceptance configuration. |
| WAN-03.4 · Denominators | Reconcile four populations and assess commit availability, mandatory measurement completeness and eligible time independently. |
| WAN-03.5 · Exclusions | Apply the eligibility matrix. Preserve causes, unavailable durations and valid zero values without double counting. |
| WAN-03.6 · Isolation | Evaluate ordinary populations per run. Never compensate across seeds, profiles, models, scenarios, runtimes or descriptors. |
| WAN-03.7 · Fixed trials | Prohibit automatic extension, selective repetition, hidden failures and post-hoc changes to the frozen configuration. |
| WAN-03.8 · Classification | Use independent evidence to distinguish proven violations from insufficient proof, collector faults and invalid configuration. |

### SDK review WAN-03 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Smoke below minimum | With 299 of 299 legitimate ordinary comparisons and no proven defect, reject insufficient evidence as `INVALID`. | WAN-03.2, WAN-03.8 |
| 02 · Full boundary | Accept the count at 1,000 of 1,000. Reject a proven omission at 1,000 of 1,001 despite meeting the count. | WAN-03.2, WAN-03.4 |
| 03 · Extended above minimum | Retain all 3,001 valid samples, including the last extreme. Apply quality gates to the complete population. | WAN-03.2, WAN-03.7 |
| 04 · Empty required population | Reject a missing required denominator. Distinguish a declared inapplicable metric from empty required evidence. | WAN-03.4, WAN-03.8 |
| 05 · Impossible 10 Hz run | Reject the illustrated Smoke and Extended configurations before starting. Show why Full is theoretically feasible. | WAN-03.1, WAN-03.3 |
| 06 · Calibrated 10 Hz run | Exercise separately approved feasible minima with the same evaluator. Preserve the reference configuration. | WAN-03.2, WAN-03.3 |
| 07 · High-rate run | At 60 replications/s verify up to 6,900 opportunities in 115 s. A sufficient count cannot excuse missing eligible measurements. | WAN-03.3, WAN-03.4 |
| 08 · Different cadences | Vary replication independently of simulation and rendering. Use actual scheduled opportunities and check window crossings. | WAN-03.1, WAN-03.3 |
| 09 · Warm-up | Verify both sides of the 5 s boundary. Exclude early quality samples while retaining early functional failures. | WAN-03.1, WAN-03.5 |
| 10 · Forced movement | Separate declared teleports, respawns and knockback. Reject retrospective exclusion of an unexplained extreme. | WAN-03.1, WAN-03.5 |
| 11 · Fragments and duplicates | Interleave incomplete assemblies, stale ticks and duplicates. Count one eligible atomic state once. | WAN-03.4, WAN-03.5 |
| 12 · Same-commit retry | Repeat reconstruction. Preserve work and the original obligation without creating another sample or retroactive time. | WAN-03.4, WAN-03.5 |
| 13 · Legitimate fallback | Verify independent justification and reduction in eligible active time without inserting zero residuals. | WAN-03.4, WAN-03.5 |
| 14 · SLC-02 suspension | Continue authoritative commits while control is suspended. Check unavailable time against the original activity schedule. | WAN-03.4, WAN-03.5 |
| 15 · Geometry mismatch | Combine incompatible geometry and another blocker. Record both causes and one union of unavailable time. | WAN-03.4, WAN-03.5 |
| 16 · Missing alignment | Distinguish legitimately unavailable alignment from an SDK comparison at different instants. Fail the proven violation. | WAN-03.5, WAN-03.8 |
| 17 · Missing SDK comparison | Keep the observer intact and omit an eligible comparison. Preserve the denominator and require `FAIL`. | WAN-03.4, WAN-03.8 |
| 18 · Collector omission | Lose the observation in capture instead. Require `INVALID` and retain independently observed defects. | WAN-03.5, WAN-03.8 |
| 19 · Denominator manipulation | Remove a hard interval or commit from the candidate denominator. Reconstruct independently and detect the violation. | WAN-03.1, WAN-03.4, WAN-03.8 |
| 20 · Genuine zero | Count a verified zero residual and exclude an unavailable comparison from the error distribution. | WAN-03.4, WAN-03.5 |
| 21 · Insufficient seed | Keep a deficient run visible among successful runs. Reject compensation from another seed, profile or configuration. | WAN-03.6, WAN-03.8 |
| 22 · Automatic extension | Attempt to append samples or substitute a favorable retry after the cutoff. Reject the altered run and preserve the original. | WAN-03.6, WAN-03.7 |
| 23 · Configuration drift | Change a frozen threshold or schedule. Invalidate the mismatched run and require approved recalibration before fresh acceptance. | WAN-03.1, WAN-03.7, WAN-03.8 |
| 24 · Generic models | Exercise both models on required runtimes and descriptors with separately frozen inputs. Recompute counts and coverage independently for each run. | WAN-03.2, WAN-03.4, WAN-03.6 |

## WAN-04 Controlled recovery episodes

**B.2, population alternative 2, policy 2 and verdict option B.** A lost datagram can leave the baseline usable. A later cumulative delta may restore progress without a request. Such a trace can prove resilience while leaving explicit repair untested. Freeze the intended condition and verify its effect independently before crediting the episode. Preserve [R-06.5](#r-06-measurement-protocol) and the [D3 budgets](session-lifecycle-spec.md#d3-deadlines-and-capacity).

### Episode populations

Before execution assign a stable episode ID, scope, seed, scenario, model, profile, suite, runtime, descriptor, repair type, intended population, initial state, fault schedule, expected effect, obligations and terminal criteria. Start from verified healthy state on dedicated traces. Confirm the applicable baseline or geometry, player and binding. Finish or record failure, preserve evidence and isolate queues, assemblies, timers, in-flight traffic and pending repairs before the next episode. Reset the fixture between episodes without erasing actual traffic within an episode.

| Frozen population | Required demonstration | Treatment |
|---|---|---|
| Explicit keyframe repair | Establish a genuine need for a keyframe, observe the required request and verify usable atomic state. | Primary keyframe P95 |
| Explicit obstacle repair | Establish missing required geometry, exercise the request path and verify complete expected geometry. | Primary geometry P95 |
| Natural recovery | Exercise applicable cumulative deltas, unsolicited complete keyframes and natural geometry completion separately. | Directed functional controls |
| Persistent loss | Verify finite work, expiry, cleanup and the appropriate terminal behavior. | Bounded-failure control |
| Link interruption and application pause | Run distinct 6,200 ms episodes under WAN-02. | Session and accumulated deadline controls |
| Automatic reconnect and exceptional rebind | Check SL-04 and SLC-01 separately, including ownership and fresh input. | Separate session populations |
| Dependent prediction | Check PRCC-01 compatibility and first valid publication independently of assembly. | Complementary timing and coverage |

Budget controls separately from both primary repair populations and ordinary G5 runs. Preserve the following minima **per repair type** and applicable scenario, model, profile and configuration. Pool only raw episode durations across the designated seeds within that group. Keep suites, runtimes and descriptors separate. Never pool percentiles.

| Suite | Minimum primary episodes per type | P95 rank at minimum | Keyframe P95 | Geometry P95 |
|---|---:|---:|---:|---:|
| Smoke | 3 | 3 | Diagnostic | Diagnostic |
| Full | 100 | 95 | ≤ 1 s | ≤ 1.5 s |
| Extended | 250 | 238 | ≤ 1 s | ≤ 1.5 s |

Use five primary episodes per type per seed in Full and Extended. Use the R-06 nearest rank on the actual complete population. At every level require 100% recovery of controlled recoverable cases, correct requests when required and compliance with every applicable deadline. The expected terminal failure in a persistent-loss control never supplies a primary recovery duration.

### Episode clocks and completion

Record applicable instants in the controlled timeline and preserve observation times and clock domains. An absent instant stays unavailable with its cause. Do not synthesize a send, restoration, detection or zero duration. Never subtract unrelated host clocks.

| Instant | Independent reference |
|---|---|
| `t_fault` | Actual onset of the injected fault, checked against the frozen schedule |
| `t_detected` | Observed detection of the need for recovery, checked against the first independently detectable condition |
| `t_repair_started` | Start of the applicable D3 repair budget, checked against its contractual trigger even if transmission is delayed |
| `t_request` | First successful transport handoff of a repair request under WAN-02 |
| `t_link_restored` | Delivery becomes possible again. Use the scheduled drop for an isolated loss verified as applied. A client pause alone has no restoration event. |
| `t_recovered` | First usable atomic world for keyframes or complete expected geometry for obstacles, validated in the correct scope |
| `t_prediction_restored` | First complete eligible publication restoring interrupted dependent prediction under PRCC-01 |
| `t_terminal` | Terminal failure of the episode with its cause, distinct from executor interruption |

Report detection and first-send delays from `t_fault`, total outage `t_recovered − t_fault` and the primary repair measurement `t_recovered − t_link_restored`. Track prediction restoration separately, including any delay after geometry completion. For example, an isolated drop at 0 ms, complete geometry at 450 ms and prediction restored at 720 ms yield a 450 ms repair and a further 270 ms without dependent prediction. Record unaffected prediction separately. A revision change cannot silently redefine the original target or combine chunks from different versions. Check supersession against the frozen expected transition.

Enforce independent 5 s repair budgets from their own starts, at most six effective request sends per repair and at least 250 ms between requests. Separate local failures from successful handoffs and downstream loss. Respect the 500 ms assembly limit, 4 s watchdog and 5 s synchronization budget where applicable. Apply [RF-02](session-lifecycle-spec.md#rf-02-deadline-precedence) before late processing, including strict expiry at equality. Restoration, a pause, retry or change of reason cannot restart a budget. Honor any earlier applicable deadline.

### Episode accounting and verdicts

For each primary population reconcile all frozen IDs in the four R-05 artifacts. Record preconditions, actual fault effects, requests, deadlines and outcomes in `events.csv` and correlate valid durations and counts in `telemetry.csv`. Independently recompute the population and compare `summary.md` and `results.json` under WAN-01. Keep the ordinary WAN-03 sample ledger separate.

| Counter | Meaning |
|---|---|
| `N_planned` | All frozen episode IDs, including interrupted and unstarted cases |
| `N_exercised` | IDs for which independent evidence establishes the intended condition, regardless of how the SDK responds |
| `N_recovered` | Valid exercised episodes satisfying the required recovery contract |
| `N_failed` | Episodes with trustworthy evidence of a functional violation |
| `N_invalid` | Episodes with inadequate setup, missing proof or compromised execution |

Assign each planned ID one final disposition so `N_planned = N_recovered + N_failed + N_invalid` for primary episodes. Track exercise independently of disposition. Apply [WANC-02 criterion authority](#criterion-authority) to distinguish episode outcomes from population gates. Retain the IDs and reasons for unexercised conditions. If integrity also fails, count the episode once as invalid and preserve any observed defect separately. Count a late restoration or a missed mandatory request as a functional failure even if state eventually recovers.

| Observation | Required treatment |
|---|---|
| Proven explicit exercise and correct recovery | Credit only the intended population. |
| Natural completion before a request was required | Accept the matching natural control. In a planned explicit trial preserve the outcome and mark the unmet setup `INVALID`. |
| Broken setup, missing injection, lost evidence or premature external cutoff | `INVALID`. Retain partial evidence and diagnose the infrastructure. |
| SDK prevents a required setup transition, misses detection or omits an obligatory request under proven conditions | `FAIL`. Keep the ID even if no request was sent. |
| Local send failure | Record the attempt and verify subsequent behavior and remaining budget. Never infer a network send. |
| Required recovery missing, late or over budget | `FAIL` with intact evidence regardless of the observed P95. |
| Functional defect and compromised mandatory evidence | `INVALID` with the observed defect retained. |

Verify integrity and completeness first, then exercise, 100% required recovery and individual limits, then timing thresholds. A primary population can pass only when all planned IDs were exercised and recovered, the minimum is met and all applicable gates pass. Insufficient proof blocks acceptance. Never hide a proven SDK failure behind an insufficient count. A percentile over completed episodes of a deficient population is diagnostic only. For example, 95 repairs at 300 ms, four at 2.5 s and one confirmed failure still fail Full even if the 99 completions give a 300 ms P95. Never assign an artificial timeout duration, replace an episode, extend a trial or discard an attempt. Recalibrate inadequate scenarios under R-06 change control before fresh acceptance.

| Requirement | Implementation boundary and evidence |
|---|---|
| WAN-04.1 · Freeze | Predeclare each identity, condition, schedule, obligation, population and endpoint. |
| WAN-04.2 · Isolation | Verify healthy setup and independent teardown. Preserve pending work as evidence of contamination. |
| WAN-04.3 · Effect | Establish the intended fault effect independently of SDK detection and request labels. |
| WAN-04.4 · Populations | Preserve both explicit repair minima. Budget natural, persistent, session and prediction controls separately. |
| WAN-04.5 · Clocks | Correlate eight applicable instants, missing events and independent recovery and prediction endpoints. |
| WAN-04.6 · Budgets | Enforce D3 and RF-02, actual sends, independent clocks and the earliest applicable deadline without renewal. |
| WAN-04.7 · Integrity | Reconcile every ID, preserve all failures and reject selective replacement, artificial times and success-only acceptance. |
| WAN-04.8 · Verification | Reconstruct evidence externally under WAN-01–03 using the four R-05 files, both generic models and no Arena dependency. |

### SDK review WAN-04 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Healthy start | Verify current scope, applicable baseline or complete geometry and no unrelated pending repair before injection. | WAN-04.1, WAN-04.2 |
| 02 · Prior repair pending | Detect inherited timers, requests or fragments. Reject contaminated setup and preserve the prior outcome. | WAN-04.2, WAN-04.7 |
| 03 · Fault not applied | Skip a scheduled drop in the simulator. Invalidate the episode despite a healthy client. | WAN-04.1, WAN-04.3 |
| 04 · Condition absent | Deliver an applicable update before any request obligation. Retain the natural outcome without crediting an explicit trial. | WAN-04.3, WAN-04.4 |
| 05 · Missing baseline | Prove the unusable baseline independently. Require immediate keyframe request and fail missed detection or dispatch. | WAN-04.3, WAN-04.6 |
| 06 · Natural delta | Recover by an applicable cumulative delta. Verify progress without a fictitious request. Check an unsolicited keyframe separately. | WAN-04.4, WAN-04.5 |
| 07 · Partial keyframe | Withhold a fragment. Verify 500 ms assembly expiry without partial commit or renewal of outer budgets. | WAN-04.3, WAN-04.6 |
| 08 · Requested keyframe | Match the effective request and first usable atomic world. Cancel satisfied work and check the keyframe duration. | WAN-04.4, WAN-04.5 |
| 09 · Lost geometry push | Establish missing required geometry and exercise repair. Contrast natural completion in a separate control. | WAN-04.3, WAN-04.4 |
| 10 · Missing middle chunk | Verify missing-index handling and reject completion until the expected revision is complete. | WAN-04.3, WAN-04.5 |
| 11 · Delayed prediction | Check geometry at 450 ms and prediction at 720 ms. Preserve the separate 270 ms gap and coverage. | WAN-04.5, WAN-04.8 |
| 12 · Revision superseded | Change revision during repair. Check the declared successor and prevent mixed assembly or false credit for the original objective. | WAN-04.1, WAN-04.5 |
| 13 · No request | Preserve absent request and repair instants where legitimate. Fail a proven missing obligation separately. | WAN-04.3, WAN-04.5 |
| 14 · Local send failure | Fail the first local attempt. Count only actual sends, verify the original budget and distinguish downstream loss. | WAN-04.5, WAN-04.6 |
| 15 · Sixth send | Verify spacing of at least 250 ms and prohibit a seventh send even after restoration. | WAN-04.6 |
| 16 · Deadline boundary | Process recovery just before, at and after expiry. Accept only timely completion within all applicable budgets. | WAN-04.5, WAN-04.6 |
| 17 · Persistent loss | Verify bounded termination, cleanup and callbacks without artificial latency samples. | WAN-04.4, WAN-04.7 |
| 18 · Link interruption | Run 6,200 ms with continuing updates. Verify transport and session behavior separately from explicit repair statistics. | WAN-04.4, WAN-04.6 |
| 19 · Application pause | Pause processing for 6,200 ms. Preserve absent link restoration, accumulated expirations and no retry burst. | WAN-04.5, WAN-04.6 |
| 20 · Competing deadlines | Vary watchdog, synchronization and repair expiry order and ties. Verify RF-02, ownership and single notification. | WAN-04.6, WAN-04.8 |
| 21 · Passing percentile with failure | Reproduce the 99 completions and one failure. Require a failed functional verdict despite low diagnostic P95. | WAN-04.7, WAN-04.8 |
| 22 · Insufficient population | Check one below each minimum and at the boundary. Distinguish insufficient proof from a proven SDK violation. | WAN-04.4, WAN-04.7 |
| 23 · Selective replacement | Substitute a successful extra ID for an omitted or failed episode. Detect the mismatch even with equal counts. | WAN-04.1, WAN-04.7, WAN-04.8 |
| 24 · Independent configurations | Exercise both generic models. Verify separate raw populations, ranks, limits and results for every applicable profile, runtime and descriptor. | WAN-04.4, WAN-04.8 |

## WAN-05 Execution and promotion

**B.2, independent stages (alternative 2), promotion policy 2, frozen manifest B, content reuse policy B and suite artifacts B.** A green job or the correct total can hide an untested descriptor, a missing seed or a package built from different inputs. Run the same QA commands, configuration and decision rules locally and in automation. CI prepares environments, partitions work, gathers evidence and publishes the supervisor's decision. Keep the runner independent of GitHub Actions and Arena.

### Validation stages and promotion matrix

Preserve G5. Qualification covers WAN-01 evaluator controls and WAN-02 simulator qualification. Contracts include the existing suite, wire protocol, session, prediction and deterministic regressions. Integration covers live UDP with published v0.7.1, single-room and RoomManager. Distribution checks the extracted candidate outside the checkout with its real dependencies. K1–K8 remain separate obligations.

| Validation | Code development | Implementation PR to develop | Release preparation | Promotion to main |
|---|---|---|---|---|
| Infrastructure qualification | On relevant changes, valid before use | Required | Required | Valid evidence |
| Unit tests and contracts | Required | Required | Required | Valid evidence |
| Smoke | Required once mask 3, repairs and both scenarios exist (predeclared slice contracts earlier) | Required | Required | Valid evidence |
| Full | On demand | Required before merge | Run or verify reusable evidence | Valid evidence |
| Extended | On demand | According to impact | Required | Valid evidence |
| Real UDP integration | On demand | Required | Required | Valid evidence |
| K1–K8 | Applicable cases | All required | All required | Valid evidence |
| Extracted package | On demand | Required | Required | Verified correspondence |

Full may run when the PR is ready for final review. Recheck evidence after later changes. Documentation-only planning does not trigger implementation gates. Promotion requires evidence for the exact applicable candidate and a fresh correspondence check before publication. Keep calibration separate from blind acceptance. A qualifying calibration exercise cannot supply a blind result. Intermediate development slices (slices 1–4 before mask 3 repairs and the custom model are available) predeclare and run their applicable contract, unit, descriptor and K1–K7 checks in development CI; full Smoke becomes mandatory in development CI as soon as both scenarios and repair paths land (from slice 5 onward) and remains mandatory for the implementation PR to develop and release preparation.

| Runtime and descriptor | Smoke | Full | Extended minimum |
|---|---|---|---|
| Lua 5.1 with `.proto` | Required | Required | Required |
| Lua 5.1 with `.pb` | Required | Required | When affected |
| LuaJIT with `.proto` | Required | Required | When affected |
| LuaJIT with `.pb` | Required | Required | Required |

Include all additional Extended combinations affected by changes to loaders, runtimes, serialization, native dependencies or configuration-specific behavior. Freeze applicability and justification before execution. Use clean processes and verify the actual runtime, loaded modules, native `pb` library, descriptor identity and a real encode/decode exchange. Both descriptor paths need `pb`. The [current loader](../../loci/network/schema.lua#L126-L210) tries text first. Isolate the requested path from other candidates, stale files and module caches. The [baseline CI passes](../../.github/workflows/test.yml#L22-L41) before and after building `pb.so` cannot alone establish this matrix.

### Frozen suite manifest

The supervisor derives the required set from the approved stage, suite and configuration before discovery or execution. Freeze a complete manifest and assign each obligation a stable identity. Map contract cases to evidence explicitly. One execution can demonstrate multiple cases, but each required run, episode and control must be accounted for individually. Declare conditional cases and resolved exclusions with reasons. Freeze [WANC-01 classes](#obligation-classes), requested masks, expected features and model dependencies before observing the candidate. A missing test or unavailable dependency cannot narrow the manifest.

| Manifest group | Required inputs and checks |
|---|---|
| Suite and provenance | Manifest ID and format version, suite ID, stage, repository, branch, candidate commit, workflow or local command and execution identity |
| Content | SDK content identity, tested package identity and dependency identities, pinned server version and artifact identity |
| Environment | Required runtime and version, selected descriptor and native library identity, allowed module origins and environment constraints |
| Workload | Scenario, model, profile, seeds, link schedule identity and version, effective configuration and frozen clock inputs |
| Criteria | Approved limits, sampling and recovery rules, methodology, runner, simulator, collector and evaluator versions and qualification references |
| Population | Stable run and episode IDs, target populations, required controls, case mappings, conditional obligations and partition assignments |

Separate the [three WANC-03 identities](#three-identities-in-one-manifest) within each manifest. Record observed values alongside the intended values in results, leaving the frozen input unchanged. Check exact identity sets, multiplicities and dependencies. For example, 400 Full results for one scenario with one repeated ID and another missing are incomplete. Keep separate attempt identities and all failures. No selective replacement or double counting. Determine completeness independently of worker status, even after worker loss or an interrupted upload. Follow [WANC-05](#wanc-05-resuming-interrupted-acceptance) for any operational resumption.

### Suite artifacts and verdicts

Retain the [four R-05 artifacts](#r-05-evidence-integrity) in `runs/<run-id>/` for each completed run. Use three additional files at the suite root, outside per-run counts. Correlate run evidence, episode outcomes and individual attempts by stable identities. Keep prior attempts isolated from later ones. Compression or grouped transfer must preserve integrity and original files. Apply R-05 sanitization, exclusive output and verified publication throughout.

| Suite file | Responsibility |
|---|---|
| `suite-manifest.json` | Frozen expected obligations, configuration, scope, provenance and candidate identity before execution |
| `suite-results.json` | Actual environment, evidence references, identity reconciliation, missing and duplicate obligations, aggregates, qualification, outcomes, causes and final verdict |
| `suite-summary.md` | Human-readable coverage, failures, exclusions, missing work, operating costs and promotion decision |

Publish the verified summary before the final suite results. The caller must detect absent or inconsistent completion independently. Evaluate per-run criteria, WAN-04 population gates and all applicable stage obligations. Use the [WANC-02 result dimensions](#result-dimensions) and [publication rules](#immutable-publication-and-promotion). Preserve every defect even when integrity fails. Only `PASS` authorizes the relevant promotion. Skipped jobs, allowed workflow errors and partial execution cannot substitute for the supervisor's evidence check.

| Suite observation | Decision |
|---|---|
| All obligations met with complete, trustworthy evidence | `PASS` |
| Proven mandatory regression with complete evidence | `FAIL` |
| Required seed or episode missing | `INVALID` |
| Duplicate substituted for a different obligation | `INVALID` |
| Mandatory job skipped or required case silently omitted | `INVALID` |
| Effective runtime differs from the frozen selection | `INVALID` |
| Silent fallback to an unintended descriptor | `INVALID` |
| Required dependency unavailable | `INVALID` |
| Missing or failed evaluator or simulator qualification | `INVALID` for the dependent suite. Retain the qualification failure. |
| External timeout leaves an incomplete population | `INVALID` |
| Distribution differs without verified equivalence | Block promotion. Prior evidence cannot certify the changed package. |
| Proven defect and incomplete mandatory evidence | `INVALID` and preserve the regression |
| Diagnostic duration target exceeded with complete evidence | Report cost without automatic rejection |
| Optional configuration legitimately excluded before execution | Record the reason without penalizing acceptance |

### Evidence reuse and distribution

Track both provenance and the identity of content relevant to each obligation. Compare actual inputs and retained evidence before reuse. A new commit alone neither establishes equivalence nor demonstrates a behavior change. Use conservative invalidation. Rerun the entire corresponding battery whenever the dependency boundary is uncertain. Use the [WANC-04 impact assessment](#change-assessment-and-actions) and verify [sufficiency and qualification](#sufficiency-and-qualification) before relying on corrected decisions. No automatic fine-grained impact analyzer is required.

| Change | Required action |
|---|---|
| Merge preserving relevant content | Verify equivalence and bind the prior evidence to the new provenance. |
| Editorial-only change | Reuse verified behavioral evidence where applicable. Recheck affected distribution content. |
| SDK Lua code | Invalidate affected behavior checks and dependent evidence. |
| Text or binary descriptor | Invalidate protocol, integration and affected dependent checks. |
| Native source or binaries | Invalidate configurations depending on them. |
| Simulator | Invalidate dependent runs and requalify the simulator. |
| Evaluator | Requalify and reevaluate compatible immutable observations. Rerun when proof is inadequate. |
| Scenarios or limits | Invalidate affected populations and follow R-06 recalibration and fresh acceptance rules. |
| Reference server | Invalidate dependent integrations and references. |
| Packaging | Revalidate the resulting package and its dependencies. |
| Unknown dependency or incomplete identity | Require fresh execution. |

The [distribution workflow](../../.github/workflows/release.yml#L201-L295) must publish the validated artifact or establish equivalence using a rule approved before testing. Check the actual archive contents, including Lua modules, both descriptors and native libraries. Link tested package, validated revision and release candidate. Block unverified substitutions, even with an identical version string. Verify distribution separately from behavioral reuse.

### Parallel execution and calibration

Partition the frozen set without gaps or overlap. Isolate processes, work directories, outputs, sockets, clocks, module state and link schedules. Compare sequential and parallel runs by identity, required observations and verdict, allowing documented diagnostic host timing differences. Keep the worker completion order independent of final ordering and statistical populations.

| Initial parameter | Value | Treatment |
|---|---|---|
| Local sequential reference | 1 process | Baseline |
| Experimental parallelism | 2 and 4 processes | Calibration |
| Parallel CI configurations | Up to 4 initially | Calibration |
| Concurrent runs per process | 1 | Isolation |
| Smoke elapsed target | ≤ 5 min | Diagnostic |
| Full elapsed target | ≤ 30 min | Diagnostic |
| Extended elapsed target | ≤ 90 min | Diagnostic |
| Omitted required episodes | 0 | Mandatory |
| Duplicate substitutions | 0 | Mandatory |
| Accepted results from incorrect configurations | 0 | Mandatory |

Measure simulated duration, SDK processing, capture and I/O, external evaluation, peak memory per process, artifact volume, packaging and live UDP cost separately. Report host and concurrency settings. Benchmark before imposing operational deadlines. Never shorten a frozen population to meet a time target.

| Suite | Reference ordinary runs | Simulated time | Primary episodes if all five profiles apply | Aggregate acceleration for ordinary runs at target |
|---|---:|---:|---:|---:|
| Smoke | 60 | 30 min | 120 | 6× |
| Full | 400 | 800 min | 4,000 | 26.67× |
| Extended minimum | 500 | 2,500 min | 5,000 | 27.78× |

These are planning estimates for one scenario at the minimum runtime matrix, including two repair types. The acceleration column excludes repair and other additional work. The [WANC-01 primary budget](#primary-workload-budget) requires both scenarios with mask 3 at all three levels. Freeze any expansion explicitly. Budget additional controls, qualification, compatibility, saturation, integration and packaging separately. The estimates do not establish measured CI capacity.

| Requirement | Implementation boundary and evidence |
|---|---|
| WAN-05.1 · Portability | Use the same runner, inputs and decisions locally and in CI without platform-specific acceptance logic. |
| WAN-05.2 · Manifest | Freeze stable obligations, dependencies, populations, conditional coverage and exclusions before execution. |
| WAN-05.3 · Environment | Verify effective runtime, descriptor, native dependencies, module origins, real wire exchange and package isolation. |
| WAN-05.4 · Promotion | Apply the stage and runtime matrices. Preserve Full before implementation merge and Extended for release preparation. |
| WAN-05.5 · Parallelism | Isolate workers and reconcile partitions against a sequential reference without altering frozen inputs. |
| WAN-05.6 · Candidate | Verify content and provenance, conservatively invalidate evidence and bind the validated distribution to publication. |
| WAN-05.7 · Consolidation | Reconcile identities and all attempts. Preserve four files per run and three per suite. Apply the suite verdict matrix. |
| WAN-05.8 · Cost | Benchmark processing, memory, storage and observation costs separately from mandatory coverage and correctness. |

### SDK review WAN-05 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Complete manifest | Derive obligations before discovery, match exact IDs and publish a verified successful suite. | WAN-05.2, WAN-05.7 |
| 02 · Missing seed | Omit a required seed and detect the missing population even when all reported runs pass. | WAN-05.2, WAN-05.7 |
| 03 · Equal count substitution | Replace one of 400 distinct Full results for one scenario with a duplicate. Require `INVALID` despite the total. | WAN-05.2, WAN-05.7 |
| 04 · Configuration drift | Change a frozen parameter after approval. Reject mismatched results and preserve the original manifest. | WAN-05.2, WAN-05.6 |
| 05 · Four combinations | Demonstrate both descriptors on Lua 5.1 and LuaJIT in Smoke and Full with real round trips. | WAN-05.3, WAN-05.4 |
| 06 · Silent fallback | Request text and observe binary fallback, then expose the reverse mismatch. Invalidate both. | WAN-05.3, WAN-05.7 |
| 07 · Missing native library | Remove required `pb`. A skipped wire test cannot count as successful descriptor coverage. | WAN-05.3 |
| 08 · Foreign schema | Place a stale descriptor outside the extracted package. Verify isolation and reject unintended module origins. | WAN-05.3, WAN-05.6 |
| 09 · Parallel parity | Compare one, two and four workers on frozen inputs. Preserve required outcomes and report costs independently. | WAN-05.5, WAN-05.8 |
| 10 · Worker isolation | Detect interference across sockets, global state, clocks, directories or schedules. | WAN-05.5 |
| 11 · Interrupted worker | Stop one worker before completion. Detect missing evidence even if the workflow tolerates its exit. | WAN-05.5, WAN-05.7 |
| 12 · Incomplete partition | Omit a partition or assign duplicate work. Reconcile against expected IDs before approval. | WAN-05.2, WAN-05.5 |
| 13 · One regression | With complete evidence, retain a single required failure among passing runs and fail the suite. | WAN-05.4, WAN-05.7 |
| 14 · Partial evidence | Truncate a required file or omit suite completion. Invalidate the suite and retain observed defects. | WAN-05.7 |
| 15 · Selective retry | Attempt to replace a failed attempt with a later success. Keep both identities and block selective acceptance. | WAN-05.2, WAN-05.7 |
| 16 · Unqualified infrastructure | Fail evaluator and simulator qualification separately. Reject dependent acceptance in each case. | WAN-05.4, WAN-05.7 |
| 17 · Equivalent merge | Verify identical relevant content under a different commit and preserve both provenance records. | WAN-05.6 |
| 18 · Code after Full | Change candidate behavior after approval. Require fresh affected evidence before merge. | WAN-05.4, WAN-05.6 |
| 19 · Native dependency change | Replace a native binary. Invalidate dependent combinations and verify newly required Extended coverage. | WAN-05.3, WAN-05.6 |
| 20 · Distribution mismatch | Substitute an unverified archive under the same version. Prevent publication. | WAN-05.4, WAN-05.6 |
| 21 · Generic workload | Include the second scenario with its approved parameters and independent obligations without Arena. | WAN-05.1, WAN-05.2 |
| 22 · Extended impact | Exercise a loader change affecting additional combinations. Reject a minimum-only matrix when expansion is required. | WAN-05.2, WAN-05.4 |
| 23 · Diagnostic overrun | Exceed a time target with complete evidence. Contrast an external timeout that truncates a required population. | WAN-05.7, WAN-05.8 |
| 24 · Local and CI parity | Run the same frozen experiment and candidate through both entry points using separate execution manifests. Compare functional outcomes and evidence with distinct provenance and costs. | WAN-05.1, WAN-05.5, WAN-05.8 |

## WANC-01 Validation applicability

**B.2, five obligation classes (alternative 2), mask policy 2, both scenarios at all three levels (alternative 3), model policy B and independent authority B.** Freeze applicability per obligation in the [WAN-05 manifest](#frozen-suite-manifest). Keep connection profile, feature bits, prediction mode, geometry dependency, workload and network profile as separate dimensions. The candidate cannot remove an obligation by omitting a capability. Keep selection internal to QA and the SDK.

### Obligation classes

| Class | Required interpretation |
|---|---|
| `REQUIRED_STATISTICAL` | Execute the complete applicable population, validate its evidence, enforce individual contracts and apply the frozen statistical criteria. |
| `REQUIRED_FUNCTIONAL` | Prove the intended behavior with a directed case, including its preconditions and observable effect. |
| `REQUIRED_NEGATIVE` | Establish the opportunity for prohibited behavior and independently verify its absence. |
| `DIAGNOSTIC` | Collect and report the specified measurement without imposing a quality threshold. Preserve mandatory invariants. |
| `NOT_APPLICABLE` | Record a structural reason before execution for this criterion alone. Never use this class as a verdict. |

For example, mask 1 excludes the keyframe repair P95, requires a negative check for explicit keyframe requests and requires a positive geometry repair control. The absence of a population cannot discharge its associated controls. Only `PASS`, `FAIL` and `INVALID` are verdicts.

### Capability evidence

Freeze the required session profile, mask, behaviors, model, geometry dependencies, positive and negative controls, populations and justified exclusions. Compare the candidate configuration with the independently decoded [JoinIntent](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L12-L18) at actual handoff. Retain sanitized scope, request sequence, attempt, confirmed room, epoch, identity and observed effects for admission, resume, replacement and rebind. Recheck capabilities at each successful transition, including a deliberate mask change. Do not infer one binding's features from another.

The [v0.7.1 response](https://github.com/Loci2D/loci2d/blob/v0.7.1/proto/game_packets.proto#L172-L179) does not echo the mask. The [server stores the client's bits](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/world/instance.rs#L1080-L1115) on successful admission. Use independent peer state in controlled tests. For published UDP use observed wire behavior under proven conditions. Establish an acknowledged baseline before requiring an applicable delta, sufficient payload before testing fragmentation and a known nonempty revision before testing a geometry push. A full snapshot without a usable baseline is valid even with deltas enabled. Record missing proof explicitly. Never fabricate a negotiated value from silence.

The [two bits](https://github.com/Loci2D/loci2d/blob/v0.7.1/src/network/packets.rs#L7-L13) are independent. This matrix describes a successful scoped v0.7.1 session. A feature marked enabled is exercised when its preconditions hold. A disabled feature requires a negative SDK control.

| Feature or obligation | Mask 0 | Mask 1 | Mask 2 | Mask 3 |
|---|---|---|---|---|
| Authoritative ID, room and epoch | Yes | Yes | Yes | Yes |
| Movement ACK and correlated Pong | Yes | Yes | Yes | Yes |
| Full world state | Yes | Yes | Yes | Yes |
| Obstacles included in state when present | Yes | No | Yes | No |
| Versioned geometry and missing-chunk requests | No | Yes | No | Yes |
| State deltas and fragmentation when needed | No | No | Yes | Yes |
| Snapshot ACK for baseline and explicit keyframe request | No | No | Yes | Yes |

Apply [R-03](session-lifecycle-spec.md#r-03-compatibility-profiles) and SL-05 separately. A modern strict control can use mask 0. Legacy calls initially use mask 0, retain a positive authoritative ID when present and keep scoped movement ACK and Pong where supported. Unscoped legacy has no ACK-driven replay obligation and no required Pong. Preserve explicit unavailability in telemetry. Use modern descriptors for the SDK and historical wire fixtures only for peers.

### Execution by mask

| Obligation | Mask 0 | Mask 1 | Mask 2 | Mask 3 |
|---|---|---|---|---|
| Admission, identity, movement ACK and Pong on v0.7.1 | Functional | Functional | Functional | Functional |
| Explicit baseline repair | Negative | Negative | Functional | Statistical |
| Explicit geometry repair | Negative | Functional | Negative | Statistical |
| State fragmentation | Negative | Negative | Functional | Functional |
| Geometry compatibility | Functional | Functional | Functional | Functional |
| Saturation and resource limits | Functional | Functional | Functional | Functional |
| Reconciliation and time coverage in eligible models | Functional | Functional | Functional | Statistical |
| Full applicable G3 and G4 populations | Inapplicable | Inapplicable | Inapplicable | Statistical |
| Real UDP | Required | Required directed | Required directed | Required |

Use the corresponding required classes above. Primary statistical coverage includes functional obligations. Preserve G1 and all mandatory recovery, resource and evidence checks under Stress, with diagnostic visual quality and time coverage. Keep mask 3 as the primary statistical configuration for both models. Only enable it after both receive and repair paths work. Directed controls cannot replace primary observations or inflate their denominators.

| Network profile for masks 0, 1 and 2 | Directed coverage |
|---|---|
| LAN | Nominal behavior and absence of prohibited actions |
| Light | Specific relevant cases declared before execution |
| Nominal | WAN interoperability and applicable recovery |
| Adverse | Controlled loss, reordering, fragmentation and relevant repairs |
| Stress | Invariants, saturation and bounded failure |

Use [WAN-02](#frozen-directional-schedules) to provoke the required condition deliberately. Include single-room and RoomManager integration per the delivery plan. Preserve the targeted UDP cases for isolated bits. Evidence of a mask-specific regression can justify a separate statistical population after calibration, approval and a new freeze. Never dilute a failed group with extra runs.

### Scenario and prediction matrix

Run both generic scenarios independently in Smoke, Full and Extended with the required [runtime and descriptor combinations](#validation-stages-and-promotion-matrix). Use controlled peers for scenario-specific rates and forces. Preserve the real v0.7.1 integration obligations and record actual server settings. Keep focused PRC-01 cadence and phase sweeps separate from the main workload rates.

| Scenario | Simulation and reference speed | Required behavior |
|---|---|---|
| A · SDK reference | 30 Hz, 3 world units/tick (90 units/s) | Default directional kinematics, starts, turns, stops, static obstacles and controlled revisions |
| B · GEN7 | Initially 60 Hz, 120 world units/s (2 units/tick) | PR-04 custom acceleration and deceleration, static obstacles, controlled revisions, PRC-01 alignment and historical context under PRC-03 and PRCC-02 |

Use the same evaluator and link for both without Arena. Check feasibility, calibrate and freeze B's independent physical thresholds, sample minima, coverage floors and replication schedule under [WAN-03](#feasibility-before-acceptance). Keep A's approved reference values. Preserve WAN-04 repair minima for both. Do not pool across models, rates, scales or configurations. Future games can supply their own scenarios without joining the mandatory SDK populations.

| Domain | Default | Compatible custom model | Legacy handler | Disabled prediction |
|---|---|---|---|---|
| Session, transport and available RTT | Required | Required | Required | Required |
| Applicable movement ACK and send history | Required | Required | Required | Required |
| Enabled baseline and geometry repair | Required | Required | Required | Required |
| Physical interval replay | Per contract | Per contract | Prohibited | Prohibited |
| Principal G3 and prediction coverage | Scenario A | Scenario B | Inapplicable | Inapplicable |
| Prohibited speculative behavior | Per contract | Per contract | No replay of handler or substitute physics | No integration or replay |

Retain [R-07 mode rules](prediction-reconciliation-spec.md#r-07-prediction-modes) and scope restrictions. Test non-primary modes functionally without multiplying the main populations. Transport geometry synchronization remains mandatory when enabled. A model with no geometric dependency may continue if all other conditions permit. For dependent motion apply PRCC-01, count unavailable time and check publication separately from assembly. Unexpected disabling of required prediction is a defect.

### Applicability decisions

| Observation | Treatment |
|---|---|
| Required mask 3 exercised correctly | Evaluate all assigned criteria. |
| SDK sends 0 when configured and required to send 3 | `FAIL`. Preserve the original obligations. |
| Runner supplies the wrong configuration | `INVALID`. |
| SDK advertises support but mishandles proven traffic | `FAIL`. |
| SDK requests a prohibited repair | `FAIL`. |
| Fixture cannot induce the required condition | `INVALID` for the affected proof. |
| Isolated full state without an applicable delta baseline | No defect inferred. Check the separate directed delta case. |
| Deliberately disabled prediction | Apply the required functional and negative checks. |
| Required prediction stays disabled due to an SDK defect | `FAIL`. |
| Predeclared structural exclusion | `NOT_APPLICABLE` for that criterion only. |
| Retrospective exclusion | `INVALID`. Retain any observed defect. |
| Insufficient evidence for a mandatory obligation | `INVALID`. |

Apply WAN-01 integrity precedence. Distinguish a proven missed obligation with intact observation from a broken observer. Record the independent evidence, exercised behavior and cause in the existing artifacts. Never accept a reduced manifest inferred from the candidate.

### Primary workload budget

Use the five G2 profiles, both scenarios, mask 3, two explicit repairs and the minimum WAN-05 runtime matrix. Count ordinary runs as scenarios × profiles × configurations × seeds. Count primary episodes as scenarios × profiles × configurations × repair types × WAN-04 minimum. Budget additional affected Extended combinations separately.

| Suite | Ordinary runs | Simulated minutes | Primary episodes | Diagnostic elapsed target | Ordinary acceleration needed |
|---|---:|---:|---:|---:|---:|
| Smoke | 120 | 60 | 240 | 5 min | 12× |
| Full | 800 | 1,600 | 8,000 | 30 min | 53.33× |
| Extended minimum | 1,000 | 5,000 | 10,000 | 90 min | 55.56× |
| Total | 1,920 | 6,660 | 18,240 | — | — |

The 111 simulated hours cover ordinary runs only. Repeating every mask statistically for both models would cost 7,680 ordinary runs, 444 simulated hours and 36,480 applicable episodes. The selected matrix reduces ordinary work by 75% and primary episodes by 50% before directed controls. Report ordinary, functional, recovery, UDP, packaging and evidence-processing cost separately. The acceleration estimates assume the ordinary runs alone consume the elapsed target. Benchmark before treating cost as a limit.

| Requirement | Implementation boundary and evidence |
|---|---|
| WANC-01.1 · Authority | Freeze the class and applicability of every obligation in the manifest independently of observed candidate behavior. |
| WANC-01.2 · Capabilities | Correlate required, configured, transmitted and independently demonstrated features without assuming a response echo. |
| WANC-01.3 · Negative controls | Exercise prohibited paths deliberately even when the corresponding statistical population is inapplicable. |
| WANC-01.4 · Domains | Classify identity, transport, prediction and geometry dependency independently. Keep scope and mode restrictions. |
| WANC-01.5 · Generality | Require both full generic workloads at all three levels with separate calibration, evidence and verdicts. |
| WANC-01.6 · Interoperability | Exercise all four masks, directed UDP, session transitions, rebind and capability changes. |
| WANC-01.7 · Expansion | Preserve the primary mask 3 populations. Add statistical coverage only with supporting evidence, calibration and prior freeze. |
| WANC-01.8 · Cost | Reconcile expected populations and record actual cost by work category without silently narrowing obligations. |

### SDK review WANC-01 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Mask 0 | Verify full states with embedded obstacles, scoped identity, movement ACK and Pong without optional repairs. | WANC-01.2, WANC-01.6 |
| 02 · Mask 1 | Prove separate versioned geometry and directed missing-chunk repair while retaining full state. | WANC-01.2, WANC-01.6 |
| 03 · Mask 2 | Establish an acknowledged baseline, deltas and required fragmentation with embedded obstacles. Exercise explicit baseline repair. | WANC-01.2, WANC-01.6 |
| 04 · Mask 3 | Exercise both capabilities and independent repair populations. Recheck scope and masks after controlled rebind. | WANC-01.2, WANC-01.6, WANC-01.7 |
| 05 · Forbidden keyframe request | Provoke stalled progress with masks 0 and 1. Observe full-state handling and no explicit request. | WANC-01.3 |
| 06 · Forbidden chunk request | Exercise masks 0 and 2 with geometry changes. Reject inappropriate chunk requests. | WANC-01.3 |
| 07 · No usable baseline | Accept a valid full snapshot despite delta support. Separately prove the delta path when eligible. | WANC-01.2, WANC-01.3 |
| 08 · Incorrect advertisement | Compare a wrong encoded mask with the frozen intent. Distinguish SDK error from incorrect runner inputs. | WANC-01.1, WANC-01.2 |
| 09 · Strict mask 0 | Prove authoritative identity and scoped traffic independently of compression. | WANC-01.4, WANC-01.6 |
| 10 · Legacy with positive ID | Exercise v0.7.1 legacy entry at mask 0. Honor the authoritative ID despite a namesake. | WANC-01.4, WANC-01.6 |
| 11 · Scoped name | Verify the permitted legacy name binding, epoch filtering, movement ACK and Pong. | WANC-01.4 |
| 12 · Unscoped legacy | Preserve unavailable metrics and positional correction. Require no scoped ACK or Pong. | WANC-01.3, WANC-01.4 |
| 13 · Default model | Verify eligible replay and the primary A measurements independently of transport controls. | WANC-01.4, WANC-01.5 |
| 14 · Custom model | Validate acceleration, deceleration, alignment, historical context and independent B measurements. | WANC-01.4, WANC-01.5 |
| 15 · Legacy handler | Verify normal handler use without historical callback replay or default substitution. Retain applicable send history. | WANC-01.3, WANC-01.4 |
| 16 · Disabled prediction | Verify no speculative integration. Exercise enabled transport repairs and distinguish unexpected disabling. | WANC-01.3, WANC-01.4 |
| 17 · Reference rate | Run A at 30 Hz and 3 units/tick with its own minima and quality criteria. | WANC-01.5 |
| 18 · Alternate rate | Run B at 60 Hz and 120 units/s. Verify 2 units/tick, independent thresholds and all three levels. | WANC-01.5 |
| 19 · Geometry-independent motion | Repair versioned geometry while independently eligible motion continues without a fabricated restoration. | WANC-01.4 |
| 20 · Geometry-dependent motion | Block incompatible publication and track geometry repair and later prediction restoration separately. | WANC-01.4 |
| 21 · Candidate omission | Remove an expected feature from actual traffic. Preserve the obligation and fail a proven SDK omission. | WANC-01.1, WANC-01.2 |
| 22 · Late exclusion | Attempt to relabel a failed obligation after execution. Reject the changed population and retain the finding. | WANC-01.1, WANC-01.7 |
| 23 · Missing population | Omit one mandatory group. Detect the deficit without substitution from controls or another scenario. Check an approved expansion separately. | WANC-01.5, WANC-01.7 |
| 24 · Independent reconciliation | Recompute counts and costs from frozen obligations. Separate primary and directed work and verify required UDP evidence. | WANC-01.6, WANC-01.8 |

## WANC-02 Verdict hierarchy

**B.2, four scopes (alternative 2), frozen authority (policy 2), independent dimensions B, cause-based precedence B, existing artifacts (alternative 2) and dependency policy 2.** Successful episodes can still miss a population latency target. A complete record of an SDK omission is evidence of failure. Preserve both distinctions when consolidating results. Keep all existing thresholds and [WANC-01 obligation classes](#obligation-classes).

### Criterion authority

Before execution, freeze each criterion's ID, class, owning scope, required evidence, dependencies, population membership, permitted aggregation, applicable limits and propagation in the [suite manifest](#frozen-suite-manifest). Never move a criterion to another scope because observations are missing. Evaluate local obligations and applicable inherited outcomes separately.

| Scope | Responsibility and relationship |
|---|---|
| `EPISODE` | One directed incident, its verified effect, individual limits and expected outcome. |
| `RUN` | One execution, its local criteria, observations and associated episode outcomes. |
| `POPULATION` | A frozen group of compatible observations across the designated runs. Evaluate its own criteria independently of unrelated groups. |
| `SUITE` | Reconcile all required identities, qualifications, run results, population results and stage obligations. Only the supervisor can authorize promotion. |

A run can supply distinct episodes to several populations and contribute directly to suite acceptance. A population consumes only its assigned evidence and relevant inherited findings. A failure elsewhere in the same run does not automatically invalidate independent observations. Invalidate every affected dependency when the shared evidence is compromised. Preserve the original cause ID across all references. Do not count one defect repeatedly merely because it affects several scopes.

| Criterion | Owning scope |
|---|---|
| Actual injected fault effect | `EPISODE` |
| Healthy recovery preconditions | `EPISODE` |
| Individual repair deadline | `EPISODE` |
| Six-send ceiling and spacing | `EPISODE` |
| Authoritative recovery of the incident | `EPISODE` |
| Dependent prediction restoration for the incident | `EPISODE` |
| Integrity and completion of the four run artifacts | `RUN` |
| Identity, epoch and session isolation | `RUN` |
| Callback correctness | `RUN` |
| Exercised capability behavior | `RUN` |
| G3 physical P95, P99 and maximum | `RUN` |
| Unwarranted hard snaps | `RUN` |
| Eligible time coverage | `RUN` |
| Ordinary sample minimum | `RUN` |
| Eligible comparison completeness | `RUN` |
| Deterministic RTT and individual transport limits | `RUN` |
| Memory, queues and work ceilings | `RUN` |
| Minimum eligible repair episodes | `POPULATION` |
| 100% required recovery | `POPULATION` |
| Keyframe recovery P95 | `POPULATION` |
| Geometry recovery P95 | `POPULATION` |
| Evaluator and simulator qualification | `SUITE` |
| Mandatory combination and obligation coverage | `SUITE` |
| Candidate and dependency correspondence | `SUITE` |
| Distribution correspondence | `SUITE` |
| Promotion authorization for the stage | `SUITE` |

The WAN-01 evaluator reconstructs episode and run behavior and computes authorized statistics from independent evidence. The supervisor verifies completion independently, including when the writer cannot publish a verdict. Reconcile [WAN-03](#independent-populations) ordinary metrics per run. Never pool G3 or time coverage across seeds. Apply [WAN-04](#episode-populations) to raw repair times only within compatible frozen groups. Never average percentiles, merge repair types or compensate across models, profiles, scenarios, runtimes or descriptors. Keep the diagnostic Smoke P95 and Stress quality rules.

### Result dimensions

| Field | Meaning |
|---|---|
| `evidence_integrity` | Trustworthiness of the required sources, configuration, capture and publication |
| `completeness` | Presence of required evidence, identities and sufficient populations, distinguishing observed omissions from lost proof |
| `functional_correctness` | Observed behavior against mandatory functional contracts |
| `statistical_acceptance` | Applicable statistical limits evaluated on valid, sufficient observations |
| `verdict` | Single final decision for the scope, one of `PASS`, `FAIL` or `INVALID` |

Keep the four dimensions independently readable. A confirmed regression remains visible in a scope whose final verdict is `INVALID`. Report `has_proven_failures`, criterion IDs, affected scope and member IDs, observed values, limits, failure causes, unavailable reasons and evidence references. Identify missing and failed runs separately. Include the population ID and contributing episode IDs for each aggregate. Use stable references to lower-level detail so the suite can locate every finding without scanning unrelated runs.

Use `UNAVAILABLE` for a dimension or a dependent measurement that cannot be evaluated, with an explicit reason and cause reference. `NOT_APPLICABLE` remains a predeclared classification of a specific obligation. Neither is a fourth verdict. Keep independent criteria evaluable. An unavailable required result needs a classified cause before finalization. Do not turn a missing mandatory measurement into an exclusion, a zero or a success.

### Precedence and dependencies

Classify the cause first. Verify integrity, mandatory identities and expected evidence independently of whether the SDK performed the expected action. An intact observer proving an omission satisfies the proof requirement for that failure. A missing value caused solely by the proven defect cannot create a second infrastructure fault. Insufficient evidence without such a cause blocks acceptance. For already classified mandatory outcomes and the scope's own gates, apply `INVALID > FAIL > PASS`. Preserve the complete set of findings regardless of order. Do not authorize a stage on partial results.

| Observation | Decision |
|---|---|
| All required evidence and applicable obligations satisfied | `PASS` |
| Proven functional violation with complete evidence | `FAIL` |
| Mandatory statistical bound exceeded on a valid population | `FAIL` at its owning scope |
| SDK omits an eligible measurement with a healthy observer | `FAIL` even if the omission also prevents the minimum |
| SDK fails a proven recoverable episode | `FAIL` even without a completed duration |
| Population below minimum without a proven product violation | `INVALID` |
| Collector loses a required observation | `INVALID` |
| Executor omits a required run | `INVALID` |
| Required identity or effective configuration mismatches | `INVALID` |
| Confirmed defect plus independently compromised mandatory evidence | `INVALID` and retain the defect |
| Diagnostic target exceeded | Record the observation without automatic rejection |
| Justified structural exclusion frozen before execution | Exclude only that criterion. Preserve associated negative controls. |
| Negative control detects the intended discrepancy and classification | Pass the control. Keep the synthetic defect out of ordinary populations. |
| Qualification misses a negative control | `FAIL` qualification and mark dependent acceptance `INVALID` |
| Distribution lacks verified correspondence | Block promotion. Prior results remain bound to the tested candidate. |

| Original cause | Dependent criterion | Treatment |
|---|---|---|
| SDK omits a mandatory request | Request delay | Unavailable due to the functional failure. Preserve the failed obligation. |
| Collector loses a required request event | Request delay | Unavailable due to compromised evidence. |
| Legitimate natural recovery before any request was due | Request delay | No request required for that natural control. Preserve the planned population. |
| Deliberately disabled prediction | Prediction restoration time | Structurally inapplicable under the frozen mode. |
| Geometry complete, prediction still blocked | Prediction restoration time | Await the applicable outcome within existing limits. Preserve all blocked time. |
| Proven failed recovery | Mandatory recovery P95 | No acceptance value. A completed-subset percentile may be reported only as diagnostic. |

For a Full run, 999 of 999 valid ordinary comparisons with no proven defect fall below the minimum and yield `INVALID`. With 1,000 eligible comparisons and 999 measured, a proven SDK omission yields `FAIL`. Losing the thousandth observation in the collector yields `INVALID` instead.

For 100 otherwise valid Full keyframe repairs, 94 at 300 ms and six at 1,500 ms give a nearest-rank P95 of 1,500 ms. The individual 5 s deadlines can all pass while the population fails its 1 s gate. The suite fails with complete evidence. The run reports remain unchanged. A P95 of exactly 1,000 ms meets that gate. In the [99-completion example](#episode-accounting-and-verdicts), a diagnostic 300 ms P95 cannot excuse the failed episode.

### Immutable publication and promotion

| Existing artifact | Scope and contents |
|---|---|
| `events.csv` | Incident identities, fault effects, scope transitions, dependencies and original observations |
| `telemetry.csv` | Valid measurements, durations and explicit availability with causal references |
| `results.json` | Local run criteria and associated episode results, with dimensions and causes |
| `summary.md` | Readable run diagnosis and individual findings |
| `suite-manifest.json` | Frozen criterion ownership, classes, membership, evidence requirements and aggregation rules |
| `suite-results.json` | Population results, references to immutable run evidence, independent findings and suite decision |
| `suite-summary.md` | Failures, missing proof, legitimate exclusions, unmet gates and promotion decision |

Follow [R-05 finalization](#r-05-evidence-integrity) and [WAN-05 suite publication](#suite-artifacts-and-verdicts). Never reopen a finalized run to insert a later aggregate or change its verdict. Publish [derived decisions](#derived-decisions-and-provenance) separately with references to the original sources. Represent absent or inconsistent completion in the supervisor's reconciliation even when no local report exists. No additional population files are required. Only the supervisor may authorize promotion after a complete applicable suite passes, qualification remains valid and the actual candidate and distribution correspond. A passing run alone has no promotion authority.

| Requirement | Implementation boundary and evidence |
|---|---|
| WANC-02.1 · Authority | Freeze criterion ownership, evidence and aggregation at one of four scopes before execution. |
| WANC-02.2 · Immutability | Preserve finalized local outcomes and original observations across later population and suite decisions. |
| WANC-02.3 · Dimensions | Publish four independent diagnostic dimensions and one final verdict per scope. Preserve all proven findings. |
| WANC-02.4 · Precedence | Classify causes before propagating outcomes. Distinguish a product omission from missing independent proof. |
| WANC-02.5 · Aggregation | Keep ordinary gates per run and pool compatible raw repair measurements only as authorized. |
| WANC-02.6 · Dependencies | Link unavailable criteria to their causes. Prevent invented times, double counting and retrospective exclusions. |
| WANC-02.7 · Artifacts | Use the seven existing artifact roles and retain population-level detail and references in suite results. |
| WANC-02.8 · Promotion | Require supervisor verification of all applicable gates, qualification and candidate correspondence before promotion. |

### SDK review WANC-02 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Passing episode | Prove preconditions, effect, timely recovery and individual limits. Credit only the assigned population. | WANC-02.1, WANC-02.5 |
| 02 · Passing run, failed population | Preserve local success when a later aggregate exceeds its bound. Record the population failure separately. | WANC-02.1, WANC-02.2 |
| 03 · Independent populations | Pass geometry and fail keyframe P95. Keep both results and fail the complete suite. | WANC-02.3, WANC-02.5 |
| 04 · Complete suite | Verify all mandatory scope outcomes, qualifications and candidate identities before granting authorization. | WANC-02.1, WANC-02.8 |
| 05 · Exact limit | Accept keyframe P95 of 1,000 ms and geometry P95 of 1,500 ms on otherwise valid Full populations. | WANC-02.5 |
| 06 · Aggregate violation | Reconstruct 94 fast and six slow keyframe repairs. Fail P95 at rank 95 despite all individual deadlines passing. | WANC-02.1, WANC-02.5 |
| 07 · Functional failure | Keep one proven failure among 100 attempts. A 300 ms diagnostic P95 over 99 completions cannot authorize acceptance. | WANC-02.4, WANC-02.6 |
| 08 · No G3 pooling | Combine a failing and a passing seed only for reporting. Reject any pooled substitute for per-run G3 and coverage. | WANC-02.5 |
| 09 · SDK omission | Prove 999 of 1,000 required comparisons with an intact observer. Require `FAIL` despite the consequent shortfall. | WANC-02.4 |
| 10 · Collector omission | Lose the thousandth observation in collection. Require `INVALID` and a distinct integrity cause. | WANC-02.3, WANC-02.4 |
| 11 · Insufficient samples | Verify 999 of 999 with no defect. Mark the Full run `INVALID` and preserve the correct completeness ratio. | WANC-02.3, WANC-02.4 |
| 12 · Mixed causes | Combine a proven regression with independently corrupted mandatory evidence. Preserve the failure under `INVALID`. | WANC-02.3, WANC-02.4 |
| 13 · Missing request | Prove an omitted mandatory request. Propagate one functional cause without inventing request latency or a capture fault. | WANC-02.4, WANC-02.6 |
| 14 · Natural recovery | Verify recovery before a request obligation in a natural control. Retain legitimate absence without crediting explicit repair. | WANC-02.6 |
| 15 · Disabled prediction | Omit restoration timing only for predeclared disabled mode. Preserve the negative integration control. | WANC-02.1, WANC-02.6 |
| 16 · Separate endpoints | Complete geometry before dependent prediction. Preserve the gap and evaluate restoration only on valid publication or its terminal outcome. | WANC-02.6 |
| 17 · Immutable run | Compare all four run files before and after consolidation. Require identical contents after an aggregate failure. | WANC-02.2, WANC-02.7 |
| 18 · Parallel order | Reverse worker completion order. Preserve verdicts, membership and cause identities without duplicating findings. | WANC-02.2, WANC-02.4 |
| 19 · Valid negative control | Detect the intended synthetic defect and classification. Pass the control without counting a product regression. | WANC-02.4, WANC-02.8 |
| 20 · Failed qualification | Miss an evaluator control. Fail qualification, invalidate dependent acceptance and block promotion. | WANC-02.4, WANC-02.8 |
| 21 · Missing seed | Pass every reported run while omitting a required seed. Invalidate the suite without editing the run files. | WANC-02.2, WANC-02.8 |
| 22 · Structural exclusion | Honor a justified frozen exclusion while enforcing its required negative checks. Reject late relabeling. | WANC-02.1, WANC-02.6 |
| 23 · Different distribution | Substitute an unverified package after successful validation. Block promotion and retain the original evidence. | WANC-02.2, WANC-02.8 |
| 24 · Independent reconstruction | Recompute all four scopes from the original records and manifest. Verify dimensions, causes, both summaries and all published decisions. | WANC-02.3, WANC-02.5, WANC-02.7, WANC-02.8 |

## WANC-03 Experiment, candidate and execution identity

**B.2, content identity alternative 2, configuration policy 2, canonicalization B, single manifest alternative 2, logical identity B and selective reproduction B.** A local replay can use different workers while preserving the experiment. A candidate fix can change the implementation under test while preserving the workload. Track these differences independently so a repeated attempt cannot substitute for another required observation.

### Three identities in one manifest

Use three sections in each immutable [WAN-05 manifest](#frozen-suite-manifest). Keep the format version and all required provenance. The same experimental contract can appear in several manifests. Freeze planned inputs before execution, including the candidate inventory and expected environment. Publish observed values and mismatches separately in the existing results. Verify both identity inputs and referenced content before relying on them.

| Section and primary ID | Include | Keep separate |
|---|---|---|
| `experiment.experiment_id` | Versioned experimental contract, suite level, scenarios, reference physics, expected models, profiles, seeds, trace content and versions, clocks, simulation and replication rates, duration, warm-up, required masks, configuration matrix, WANC-01 classes, WANC-02 authority, criteria, tolerances, methodology, population definitions, logical obligations and required server reference | Candidate implementation, execution provenance, host, workers and wall time |
| `candidate.candidate_id` | Functional SDK Lua files, distributed descriptors, functional dependencies, relevant native binaries, effective build inputs and functional package contents, with stable relative names and content identities | Branch, commit label, checkout location, archive name, incidental packaging times and execution details |
| `execution.execution_id` | Fresh unique physical attempt ID, mode, selected obligations, sanitized local command or CI workflow and attempt, available repository, branch and commit provenance, planned platform, workers, partitions and references to prior executions | Results observed after freeze, including actual host, runtime, libraries, module origins, worker usage, timing, costs and resource observations, belong in execution results |

Keep the identity of the actual archive and its publication provenance independently verifiable under [WAN-05 distribution rules](#evidence-reuse-and-distribution). Identical functional content can survive an editorial merge without proving that a new archive is safe to publish. Retain the exact QA tool versions and qualification references. Distinguish the required methodology from the particular tools used to execute it. Matching IDs alone never waive qualification or applicable acceptance gates.

### Functional configurations

Freeze a stable key for each required combination inside the experiment. Bind obligations to the applicable key. Selecting another existing row does not change the experiment. It never supplies evidence for the original row. Adding, deleting or changing a required row changes the experimental contract.

| Configuration key | Required runtime | Selected descriptor |
|---|---|---|
| `lua51-proto` | Lua 5.1 | `.proto` |
| `lua51-pb` | Lua 5.1 | `.pb` |
| `luajit-proto` | LuaJIT | `.proto` |
| `luajit-pb` | LuaJIT | `.pb` |

| Difference | Treatment |
|---|---|
| Host name, working directory, worker count, partitioning or completion order | Operational provenance. Preserve isolation and check module origins regardless of path. |
| CPU model | Record and check any declared constraints. |
| Architecture or operating system | Check functional compatibility, numeric guarantees and distribution constraints. Never assume that x86_64 and ARM64 are interchangeable. |
| Runtime version, JIT mode, numeric precision or descriptor selection | Functional requirements. Verify observed values against the approved configuration. |
| Actual native library or functional dependency | Verify content against the candidate and requirements. A silently substituted dependency invalidates the proof. |

A configuration key is local to the experiment. Include version and platform constraints in its definition even when the short label stays the same. Separate matrix membership, candidate contents and the values actually loaded. Reject a mismatch before crediting the obligation.

### Canonical content identity

Use the external Python QA tooling and an established SHA-256 library for the experiment and candidate content IDs. Define a versioned canonical UTF-8 JSON encoding for the two projections. Include the identity kind and encoding version. Exclude the ID being computed and any derived keys that would introduce a cycle. Freeze logical definitions first, then derive IDs and qualified references. Resolve file and trace references by content, with stable relative names where significant. A mutable label alone is insufficient.

| Input | Canonical rule |
|---|---|
| Objects | Use unique keys in a defined stable order, fixed string escaping and no formatting whitespace. Reject duplicate keys before ordinary parsing can discard them. |
| Arrays and sets | Preserve meaningful order, including commands and ordered trace events. Sort only declared unordered collections by stable unique keys and reject duplicate identities. |
| Exact identifiers | Use canonical decimal strings for uint64 values. Preserve adjacent values beyond floating-point precision. |
| Time and numbers | Use explicit units and exact integers or normalized rational values for experimental timing. Define numeric spelling by schema. Reject NaN and infinities. |
| Missing values | Distinguish absence, explicit zero and any permitted null. Reject unknown fields that can affect meaning and unsupported format versions. |
| Locations and sensitive values | Exclude machine-local absolute paths from functional identity. Never include credentials, raw tokens or secrets in identity inputs, logs or artifacts. |

Pin canonicalization rules and versioned test vectors with expected bytes and IDs before acceptance. Check repeated processing in clean environments. For example, preserve 30 Hz and 60 Hz as exact intervals of 1/30 s and 1/60 s. Rounding every 30 Hz step to 33,333 µs loses 1,200 µs over 3,600 steps and can shift a deadline tie. Keep WAN-02 ordering and RF-02 precedence. This is a QA representation contract and adds no hashing or serialization dependency to the distributed game.

### Logical obligations and selective execution

Within an experiment identify an ordinary run by configuration key, scenario and model, WAN profile, seed, required mask, workload type and planned repetition. For a repair episode include its type and planned index in the dedicated trace. Identify a population by its frozen grouping dimensions and expected membership under WAN-04. Keep worker, host, start time, partition, attempt and completion order outside logical keys. A readable key such as `full/B/adverse/luajit-pb/mask3/seed-2071/run-01` is a label for the structured identity.

Bind each observation to experiment, candidate, execution and logical obligation IDs. Preserve the origin, scope and causal references required by WAN-01. A new physical attempt always has a fresh execution ID. Use isolated execution roots so the same logical run ID never overwrites earlier files. Keep all four per-run and three suite artifacts. Never count two attempts at one obligation as two independent samples.

| Mode | Selection and authority |
|---|---|
| `ACCEPTANCE` | Account for the full frozen set for the applicable stage through required execution and explicitly permitted [evidence reuse](#wanc-04-requalification-and-evidence-reuse). Use a [new linked acceptance execution](#resumption-boundary) for operational resumption. Only the supervisor can authorize promotion under WAN-05 and WANC-02. |
| `REPRODUCTION` | Reference the original experiment, candidate, execution and selected run or episode IDs. Restore required initial state, trace prefix and causal context. Preserve the full original obligation set separately from the selected subset. |
| `COMPARISON` | Run shared frozen obligations against distinct candidates, linking executions and reporting differences separately. For D5.1 compare only genuinely shared baseline capabilities and measurements. |

Keep calibration separately designated with disjoint seeds and no blind acceptance credit. A reproduction or comparison may report a successful diagnostic outcome for its selection but cannot satisfy missing acceptance work, replace a failed attempt or modify prior verdicts. If a selected episode needs an earlier transition, replay enough of the original trace to restore it. If the context cannot be established, report insufficient proof. Changing required inputs creates another experiment. Keep candidate comparison linked to the original failure without treating the corrected candidate as the original one.

### Equivalence matrix

Each row describes a new attempt with a distinct execution ID. Compare equality only for the indicated experiment and functional candidate projections. An existing execution keeps its identity when reread.

| Situation | Same experiment | Same candidate | Treatment |
|---|---|---|---|
| Identical retry | Yes | Yes | Reproduce with a new attempt. |
| One worker instead of four | Yes | Yes | Compare controlled outcomes and costs separately. |
| Compatible CI to local replay | Yes | Yes | Preserve original references and verify actual environment. |
| Different worker completion order | Yes | Yes | Match logical IDs and causal order. |
| Different frozen seed | No | Yes | New experiment. |
| Different fault schedule | No | Yes | New experiment even with the same seed. |
| Different acceptance threshold | No | Yes | Apply recalibration rules. |
| Different scenario rate | No | Yes | Recheck feasibility and calibration. |
| Functional SDK change | Yes | No | Compare separate candidates on shared obligations. |
| Functional distributed dependency change | If the contract is unchanged | No | Revalidate affected combinations. |
| Merge with equivalent functional content | Yes | Yes | Check provenance and reuse conditions. |
| Editorial-only change | Yes | If verified | Revalidate affected distribution content. |
| Another configuration in the frozen matrix | Yes | If the package is common | Distinct obligation. |
| Selected reproduction | Same original reference | Verify contents | Diagnostic only. |
| Change in experimental methodology | No | May be unchanged | New experiment. |
| Insufficient identity evidence | Unknown | Unknown | Block reuse. Require fresh proof. |

### Comparison guarantees

Compare like obligations in compatible executions under the same controlled conditions. Apply exact comparisons to discrete outcomes and the declared numeric tolerances to physical values. A deliberate candidate comparison can reveal differences. Never demand indistinguishable results from different implementations as a condition of performing that comparison.

| Observation | Required comparison |
|---|---|
| Logical obligation identities and frozen impairment schedules | Exact within the same experiment and selection |
| Capability classification, controlled protocol IDs and reproducible decision order | Exact for the same controlled inputs and candidate |
| Deadline precedence | Exact under the controlled clock |
| Equivalent observation counts | Exact per logical scope and configuration |
| Physical results | Within declared numeric tolerances at common instants |
| Criteria and verdicts | Same criteria and limits for the experiment. Require equal verdicts for equivalent reproductions. |
| Host processing time and process memory | Diagnostic differences permitted while all contractual resource ceilings remain mandatory |
| Timestamps, paths, workers and execution metadata | May vary operationally. Preserve required experimental clocks and event order. |
| Live UDP latency | Experimental observation. Enforce protocol and correlation separately without requiring identical real timing. |

Compare functional records by meaning, independently of CSV or JSON formatting and execution provenance. Investigate functional divergence under verified equivalence. Apply [WANC-02 precedence](#precedence-and-dependencies) to distinguish proven behavior failures from inadequate evidence or incompatible environments. Do not silently discard divergent attempts.

| Requirement | Implementation boundary and evidence |
|---|---|
| WANC-03.1 · Separation | Distinguish experiment, candidate and unique physical execution in one manifest. Preserve provenance and immutable references. |
| WANC-03.2 · Canonicalization | Version the exact canonical content rules, use an established SHA-256 library in QA and verify known vectors. |
| WANC-03.3 · Environment | Bind obligations to a frozen functional matrix. Verify runtime, JIT mode, descriptors, native dependencies and relevant environment constraints. |
| WANC-03.4 · Logical identity | Keep run, episode and population IDs stable across workers, ordering and retries. Count each planned obligation once. |
| WANC-03.5 · Immutability | Freeze planned values before execution and record effective values in results. Reject post-start mutation. |
| WANC-03.6 · Selection | Support linked reproductions and comparisons without replacing acceptance evidence. Keep calibration separate. |
| WANC-03.7 · Equivalence | Compare logical meaning under exact, temporal, numerical and diagnostic rules at the appropriate scope. |
| WANC-03.8 · Conservative reuse | Require sufficient identity, functional compatibility, qualification and distribution proof before any reuse. |

### SDK review WANC-03 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Object key order | Reorder fields and whitespace. Preserve canonical bytes and both functional content IDs against known vectors. | WANC-03.1, WANC-03.2 |
| 02 · Changed seed | Change one frozen seed. Require a different experiment with unchanged candidate contents. | WANC-03.1, WANC-03.2 |
| 03 · Changed schedule | Alter a trace behind the same label and seed. Detect the changed content or reject a stale reference. | WANC-03.2, WANC-03.8 |
| 04 · Criteria change | Vary a threshold and the methodology separately. Require a new experiment and apply change control. | WANC-03.1, WANC-03.8 |
| 05 · Equivalent merge | Verify equal functional content under distinct commits. Preserve provenance and check distribution independently. | WANC-03.1, WANC-03.8 |
| 06 · Lua change | Modify SDK behavior under the same workload. Change candidate ID and compare the shared obligations. | WANC-03.1, WANC-03.6 |
| 07 · Descriptor change | Change a distributed descriptor. Detect new candidate content and distinguish selecting an existing matrix row. | WANC-03.2, WANC-03.3 |
| 08 · Native library change | Replace a functional binary. Detect the candidate change or an unexpected loaded dependency. | WANC-03.3, WANC-03.8 |
| 09 · Large identifiers | Keep adjacent uint64 values above double precision distinct through canonicalization, linkage and readback. | WANC-03.2 |
| 10 · Absent and zero | Preserve absence, explicit zero and an allowed null as distinct inputs. | WANC-03.2 |
| 11 · Ordering | Reorder a declared set without changing identity. Reversing ordered commands must change identity. | WANC-03.2, WANC-03.4 |
| 12 · Invalid input | Reject nonfinite numbers, duplicate keys, ambiguous fields and unsupported encodings before acceptance. | WANC-03.2, WANC-03.5 |
| 13 · One and four workers | Preserve the same obligations and functional outcomes under different partitions and execution IDs. | WANC-03.4, WANC-03.7 |
| 14 · Local reproduction | Reproduce a CI case locally, verify the effective configuration and link both attempts without editing the original. | WANC-03.1, WANC-03.5, WANC-03.6 |
| 15 · Completion order | Reverse worker completion order. Preserve logical membership, causal decisions and verdicts. | WANC-03.4, WANC-03.7 |
| 16 · Identical retry | Repeat every input. Require fresh execution identity and isolated outputs without double counting. | WANC-03.1, WANC-03.4 |
| 17 · Two candidates | Match one logical run across candidates and report differences without transferring acceptance credit. | WANC-03.4, WANC-03.6 |
| 18 · Single episode | Restore the required trace prefix and reproduce one repair. Preserve the parent population and report missing context separately. | WANC-03.4, WANC-03.6 |
| 19 · Selective substitution | Try to replace a failed result with a successful diagnostic replay. Block promotion and preserve both. | WANC-03.5, WANC-03.6 |
| 20 · Wrong configuration | Execute the wrong runtime, JIT mode or descriptor. Reject incompatible proof despite equal labels. | WANC-03.3, WANC-03.8 |
| 21 · Manifest mutation | Alter a frozen field after execution starts. Detect the mismatch against the original and reject affected evidence. | WANC-03.5, WANC-03.8 |
| 22 · Diagnostic difference | Change host timing and paths while preserving controlled observations and limits. Allow equivalent functional results. | WANC-03.7 |
| 23 · Functional divergence | Under equivalent conditions detect an altered decision, deadline tie or physical result beyond tolerance. Keep both outcomes. | WANC-03.3, WANC-03.7 |
| 24 · Independent reconstruction | Recompute content IDs from frozen sources and verify execution uniqueness, obligation links, provenance and actual package. Block reuse on insufficient identity. | WANC-03.1, WANC-03.5, WANC-03.8 |

## WANC-04 Requalification and evidence reuse

**B.2, cumulative sufficiency alternative 2 and immutable derived decisions policy B.** An evaluator can select the wrong rank from intact durations. A collector can omit an event before assigning ordinals and still produce a gap-free series. Recomputing the first result is possible. Recomputing the second cannot supply a lost observation. Apply the [WAN-05 change rules](#evidence-reuse-and-distribution) to the actual effect of a change across all dependent obligations.

### Change assessment and actions

Record the defect or change, old and new component versions, the evidence supporting the impact boundary, affected configurations, obligations, populations and downstream decisions. Freeze the affected set and action before inspecting corrected results. A manual assessment is sufficient. No automatic dependency analyzer is required.

| Impact dimension | Determine whether the change can affect |
|---|---|
| Execution | Stimuli, clocks, scheduling, network effects, effective environment or SDK behavior |
| Capture | Independent observation points, event coverage, ordering, precision, storage or publication of primary evidence |
| Interpretation | Reconstruction, per-criterion calculations, numerical comparisons or classification from preserved observations |
| Consolidation | Obligation membership checks, dependency propagation, aggregation, reporting or promotion decisions |

Assess all four dimensions even within one component. For each dependency apply the strongest required action below, in increasing order. Include the necessary downstream calculations and supervisor checks. A change to a runner that influences the simulated clock reaches execution even if it also fixes a report.

| Action | Required work |
|---|---|
| `REUSE` | Verify relevant content, origin, functional equivalence, qualification and retained proof. Recheck distribution separately. |
| `RECONSOLIDATE` | Rebuild the affected derived reports and suite decision from trustworthy existing results under the original membership and rules. |
| `REEVALUATE` | Recompute affected criteria from sufficient original observations, then reconsolidate every dependent result. |
| `RERUN` | Repeat the affected execution work under the approved contract with qualified tools. Apply the full applicable acceptance gate. |
| `NEW_ACCEPTANCE` | Freeze the revised experiment, apply [R-06](#r-06-measurement-protocol) change control and recalibration where required, and collect fresh blind acceptance evidence. |

These actions describe work on evidence within the [WANC-03 modes](#logical-obligations-and-selective-execution). They add no execution mode or verdict. An acceptance decision must account for the complete frozen set. No action upgrades calibration, reproduction or comparison into acceptance. Distinguish correcting a QA defect from [resuming an externally interrupted suite](#interruption-decision-matrix).

### Invalidation matrix

| Change or finding | Minimum action | Boundary and escalation |
|---|---|---|
| Editorial change outside evidence | `REUSE` | Verify unchanged functional contents and check affected packaging. |
| Derived report formatting | `RECONSOLIDATE` | Regenerate separately from verified results. Preserve all originals. |
| Supervisor aggregation bug | `RECONSOLIDATE` | Reconcile actual IDs and counts against the original manifest. Missing executions require `RERUN`. |
| P95 rank implementation error | `REEVALUATE` | Recompute the whole affected population from original observations under the same approved rule. |
| Physical formula implementation error | `REEVALUATE` | Require original states, times, model inputs and tolerances sufficient to implement the existing specification. |
| ACK interpretation error | `REEVALUATE` | Require independent evidence of sends, scope, ordering and qualifying authoritative commits. |
| Lost identifier precision in capture | `RERUN` | A rounded value cannot establish an exact identity. |
| Collector omitted required events | `RERUN` | Invalidate affected capture and dependent decisions even with continuous ordinals. |
| Required observation point changed | `RERUN` | Obtain the required observations. Check capture neutrality again. |
| Simulated clock error | `RERUN` | Repeat dependent executions after qualifying clock behavior and tie ordering. |
| Loss or delay applied incorrectly | `RERUN` | Requalify the simulator and repeat dependent runs with the intended frozen schedule. |
| Functional SDK correction | `RERUN` | Bind affected behaviors and dependencies to the new candidate. Never relabel the old observations. |
| Acceptance threshold changed | `NEW_ACCEPTANCE` | Preserve prior results, rationale and approval. Apply recalibration and fresh acceptance rules. |
| Experimental methodology changed | `NEW_ACCEPTANCE` | A revised definition of a metric changes the contract even if the new value can be computed offline. |
| Scenario or workload changed | `NEW_ACCEPTANCE` | Recheck feasibility and freeze the new required populations. |
| Unknown impact | `RERUN` | Repeat the entire corresponding battery. Require `NEW_ACCEPTANCE` if the contract changed or continuity cannot be established. |

For evidence format changes verify that the original source remains readable and that all required meanings, precision, presence and order survive conversion. Apply the same impact rules to the converter. Compatibility with a file format alone is insufficient. Preserve [WAN-05](#evidence-reuse-and-distribution) obligations for descriptors, native dependencies, reference server and actual package.

### Sufficiency and qualification

All eight checks are independent and cumulative for an authoritative reevaluation. Verify the same conditions for the inputs used by reconsolidation. For reuse establish equivalence for every relevant dependency. A defective derived calculation may be replaced in a new decision only when the trusted inputs below it have been verified independently.

| Check | Required proof |
|---|---|
| Identity | Match the original experiment, candidate and source execution references to verified contents and logical IDs. |
| Configuration | Verify actual runtime, descriptor, native dependencies, configuration and applicable capability behavior. |
| Integrity | Verify immutable required sources, provenance, independent counts, publication and readback. Isolate the specific defective derivation. |
| Completeness | Reconcile every required obligation, attempt and original population member. Include prior failures and legitimate frozen exclusions. |
| Independence | Reconstruct the criterion from authoritative sources independently of the disputed value or SDK claim. |
| Precision | Preserve exact identifiers, units, timestamps, causal ordering and required numerical precision. |
| Qualification | Bind the corrected version to successful relevant controls, including a valid counterpart and a specific regression that detects the original defect. |
| Methodology | Keep approved criteria, limits, eligibility, population boundaries and aggregation rules fixed. |

Repeat applicable [WAN-01 controls](#evaluator-negative-controls) and [WAN-02 qualification](#simulator-qualification) before relying on a corrected component. For capture changes verify independent event counts and unchanged controlled behavior with capture on and off. For the supervisor challenge missing and duplicate IDs alongside a complete valid manifest. Check the expected cause as well as the verdict. A failed qualification blocks dependent acceptance under [WANC-02](#precedence-and-dependencies). A later qualification cannot validate a defective simulation or replace missing primary data.

If sufficiency fails, report the cause and block promotion. A diagnostic recalculation can help explain the defect. Obtain the missing proof through the applicable stronger action. Reprocess the entire affected scope regardless of prior verdict. Invalidate all decisions depending on the faulty input while retaining independently established findings.

### Derived decisions and provenance

Give each new QA invocation a fresh `execution_id` and isolated outputs. Keep the original experiment and candidate for reevaluation. Reference source execution IDs and logical obligations explicitly, including the original capture when following a chain of derived decisions. Reading an existing result creates no new sample. Never count a derived decision as another episode, attempt at the physical workload or independent population member.

Use the existing [seven artifact roles](#immutable-publication-and-promotion). Freeze the change assessment, selected action, tool versions, source references, expected membership and qualification requirements in the new `suite-manifest.json`. Preserve the original run files and suite files. Reference verified original series instead of fabricating a new capture. Publish any regenerated run reports under the new execution root, bound to their source series. Record qualification results, checks, original and derived decisions, causes and dependency links in `suite-results.json` and explain the change in `suite-summary.md`. Apply the existing publication order, completion checks, exclusive writes and sanitization. No fourth primary identity or additional mandatory artifact role is required.

For example, 95 keyframe recoveries at 300 ms and five at 1,500 ms give a Full nearest-rank P95 of 300 ms. An evaluator using position 96 reports 1,500 ms and can record `FAIL` against the 1 s gate. Preserve that historical report. After identifying the rank bug, requalify the evaluator and recompute all 100 observations and all other affected populations, including previous passes. The corrected population can pass. Only the supervisor may authorize promotion after verifying the complete derived decision, valid qualifications, candidate correspondence, distribution and all remaining gates. A valid independent SDK failure still blocks promotion. Lost observations cannot be repaired by editing a verdict.

| Requirement | Implementation boundary and evidence |
|---|---|
| WANC-04.1 · Qualification | Requalify corrected tools with applicable controls, a targeted defect and a valid counterpart before trusting dependent results. |
| WANC-04.2 · Impact | Record versions, four impact dimensions, affected scope and strongest required action before processing corrected outcomes. |
| WANC-04.3 · Immutability | Publish linked, isolated derived decisions and retain source evidence, findings and verdicts unchanged. |
| WANC-04.4 · Selection | Process all affected obligations and populations regardless of prior outcome. Prevent selective retries and double counting. |
| WANC-04.5 · Sufficiency | Prove all eight conditions. Distinguish incorrect interpretation from unavailable, corrupted or incomplete observations. |
| WANC-04.6 · Dependencies | Recompute dependent decisions and retain independent findings under WANC-02 precedence. |
| WANC-04.7 · Authority | Keep diagnostics separate. Require supervisor verification of the complete applicable acceptance set and distribution. |
| WANC-04.8 · Uncertainty | Repeat the corresponding battery when impact is uncertain. Apply new acceptance and recalibration rules to changed contracts. |

### SDK review WANC-04 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Editorial change | Verify unchanged functional inputs and retain valid behavioral evidence. Recheck affected distribution contents. | WANC-04.2, WANC-04.7 |
| 02 · Equivalent merge | Tie verified content to new provenance and refuse a package substitution under the same version. | WANC-04.2, WANC-04.7 |
| 03 · Operational change | Change host paths or worker count. Confirm functional equivalence and isolation before reuse. | WANC-04.2, WANC-04.5 |
| 04 · Insufficient identity | Remove the candidate content reference. Block reuse and require fresh proof even with a matching branch. | WANC-04.5, WANC-04.8 |
| 05 · P95 repair | Reproduce the rank 96 defect, qualify rank 95 and recompute the full population. Retain the historical failure. | WANC-04.1, WANC-04.3, WANC-04.4 |
| 06 · Physical formula | Recompute the prescribed distance at common instants using complete original states and frozen tolerances. | WANC-04.2, WANC-04.5 |
| 07 · ACK semantics | Reconstruct the original send, scoped ACK and commit independently. Detect an incorrect retirement despite the old verdict. | WANC-04.5, WANC-04.6 |
| 08 · Insufficient observations | Supply only a summary or a compatible schema lacking a required source. Block authoritative reevaluation. | WANC-04.5, WANC-04.7 |
| 09 · Missing event | Drop a suspension before ordinal assignment. Detect it independently and repeat dependent runs after qualification. | WANC-04.1, WANC-04.5 |
| 10 · Broken ordinals | Corrupt required sequence continuity. Reject affected capture and prevent silent renumbering. | WANC-04.3, WANC-04.5 |
| 11 · Lost precision | Collapse adjacent uint64 identifiers during capture. Require fresh execution despite consistent aggregate counts. | WANC-04.5, WANC-04.8 |
| 12 · Clock defect | Alter simulated deadline ordering in the executor. Requalify and repeat dependent work. | WANC-04.1, WANC-04.2 |
| 13 · Ignored population | Omit a complete frozen population from aggregation. Requalify the supervisor and reconsolidate all original members. | WANC-04.1, WANC-04.6 |
| 14 · Absent population | Establish that required runs never occurred. Block reconsolidation as a remedy and require acceptance execution. | WANC-04.5, WANC-04.7 |
| 15 · Duplicate member | Substitute one ID for another. Detect the missing obligation despite equal counts and reject duplicate credit. | WANC-04.4, WANC-04.6 |
| 16 · Propagation | Invalidate every decision depending on lost evidence while retaining an independent SDK failure. | WANC-04.6, WANC-04.7 |
| 17 · Immutable original | Derive a corrected decision. Verify unchanged source bytes, reports, causes and historical verdicts. | WANC-04.3 |
| 18 · Source linkage | Follow a second derived decision back to its actual capture. Verify distinct execution IDs and unchanged sample counts. | WANC-04.3, WANC-04.4 |
| 19 · Selective reevaluation | Recalculate only prior failures or substitute a diagnostic pass. Block promotion until the entire affected scope is addressed. | WANC-04.4, WANC-04.7 |
| 20 · Missing qualification | Omit the positive counterpart or miss the injected defect. Block dependent acceptance even if the new evaluator reports success. | WANC-04.1, WANC-04.7 |
| 21 · Threshold revision | Change the gate after inspecting results. Preserve prior evidence and require approval, calibration controls and new blind acceptance. | WANC-04.3, WANC-04.8 |
| 22 · Methodology revision | Change the metric definition while retaining all observations. Require a new experiment despite offline computability. | WANC-04.2, WANC-04.8 |
| 23 · Simulator correction | Correct an applied fault under the same frozen schedule. Requalify and rerun dependent work without changing the intended experiment. | WANC-04.1, WANC-04.2 |
| 24 · Unknown dependency | Fail to bound the impact. Repeat the corresponding battery and require new acceptance when contract continuity is unproven. | WANC-04.2, WANC-04.8 |

## WANC-05 Resuming interrupted acceptance

**B.2, complete run alternative 2.** A host can lose power after hundreds of completed runs. A new linked acceptance execution can preserve their evidence without reopening the failed attempt or selecting favorable results. A completed run is the smallest reusable unit. Workers and partitions can change. An episode inside an unfinished run cannot establish independent completion of that run.

### Resumption boundary

| Mode | Authority after an interruption |
|---|---|
| `ACCEPTANCE` | Start fresh or resume through a new linked execution covering the entire frozen set. Only the supervisor can authorize promotion. |
| `REPRODUCTION` | Diagnose a selected obligation. No acceptance credit. |
| `COMPARISON` | Compare candidates on shared obligations. No acceptance credit. |

Retain the [three WANC-03 identities](#three-identities-in-one-manifest). For operational resumption keep the same experiment and functional candidate, allocate a fresh `execution_id` and isolate the new output root. A missing or interrupted completion leaves the original attempt `INVALID` even when no verdict file could be written. Record that determination in the supervisor's reconciliation. Preserve the original manifest, files, findings and any safely captured diagnostics. Never append to a prior output or synthesize a missing completion record.

Require a verified frozen source manifest and independent evidence of the interruption and its scope. Distinguish host, scheduler or worker loss from SDK crashes, violated deadlines and defective tools. An external timeout alone cannot establish a harmless cause. Preserve proven violations even during an infrastructure failure. For unknown cause or uncertain scope repeat the corresponding battery under [WANC-04](#invalidation-matrix).

### Frozen resumption plan

Before executing additional work, reconcile the entire original set with every source attempt. Preserve [WANC-01 applicability](#obligation-classes), including controls and exclusions, stage, configuration requirements, seeds, schedules, criteria and population membership. Verify actual conditions, [WANC-03 equivalence](#equivalence-matrix), qualifications and [WANC-04 sufficiency](#sufficiency-and-qualification) for each proposed source and dependency. Account explicitly for missing work. Completeness of the original suite is not a prerequisite for recovering a complete run. Completeness of the new suite remains mandatory for promotion.

| Source disposition | Freeze in the new suite manifest |
|---|---|
| Finalized and verified | Reference the original execution, logical run, artifacts and all findings, including failures. |
| Interrupted | Preserve the reason and prior attempt reference. Repeat the entire run from the frozen initial conditions. |
| Unstarted | Schedule the original obligation with its original ID and inputs. |
| Invalidated | Record the affected dependency and required WANC-04 action. Resolve it before crediting dependent work. |

Assign each logical run one planned disposition, independent of its favorable or adverse outcome. Keep all physical attempts and causes linked. Across successive resumptions follow the parent chain to the actual source for each obligation. Reject unresolved references, cycles, conflicting sources and duplicate credit. Freeze any replacement assignments before starting work. If a planned source later fails verification, block that decision and reassess in a fresh plan.

Require all four [R-05 artifacts](#r-05-evidence-integrity) with verified final publication, readback and independent completion for every credited run. Reuse by reference to the immutable original. Restart unfinished runs in isolation, including every episode of a partially captured trace. Restore the prescribed initial world, binding setup, inputs, network schedule and clocks. No simulation checkpoints, partial CSV splicing, saved process state or worker-level completion shortcuts.

### Interruption decision matrix

| Prior evidence or change | Required treatment |
|---|---|
| Complete compatible `PASS` | Reuse after verification. Preserve the source identity. |
| Proven functional `FAIL` | Carry the finding and block promotion. A later success cannot clear it. |
| Proven statistical `FAIL` | Preserve the population failure. Do not reroll seeds or replace members. |
| `INVALID` from a confirmed external interruption | Repeat the interrupted run in full. Keep verified independent runs. |
| `INVALID` from a collector defect | Apply WANC-04 to all affected capture and downstream decisions. |
| `INVALID` from a compromised simulator | Requalify and repeat all dependent executions under WANC-04. |
| Never started | Perform the planned work normally in the new execution. |
| `.partial` artifacts | Keep safely written diagnostics only. Give no acceptance credit. |
| Finalized result with unverifiable integrity | Investigate loss and require fresh execution for affected proof. Preserve independent findings. |
| Incompatible functional configuration | Reject the source for that obligation. Recheck identity and impact under WANC-03 and WANC-04. |
| Changed functional candidate | Exit operational resumption. Apply WANC-04 to the new candidate and its dependencies. |
| Changed experimental contract | Require new acceptance under the revised experiment. |
| Divergent results under equivalent conditions | Preserve both, block promotion and investigate before classifying the cause. |
| Unknown interruption cause | Repeat the corresponding battery and retain all proven findings. |

Apply [WANC-02 precedence](#precedence-and-dependencies) within each attempt. The original incomplete suite stays `INVALID`. Its interruption does not by itself invalidate an independently completed successor. Carry all unresolved failures and affected dependencies. Operational resumption cannot clear them. Resolve a candidate defect through candidate change control or a faulty derivation through a separately qualified [WANC-04 decision](#derived-decisions-and-provenance).

### Population reconstruction and completion

Reconcile exact logical identities and multiplicities across inherited and newly completed runs. Include every applicable obligation once. Distinguish a complete failing run from missing evidence. Recompute [WAN-04 populations](#episode-accounting-and-verdicts) from the individual observations of eligible complete runs, preserving the original grouping dimensions, episode IDs, causes and local limits. Reject overlapping membership, missing proof, selective substitutions, averages of partial percentiles and fabricated durations. Keep [ordinary gates](#criterion-authority) per run. An incomplete population cannot earn acceptance by pooling across configurations or using diagnostic work.

For example, if 634 of 800 ordinary Full runs were finalized and verified, one was interrupted and 165 never started, the successor accounts for 634 sources and executes 166 whole runs. Three proven failures among the 634 still block promotion. Reconcile the separate repair, control and integration obligations independently. For a Full repair population with 70 inherited and 30 new distinct eligible episodes from complete runs, compute nearest-rank P95 at position 95 across all 100 raw durations after checking exercise, recovery and individual limits. No part of an unfinished run contributes to those 70.

Use the [existing seven artifact roles](#immutable-publication-and-promotion). Put parent references, dispositions, expected IDs and dependencies in the new `suite-manifest.json`. Independently verify coverage, source integrity, new completions, prior findings, qualifications, candidate and distribution in `suite-results.json`. Report reused work and its historical cost separately from new processing, verification and consolidation costs. Explain interruptions, unresolved failures and the promotion decision in `suite-summary.md`. Publish the summary before final suite results. Preserve source costs once across chains. Only the supervisor may authorize promotion after the complete applicable set passes. No additional mode, verdict, primary identity, artifact role or numerical limit is introduced.

| Requirement | Implementation boundary and evidence |
|---|---|
| WANC-05.1 · Plan | Freeze all obligations, source references, dispositions and dependencies before further execution. |
| WANC-05.2 · Identity | Use a fresh linked acceptance execution and isolated outputs. Preserve every prior attempt and its original outcome. |
| WANC-05.3 · Atomicity | Reuse only complete verified runs. Restart interrupted runs in full without partial observations or checkpoints. |
| WANC-05.4 · Failures | Carry functional and statistical failures forward. Prevent favorable replacement and block unresolved divergence. |
| WANC-05.5 · Compatibility | Revalidate experimental and candidate identity, effective configuration, qualification and evidence dependencies before reuse. |
| WANC-05.6 · Populations | Reconcile exact membership once and reconstruct eligible aggregates from individual observations under the frozen criteria. |
| WANC-05.7 · Cause | Prove external interruption independently. Distinguish product and infrastructure failures and repeat the battery for unknown cause. |
| WANC-05.8 · Supervision | Independently consolidate the complete set, provenance, costs, causes and promotion gates using existing artifact roles. |

### SDK review WANC-05 acceptance matrix

| Case | Required observation | Coverage |
|---|---|---|
| 01 · Power loss | Verify 634 complete Full runs, restart one interrupted run and schedule 165 pending runs. Reconcile all 800 original IDs. | WANC-05.1, WANC-05.3, WANC-05.8 |
| 02 · External cancellation | Confirm cancellation independently. Preserve the incomplete attempt as `INVALID` and freeze the remaining work before restart. | WANC-05.1, WANC-05.2, WANC-05.7 |
| 03 · Worker loss | Reassign work to different workers. Keep only verified complete runs from the lost partition and prevent credit for late duplicates. | WANC-05.1, WANC-05.3, WANC-05.6 |
| 04 · Operational timeout | Distinguish a proven host cutoff from an SDK deadline violation or crash. Preserve any independent product failure. | WANC-05.4, WANC-05.7 |
| 05 · Complete run | Verify both series and both final reports, readback and source configuration before referencing the original run. | WANC-05.3, WANC-05.5 |
| 06 · Partial file | Interrupt the last episode before finalization. Retain diagnostics and replay the whole trace without crediting earlier episodes. | WANC-05.3, WANC-05.6 |
| 07 · Incomplete publication | Leave both series and summary but no final run result. Require independent detection and full restart of that run. | WANC-05.3, WANC-05.8 |
| 08 · Missing evidence | Remove a required source after planning. Block consolidation, investigate and require fresh proof under a new plan. | WANC-05.1, WANC-05.5, WANC-05.8 |
| 09 · Compatible host | Change machine and partition layout. Verify actual dependencies and controlled inputs before accepting equivalent sources. | WANC-05.2, WANC-05.5 |
| 10 · Incompatible configuration | Attempt to supply another descriptor or runtime for a missing obligation. Reject the substitution. | WANC-05.5, WANC-05.6 |
| 11 · Changed candidate | Modify functional SDK content. Stop operational resumption and apply WANC-04 dependency rules. | WANC-05.2, WANC-05.5 |
| 12 · Changed experiment | Modify a frozen schedule or threshold. Require new acceptance and preserve the old experiment. | WANC-05.1, WANC-05.5 |
| 13 · Prior functional failure | Keep three proven failures among 634 completed runs. Later successful work cannot authorize promotion. | WANC-05.4, WANC-05.8 |
| 14 · Prior statistical failure | Retain a failed population and block replacement of slow episodes or an unrelated successful retry. | WANC-05.4, WANC-05.6 |
| 15 · Infrastructure defect | Inject a collector omission and a simulator error separately. Require requalification and repeat all dependent work. | WANC-05.5, WANC-05.7 |
| 16 · Unknown cause | Present an unexplained process loss. Require the corresponding battery again and preserve independent failures. | WANC-05.4, WANC-05.7 |
| 17 · Rebuilt population | Combine 70 original and 30 new distinct valid episodes from complete runs. Verify rank 95 from raw data against a single-pass reference. | WANC-05.3, WANC-05.6 |
| 18 · Duplicate identity | Count the same source through two parents or substitute a repeated episode for another ID. Reject duplicate credit. | WANC-05.2, WANC-05.6 |
| 19 · Missing episode | Leave one required episode unaccounted for. Block acceptance despite favorable partial timing and valid ordinary runs. | WANC-05.6, WANC-05.8 |
| 20 · Favorable selection | Offer a divergent successful attempt for a failed obligation. Keep both, investigate and block promotion. | WANC-05.4, WANC-05.6 |
| 21 · New execution | Keep experiment and candidate stable. Require a new isolated acceptance execution referencing its parent. | WANC-05.1, WANC-05.2 |
| 22 · Historical integrity | Verify unchanged original artifacts, causes and `INVALID` outcome after a complete successful successor. | WANC-05.2, WANC-05.8 |
| 23 · Successive interruptions | Trace each inherited run to its original capture through two resumptions. Count each result and its cost once. Reject broken lineage. | WANC-05.1, WANC-05.2, WANC-05.8 |
| 24 · Partial promotion | Supply only a passing resumed subset or a diagnostic reproduction. Require independent supervisor rejection until every applicable gate passes. | WANC-05.4, WANC-05.8 |
