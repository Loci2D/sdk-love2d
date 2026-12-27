"""Directed checks only. No acceptance population or release verdict."""
import hashlib
import math
import subprocess
import sys
import time
from collections import Counter
from contextlib import ExitStack
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE.parent/"slice2"))
from udp import TAG, decode, launch
from evidence import Capture, check, supervise


def configuration(runtime, ext, rate, clock):
    return dict(runtime=runtime, descriptor=ext, rate=rate, clock=clock,
                server=TAG, sdk=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT,
                                                        text=True).strip(),
                scenario="default" if rate == 30 else "acceleration", speed=90 if rate == 30 else 120,
                mask=3, warmup=5, seed=1705+rate, schedule="directed-v1",
                command=[Path(sys.argv[0]).name, *sys.argv[1:]])


class Actor:
    def __init__(self, stack, config, path, capture, port="virtual"):
        cmd = [config["runtime"], HERE/"actor.lua", path, str(config["rate"]), str(port),
               "on" if capture else "off", ROOT/"examples/slice5"]
        self.proc = launch(stack, cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.capture, self.rows = capture, 0
        self.trace = hashlib.sha256()

    def call(self, now, command):
        self.proc.stdin.write(f"{now} {command}\n")
        self.proc.stdin.flush()
        packets = []
        reply = None
        while True:
            line = self.proc.stdout.readline().strip()
            check(line)
            if line == "done":
                check(reply is not None)
                return reply, packets
            if line.startswith("reply"):
                _, rows, *reply = line.split()
                check(int(rows) == self.rows)
                self.trace.update(str(reply).encode())
            elif line.startswith("wire"):
                data = bytes.fromhex(line.split()[1])
                self.trace.update(data)
                packets.append(decode(data))
            else:
                self.capture.sdk(now, line)
                self.rows += 1


def evaluate(rows, config):
    expected, committed, eligible, measured = {}, set(), set(), set()
    errors, failures, exclusions = [], set(), Counter()
    peaks = Counter()
    active = 0
    for row in rows:
        d, kind, origin = row["data"], row["kind"], row["origin"]
        tick = int(d.get("tick", -1))
        if origin == "peer" and kind == "opportunity":
            check(tick not in expected)
            expected[tick] = d
        if origin != "sdk":
            continue
        if kind == "world" and tick:
            if tick in committed or tick not in expected:
                failures.add("commit")
            committed.add(tick)
            if tick > config["warmup"]*config["rate"]:
                eligible.add(tick)
            else:
                exclusions["warmup"] += 1
        if kind == "comparison":
            ref = expected[tick]
            e = math.hypot(float(d["before_x"])-float(d["x"]), float(d["before_y"])-float(d["y"]))
            if abs(e-float(d["error"])) > 1e-8 or abs(float(d["target"])-float(d["estimate"])) > 1e-9:
                failures.add("comparison")
            for key in ("x", "y", "before_x", "before_y"):
                if abs(float(d[key])-float(ref[key])) > 1e-7:
                    failures.add("physics")
            if tick in eligible:
                if tick in measured:
                    failures.add("duplicate")
                measured.add(tick)
                errors.append(e)
        if kind == "update":
            if float(row["seconds"]) > config["warmup"]:
                if d["active"] == "true":
                    active += float(d["dt"])
                else:
                    exclusions[d.get("cause", "unavailable")] += 1
            for key in ("peak_bytes", "peak_steps", "peak_pending", "work"):
                peaks[key] = max(peaks[key], int(d.get(key, 0)))
    rate = config["rate"]
    post = set(range(5*rate+1, 6*rate+1))
    if set(expected) != set(range(1, 6*rate+1)):
        verdict = "INVALID"
    else:
        if committed != set(expected) or eligible != measured or measured != post:
            failures.add("coverage")
        if abs(active-1) > 1e-8:
            failures.add("time")
        verdict = "FAIL" if failures else "PASS"
    errors.sort()
    percentiles = {f"p{p}": errors[math.ceil(p*len(errors)/100)-1] for p in (50, 95, 99, 100)} if errors else {}
    return dict(verdict=verdict, failures=sorted(failures), expected=len(post),
                committed=len(committed & post), eligible=len(eligible), measured=len(measured),
                active_seconds=active, expected_seconds=1, exclusions=dict(exclusions),
                peaks=dict(peaks), errors=percentiles)


def virtual(config, capture):
    rate = config["rate"]
    with ExitStack() as stack:
        actor = Actor(stack, config, "lib", capture)
        actor.call(0, "join")
        x = y = vx = vy = ack = 0
        for tick in range(1, rate*6+1):
            phase = (tick-1) % rate
            cmd = "move" if phase == 0 else "turn" if phase == rate//3 else "stop"
            changed = phase in (0, rate//3, 2*rate//3)
            now = tick/rate
            if changed:
                if capture:
                    capture.add("consumer", (tick-1)/rate, cmd, dict(tick=tick))
                _, packets = actor.call((tick-1)/rate, cmd)
                check(len(packets) == 1 and 1 in decode(packets[0][3]))
                ack = packets[0][1]
                if capture:
                    capture.add("network", (tick-1)/rate, "handoff", dict(sequence=ack))
            # The peer consumes each change once. Keepalives cannot add another step.
            before_x, before_y = x, y
            if changed:
                if rate == 30:
                    vx, vy = (3, 0) if cmd == "move" else (0, 3) if cmd == "turn" else (0, 0)
                else:
                    step = (900 if cmd == "stop" else 600)/rate**2
                    vx += max(-step, min(step, (2 if cmd == "move" else 0)-vx))
                    vy += max(-step, min(step, (2 if cmd == "turn" else 0)-vy))
            before_x += vx
            before_y += vy
            x, y, vx, vy = [math.floor(n*65536)/65536 for n in (before_x, before_y, vx, vy)]
            _, packets = actor.call(now, f"step {1/rate}")
            for pkt in packets:
                if 1 in decode(pkt[3]):
                    ack = pkt[1]
            version = 1+tick//(rate*2)
            if capture:
                capture.add("peer", now, "opportunity", dict(tick=tick, ack=ack, version=version,
                            x=x, y=y, before_x=before_x, before_y=before_y))
            actor.call(now, f"world {tick} {x} {y} {vx} {vy} {ack} {version}")
        return actor.trace.digest()


def recovery(rows, config):
    notices, revisions, stops = [], [], []
    loss = restored = confirmed = resamples = 0
    for row in rows:
        d, kind = row["data"], row["kind"]
        if kind == "notification":
            notices.append(d["code"])
            if d["code"] == "loss":
                check(d["operation"] == "auto_reconnect" and d["retrying"] == "true")
        elif kind == "revision":
            revisions.append(d["revision"])
        elif kind == "send" and d.get("input") == "stop":
            check(d["epoch"] == "10")
            stops.append(d["sequence"])
        elif kind == "retire":
            confirmed = d["ack"]
        elif row["origin"] == "consumer" and kind == "resample":
            loss, restored = int(d["lost"]), int(d["restored"])
            resamples += 1
    check(notices == ["loss", "reconnected"] and len(set(revisions)) == 2)
    check(len(stops) == 2 and confirmed == stops[1] and loss == restored == resamples == 1)
    return dict(verdict="PASS", notifications=notices, resamples=resamples, neutral=confirmed)


def incident(config, directory):
    capture = Capture(directory, config)
    with ExitStack() as stack:
        actor = Actor(stack, config, "lib", capture)
        actor.call(0, "join")
        actor.call(0, "move")
        for tick in range(1, 4):
            actor.call(0, f"world {tick} 0 0 0 0 900 1")
        reply, _ = actor.call(4.05, "restore")
        capture.add("consumer", 4.05, "resample", dict(lost=reply[-2], restored=reply[-1]))
        _, packets = actor.call(4.05, "stop")
        capture.add("network", 4.05, "drop", dict(sequence=packets[0][1]))
        _, packets = actor.call(4.085, "step 0.035")
        seq = packets[0][1]
        capture.add("network", 4.085, "handoff", dict(sequence=seq))
        actor.call(4.085, f"world 2 0 0 0 0 {seq} 0")
    capture.finish(recovery)
    check(supervise(directory, config, recovery) == "PASS")
    print("PASS SLC-03 SL-02 recovery observation and second neutral ACK")


if __name__ == "__main__":
    runtime, ext, dest = sys.argv[1:]
    incident(configuration(runtime, ext, 30, "virtual"), Path(dest)/f"recovery-{runtime}-{ext}")
    for hz in (30, 60):
        config = configuration(runtime, ext, hz, "virtual")
        directory = Path(dest)/f"{runtime}-{ext}-{hz}"
        start = time.perf_counter()
        baseline = virtual(config, None)
        config["uncaptured_seconds"] = time.perf_counter()-start
        capture = Capture(directory, config)
        check(virtual(config, capture) == baseline)
        result = capture.finish(evaluate)
        print(runtime, ext, hz, result["metrics"])
        check(supervise(directory, config, evaluate) == "PASS")
