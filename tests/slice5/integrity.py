"""R-05 integrity controls outside the candidate and ordinary scenarios."""
from pathlib import Path
from tempfile import TemporaryDirectory
from evidence import Capture, LIMIT, check, supervise, encode


def evaluate(rows, config):
    count = 0
    peak = 0
    for row in rows:
        if row["kind"] == "sample":
            count += 1
            peak = max(peak, int(row["data"]["error"]))
    return dict(peak=peak, count=count, verdict="PASS" if peak == 77 and count == 18000 else "FAIL")


with TemporaryDirectory() as tmp:
    directory = Path(tmp)/"test"
    cfg = {"clock":"virtual"}
    capture = Capture(directory, cfg)
    check(supervise(directory, cfg, evaluate) == "INVALID")
    try:
        Capture(directory, cfg)
        raise AssertionError("overwrote run")
    except FileExistsError:
        pass
    for i in range(18000):
        capture.add("sdk", i/300, "sample", dict(error=77 if i == 0 else 0,
                    tick=9007199254740992+i), "telemetry")
    stream = capture.streams["telemetry"]
    check(stream.peak == 256)
    capture.add("network", 60, "probe", {})
    capture.add("network", 61, "probe", {})
    check(capture.streams["events"].written == 1)
    capture.finish(evaluate)
    check(supervise(directory, cfg, evaluate) == "PASS")
    path = directory/"telemetry.csv"
    data = path.read_bytes()
    for broken in (data[:-1], data.replace(b"\n2,", b"\n1,", 1), data.replace(b"77", b"78", 1)):
        path.write_bytes(broken)
        check(supervise(directory, cfg, evaluate) == "INVALID")
    path.write_bytes(data)
    (directory/"results.json").unlink()
    check(supervise(directory, cfg, evaluate) == "INVALID")

    small = Capture(Path(tmp)/"small", cfg)
    small.add("peer", 0, "opportunity", {})
    small.add("sdk", 0, "sample", dict(error=0), "telemetry")
    small.finish(evaluate)
    check(supervise(small.directory, cfg, evaluate) == "FAIL")

    other = Capture(Path(tmp)/"bound", cfg)
    s = other.streams["events"]
    size = len(encode([1, "a"]))-1
    s.append(0, ["a"*(LIMIT-size)])
    check(s.written == 1 and s.max_bytes == LIMIT)
    s.append(0, ["a"*(LIMIT-size-1)])
    s.append(0, ["a"])
    check(s.written == 2 and s.pending == 1)
    try:
        s.append(0, ["a"*(LIMIT-size+1)])
        raise AssertionError("oversize")
    except ValueError:
        pass
    for stream in other.streams.values():
        stream.file.close()
    check(supervise(other.directory, cfg, evaluate) == "INVALID")
print("PASS R-05 count, bytes, time, finalization, collision, corruption and missing completion")
