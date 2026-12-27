"""Real v0.7.1. A loopback proxy sees the wire independently of Lua."""
import argparse
import hashlib
import select
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path

sys.dont_write_bytecode = True
from probe import Actor, ROOT, configuration
from udp import HOST, LINUX, TAG, decode, fields, launch, udp
from evidence import Capture, check, supervise


def varint(n):
    data = bytearray()
    while n >= 128:
        data.append(n % 128 + 128)
        n >>= 7
    data.append(n)
    return bytes(data)


def invalid_hold(p, pong):
    # Use a real matched echo but inject a hold well beyond local elapsed time.
    fields = b"".join(varint(k*8)+varint(pong.get(k, 0)) for k in (1, 2, 3))
    fields += varint(32)+varint(4294967295)
    return (b"\x08"+varint(p[1])+b"\x3a"+varint(len(fields))+fields+
            b"\x40"+varint(p[8])+b"\x48"+varint(p[9]))


def evaluate(rows, config):
    requests, replies, confirmed = {}, {}, set()
    latest = None
    invalid = 0
    reports = samples = rejects = dropped = moved = stopped = destinations = 0
    for row in rows:
        kind, origin, d = row["kind"], row["origin"], row["data"]
        seq = d.get("sequence")
        if origin == "network" and kind == "ping":
            requests[seq] = float(row["seconds"])
            if latest is not None:
                check(int(d["reported"]) == latest)
                reports += 1
        if origin == "peer" and kind == "pong":
            check(seq in requests)
            replies[seq] = int(d["hold"])
        if origin == "network" and kind == "invalid_hold":
            replies[seq] = 4294967295
        if origin == "sdk" and kind == "pong":
            hold = replies.pop(seq)
            elapsed = (float(d["receipt"])-requests.pop(seq))*1e6-hold
            check(hold == int(d["hold_us"]))
            if elapsed < 0:
                check("rtt_us" not in d)
                invalid += 1
            else:
                check(abs(elapsed-float(d["rtt_us"])) < 1)
                latest = int(elapsed+.5)
                samples += 1
        if origin == "network" and kind == "drop":
            dropped += 1
        if origin == "network" and kind == "destination":
            destinations += 1
        if origin == "sdk" and kind == "rejected":
            rejects += 1
        if origin == "peer" and kind == "world":
            confirmed.add(int(d["ack"]))
            if int(d["motion"]):
                moved += 1
            else:
                stopped += 1
    complete = invalid == 1 and samples >= 2 and reports and moved and stopped and len(confirmed) >= 5
    expected = 1 if config["navigation"] == "absent" else 2
    verdict = "INVALID" if not complete else "PASS" if rejects == expected and dropped == 1 and destinations == 4 else "FAIL"
    return dict(verdict=verdict, invalid=invalid, samples=samples, reports=reports, rejections=rejects,
                moving=moved, stationary=stopped, dropped=dropped, destinations=destinations)


