"""
rl_cache_sim.py - connects the RL prefetcher (Person 2) to Person 1's cache_sim.py.

It re-uses cache_sim.Cache, cache_sim.Cfg and cache_sim.parse_trace (no cache code is copied).
Only the access loop is repeated here, because cache_sim.simulate() has no hook for an RL agent.
The loop is a line-by-line copy of simulate(), so:
    --mode none    must reproduce baseline_none.json   exactly
    --mode stride  must reproduce baseline_stride.json exactly
    --mode rl      is the new result
Run  python rl_cache_sim.py --check  to prove the first two.

Usage:
  python rl_cache_sim.py conv_a.trace                       (RL, mem-lat 4)
  python rl_cache_sim.py conv_a.trace --mode stride --mem-lat 8
  python rl_cache_sim.py conv_a.trace conv_b.trace --all-lat --csv results.csv
  python rl_cache_sim.py --check conv_a.trace
"""
import argparse, csv, heapq, json, sys

from cache_sim import Cache, Cfg, StridePrefetcher, parse_trace, APPROVED_MEM_LAT
from actions import OFFSETS, NUM_ACTIONS
from eq_model import EQ, classify_outcome, ACCEPTED
from lfsr import SEED, lfsr_step, explore_test, explore_action
from qtable import QTable
from state_gen import StateGen

EQ_DEPTH = 16


class RLAgent:
    """Wraps the tested blocks: state generator, LFSR, Q-table, EQ."""

    def __init__(self):
        self.q = QTable()
        self.eq = EQ(EQ_DEPTH, q=self.q.q)
        self.states = StateGen()
        self.lfsr = SEED
        self.events = 0

    def on_demand(self, stream, line):
        """Call for every demand access. Returns None, or (action, offset, target, state)."""
        self.eq.match(line)                       # a demand can reward an earlier prefetch
        state = self.states.observe(stream, line)
        if state is None:                         # same cache line as before: not an event
            return None
        self.lfsr = lfsr_step(self.lfsr)
        if explore_test(self.lfsr):
            action = explore_action(self.lfsr, NUM_ACTIONS)
        else:
            action = self.q.best_action(state)
        offset = OFFSETS[action]
        self.events += 1
        return state, action, offset, line + offset

    def end_pass(self):
        self.eq.drain()
        self.states.reset()


def simulate(recs, cfg, mode, agent=None):
    cache = Cache(cfg)
    pf = StridePrefetcher(cfg) if mode == "stride" else None
    c = dict(accesses=0, demand_hits=0, demand_misses=0, late_hits=0,
             prefetches_issued=0, prefetch_redundant=0, prefetch_out_of_page=0,
             useful=0, late=0, useless=0)
    fills = []                                    # heap of (ready_cycle, line) for RL prefetches
    now = 0
    for op, stream, addr, line in recs:
        while fills and fills[0][0] <= now:       # fill notices reach the EQ when the data arrives
            agent.eq.fill(heapq.heappop(fills)[1])
        c["accesses"] += 1
        st = cache.lookup(line)
        if st is not None:
            cache.touch(line)
            if st[1] and not st[2]:
                st[2] = True
                c["useful"] += 1
            if st[0] > now:
                if st[1]:
                    c["late"] += 1
                c["late_hits"] += 1
                done = max(now + cfg.hit_lat, st[0])
            else:
                c["demand_hits"] += 1
                done = now + cfg.hit_lat
        else:
            c["demand_misses"] += 1
            done = now + cfg.miss_lat
            v = cache.insert(line, done, False)
            if v and v[1][1] and not v[1][2]:
                c["useless"] += 1

        if pf:                                    # ---- stride (copied from simulate) ----
            for tgt in pf.observe(stream, line):
                if tgt < 0:
                    continue
                if tgt // cfg.lines_per_page != line // cfg.lines_per_page:
                    c["prefetch_out_of_page"] += 1
                    if cfg.drop_out_of_page:
                        continue
                if cache.lookup(tgt) is not None:
                    c["prefetch_redundant"] += 1
                    continue
                c["prefetches_issued"] += 1
                v = cache.insert(tgt, now + cfg.miss_lat, True)
                if v and v[1][1] and not v[1][2]:
                    c["useless"] += 1
        elif mode == "rl":                        # ---- RL ----
            dec = agent.on_demand(stream, line)
            if dec is not None:
                state, action, offset, tgt = dec
                in_cache = tgt >= 0 and cache.lookup(tgt) is not None
                outcome = classify_outcome(offset, line, in_cache, False,
                                           agent.eq.pending_line(tgt), False)
                agent.eq.insert(state, action, tgt, outcome)
                if outcome == 2:
                    c["prefetch_out_of_page"] += 1
                elif outcome == 3:
                    c["prefetch_redundant"] += 1
                elif outcome == ACCEPTED:
                    c["prefetches_issued"] += 1
                    ready = now + cfg.miss_lat
                    v = cache.insert(tgt, ready, True)
                    if v and v[1][1] and not v[1][2]:
                        c["useless"] += 1
                    heapq.heappush(fills, (ready, tgt))
        now = done

    for s in cache.sets:
        for st in s.values():
            if st[1] and not st[2]:
                c["useless"] += 1
    n = c["accesses"]
    c["total_cycles"] = now
    c["miss_rate"] = c["demand_misses"] / n if n else 0.0
    c["accuracy"] = c["useful"] / c["prefetches_issued"] if c["prefetches_issued"] else 0.0
    return c


