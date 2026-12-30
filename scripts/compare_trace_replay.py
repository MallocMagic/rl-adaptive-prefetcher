#!/usr/bin/env python3
"""Compare the M1 cache RTL with Person 1's cache_sim.py on trace files (no prefetching).

For every trace and latency it checks, access by access, the hit/miss result and the cycle in
which the demand is accepted, and the total cycle count. If the reference directory also holds
baseline_none.json, the totals are checked against it where it has an entry.

usage: compare_trace_replay.py --ref DIR --traces DIR --build DIR [--gap N] [--lat N ...]
  --ref     directory with cache_sim.py (and optionally baseline_none.json)
  --build   directory with replay/Vtb_trace_replay, built by the Makefile
  --gap     idle cycles between a response and the next demand (0 = cache_sim.py timing)
"""
import argparse
import json
import multiprocessing
import pathlib
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

ap = argparse.ArgumentParser()
ap.add_argument("--ref", type=pathlib.Path, required=True)
ap.add_argument("--traces", type=pathlib.Path, required=True)
ap.add_argument("--build", type=pathlib.Path, required=True)
ap.add_argument("--gap", type=int, default=0)
ap.add_argument("--lat", type=int, nargs="+", default=[32])
ap.add_argument("--jobs", type=int, default=4, help="parallel comparisons")
args = ap.parse_args()

sys.dont_write_bytecode = True
sys.path.insert(0, str(args.ref.resolve()))
import cache_sim  # noqa: E402


class Recorder(cache_sim.PrefetchAgent):
    """Records (acceptance cycle, hit) for every demand and never prefetches."""

    def __init__(self):
        self.log = []

    def on_demand(self, op, stream, line, now, result):
        self.log.append((now, int(result == "hit")))


def canonical(name):
    """'fc_a (1).trace' and 'fc_a__1_.trace' are the same trace under two file names."""
    return re.sub(r"[ _]*[(_]1[)_]", "", name)


baseline = {}
baseline_file = args.ref / "baseline_none.json"
if baseline_file.exists():
    for key, value in json.loads(baseline_file.read_text()).items():
        name, lat, _ = key.split("|")
        baseline[canonical(name), int(lat.split("=")[1])] = value

traces = sorted(args.traces.glob("*.trace"))
if not traces:
    sys.exit(f"no .trace files in {args.traces}")



def compare(trace, lat):
    """Runs one trace at one latency in both models. Returns (table row, matched)."""
    records = cache_sim.parse_trace(trace)
    rec = Recorder()
    ref = cache_sim.simulate(records, cache_sim.Cfg(mem_lat=lat), rec)
    with tempfile.TemporaryDirectory() as tmp:
        log = pathlib.Path(tmp) / "rtl.log"
        run = subprocess.run(
            [args.build / "replay" / "Vtb_trace_replay", f"+trace={trace}", f"+mem_lat={lat}",
             f"+gap={args.gap}", f"+log={log}", f"+min_spacing={args.gap + 1}"],
            capture_output=True, text=True)
        m = re.search(r"RESULT accesses=(\d+) hits=(\d+) misses=(\d+) cycles=(\d+)", run.stdout)
        if run.returncode or not m:
            return f"{trace.name} lat={lat}: simulation failed\n{run.stdout}{run.stderr}", False
        rtl_log = [tuple(map(int, row.split())) for row in log.read_text().splitlines()]
    accesses, hits, misses, cycles = map(int, m.groups())

    problems = []
    # Each gap shifts every later demand by the same amount.
    want_log = [(now + args.gap * i, hit) for i, (now, hit) in enumerate(rec.log)]
    if rtl_log != want_log:
        i = next((i for i, (x, y) in enumerate(zip(rtl_log, want_log)) if x != y),
                 min(len(rtl_log), len(want_log)))
        problems.append(f"first difference at access {i}: RTL {rtl_log[i:i+1]}, "
                        f"reference {want_log[i:i+1]} (cycle, hit)")
    want_cycles = ref["total_cycles"] + args.gap * max(accesses - 1, 0)
    if (accesses, hits, misses, cycles) != (ref["accesses"], ref["demand_hits"],
                                            ref["demand_misses"], want_cycles):
        problems.append(f"totals differ, reference cycles {want_cycles}")
    base = baseline.get((canonical(trace.name), lat))
    if base and (base["demand_misses"], base["total_cycles"]) != (misses, ref["total_cycles"]):
        problems.append("reference differs from baseline_none.json")
    row = (f"{trace.name:<20}{lat:>4}{args.gap:>4}{accesses:>10}{misses:>8}{cycles:>10}"
           f"  {'yes' if base else '-':<8}  {'; '.join(problems) or 'match'}")
    return row, not problems


print(f"{'trace':<20}{'lat':>4}{'gap':>4}{'accesses':>10}{'misses':>8}{'cycles':>10}  baseline  result")
bad = 0
# fork: the workers reuse the arguments and the baseline loaded above.
with ProcessPoolExecutor(args.jobs, mp_context=multiprocessing.get_context("fork")) as pool:
    for row, ok in pool.map(compare, *zip(*[(t, lat) for t in traces for lat in args.lat])):
        print(row)
        bad += not ok

sys.exit(f"{bad} run(s) differ" if bad else 0)
