# WAN validation and telemetry

**Proposed for Phase 7, Block 2 · Formal approval pending · SDK v0.6.9 is the baseline · Server v0.7.1**

[ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md) · [Delivery plan and K1–K8](phase7-block2-sdk-wan-plan.md) · [Session](session-lifecycle-spec.md) · [Prediction](prediction-reconciliation-spec.md) · [WAN validation](wan-validation-spec.md)

Use this protocol to calibrate the SDK and evaluate a frozen candidate. Run the generic workloads without Arena. The [delivery plan](phase7-block2-sdk-wan-plan.md#acceptance-matrix) retains the server handoff and K1–K8. Treat published server v0.7.1 and the clean SDK package as integration inputs.

[D5](#d5-wan-acceptance) · [R-05](#r-05-evidence-integrity) · [R-06](#r-06-measurement-protocol)

Requirement and matrix identifiers belong to the SDK review. Server review numbers are local to the linked server documents. Acceptance cases describe work to verify during implementation.

## D5 WAN acceptance

Option B separates mandatory correctness, empirical thresholds and diagnostics. The implementation must satisfy the contractual limits from the outset. Calibrate the initial empirical thresholds below, document any changes with evidence and obtain approval before freezing the acceptance configuration. All measurements and test results remain pending.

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

## R-05 Evidence integrity

Options B and B.1 extend D5.7. Keep the [production ring](../../loci/telemetry/stats.lua#L97) and provide a separate, optional incremental collector for the headless suite. Fix the [existing exporter](../../loci/telemetry/exporter.lua#L8-L77) in the same work item.

| Parameter | Initial value |
|---|---:|
| Circular production history | 7,200 records |
| Maximum records per QA batch | 256 |
| Maximum serialized bytes per batch | 256 KiB |
| Maximum flush interval | 1 s simulated |
| Lost records, collector duplicates or silent write failures | 0 |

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

**Recovery clocks.** Record `t_fault`, `t_detected`, `t_request` (first actual request), `t_link_restored` and `t_recovered` or terminal failure. Report detection and first-request delay relative to the fault, total outage `t_recovered − t_fault` and primary recovery time `t_recovered − t_link_restored`. For isolated loss use the scheduled drop as restoration. Natural recovery may have no request. Preserve that absence. Stop timing only on a usable atomic world for keyframes or complete expected geometry for obstacles. Require full and extended P95 ≤ 1 s and ≤ 1.5 s respectively. Keep D3's 5 s and six sends from each repair's own start across restoration. Record persistent outage as a separate bounded-failure test. Distinguish infrastructure failure from failed recovery.

**Execution matrix.** Smoke and full each require all four combinations of Lua 5.1 and LuaJIT with `.proto` and `.pb`. Extended requires Lua 5.1 with `.proto` and LuaJIT with `.pb` at minimum for calibration and release, plus other combinations affected by changes to loaders or runtimes. Full is mandatory before implementation merge. Main totals multiply five profiles by G5 runs and required configurations. Budget separately for recovery, compatibility, saturation, additional scenarios and D5.5 real UDP runs.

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
