"""Directed WAN-02 UDP checks. No SDK codec, server checkout writes or packet dumps."""
import argparse
from contextlib import ExitStack
import hashlib
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
HOST = "127.0.0.1"
TAG = "4f7a1c30a341370bb951cde688445832c834c2ae"
LINUX = "4a6903ccc33df56391f1f0ada42dbe147cbc5fffe00e2f24f130831a458ee3ed"


def fields(data):
    """Read only varints and length-delimited fields of these frozen wire shapes."""
    pos = 0

    def varint():
        nonlocal pos
        value = 0
        for shift in range(0, 70, 7):
            byte = data[pos]
            pos += 1
            value |= (byte & 127) << shift
            if byte < 128:
                return value
        raise ValueError("invalid varint")

    while pos < len(data):
        key = varint()
        if key & 7 == 2:
            size = varint()
            value = data[pos:pos + size]
            assert len(value) == size
            pos += size
        else:
            assert key & 7 == 0
            value = varint()
        yield key >> 3, value


def decode(data):
    return dict(fields(data))


def udp(stack):
    sock = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
    sock.bind((HOST, 0))
    return sock


def launch(stack, command, **kwargs):
    proc = stack.enter_context(subprocess.Popen(command, **kwargs))
    stack.callback(proc.kill)
    return proc


class Route:
    def __init__(self, actor, source):
        self.actor, self.source = actor, source
        self.confirmed = self.scope = self.identity = self.token = None
        self.sent = self.dropped = self.worlds = 0
        self.pending = self.move = self.ack = self.pings = 0
        self.positions = {}
        self.joins = []
        self.change_port()

    def change_port(self):
        self.upstream = udp(self.actor.stack)
        self.upstream.connect(self.actor.server)
        self.actor.routes[self.upstream] = self

    def uplink(self, data):
        # Receipt on the front socket proves one actual SDK transmission.
        self.sent += 1
        p = decode(data)
        intent = decode(p[3])
        scope = p.get(4, 0), p.get(5, 0)
        assert not p.get(6) and not p.get(7) and 7 not in intent
        if 5 in intent:
            join = decode(intent[5])
            assert join.get(4, 0) == 0 and join[2] == 1 and scope[1] == 0
            if self.scope:
                assert scope[0] == self.scope[0] and join[3] == self.token and not join.get(5)
            else:
                assert not join.get(3) and join[5] in (b"fixture-invite", b"invalid")
            self.pending = p[1]
            self.joins.append((p[1], self.upstream.getsockname()[1]))
        else:
            assert scope == self.confirmed
            if 1 in intent:
                self.move = p[1]
                if self.actor.hold:
                    self.actor.hold = False
                    self.actor.flight = (self.upstream, data, self.sent, time.monotonic())
                    return
            if 4 in intent:
                self.pings += 1
            if 6 in intent:
                self.actor.cleanups += 1
        self.upstream.send(data)

    def downlink(self, data):
        p = decode(data)
        scope = p.get(8, 0), p.get(9, 0)
        assert 5 not in p and 6 not in p
        if 3 in p:
            r = decode(p[3])
            assert (r.get(4, 0), r.get(5, 0)) == scope and p[1] == r[1]
            if r[2] in (b"joined", b"resumed"):
                assert p[1] == self.pending and min(scope) > 0 and r[6] > 0 and r[3]
                if self.scope:
                    assert self.identity == r[6] and self.token == r[3] and r[2] == b"resumed"
                self.scope, self.identity, self.token = scope, r[6], r[3]
                print(f"{r[2].decode()} attempt={len(self.joins)} seq={p[1]} mask=0 "
                      f"src={self.joins[-1][1]} room={scope[0]} epoch={scope[1]} id={r[6]}")
                if self.actor.drop:
                    self.actor.drop = False
                    self.dropped += 1
                    return
                self.confirmed = scope
            elif scope == (0, 0):
                assert r[2].startswith(b"rejected:") and not r.get(3) and not r.get(6)
                assert p[1] == self.pending
        if 2 in p:
            world = list(fields(p[2]))
            assert not dict(world).get(10) and p.get(1, 0) == dict(world).get(1, 0)
            if scope == self.scope:
                self.worlds += 1
                self.ack = p.get(4, 0)
                self.positions = {e[1]: decode(e[3]).get(1, 0)
                                  for k, v in world if k == 3 for e in [decode(v)]}
        self.actor.front.sendto(data, self.source)


