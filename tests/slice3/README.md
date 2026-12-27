# Slice 3 development contracts

Run from the SDK root with Lua 5.1, LuaJIT, LuaSocket, GCC, protoc and Python 3. Use the published Linux x86_64 server and a read-only checkout containing `4f7a1c30a341370bb951cde688445832c834c2ae`.

```sh
gcc -O2 -shared -fPIC -Ilib/src/include lib/src/pb.c -o lib/pb.so
lua5.1 -e 'package.preload.pb=function() error("no pb") end' test_sdk.lua
bash tests/slice1/run.sh
bash tests/slice2/run.sh
bash tests/slice3/run.sh
for runtime in lua5.1 luajit; do
    python3 tests/slice2/udp.py /path/to/loci2d-linux-x86_64 ../loci2d "$runtime"
    python3 -u tests/slice3/udp.py /path/to/loci2d-linux-x86_64 ../loci2d "$runtime"
done
```

The Slice 3 runner isolates one descriptor per directory. It runs the SDK suite with global RNG calls forbidden, then compares two independent virtual-clock runs per runtime and descriptor. The simulator also runs against a seeded host RNG control. Discrete traces must match exactly. Continuous collision and prediction checks allow an absolute error of 1e-9.

| Contract | Checks |
|---|---|
| D2, D3, RF-02, SL-04 | Socket ownership, chronological deadlines and ties, bounded retries, queue and receive ceilings, loss during updates and pauses, separate synchronization window |
| SL-01, R-01, PR-01, PRC-02 | Actual handoffs, scope, original receipt and processing, one-use Pong and rejection evidence, missing player, duplicate worlds and independent progress |
| R-02, R-03, R-04 | Exact sequence floor, tokenless and changed-token retries, scoped ID and name, purpose, expiration, failure context, reentry and exceptions |
| SL-02, SLC-02, PR-02/03/04/06 | Change-only consumer, neutral redundancy, blocked commands, interrupted prediction and deferred work, restoration in one update |
| SL-03, SLC-01/03 | Contradiction streak, proven progress, exclusive rebind, explicit priority, independent loss, strict ties, accumulated delivery and cancellation |

Use [Slice 2](../slice2/README.md) for K1–K7 identity, compatibility, redaction and scope controls, including its optional historical server builds. The additional [controlled cases](contract.lua) cover the mask 0 portions of the server synchronization matrix. Cases 1 and 3 distinguish control traffic, transport loss and synchronization failure. Cases 5–9 exercise full-state readiness, disappearance, tick guards, replacement and exhausted waits. Cases 2 and 4 only verify rejection of disabled fragments and deltas. Positive assembly, repair and snapshot ACK cases require Slice 4.

The [UDP probe](udp.py) checks the server digest and reads the pinned script with `git show`. It restarts a Lua process behind the same server-visible UDP port, checks the echoed Ping and a later world, observes the first consumed move above 8500, then releases an old move at 8600. It checks one new epoch and observes velocity and neutral input, forwarding only the first neutral packet in single-room and only the second in RoomManager to isolate its ACK. Separate single-room runs use server logs to distinguish grace and expiration, with and without an invite requirement. The actor clock advances by 4.1 seconds to trigger local loss independently of the server clock. Credentials stay in memory and private pipes.

These are intermediate checks. They do not establish a packaged K8 result, a WAN suite verdict or calibrated latency thresholds.
