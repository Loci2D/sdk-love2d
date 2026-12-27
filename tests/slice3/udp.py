"""Loopback restart and lifecycle probes. No SDK decoder in the proxy."""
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


class Probe:
    def __init__(self, args, stack, ext, grace, managed, protected):
        self.stack, self.args = stack, args
        self.work = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        self.front, self.upstream = udp(stack), udp(stack)
        reserve = udp(stack)
        self.server = reserve.getsockname()
        reserve.close()
        self.upstream.connect(self.server)
        self.offset = 0
        self.log = stack.enter_context(tempfile.TemporaryFile())
        script = self.work / "main.lua"
        script.write_bytes(subprocess.check_output(["git", "-C", args.server_repo, "show",
                                                    TAG + ":scripts/default_arena/main.lua"]))
        desc = "game_packets." + ext
        (self.work / desc).write_bytes((ROOT / "lib" / desc).read_bytes())
        cmd = [args.binary, "--script-path", script, "--log-level", "info"]
        if protected:
            cmd += ["--access-token", "fixture-invite"]
        if managed:
            cmd += ["--multi-room", "--no-record"]
        env = {"BIND_ADDR": f"{HOST}:{self.server[1]}", "CLIENT_TIMEOUT_SECS": "1" if grace else "30",
               "SESSION_GRACE_PERIOD_SECS": str(grace or 30)}
        self.srv = launch(stack, cmd, cwd=self.work, env=env, stdin=subprocess.PIPE,
                          stdout=self.log, stderr=subprocess.STDOUT)
        self.joins, self.pings, self.moves, self.scopes = [], {}, [], {}
        self.sources = {}
        self.held = self.reference = self.ack = self.scope = self.token = None
        self.blackout = False
        self.neutral_attempts = None
        self.managed = managed
        self.motion = []
        self.restart()

    def restart(self):
        self.proc = launch(self.stack, [self.args.runtime, "tests/slice3/actor.lua",
                           str(self.front.getsockname()[1]), str(self.work)], cwd=ROOT,
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.source = None
        self.pings.clear()
        self.reference = self.qualifying = None

    def step(self, command="poll"):
        t = time.monotonic() + self.offset
        credential = self.token if command == "resume" else b""
        self.proc.stdin.write(f"{t} {command} ".encode() + credential + b"\n")
        self.proc.stdin.flush()
        if command == "exit":
            assert self.proc.wait(timeout=2) == 0
            return
        assert select.select([self.proc.stdout], [], [], 2)[0]
        values = self.proc.stdout.readline().split()
        self.me, self.restored, self.lost, self.changes = map(int, values[:4])
        self.failure = values[4]

    def uplink(self, data, source):
        if self.source is None:
            self.source = source
            self.sources[self.upstream] = source
        if source not in self.sources.values():
            assert len(self.sources) == 1
            route = udp(self.stack)
            route.connect(self.server)
            self.sources[route] = source
        route = next(sock for sock, addr in self.sources.items() if addr == source)
        p = decode(data)
        intent = decode(p[3])
        scope = p.get(4, 0), p.get(5, 0)
        assert not p.get(6) and not p.get(7) and 7 not in intent
        if 5 in intent:
            join = decode(intent[5])
            assert not join.get(4) and not scope[1]
            if self.token:
                assert join[3] == self.token
            self.joins.append((route, p[1]))
        else:
            assert scope == self.scopes[route] and 6 not in intent
            if 4 in intent:
                self.pings[route, p[1]] = p.get(2, 0)
            if 1 in intent:
                self.moves.append((scope, p[1]))
                if self.neutral_attempts is not None:
                    direction = decode(decode(intent[1])[1])
                    assert not direction.get(1) and not direction.get(2)
                    self.neutral_attempts += 1
                    assert self.neutral_attempts <= 3 and scope == self.scope
                    # Forward exactly the selected stop. Two arrivals in one
                    # server tick would expose only the higher ACK.
                    if self.neutral_attempts != (2 if self.managed else 1):
                        return
                if p[1] == 8600:
                    self.held = data
                    return
        if not self.blackout:
            route.send(data)

    def downlink(self, route, data):
        if self.blackout:
            return
        p = decode(data)
        scope = p.get(8, 0), p.get(9, 0)
        assert 5 not in p and 6 not in p
        if 3 in p:
            r = decode(p[3])
            assert r[1] == p[1] and scope == (r.get(4, 0), r.get(5, 0))
            if r[2] in (b"joined", b"resumed"):
                assert self.joins[-1] == (route, p[1]) and min(scope) > 0 and r[6]
                self.scope = self.scopes[route] = scope
                self.status, self.token, self.identity = r[2], r[3], r[6]
            else:
                assert r[2].startswith(b"rejected:") and scope == (0, 0)
        if 7 in p:
            pong = decode(p[7])
            assert scope == self.scopes[route] and p[1] == pong[1]
            assert self.pings.pop((route, p[1])) == pong.get(2, 0)
            if self.reference is None:
                self.reference = pong.get(3, 0)
        if 2 in p and scope == self.scope:
            self.ack = p.get(4, 0)
            for key, raw in fields(p[2]):
                if key == 3:
                    entity = decode(raw)
                    if entity[1] == self.identity:
                        self.motion.append((scope, self.ack, decode(entity.get(4, b"")).get(1, 0)))
            if self.reference is not None and p.get(1, 0) > self.reference:
                self.qualifying = p[1]
        self.front.sendto(data, self.sources[route])

    def until(self, done, timeout=4):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            assert self.srv.poll() is None
            for sock in select.select([self.front, *self.sources], [], [], .005)[0]:
                if sock is self.front:
                    self.uplink(*sock.recvfrom(65536))
                else:
                    self.downlink(sock, sock.recv(65536))
            self.step()
            if done():
                return
            assert self.failure == b"-", self.failure
        raise AssertionError(f"UDP timeout, scope={self.scope} ack={self.ack} moves={self.moves[-4:]}")

    def observed(self, marker):
        # Read without changing the server's file offset. Never print log contents.
        import os
        return marker in os.pread(self.log.fileno(), 1 << 20, 0)


def restart_case(p):
    p.step("join")
    p.until(lambda: p.me)
    old, token, avatar = p.scope, p.token, p.me
    p.step("seed")
    p.until(lambda: p.ack == 8500)
    p.step("hold")
    p.until(lambda: p.held)
    p.step("exit")
    p.restart()
    p.step("resume")
    p.until(lambda: p.me)
    assert p.reference is not None and p.qualifying > p.reference
    assert p.me == avatar and p.restored == p.changes == 1 and p.scope == old and p.token == token
    p.step("move")
    p.until(lambda: p.ack == p.moves[-1][1] and 8500 < p.ack < 8600)
    first = p.ack
    p.upstream.send(p.held)
    p.until(lambda: p.ack == 8600)
    p.until(lambda: p.scope != old and p.me == avatar and p.changes == 2)
    assert p.restored == 1 and not p.lost and p.token == token and p.status == b"resumed"
    assert p.scope[0] == old[0] and p.scope[1] != old[1] and not p.ack
    assert len([r for r, _ in p.joins if r != p.upstream]) == 1
    assert any(v for scope, ack, v in p.motion if scope == old and ack == 8600)
    moving = bool(p.motion[-1][2])
    before = len(p.moves)
    p.neutral_attempts = 0
    p.step("stop")
    expected = before + (2 if p.managed else 1)
    p.until(lambda: len(p.moves) >= expected and p.ack == p.moves[expected-1][1])
    assert p.motion[-1] == (p.scope, p.moves[expected-1][1], 0)
    print(f"PASS restart floor=8500 first={first} delayed=8600 epoch={old[1]}->{p.scope[1]} neutral={p.ack} "
          f"moving_after_transfer={moving} first_stop_lost={p.managed}")


def recovery_case(p, grace, protected):
    p.step("join")
    p.until(lambda: p.me)
    old, token, avatar = p.scope, p.token, p.me
    p.blackout = True
    if grace:
        p.until(lambda: p.observed(b"entered "))
        if grace == 1:
            p.until(lambda: p.observed(b"Grace period expired"))
    p.blackout = False
    p.offset += 4.1  # local application pause on the injected monotonic clock
    p.until(lambda: p.restored or p.failure != b"-")
    assert p.lost == 1
    if grace == 1 and protected:
        assert not p.me and not p.restored and p.failure == b"join_rejected"
    else:
        assert p.me and p.restored == 1 and p.changes == 2
        if grace == 1:
            assert p.token != token and p.status == b"joined"
        else:
            assert p.token == token and p.me == avatar and p.status == b"resumed"
            assert (p.scope == old) == (not grace)
    print(f"PASS auto grace={grace} protected={protected} restored={p.restored} failure={p.failure.decode()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("server_repo", type=Path)
    parser.add_argument("runtime", choices=["lua5.1", "luajit"])
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    assert hashlib.sha256(args.binary.read_bytes()).hexdigest() == LINUX
    for ext in ("proto", "pb"):
        print(f"UDP {args.runtime} {ext} mask=0")
        for managed in (False, True):
            with ExitStack() as stack:
                restart_case(Probe(args, stack, ext, 0, managed, True))
        for grace, protected in ((0, True), (30, True), (1, False), (1, True)):
            with ExitStack() as stack:
                recovery_case(Probe(args, stack, ext, grace, False, protected), grace, protected)
