# Slice 4 development checks

Run from the SDK root on Linux with Lua 5.1, LuaJIT, LuaSocket and the bundled native codec. Use the published v0.7.1 Linux x86_64 executable and a read-only Git repository containing commit `4f7a1c30a341370bb951cde688445832c834c2ae`.

```sh
gcc -O2 -shared -fPIC -Ilib/src/include lib/src/pb.c -o lib/pb.so
bash tests/slice4/run.sh
for runtime in lua5.1 luajit; do
    python3 -u tests/slice4/udp.py /path/to/loci2d-linux-x86_64 ../loci2d "$runtime"
done
```

The shell runner isolates one descriptor per directory and compares two virtual-clock traces per combination. The tests forbid host RNG calls. Heap samples go to stderr independently of logical payload charges. Prior suites explicitly pin their mask 0 controls. The private `_capabilities` override is for development probes. Public strict calls use mask 3 and legacy calls use mask 0.

| Plan coverage | Directed observations |
|---|---|
| K2, K5, D3.3, D3.5, SL-01, SL-05.6 | Confirmation, scope, two ticks, replay after eviction and expiry, 500 ms equality, 64 fragments, 72,192 bytes, MTU, conflicts, exact and omitted ACKs, idle ACKs with no player |
| R-01, RF-02, R-04 | Missing baseline, stalls, independent repair and synchronization, failed handoff, delayed cancellation, six successful sends, terminal ties and callback context |
| D3.6, PRC-03, PRCC-01 | Missing push and sparse requests, wrap, supersession, explicit clear, chunk-first and snapshot-first order, dependent prediction, same-epoch retention and fresh epoch reset |
| PR-05, ADR 0009 | Active set replacement, private cumulative merge, keyframe reset, authoritative transforms, callback visibility, hybrid ID order and isolated buffer reads |

Each assembly charges fragment payload bytes or whole obstacle datagrams respectively. The 256-datagram ceiling at 1,200 bytes already implies 300 KiB. A separate internal boundary test checks the projected byte budget exactly and one byte over. The history keeps at most one anchor per buffered world, charges 16 bytes per retained reference and counts each distinct resource once by the length of its encoded WorldState obstacle list in ID order. Metadata and the live map survive historical saturation. A pending assembly supplies no historical bytes. The last release drops the charge synchronously. The later capture contract must share the 256 KiB aggregate.

The UDP proxy checks the executable digest and uses the pinned default script in a temporary directory. It adds 48 walls and a 2,200-byte player property. Each mask exercises a fresh join, same-address resume and a server-visible port change. The proxy reads the wire independently. With bit 0 it loses the initial push, then withholds index zero. With bit 1 it drops one initial fragment, reverses and duplicates fragments, verifies a delta against an acknowledged tick and withholds worlds until an explicit keyframe request. Pongs continue. Disabled bits have negative controls. The private credentials never enter the trace.

These checks cover intermediate functionality. Movement replay, custom context capture and temporal compatibility across dependent prediction steps belong to Slice 5. Formal WAN populations and distribution acceptance belong to Slice 6.
