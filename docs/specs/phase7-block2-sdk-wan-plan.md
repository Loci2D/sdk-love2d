# Phase 7 · Block 2 — SDK implementation plan

**Draft for formal review · 2026-12-26 · Technical review incorporated · Implementation pending approval**

[ADR 0004](../adr/en/0004-local-identity-session-and-wan-sync.md) · [Português](../adr/pt/0004-identidade-local-sessao-e-sincronizacao-wan.md) · [Phase 7 spec](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-multi-room-and-wan-spec.md) · [Server handoff and acceptance matrices](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md)

## Using this plan

Start with the [architecture decision](../adr/en/0004-local-identity-session-and-wan-sync.md) for rationale. Follow the [delivery order](#proposed-delivery-order) for dependencies and use the [traceability table](#traceability) for the requirements and expected observations. The three domain specifications are the technical references for the proposed SDK. Older specs describe the v0.6.x baseline. See the [documentation index](../README.md) for their scope.

| Domain | Owns | Requirements | Cases |
|---|---|---:|---:|
| [Session lifecycle](session-lifecycle-spec.md) | Public connection contract, identity, transport, exact identifiers, synchronization and failures | 67 | 109 |
| [Prediction and reconciliation](prediction-reconciliation-spec.md) | Movement history, live and replay models, continuity, resource limits and recovery | 29 | 54 |
| [WAN validation](wan-validation-spec.md) | Measurement, scenarios, evidence integrity, calibration and verdicts | 24 | 31 |

Keep each rule in its owning specification. Update dependent references and tests when changing a contract. Changes to architectural decisions require review of the ADR. Technical thresholds remain initial values until the R-06 calibration and freeze.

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

## Traceability

The 15 groups contain **120 unique requirements and 194 acceptance cases**. Each group retains its original eight requirement IDs and ordered matrix from the consolidated planning baseline `20a7fee`. Matrix links show the case count. The D4 matrix stays together in prediction and covers exact identifiers from session lifecycle. K1–K8 and the nine server synchronization checks remain separate integration obligations.

Review IDs here refer to the SDK. References to the server's B2-01 review keep their original server scope. Delivery slice numbers refer to the sequence below.

| Group | Responsibility | Requirements | Acceptance cases | Delivery slices |
|---|---|---|---:|---|
| D1 | Public API and compatibility | [D1.1–D1.8](session-lifecycle-spec.md#d1-public-api) | [12](session-lifecycle-spec.md#decision-1-acceptance-matrix) | 2, 6 |
| D2 | Replacement and socket ownership | [D2.1–D2.8](session-lifecycle-spec.md#d2-transport-ownership) | [14](session-lifecycle-spec.md#decision-2-acceptance-matrix) | 2–3 |
| D3 | Deadlines and bounded work | [D3.1–D3.8](session-lifecycle-spec.md#d3-deadlines-and-capacity) | [11](session-lifecycle-spec.md#decision-3-acceptance-matrix) | 3–4, 6 |
| D4 | Exact identifiers and movement ACKs | [D4.1–D4.3](session-lifecycle-spec.md#d4-exact-identifiers) and [D4.4–D4.8](prediction-reconciliation-spec.md#d4-movement-history) | [12](prediction-reconciliation-spec.md#decision-4-acceptance-matrix) | 1, 5 |
| D5 | LAN baseline and WAN acceptance | [D5.1–D5.8](wan-validation-spec.md#d5-wan-acceptance) | [8](wan-validation-spec.md#decision-5-acceptance-matrix) | Before 1, 6 |
| R-01 | World progress after readiness | [R-01.1–R-01.8](session-lifecycle-spec.md#r-01-world-progress) | [11](session-lifecycle-spec.md#sdk-review-r-01-acceptance-matrix) | 3–4 |
| R-02 | Sequence initialization on restart | [R-02.1–R-02.8](session-lifecycle-spec.md#r-02-movement-sequence-initialization) | [12](session-lifecycle-spec.md#sdk-review-r-02-acceptance-matrix) | 2–3, 5 |
| R-03 | Scoped and unscoped compatibility | [R-03.1–R-03.8](session-lifecycle-spec.md#r-03-compatibility-profiles) | [11](session-lifecycle-spec.md#sdk-review-r-03-acceptance-matrix) | 2–6 |
| R-04 | Failure classification and callbacks | [R-04.1–R-04.8](session-lifecycle-spec.md#r-04-notifications-and-failures) | [22](session-lifecycle-spec.md#sdk-review-r-04-acceptance-matrix) | 2–4, 6 |
| R-05 | Complete evidence and safe export | [R-05.1–R-05.8](wan-validation-spec.md#r-05-evidence-integrity) | [11](wan-validation-spec.md#sdk-review-r-05-acceptance-matrix) | Before 1, 5–6 |
| R-06 | Reusable measurement and calibration | [R-06.1–R-06.8](wan-validation-spec.md#r-06-measurement-protocol) | [12](wan-validation-spec.md#sdk-review-r-06-acceptance-matrix) | Before 1, 6 |
| R-07 | Custom prediction and replay | [R-07.1–R-07.8](prediction-reconciliation-spec.md#r-07-prediction-modes) | [12](prediction-reconciliation-spec.md#sdk-review-r-07-acceptance-matrix) | 5–6 |
| R-08 | Retention and replay budgets | [R-08.1–R-08.8](prediction-reconciliation-spec.md#r-08-replay-budgets) | [12](prediction-reconciliation-spec.md#sdk-review-r-08-acceptance-matrix) | 5–6 |
| RF-01 | Model transitions and fault isolation | [RF-01.1–RF-01.8](prediction-reconciliation-spec.md#rf-01-model-lifecycle) | [18](prediction-reconciliation-spec.md#sdk-review-rf-01-acceptance-matrix) | 5–6 |
| RF-02 | Deadline precedence and reentry | [RF-02.1–RF-02.8](session-lifecycle-spec.md#rf-02-deadline-precedence) | [16](session-lifecycle-spec.md#sdk-review-rf-02-acceptance-matrix) | 3–6 |

## Proposed delivery order

These are reviewable slices. Prepare the R-05 capture boundaries and R-06 scenarios and evaluator for the D5.1 baseline before changing behavior. B2-01 spans several slices and closes at K8. B2-03 owns retry policy under decision 3. The remaining labels below describe work, without allocating further issue numbers. Keep capabilities disabled until their receive, recovery and validation paths are ready.

1. **Schema and runtime evidence.** From a clean checkout of the pinned server tag use [the sync tool](https://github.com/Loci2D/loci2d/blob/v0.7.1/tools/sync_sdk_proto.sh) with a verified `protoc`. Compare the copied text to the tag and regenerate the binary descriptor. Run the actual loader twice in fresh Lua processes with exactly one descriptor accessible per run. Assert field numbers, types, oneofs, encode/decode of a positive multibyte ID and omitted zero. Repeat from the distribution bundle outside the checkout. A stale descriptor must fail the strict compatibility check. Apply D4.1–D4.3 before exposing identifiers. Verify exact wire round trips and normalized public keys.
2. **B2-01 admission and ownership.** Apply decisions 1 and 2 with their migration and replacement matrices and SDK R-03 profile classification. Route admission outcomes through SDK R-04. Start with capability mask 0 against v0.7.1 to isolate identity from compression. Track the attempt and active session separately. Validate peer, sequence, room, epoch and response class before effects. Distinguish invite from resume token. Resolve alias 0 and stage the assigned ID. Gate readiness on the complete matching player state and SDK R-02 where applicable. Finish the affected K1–K7 cases with Pong correlation in slice 3. This internal milestone does not enable strict WAN play.
3. **B2-03 recovery and liveness.** Apply D3.1–D3.8, SDK reviews R-01 through R-04 and RF-02.1–RF-02.8 across slices 3–6. Implement bounded retries, distinct per-send sequences, operation purpose, independent deadlines and callback delivery per ADR 0004. Preserve independent activity and ownership during pending replacement as defined in decision 2. Handle token expiry, address reuse and explicit disconnect. Ignore stale queued sends and receives. Establish Pong correlation here so the watchdog and later metrics consume the same validated events.
4. **Atomic snapshots and geometry.** Test the two capabilities independently before combining them. Enforce [D3 assembly budgets](session-lifecycle-spec.md#d3-deadlines-and-capacity) and the [datagram limits](session-lifecycle-spec.md#4-apply-the-world-atomically) for fragmented state and obstacle chunks. Validate the decoded tick against its envelope and reject conflicting fragments. An applicable delta has a positive baseline covered by the current materialized history and a newer tick. Account for cumulative deltas based on an earlier ACK. Replace the active ID set, preserve omitted fields for surviving entities, merge globals, and reset dynamic caches on full keyframes. Recover missing baselines with throttled explicit requests. ACK only applied snapshots, including at idle under D3.3. Compare obstacle versions across wrap, recover missing chunks or a lost initial push, and clear geometry only on a complete explicit empty version. Bound assembly lifetime, memory and retry traffic.
5. **Movement, interpolation and diagnostics.** Apply SDK R-05 capture and verify production export failures. Apply D4.4–D4.8 and SDK R-02 allocation within the SDK R-03 profile boundaries. Apply SDK R-07.1–R-07.8, R-08.1–R-08.8 and RF-01.1–RF-01.8 to the default, existing handler, custom model and disabled paths. Associate sent movement sequences with input history and elapsed simulation intervals. Keepalives must not multiply displacement. Apply movement ACKs only with committed snapshots. Handle Lua rejection, same-address rejoin, grace and rebind. Preserve stop redundancy, crowd-control recovery and the prediction horizon. Derive transport RTT from local elapsed time minus server hold in consistent units. Reject invalid samples and correlate each Pong once. Report the latest valid RTT on subsequent pings. Evaluate the [G4 WAN interpolation range](wan-validation-spec.md#d5-wan-acceptance) with a stable LAN option. Record jitter, loss, correction error and recovery latency without secrets.
6. **Packaged SDK and WAN acceptance.** Require intact R-05 evidence and a passing verdict for every mandatory run. Run K1–K8 and the existing [SDK suite](../../test_sdk.lua) with real descriptor coverage. Exercise single-room and managed UDP, explicit and default rooms, masks 0 and 3, and isolated bits in targeted cases. Use the published server and a clean extracted SDK package. Reproduce namesakes with independent clients. Run the headless [G2 profiles](wan-validation-spec.md#d5-wan-acceptance) with controlled jitter, loss and reordering in each direction. Record seeds, measured RTT, jitter, loss, error distribution, recovery time, retransmissions and peak pending memory. Distinguish one-way simulator delay from target RTT. Use G1–G5, D5.1–D5.8, the R-06 execution and acceptance matrices and the R-07, R-08 and RF-01 matrices for both generic scenarios. Run the RF-02 deadline matrix with controlled time. Capture the LAN baseline before changes and freeze calibration before running the full acceptance suite.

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

## Delivery evidence and handoff

- Link each requirement and matrix case to the implementing revision, test or controlled trace and result. Record exact commands and failed attempts. Retain the [R-05 artifacts](wan-validation-spec.md#r-05-evidence-integrity) and the frozen R-06 configuration. Track unavailable measurements separately from zero values.
- During implementation, update the public usage material and [packaged AI reference](../../AI_REFERENCE.md) to match the actual API. Check the [release bundle](../../.github/workflows/release.yml#L263) outside the checkout. Verify positional calls, opt-in legacy compatibility, proposed table calls, callbacks, diagnostics and model migration before describing features as shipped.
- Keep the extracted SDK and its generic QA runnable without Arena. In Block 3 pin the accepted SDK revision, migrate credential storage, UI timing, input recovery and prediction, and complete the Arena handoff in [D5.8](wan-validation-spec.md#d5-wan-acceptance). Round 3, replay verification and the controlled remote playtest belong there.

## Review boundary

The five decisions and refinements R-01 through R-08 and RF-01 through RF-02 are incorporated for review. Formal approval of the bilingual ADR, three technical specifications and this plan remains pending. This change covers documentation only, including bilingual navigation and historical applicability notes. Descriptor synchronization, runtime or test edits, version changes, releases and Arena changes are outside this planning change.
