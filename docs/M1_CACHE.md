# M1 Demand-Only Cache: Behaviour as Built

**Status:** implemented and tested in simulation. The design choices are a working baseline, not
an approved team specification; see [TEAM_DECISIONS.md](TEAM_DECISIONS.md).

## 1. Scope

A blocking, tag-only cache with a fixed-latency memory model: 4 KiB, 2-way, 32 sets, 64-byte
lines, true LRU, write-allocate, one outstanding miss. Writes behave exactly like reads and cause
no memory write traffic. No line data is stored, so this is a performance model and not a
functional memory. Accesses must not cross a line boundary.

Not in M1: prefetching, prefetch queue, evaluation queue, rewards, RL agent, several outstanding
requests.

| File | Content |
|---|---|
| `rtl/cache/cache_subsystem.sv` | Top level: byte-address demand port, extension points tied off |
| `rtl/cache/cache_core.sv` | Demand control, flush, counters |
| `rtl/cache/cache_tracker.sv` | One-entry transaction tracker and response checks |
| `rtl/cache/cache_tags.sv` | Tags, valid bits, LRU |
| `rtl/cache/cache_pkg.sv` | Shared constants and types |
| `tb/mem_model.sv` | Memory model (simulation only), `MEM_LAT` default 32 |

Address split: offset `[5:0]`, set `[10:6]`, tag `[31:11]`.

## 2. Cycle convention

- A signal "occurs in cycle t" if it is high in cycle t and sampled by the clock edge ending t.
  State changed by that edge is visible from t+1.
- Latencies are differences of cycle numbers.
- `A` = cycle in which `req_valid && req_ready`. This is also RL event cycle 0.
- `MEM_LAT` = memory request acceptance to memory response.

| Cycle | Hit | Miss (memory ready) | Tracker during a miss |
|---|---|---|---|
| `A` | accepted, lookup | accepted, lookup | FREE |
| `A+1` | **`resp_valid`, `resp_hit`=1** | `mem_req_valid` accepted | RESERVED |
| `A+1+MEM_LAT` | | `mem_resp_valid`, `fill_valid` | ISSUED (since `A+2`) |
| `A+MEM_LAT+2` | | **`resp_valid`, `resp_hit`=0** | FREE |

Each cycle in which memory is not ready adds one cycle to the miss.

## 3. Interface rules

**Demand.** `req_ready` is low while a miss is outstanding, during a flush and during reset.
Otherwise it is high, including in the cycle of a response: hits are accepted every cycle, and a
demand waiting behind a miss is accepted together with the miss response and already sees the new
line. The driver must keep `req_valid` and the payload stable until accepted. There is exactly one
response per accepted demand, in order, with no backpressure. The 8-cycle demand spacing is a rule
for the replay driver; the cache does not need or check it.

**Replacement.** A fill uses an invalid way if there is one, otherwise the least recently used
way. Hits and fills make the line most recently used.

**Memory.** Request handshake with ID and line address. The response has no backpressure and
echoes ID and line. A response is checked in this order; a failing check only sets its sticky flag
(cleared by reset) and changes nothing else:

| Condition | Flag |
|---|---|
| ID out of range (M1 uses only ID 0) | `err_bad_resp_id` |
| Tracker not ISSUED | `err_stale_resp` |
| Line differs from the tracker's line | `err_resp_line_mismatch` |

In simulation any flag also stops the run, unless `FATAL_ON_ERR` = 0.

**Reset** (`rst`, synchronous, active high, one cycle is enough, shared with the memory) clears the
cache, tracker, flush state, counters and flags. An outstanding miss is dropped without a response.

**Flush** clears the cache contents and LRU state only. `flush_req` is accepted in cycle t, also
while a miss is outstanding. A demand accepted up to and including t completes normally and its
response is delivered before `flush_done`.
`flush_done` pulses for one cycle F: F = t+2 when idle, otherwise the cycle after the last
response. `req_ready` is low from t+1 to F and high from F+1. A request held high causes one
flush; it must be low for a cycle after F before the next one.
For later milestones: `flush_done` covers the cache only. The next pass must also wait for the EQ
drain.

**Counters.** Accesses, hits, misses and evictions, 32-bit, saturating, cumulative since reset.
`cnt_snap` holds their values at the last flush. An eviction is a fill that replaces a valid line;
lines removed by a flush are not counted.

## 4. Extension points

| Signal | In M1 | Intended use |
|---|---|---|
| `fill_valid`, `fill_line[25:0]`, `fill_is_prefetch` | Emitted for every demand fill; `is_prefetch` = 0 | EQ filled bit |
| `evict_valid`, `evict_line`, `evict_marker` | Emitted; marker 0 | Unused-prefetch statistics |
| `req_stream[1:0]` | Accepted, unused | RL and stride state |
| `mem_req_id`, `mem_resp_id`, `MAX_OUTSTANDING` | ID 0; other values of the parameter are rejected | Several outstanding requests |
| Core only: `req_is_prefetch`, `resp_is_prefetch`, `resp_merged`, `probe_*` | Tied to 0 | Prefetch requests, late merges, duplicate check |

## 5. Verification

```
make -j4 -O                                   # lint, EQ model tests, directed + random RTL tests
make -j2 -O trace REF_DIR=... TRACE_DIR=...   # comparison with cache_sim.py
```

`REF_DIR` holds Person 1's `cache_sim.py` and `baseline_none.json`; `TRACE_DIR` holds the `.trace`
files. Neither the traces nor the unpacked package is stored in this repository.

- **Directed and random tests** (`tb/tb_m1_cache.sv`) at `MEM_LAT` 1, 16, 32 and 64, four seeds
  each, plus a run with 4-bit counters for saturation. A cycle-accurate model checks every output
  in every cycle. Covered: cold miss and hit, back-to-back hits, reads and writes, conflicts and
  LRU, miss timing and memory stalls, reset when idle and at five points of a miss, flush when
  idle, at four points of a miss, together with a demand, and re-arming, tracker states, invalid
  and stale responses, and payload stability.
- **Negative tests:** an invalid response, a spacing violation and unsupported parameters must
  each stop the run or the build.
- **Trace comparison:** hit/miss and acceptance cycle of every access against `cache_sim.py`
  without prefetching, for `MEM_LAT` 1, 2, 4, 8, 20, 16, 32, 64, and again with 8-cycle spacing
  for 16, 32, 64.

Results on 2026-12-30 with Verilator 5.046: all pass. The trace comparison covered Person 1's 7
traces (77 runs), 30 of which could also be checked against `baseline_none.json`.

Not verified: synthesis, timing closure, Icarus, 4-way configurations, simulation of capacities
other than 4 KiB (8 KiB is only linted), and the core's assertions on illegal prefetch and probe
inputs, which the M1 top level cannot trigger.
