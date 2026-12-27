# Slice 2 development checks

Run from the SDK root on Linux with Lua 5.1, LuaJIT, LuaSocket, protoc and the native SDK codec. CI runs the migrated SDK suite and Slice 1 before this contract. Each Slice 2 process sees only one modern descriptor. The old peer fixtures use protoc with the verified tag bytes for v0.6.5-rev.9 and v0.7.0. All SDK admissions require the modern descriptor.

```sh
gcc -O2 -shared -fPIC -Ilib/src/include lib/src/pb.c -o lib/pb.so
lua5.1 -e 'package.preload.pb=function() error("no pb") end' test_sdk.lua
LUA_CPATH='./lib/?.so;;' lua5.1 test_sdk.lua
LUA_CPATH='./lib/?.so;;' luajit test_sdk.lua
bash tests/slice1/run.sh
bash tests/slice2/run.sh
```

| Applicable checks | Evidence |
|---|---|
| K1, K7 · D1, R-03, SL-05 | Omitted or zero ID, two historical wire shapes, strict and legacy policy, exact names, NPCs, ambiguity, lossless IDs, local schema failure and retry |
| K2, K3 · D2, R-02 | Confirmation before full state, player disappearance, gated uncertain resume, callback properties, duplication, exceptions and reentry |
| K4, K5 · D2, R-04 | Peer, latest actual send, category, scope, malformed ACKs, stale traffic, tick zero, borrowed socket, supersession, rejection, explicit timeout, promotion and cleanup |
| K6 · D1, WAN-02 | Separate credentials, sanitized errors and CSV, no inference from order or ACK, handoff failure, deferred delivery and cancellation |

## Directed UDP integration

Supply the published Linux x86_64 v0.7.1 binary and a read-only server repository containing commit `4f7a1c30a341370bb951cde688445832c834c2ae`. Python 3 uses only the standard library. The runner checks the binary SHA-256 and reads the map via `git show`. In a temporary copy it separates spawn points so collider overlaps cannot move the controls. It runs both single-room and RoomManager with both descriptor formats and a synthetic invite.

```sh
python3 tests/slice2/udp.py /path/to/loci2d-linux-x86_64 ../loci2d lua5.1
python3 tests/slice2/udp.py /path/to/loci2d-linux-x86_64 ../loci2d luajit
```

Three independent SDK processes use a monotonic clock supplied by the parent. The development simulator stays disabled. The proxy independently reads protobuf field numbers on loopback, checks mask 0 on every join and verifies scoped traffic, full states, movement ACK and independent movement of the second namesake. A same-address resume precedes a server-visible port change with a lost confirmation. An already accepted move remains on its original route and is released after rebind. The proxy distinguishes server scope from the last confirmation delivered to the SDK. Invalid invites and full rooms exercise rejection while A continues. RoomManager also checks silence for an unknown room. After the control disconnects, independent replacement checks retirement of the previous binding.

These are directed checks for an intermediate build. Pong correlation and sequence initialization after restart, complete liveness and recovery, enabled capabilities, fragmented and delta state, movement reconciliation, WAN qualification and packaged K8 remain later gates. The legacy unscoped profile cannot disambiguate address reuse without a wire epoch.

To include live K7 historical peers, build the two pinned tags outside the server checkout. The old binaries run with their own default scripts.

```sh
d=$(mktemp -d)
for tag in v0.6.5-rev.9 v0.7.0; do
    mkdir "$d/$tag"
    git -C ../loci2d archive "$tag" | tar -xC "$d/$tag"
    cargo build --locked --offline --manifest-path "$d/$tag/Cargo.toml" --target-dir "$d/target" --bin loci2d -j 4
    cp "$d/target/debug/loci2d" "$d/$tag/loci2d"
done
python3 tests/slice2/udp.py /path/to/loci2d-linux-x86_64 ../loci2d lua5.1 --historical "$d"
python3 tests/slice2/udp.py /path/to/loci2d-linux-x86_64 ../loci2d luajit --historical "$d"
```
