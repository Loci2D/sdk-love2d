# Slice 1 development contract

Run on Linux with Lua 5.1, LuaJIT, LuaSocket, GCC, Bash, GNU coreutils, tar and protoc. The development CI job uses the same commands.

```sh
lua5.1 -e 'package.preload.pb=function() error("no pb") end' test_sdk.lua
gcc -O2 -shared -fPIC -Ilib/src/include lib/src/pb.c -o lib/pb.so
LUA_CPATH='./lib/?.so;;' lua5.1 test_sdk.lua
LUA_CPATH='./lib/?.so;;' luajit test_sdk.lua
bash tests/slice1/run.sh
```

The first pass permits the existing skips without native protobuf. The matrix requires native wire exchanges in all eight processes. Each process runs in a disposable copy inside the checkout or a separately extracted Linux distribution under `/tmp`. Its SDK has only one descriptor file. Negative tests replace that file in place and restore it before retrying. The runner verifies the pinned v0.7.1 text digest, recompiles the binary and compares bytes. It records runtime versions, module origins, native library mapping and hashes. The archive follows the Linux contents of the release layout. No release is published.

| Required configurations at both locations | Checks in `probe.lua` |
|---|---|
| `lua51-proto`, `lua51-pb`, `luajit-proto`, `luajit-pb` | All rows below, with native `pb` and zero advertised capabilities |
| SL-05.1–4, 8 | Real loader, field shape and oneofs, independent wire vectors, three decoder modes, both local policies, failure before dispatch, retry, host and active codec isolation |
| D4.1–3 and ADR 0009 | Exact unsigned boundaries, order, successor, overflow, keys, nested messages, callbacks, CSV, virtual clock and LÖVE source stub |
| K1, K7 | Omitted/explicit zero and positive identity bytes, old response bytes, modern local descriptors, stale SDK v0.6.9 schema as a negative fixture |
| K2, K4, K5, K6 | Snapshot and fragment fields, room and epoch shape, failed local replacement, exact tick and sequence comparisons, namesake key separation |

K3 launch and recovery callbacks, remote admission and profile selection, movement retirement, fragment assembly, simulated WAN scenarios and K8 are outside this slice. Profile labels here are controlled adapter inputs. The clock is available as `require("loci.clock").new(source)` in seconds for subsequent migrations. For Arena Block 3, remove numeric coercion of owner IDs and preserve the hybrid keys across persistence.