def run_one(recs, lat, mode, passes=1, args=None):
    cfg = Cfg(4096, 64, 2, lat, "stride" if mode == "stride" else "none", 1, 2, True)
    agent = RLAgent() if mode == "rl" else None
    r = None
    for _ in range(passes):                       # Q-table is kept between passes, cache is not
        r = simulate(recs, cfg, mode, agent)
        if agent:
            agent.end_pass()
    return r


def check(paths):
    """Prove the loop is faithful: none and stride must equal Person 1's own simulate()."""
    import cache_sim
    ok = True
    for p in paths:
        recs = parse_trace(p)
        for lat in APPROVED_MEM_LAT:
            for mode in ("none", "stride"):
                cfg = Cfg(4096, 64, 2, lat, mode, 1, 2, True)
                a, b = cache_sim.simulate(recs, cfg), simulate(recs, cfg, mode)
                same = a == b
                ok &= same
                print(f"{p:<16} lat={lat:<3}{mode:<7}{'MATCH' if same else 'DIFFERENT'}")
    print("ALL MATCH" if ok else "MISMATCH FOUND")
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("traces", nargs="+")
    ap.add_argument("--mode", choices=["none", "stride", "rl"], default="rl")
    ap.add_argument("--mem-lat", type=int, default=4)
    ap.add_argument("--all-lat", action="store_true")
    ap.add_argument("--passes", type=int, default=1, help="RL only: repeat the trace, keep the Q-table")
    ap.add_argument("--csv")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    if a.check:
        return check(a.traces)
    lats = APPROVED_MEM_LAT if a.all_lat else (a.mem_lat,)
    modes = ["none", "stride", "rl"] if a.csv else [a.mode]
    rows = []
    print(f"{'trace':<14}{'lat':>4}{'mode':>8}{'miss%':>8}{'late':>6}{'pf_iss':>8}{'useful':>8}{'useless':>8}{'acc':>7}{'cycles':>10}{'vs none':>9}")
    for p in a.traces:
        recs = parse_trace(p)
        for lat in lats:
            base = None
            for m in modes:
                r = run_one(recs, lat, m, a.passes)
                if m == "none":
                    base = r["total_cycles"]
                sp = f"{100*(base-r['total_cycles'])/base:+.2f}%" if base else ""
                print(f"{p.split('/')[-1]:<14}{lat:>4}{m:>8}{100*r['miss_rate']:>7.2f}%{r['late']:>6}"
                      f"{r['prefetches_issued']:>8}{r['useful']:>8}{r['useless']:>8}{r['accuracy']:>7.2f}{r['total_cycles']:>10}{sp:>9}")
                rows.append(dict(trace=p.split('/')[-1], lat=lat, mode=m, **r))
    if a.csv:
        with open(a.csv, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader(); w.writerows(rows)
        print("written", a.csv)


if __name__ == "__main__":
    sys.exit(main())