def run(args, ext, rate, navigation):
    config = configuration(args.runtime, ext, rate, "monotonic")
    config.update(navigation=navigation, binary=LINUX, warmup=0)
    directory = args.output/f"udp-{args.runtime}-{ext}-{rate}-{navigation}"
    capture = Capture(directory, config)
    with ExitStack() as stack:
        work = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        front, upstream, reserve = (udp(stack) for _ in range(3))
        server = reserve.getsockname()
        reserve.close()
        upstream.connect(server)
        desc = "game_packets."+ext
        (work/desc).write_bytes((ROOT/"lib"/desc).read_bytes())
        script = subprocess.check_output(["git", "-C", args.server_repo, "show",
                                          TAG+":scripts/default_arena/main.lua"])
        script = script.replace(b"local SPEED = 5.0", b"local SPEED = 3" if rate == 30 else b"local SPEED = 2")
        if navigation == "enabled":
            script += b"""
function on_nav_intent(id,x,y)
    if x<0 then return false,"PRIVATE" end
    Loci.Commands.set_navigation_target(id,{x=x,y=y})
    Loci.Commands.set_move_speed(id,SPEED)
    return true
end
"""
        path = work/"main.lua"
        path.write_bytes(script)
        srv = launch(stack, [args.binary, "--script-path", path, "--no-record"], cwd=work,
                     env={"BIND_ADDR":f"{HOST}:{server[1]}", "TICK_RATE":str(rate)},
                     stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        actor = Actor(stack, config, work, capture, front.getsockname()[1])
        source = held = None
        last = time.monotonic()
        ready = rejected = ack = motion = 0
        moves, pings = [], []
        action = None
        corrupted = False

        def pump(command="step"):
            nonlocal source, last, held, ready, rejected, ack, motion, action, corrupted
            now = time.monotonic()
            check(srv.poll() is None)
            if command == "step":
                command = f"step {now-last}"
                last = now
            else:
                capture.add("consumer", now, command, {})
            reply, _ = actor.call(now, command)
            ready, rejected, _, _, _, _, ack, _, _ = map(float, reply)
            while select.select([front], [], [], 0)[0]:
                raw, source = front.recvfrom(65536)
                p = decode(raw)
                intent, seq = decode(p[3]), p[1]
                if 4 in intent:
                    capture.add("network", now, "ping", dict(sequence=seq, reported=decode(intent[4]).get(1, 0)))
                    pings.append(seq)
                if 1 in intent or 2 in intent:
                    kind = "destination" if 2 in intent else "direction"
                    moves.append(seq)
                    capture.add("network", now, kind, dict(sequence=seq))
                    if action == "drop":
                        capture.add("network", now, "drop", dict(sequence=seq))
                    elif action == "hold":
                        held = raw
                    else:
                        upstream.send(raw)
                        if held:
                            upstream.send(held)
                            capture.add("network", now, "reorder", dict(sequence=decode(held)[1]))
                            held = None
                    action = None
                else:
                    upstream.send(raw)
            while select.select([upstream], [], [], .001)[0]:
                raw = upstream.recv(65536)
                p = decode(raw)
                if 7 in p:
                    pong = decode(p[7])
                    capture.add("peer", now, "pong", dict(sequence=pong[1], hold=pong.get(4, 0)))
                    if not corrupted:
                        corrupted = True
                        capture.add("network", now, "invalid_hold", dict(sequence=pong[1]))
                        front.sendto(invalid_hold(p, pong), source)
                    front.sendto(raw, source)  # duplicate must not produce another sample
                if 2 in p:
                    for key, value in fields(p[2]):
                        if key == 3:
                            ent = decode(value)
                            if ent[1] == 1 and 4 in ent:
                                v = decode(ent[4])
                                motion = int(bool(v.get(1) or v.get(2)))
                    capture.add("peer", now, "world", dict(tick=p.get(1, 0), ack=p.get(4, 0), motion=motion))
                front.sendto(raw, source)

        def until(predicate):
            deadline = time.monotonic()+3
            while not predicate():
                check(time.monotonic() < deadline)
                pump()

        def send(command, disposition=None):
            nonlocal action
            action = disposition
            count = len(moves)
            pump(command)
            check(len(moves) == count+1)
            return moves[-1]

        pump("join")
        until(lambda: ready)
        pump("ping")
        seq = send("move")
        until(lambda: ack == seq and motion)
        send("dest", "drop")
        for _ in range(15):
            pump()
        check(ack == seq and motion)
        send("turn", "hold")
        seq = send("dest")
        until(lambda: ack == seq)
        send("dest", "hold")
        seq = send("move")
        until(lambda: ack == seq and motion)
        seq = send("deny")
        until(lambda: ack == seq and (navigation == "absent" or rejected == 1))
        seq = send("refuse")
        until(lambda: ack == seq and rejected == (1 if navigation == "absent" else 2))
        send("stop")
        until(lambda: ack == moves[-1] and not motion)
        pump("ping")
        until(lambda: len(pings) >= 4)
        for _ in range(30):
            pump()
    result = capture.finish(evaluate)
    print(directory.name, result["metrics"])
    check(supervise(directory, config, evaluate) == "PASS")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("server_repo", type=Path)
    parser.add_argument("runtime", choices=["lua5.1", "luajit"])
    parser.add_argument("--output", type=Path, default=Path(tempfile.mkdtemp()))
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    check(hashlib.sha256(args.binary.read_bytes()).hexdigest() == LINUX)
    print("Directed R-05 UDP artifacts", args.output)
    for ext in ("proto", "pb"):
        for rate in (30, 60):
            for navigation in ("enabled", "absent"):
                run(args, ext, rate, navigation)
