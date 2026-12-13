"""Measurement driver for bench.sh. Never read or save recognizer text."""
import ctypes
import os
import re
import subprocess as sp
import sys
import time
from contextlib import contextmanager, ExitStack
from pathlib import Path
from statistics import mean, median

root = Path(sys.argv[1])
pairs = [(root / ref, engine) for engine in ("apple", "whisper") for ref in ("main", "HEAD")]
libc = ctypes.CDLL(None)


def output(*args):
    return sp.check_output(args, text=True, timeout=90).strip()


def busy():
    names = output("ps", "-axo", "comm=").splitlines()
    return any(re.match(r"^(swift($|-)|swiftpm-testing-helper$|swiftc$|xctest$|.*\.xctest$)", os.path.basename(x))
               for x in names)


def ready():
    if busy():
        print("Waiting for Swift builds/tests", file=sys.stderr)
        while busy():
            time.sleep(2)


def counters(pid):
    # Darwin sys/resource.h, rusage_info_v0: UUID (16 bytes), then ten uint64_t fields.
    info = (ctypes.c_uint64 * 12)()
    if libc.proc_pid_rusage(pid, 0, ctypes.byref(info)):
        raise RuntimeError(f"proc_pid_rusage failed for {pid}")
    return info[5], info[9] / 1e6  # interrupt wakeups, physical footprint


@contextmanager
def stream(d, engine, mode):
    ready()
    with sp.Popen([d / "probe", mode, engine, root / "0.wav"], stdout=sp.PIPE) as p:
        try:
            yield p
        finally:
            p.terminate()
            p.wait()


def soak():
    # Concurrent, separate PIDs only for the memory series. No other timed benchmarks overlap.
    with ExitStack() as stack:
        jobs = [stack.enter_context(stream(d, e, "active")) for d, e in pairs]
        for p in jobs:
            os.set_blocking(p.stdout.fileno(), False)
        time.sleep(30)
        ready()
        start = time.monotonic()
        hours, rows = [], []
        print("minute elapsed_s footprint_MB and cumulative alerts", [(d.name, e) for d, e in pairs])
        counts = [0] * len(jobs)
        while len(rows) < 61:
            minute = len(rows)
            time.sleep(max(0, start + minute * 60 - time.monotonic()))
            ready()
            elapsed = time.monotonic() - start
            if elapsed - minute * 60 >= 60:
                print("Missed a minute due to other work. Restarting the series.")
                start, elapsed = time.monotonic(), 0
                minute, hours, rows = 0, [], []
            if any(p.poll() is not None for p in jobs):
                raise RuntimeError("Speech process exited during soak")
            row = [counters(p.pid)[1] for p in jobs]
            for i, p in enumerate(jobs):
                counts[i] += (p.stdout.read() or b"").count(b"\n")
            print(minute, round(elapsed, 2), row, counts)
            hours.append(elapsed / 3600)
            rows.append(row)
        x = [h - mean(hours) for h in hours]
        for (d, e), y in zip(pairs, zip(*rows)):
            slope = sum(t * v for t, v in zip(x, y)) / sum(t*t for t in x)
            print(d.name, e, "soak start/end/max MB, MB/h", y[0], y[-1], max(y), slope)


def cpu(pid):
    mins, secs = output("ps", "-p", str(pid), "-o", "time=").split(":")
    return int(mins) * 60 + float(secs)


def sample(pid):
    ready()
    begin = time.monotonic()
    first_cpu, first_wake = cpu(pid), counters(pid)[0]
    for _ in range(8):
        time.sleep(1)
        if busy():
            return None
    last_cpu, last_wake = cpu(pid), counters(pid)[0]
    seconds = time.monotonic() - begin
    ready()
    summary = output("vmmap", "--summary", str(pid))
    memory = re.findall(r"^Physical footprint.*?:\s+([\d.]+)([KMG])", summary, re.M)
    if len(memory) != 2:
        raise RuntimeError("vmmap footprint unavailable")
    mb = [float(n) * 1024 ** ("KMG".index(u) + 1) / 1e6 for n, u in memory]
    return [*mb, (last_cpu-first_cpu)*100/seconds, (last_wake-first_wake)/seconds]


@contextmanager
def menu(d, engine):
    suite = "dev.nameping.bench." + str(os.getpid())
    profile = '{"displayName":"Martin","variants":["Ann"],"languages":["en"],"engine":"' + engine + '"}'
    app = d / "build/NamePing.app/Contents/MacOS/NamePing"
    try:
        output("defaults", "write", suite, "onboardingDone", "-bool", "YES")
        output("defaults", "write", suite, "nameProfile", "-data", profile.encode().hex())
        ready()
        with sp.Popen([d / "probe", "menu", app, suite], stdin=sp.PIPE, stdout=sp.PIPE, text=True) as p:
            try:
                pid, ms = p.stdout.readline().split()
                yield int(pid), float(ms)
            finally:
                p.stdin.close()
    finally:
        sp.run(["defaults", "delete", suite], stderr=sp.DEVNULL)
        (Path.home() / "Library/Preferences" / (suite + ".plist")).unlink(missing_ok=True)


def measurements(d, e, mode):
    results = []
    while len(results) < 3:
        if mode == "menu":
            with menu(d, e) as (pid, ms):
                if busy():
                    continue
                time.sleep(3)
                row = sample(pid)
                if row:
                    row.insert(0, ms)
        else:
            with stream(d, e, mode) as p:
                time.sleep(6)
                row = sample(p.pid)
                if mode == "active" and row:
                    os.set_blocking(p.stdout.fileno(), False)
                    if not p.stdout.read():
                        raise RuntimeError("No mention during active sample")
        if row:
            results.append(row)
            print(d.name, e, mode, len(results), row)
    print(d.name, e, mode, "median", [round(median(col), 4) for col in zip(*results)])


def run(*args):
    while True:
        ready()
        result = output(*args)
        if not busy():
            return result


def clips(d, e):
    hits = false = 0
    for i in range(8):
        alerts = run(d / "probe", "clip", e, root / f"{i}.wav").splitlines()
        correct = [float(a.split()[1]) for a in alerts if i < 4 and int(a.split()[0]) == i % 2]
        hits += bool(correct)
        false += len(alerts) - bool(correct)
        print(d.name, e, "clip", i, len(alerts), correct[:1])
    print(d.name, e, "hits misses false", hits, 4-hits, false)


def latency():
    for d, e in pairs:
        times = []
        for _ in range(3):
            alerts = run(d / "probe", "clip", e, root / "0.wav").splitlines()
            first = next((a for a in alerts if a.startswith("0 ")), None)
            if first:
                times.append(float(first.split()[1]))
        print(d.name, e, "latency ms", times, "median",
              median(times) if len(times) == 3 else "not measured: fewer than three hits")


if __name__ == "__main__":
    print("Columns: [launch ms,] footprint MB, peak MB, CPU %, interrupt wakeups/s")
    for d, e in pairs:
        load = [float(run(d / "probe", "load", e)) for _ in range(3)]
        print(d.name, e, "load ms", load, "median", median(load))
        for mode in ["menu", "silence", "active"]:
            measurements(d, e, mode)
        clips(d, e)
    if "--quick" not in sys.argv:
        soak()
    latency()