class Actor:
    def __init__(self, stack, server, runtime, name, descriptor):
        self.stack, self.server = stack, server
        self.front = udp(stack)
        self.sources, self.routes = {}, {}
        self.hold = self.drop = False
        self.flight = None
        self.cleanups = 0
        self.proc = launch(stack, [runtime, "tests/slice2/actor.lua",
                           str(self.front.getsockname()[1]), name, str(descriptor)],
                           cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def step(self, cmd="poll"):
        self.proc.stdin.write(f"{time.monotonic()} {cmd}\n")
        self.proc.stdin.flush()
        if cmd == "quit":
            assert self.proc.wait(timeout=2) == 0
            return
        assert select.select([self.proc.stdout], [], [], 2)[0], "actor timeout"
        values = self.proc.stdout.readline().split()
        self.me, self.room, self.restored, self.rejected = map(int, values[:4])
        self.failed = values[4]

    def pump(self):
        for sock in select.select([self.front, *self.routes], [], [], 0)[0]:
            if sock is self.front:
                data, addr = sock.recvfrom(65536)
                if addr not in self.sources:
                    self.sources[addr] = Route(self, addr)
                self.sources[addr].uplink(data)
            else:
                self.routes[sock].downlink(sock.recv(65536))


def run(args, managed, ext):
    with ExitStack() as stack:
        work = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        script = work / "main.lua"
        script.write_bytes(subprocess.check_output(["git", "-C", args.server_repo, "show",
                           TAG + ":scripts/default_arena/main.lua"]))
        # The stock map spawns overlapping colliders. Separate the three
        # avatars in the temporary map so collision response cannot move a control.
        script.write_text(script.read_text().replace("function on_player_join(entity_id)",
                          "function on_player_join(entity_id)\n"
                          "    Loci.Commands.set_position(entity_id, {x=0, y=entity_id*25})"))
        descriptor = work / ("game_packets." + ext)
        descriptor.write_bytes((ROOT / "lib" / descriptor.name).read_bytes())
        reserve = udp(stack)
        server = reserve.getsockname()
        reserve.close()
        command = [args.binary, "--script-path", script, "--access-token", "fixture-invite",
                   "--log-level", "off", "--max-players", "3"]
        if managed:
            command += ["--multi-room", "--no-record"]
        srv = launch(stack, command, cwd=work, env={"BIND_ADDR": f"{HOST}:{server[1]}"},
                     stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print(f"UDP {args.runtime} {ext} managed={managed}")
        actors = [Actor(stack, server, args.runtime, name, work) for name in ("Twin", "Twin", "Control")]
        first, second, control = actors

        def until(check, timeout=3):
            end = time.monotonic() + timeout
            while time.monotonic() < end:
                assert srv.poll() is None, "server exited"
                for actor in actors:
                    actor.pump()
                    actor.step()
                if check():
                    return
                time.sleep(.003)
            raise AssertionError("UDP condition not reached")

        for actor in actors:
            actor.step("join")
            until(lambda: actor.me)
            route = next(iter(actor.sources.values()))
            assert (actor.room, actor.me) == (route.scope[0], route.identity)
            assert route.worlds and not actor.restored and len(route.joins) == 1
        assert len({a.me for a in actors}) == 3
        r = next(iter(second.sources.values()))
        until(lambda: len(r.positions) == 3)
        before = r.positions
        second.step("move")
        until(lambda: r.ack and r.ack == r.move and r.positions[second.me] != before[second.me])
        assert all(r.positions[a.me] == before[a.me] for a in (first, control))
        second.step("stop")
        second.step("action")
        until(lambda: second.rejected == 1 and r.pings)
        old = r.scope
        second.step("resume")
        until(lambda: second.restored == 1)
        assert r.scope == old and r.joins[0][1] == r.joins[1][1]
        assert second.me == r.identity and not second.cleanups

        # Delay an already accepted move on the original route. Change only
        # the server-visible port. Lose the first success and retry there.
        second.hold = True
        second.step("move")
        until(lambda: second.flight)
        r.change_port()
        second.drop = True
        second.step("resume")
        until(lambda: second.restored == 2)
        assert r.scope[1] != old[1] and r.scope[0] == old[0] and second.me == r.identity
        assert r.dropped == 1 and len(r.joins) == 4 and not second.cleanups
        assert r.joins[1][1] != r.joins[2][1] == r.joins[3][1] and r.joins[2][0] != r.joins[3][0]
        original, flight, ordinal, sent_at = second.flight
        assert original is not r.upstream and ordinal < r.sent and sent_at < time.monotonic()
        original.send(flight)
        worlds = r.worlds
        until(lambda: r.worlds >= worlds + 3)
        assert not r.ack and second.restored == 2
        second.step("wrong")
        until(lambda: second.failed == "join_rejected")
        assert second.me == r.identity and not second.cleanups
        second.step("replace")
        until(lambda: second.failed == "join_rejected")  # room still full
        assert second.me == r.identity and not second.cleanups
        if managed:
            second.step("unknown")
            until(lambda: second.failed == "join_timeout", timeout=5)
            assert second.me == r.identity and not second.cleanups
        control.step("quit")
        while select.select([control.front], [], [], .02)[0]:
            control.pump()
        actors.remove(control)
        until(lambda: control.me not in r.positions)
        second.step("replace")
        until(lambda: second.me and second.me != r.identity and second.cleanups == 1)
        assert second.restored == 2 and second.failed == "-"
        for actor in actors:
            actor.step("quit")
            # A heartbeat may already be ahead of the final disconnect.
            while select.select([actor.front], [], [], .02)[0]:
                actor.pump()
        assert [a.cleanups for a in (first, second, control)] == [1, 2, 1]
        print("PASS namesakes, movement, ACK, rejection, resume, lost rebind, old route, invite, full room, replacement")


def historical(args, tag, ext):
    """Optional K7 check against a local build of each historical server."""
    with ExitStack() as stack:
        work = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        descriptor = work / ("game_packets." + ext)
        descriptor.write_bytes((ROOT / "lib" / descriptor.name).read_bytes())
        reserve = udp(stack)
        server = reserve.getsockname()
        reserve.close()
        build = (args.historical / tag).resolve()
        srv = launch(stack, [build / "loci2d", "--script-path", build / "scripts/default_arena/main.lua"],
                     cwd=work, env={"BIND_ADDR": f"{HOST}:{server[1]}"}, stdin=subprocess.PIPE,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for mode in ("strict", "legacy"):
            actor = Actor(stack, server, args.runtime, mode, work)
            upstream = udp(stack)
            upstream.connect(server)
            actor.step(mode)
            deadline = time.monotonic() + 3
            scope = None
            while not actor.me and actor.failed == "-":
                assert time.monotonic() < deadline and srv.poll() is None
                for sock in select.select([actor.front, upstream], [], [], .005)[0]:
                    if sock is actor.front:
                        data, source = sock.recvfrom(65536)
                        p = decode(data)
                        intent = decode(p[3])
                        if 5 in intent:
                            assert not decode(intent[5]).get(4)
                            seq = p[1]
                        upstream.send(data)
                    else:
                        data = sock.recv(65536)
                        p = decode(data)
                        if 3 in p:
                            r = decode(p[3])
                            assert p[1] == r[1] == seq and r[2] == b"joined" and not r.get(6)
                            scope = p.get(8, 0), p.get(9, 0)
                            assert (scope == (0, 0) if tag.startswith("v0.6") else min(scope) > 0)
                        actor.front.sendto(data, source)
                actor.step()
            assert scope and not actor.restored
            if mode == "strict":
                assert actor.failed == "incompatible_server" and not actor.me and not actor.room
            else:
                assert actor.me and actor.room == scope[0] and actor.failed == "-"
            actor.step("quit")
        print(f"PASS K7 {tag} {args.runtime} {ext} strict rejection, legacy readiness, mask=0")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("server_repo", type=Path)
    parser.add_argument("runtime", choices=["lua5.1", "luajit"])
    parser.add_argument("--historical", type=Path)
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    assert hashlib.sha256(args.binary.read_bytes()).hexdigest() == LINUX
    for ext in ("proto", "pb"):
        if args.historical:
            for tag in ("v0.6.5-rev.9", "v0.7.0"):
                historical(args, tag, ext)
        for managed in (False, True):
            run(args, managed, ext)
