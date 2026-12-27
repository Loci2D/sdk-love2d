"""Incremental R-05 sink for directed probes. Only adapters choose origins."""
import csv
import hashlib
import heapq
import json
import math
import re
import time
from collections import Counter
from pathlib import Path

HEADER = ("ordinal", "order", "run", "origin", "clock", "seconds", "kind", "fields")
LIMIT = 262144
SERIES = ("events", "telemetry")


def check(condition):
    if not condition:
        raise ValueError("invalid evidence")


def encode(row):
    # No arbitrary strings, credentials, error payloads, quoting or newlines.
    cells = list(map(str, row))
    check(all(re.fullmatch(r"[A-Za-z0-9_.=+|:-]+", v) for v in cells))
    return (",".join(cells) + "\n").encode("ascii")


def write(file, data):
    check(file.write(data) == len(data))
    file.flush()


class Stream:
    def __init__(self, directory, name):
        self.final = directory / (name + ".csv")
        self.path = self.final.with_suffix(".csv.partial")
        self.file = self.path.open("xb")
        self.buffer = bytearray()
        self.count = self.written = self.pending = self.peak = self.max_bytes = 0
        self.digest = hashlib.sha256()
        self.start = None
        write(self.file, encode(HEADER))

    def append(self, now, row):
        self.count += 1
        data = encode((self.count, *row))
        check(len(data) <= LIMIT)
        if self.pending and len(data) + len(self.buffer) > LIMIT:
            self.flush()
        if not self.pending:
            self.start = now
        self.pending += 1
        self.buffer.extend(data)
        self.digest.update(data)
        self.peak = max(self.pending, self.peak)
        self.max_bytes = max(self.max_bytes, len(self.buffer))
        if self.pending == 256 or len(self.buffer) == LIMIT:
            self.flush()

    def flush(self):
        if self.pending:
            write(self.file, self.buffer)
            self.written += self.pending
            self.buffer.clear()
            self.pending = 0

    def finish(self):
        self.flush()
        self.file.close()
        check(self.count == self.written)
        record = dict(produced=self.count, written=self.written, peak_rows=self.peak,
                      peak_bytes=self.max_bytes, sha256=self.digest.hexdigest())
        record["reread"] = verify(self.path, record)
        self.path.rename(self.final)
        return record


def verify(path, record):
    digest = hashlib.sha256()
    count = 0
    with path.open("rb") as file:
        check(file.readline() == encode(HEADER))
        for count, line in enumerate(file, 1):
            digest.update(line)
            row = line.decode("ascii").rstrip("\n").split(",")
            check(len(row) == len(HEADER) and row[0] == str(count) and encode(row) == line)
            check(math.isfinite(float(row[5])) and int(row[1]) >= count)
    check(count == record["produced"] == record["written"])
    check(digest.hexdigest() == record["sha256"])
    return count


def records(path):
    with path.open() as file:
        for row in csv.DictReader(file):
            fields = row.pop("fields")
            row["data"] = {} if fields == "-" else dict(pair.split("=") for pair in fields.split("|"))
            yield row


def read(directory):
    sources = [records(directory / (name+".csv")) for name in SERIES]
    for order, row in enumerate(heapq.merge(*sources, key=lambda r: int(r["order"])), 1):
        check(int(row["order"]) == order and row["run"] == directory.name)
        yield row


def publish(path, data):
    partial = path.with_suffix(path.suffix+".partial")
    with partial.open("xb") as file:
        write(file, data)
    check(partial.read_bytes() == data and not path.exists())
    partial.rename(path)


def summary(result):
    return ("# Slice 5 directed probe\n\n" + result["verdict"] + "\n\n```json\n" +
            json.dumps(result, indent=2, sort_keys=True) + "\n```\n").encode()


class Capture:
    def __init__(self, directory, config):
        directory.mkdir(parents=True, exist_ok=False)
        self.directory, self.config = directory, config
        self.start = time.perf_counter()
        self.cost = self.order = 0
        self.counts = Counter()
        self.streams = {s: Stream(directory, s) for s in SERIES}

    def add(self, origin, now, kind, data, series="events"):
        started = time.perf_counter()
        for stream in self.streams.values():
            if stream.pending and now >= stream.start+1:
                stream.flush()
        self.order += 1
        self.counts[origin] += 1
        fields = "|".join(f"{key}={value}" for key, value in sorted(data.items())) or "-"
        self.streams[series].append(now, (self.order, self.directory.name, origin,
                                        self.config["clock"], now, kind, fields))
        self.cost += time.perf_counter()-started

    def sdk(self, now, line):
        series, kind, *pairs = line.split()
        check(series in SERIES)
        self.add("sdk", now, kind, dict(pair.split("=") for pair in pairs), series)

    def finish(self, evaluate):
        started = time.perf_counter()
        stats = {s: self.streams[s].finish() for s in SERIES}
        self.cost += time.perf_counter()-started
        elapsed = time.perf_counter()-self.start
        metrics = evaluate(read(self.directory), self.config)
        result = dict(version=1, complete=True, config=self.config, streams=stats,
                      origins=dict(self.counts), metrics=metrics, collector_seconds=self.cost,
                      elapsed_seconds=elapsed, verdict=metrics["verdict"])
        publish(self.directory/"summary.md", summary(result))
        publish(self.directory/"results.json", json.dumps(result, sort_keys=True).encode())
        return result


def supervise(directory, config, evaluate):
    try:
        result = json.loads((directory/"results.json").read_text())
        check(result["complete"] and result["config"] == config)
        check((directory/"summary.md").read_bytes() == summary(result))
        for name in SERIES:
            stat = result["streams"][name]
            check(verify(directory/(name+".csv"), stat) == stat["reread"])
        check(Counter(r["origin"] for r in read(directory)) == result["origins"])
        metrics = evaluate(read(directory), config)
        check(metrics == result["metrics"] and metrics["verdict"] == result["verdict"])
        return result["verdict"]
    except (OSError, ValueError, KeyError, TypeError, csv.Error):
        return "INVALID"
