"""Directed v0.7.1 loopback checks. Read protobuf fields independently."""
import argparse
from contextlib import ExitStack
import hashlib
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "slice2"))
from udp import HOST, LINUX, ROOT, TAG, decode, fields, launch, udp


def run(args, ext, mask):
    versioned, delta = mask & 1, mask & 2
    with ExitStack() as stack:
        work = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        front, route, reserve = (udp(stack) for _ in range(3))
        server = reserve.getsockname()
        reserve.close()
        route.connect(server)
        script = subprocess.check_output(["git", "-C", args.server_repo, "show",
                                          TAG + ":scripts/default_arena/main.lua"])
        path = work / "main.lua"
        path.write_bytes(script + b"""
function on_init()
    for i=1,48 do
        Loci.Commands.spawn_static_obstacle({blueprint="wall", position={x=100+i*5,y=50},
            width=2, height=2, properties={material="stone"}})
    end
end
local join = on_player_join
function on_player_join(id)
    join(id)
    Loci.Commands.set_property(id, "payload", string.rep("x", 2200))
end
""")
        desc = "game_packets." + ext
        (work / desc).write_bytes((ROOT / "lib" / desc).read_bytes())
        srv = launch(stack, [args.binary, "--script-path", path, "--no-record"],
                     cwd=work, env={"BIND_ADDR": f"{HOST}:{server[1]}"}, stdin=subprocess.PIPE,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        actor = launch(stack, [args.runtime, "tests/slice4/actor.lua", str(front.getsockname()[1]),
                              str(work), str(mask)], cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        scope = source = identity = None
        pieces, sent_ticks, pings = {}, set(), set()
        chunks = requests = repairs = admissions = pongs = 0
        full = compressed = stalled = recovered = resumed = False
        dropped = rebound = False
        cmd = "join"
        deadline = time.monotonic() + 7
        while time.monotonic() < deadline:
            assert srv.poll() is None
            actor.stdin.write(f"{time.monotonic()} {cmd}\n".encode())
            actor.stdin.flush()
            assert select.select([actor.stdout], [], [], 2)[0]
            me, applied, obstacles, restores = map(int, actor.stdout.readline().split())
            assert not me or me == identity
            assert applied == -1 or applied in sent_ticks, (applied, admissions, sent_ticks)
            cmd = "poll"
            if me and full and obstacles == 48 and pongs and (not delta or compressed):
                if delta and not stalled:
                    stalled = True
                elif not delta or recovered:
                    if not resumed:
                        cmd, resumed = "resume", True
                    elif restores == 1 and not rebound:
                        assert admissions == 2
                        # Keep the SDK socket and change the server-visible port.
                        route = udp(stack)
                        route.connect(server)
                        cmd, rebound = "resume", True
                    elif restores == 2:
                        assert admissions == 3 and (not versioned or requests == 2)
                        assert not delta or (dropped and repairs == 1)
                        print(f"PASS {args.runtime} {ext} mask={mask} joins={admissions} "
                              f"delta={compressed} keyframes={repairs} obstacle_requests={requests}")
                        return
            for sock in select.select([front, route], [], [], .005)[0]:
                if sock is front:
                    data, source = front.recvfrom(65536)
                    p = decode(data)
                    intent = decode(p[3])
                    if 5 in intent:
                        assert decode(intent[5]).get(4, 0) == mask
                        assert not p.get(6) and not p.get(7)
                    else:
                        assert scope == (p[4], p[5])
                        if p.get(6):
                            assert delta and p[6] in sent_ticks and p[6] <= applied
                        if p.get(7):
                            assert delta and stalled and not resumed and not repairs
                            repairs += 1
                        if 4 in intent:
                            pings.add(p[1])
                        if 7 in intent:
                            assert versioned and len(data) <= 1200
                            req = decode(intent[7])
                            assert req[1] == 48
                            # First recover the lost push, then only index 0.
                            assert req.get(2, b"") == (b"" if not requests else b"\0")
                            requests += 1
                    route.send(data)
                    continue

                data = route.recv(65536)
                p = decode(data)
                if 3 in p:
                    r = decode(p[3])
                    assert r[2] == (b"joined" if not admissions else b"resumed")
                    if identity:
                        assert identity == r[6] and scope[0] == p[8]
                        assert (scope[1] != p[9]) == rebound
                    scope, identity = (p[8], p[9]), r[6]
                    admissions += 1
                    pieces.clear()
                if not scope:
                    continue
                assert scope == (p[8], p[9])
                if 7 in p:
                    assert p[1] in pings
                    pings.remove(p[1])
                    pongs += 1
                if 5 in p:
                    assert versioned and len(data) <= 1200 and not p.get(4)
                    chunk = decode(p[5])
                    assert chunk[1] == 48 and chunk[3] > 1
                    chunks += 1
                    if admissions == 1 and (not requests or (requests == 1 and not chunk.get(2))):
                        continue
                outgoing = [data]
                if 6 in p or 2 in p:
                    tick = p.get(1, 0)
                    if stalled and not repairs:
                        continue
                    if 6 in p:
                        assert delta and len(data) <= 1200
                        f = decode(p[6])
                        assert f.get(1, 0) == tick
                        parts = pieces.setdefault(tick, {})
                        parts[f.get(2, 0)] = (data, f[4])
                        if len(parts) < f[3]:
                            continue
                        pieces.pop(tick)
                        raw = b"".join(parts[i][1] for i in range(f[3]))
                        outgoing = [parts[i][0] for i in reversed(range(f[3]))]
                        outgoing.insert(0, outgoing[0])
                        if not dropped:
                            dropped = True
                            for part in outgoing[:-1]:
                                front.sendto(part, source)
                            continue
                    else:
                        raw = p[2]
                    world = decode(raw)
                    assert world.get(1, 0) == tick and world[9] == 48
                    assert sum(k == 8 for k, _ in fields(raw)) == (0 if versioned else 48)
                    if world.get(10):
                        assert delta and world[11] in sent_ticks and world[11] < tick
                        compressed = True
                    else:
                        full = True
                        if repairs:
                            recovered = True
                    sent_ticks.add(tick)
                for packet in outgoing:
                    front.sendto(packet, source)
        raise AssertionError((mask, admissions, chunks, requests, full, compressed, stalled, repairs, recovered))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("server_repo", type=Path)
    parser.add_argument("runtime", choices=["lua5.1", "luajit"])
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    assert hashlib.sha256(args.binary.read_bytes()).hexdigest() == LINUX
    for ext in ("proto", "pb"):
        for mask in (0, 1, 2, 3):
            run(args, ext, mask)
