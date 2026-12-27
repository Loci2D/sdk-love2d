# Slice 5 development contracts

## Historical sizing (PRC-03)

Count logical bytes before retaining a context. Each plain table costs 8 bytes
plus both key and value per entry. A finite number costs 8, a boolean 1, and a
string 4 plus its byte length. Keys must be finite numbers, strings or booleans.
Traverse keys by type then value, reject metatables, aliases and cycles, and
stop at depth 32 or the 4,096 byte ceiling. Each reference costs 16 bytes.
Charge an implicit reference for SDK collision or a derived geometry read
when no explicit handle is retained. Include the encoded canonical obstacle
payload once per resource across anchor and interval references. The shared
ceiling is 262,144 bytes. Release claims at eviction or invalidation, independent
of garbage collection. Measure actual VM heap separately.

## Directed checks

Use the same Linux dependencies and native SDK codec as Slice 4. From the SDK root run

```bash
gcc -O2 -shared -fPIC -Ilib/src/include lib/src/pb.c -o lib/pb.so
bash tests/slice5/run.sh
for runtime in lua5.1 luajit; do
    python3 -u tests/slice5/udp.py /path/to/loci2d-linux-x86_64 /path/to/server-repo "$runtime"
done
```

The server repository must contain v0.7.1 at `4f7a1c30a341370bb951cde688445832c834c2ae`. The proxy checks the published Linux binary digest. Use an absolute directory as the shell runner's optional first argument or the UDP runner's `--output`. Both otherwise print a fresh temporary destination. Retain the four files per probe. A directed PASS covers only the indicated assertions.

| Reference | Executable observation |
|---|---|
| D4, R-02/03, SL-02/03/05, SLC-01/02/03 | Slice 3's restart, deadline, revision, rebind and neutral-loss cases plus `probe.py` recovery and `contract.lua` profile controls |
| PR-01/02/03, R-07/08, RF-01 | Original split steps, same ACK, eviction, reentry, 1,024 calls in one update, next-update retry, model change and independent ACK progress |
| PR-04/05/06, PRC-01/02/03, PRCC-01/02 | Presentation mutation, scoped geometry, alignment, incompatible revisions, policy changes before handoff, refusals, inputs and examples |
| R-05 | `integrity.py`, production failures in `contract.lua`, stream checks in `evidence.py`, control with capture disabled in `probe.py` |
| G4, WAN-03 preparation | Independent deterministic opportunities, consumer and network observations, pre-smoothing errors, eligibility and durations in `probe.py`. Pong hold subtraction and reporting over real sockets in `udp.py` |

## Initial timing and measurement choices

Use exact tick differences and the configured room rate. Ignore truncated server timestamps. Seed from receipt less half a valid transport RTT. Use a correlated Pong tick within one tick of the estimate. Apply 1/16 of innovations within 5 ms, capped at 1 ms. Reject discrepancies over 250 ms and reacquire after two consecutive outliers. Boundary equality allows eight binary64 epsilons scaled by the larger of one second and absolute target time. Alignment consumes one integration for a positive remainder up to 50 ms. Never infer an activation boundary from a chunk. Wait for a compatible anchor when a revision overlaps the required suffix.

Run each isolated loader twice per model, comparing replies and outbound bytes with capture disabled and enabled. The virtual peer uses 30 Hz and 90 units/s or 60 Hz and 120 units/s with acceleration 600 and braking 900 units/s². It consumes direction changes at tick boundaries and continues authoritative velocity. Revisions replace a distant wall every two seconds. This six-second deterministic control excludes five seconds of warm-up from quality statistics. The last second requires all 30 or 60 distinct opportunities, comparisons at matching instants and one second of active time. The adapter supplies the expected pre-correction and fixed-point authoritative positions. Error percentiles use nearest rank per run. Resource and correctness checks include warm-up. These probes have independent configurations and no random impairment. The UDP games apply real server movement and scripted navigation or an absent navigation handler. The UDP probe checks protocol behavior, separate from the controlled acceleration reference.

The Python collector binds the origin at the adapter, numbers both series before buffering and uses a global order for ties. CSV `fields` holds sorted bounded key/value observations. Missing fields mean unavailable. Times are seconds except fields with explicit units. SDK and supervisor costs include pipe scheduling. The supervisor verifies both CSV digests, counts, ordinals, summaries and the final completion record. Keep real UDP timings diagnostic. Threshold calibration, formal WAN qualification and statistical populations, release packages and K8 remain separate gates.
