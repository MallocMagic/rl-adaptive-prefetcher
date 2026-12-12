# M1 Cache Specification — Demand-Only, Tag-Only Performance Model

**Version:** v0.2-draft (supersedes v0.1-draft, archived in `docs/archive/`; per-item change list in `docs/cache_spec_v0.2_corrections.md`; for review by ChatGPT and the project owner) · **Date:** 2026-12-04 · **Owner:** Person 3
**Status:** SPECIFICATION ONLY. No RTL exists. Nothing in this document has been simulated or synthesized.
**Evidence labels:** **[SRC]** read in source code · **[EXEC]** verified by executing code (Python models; never RTL) · **[DOC]** stated in project documents · **[REC]** engineering recommendation · **[UNV]** not verified.
**Decision tags:** APPROVED (D01 as initial baseline; D02, D03, D04, D06, D07 counter set, D09) · ACCEPTED WITH CLARIFICATIONS (D05) · PROVISIONAL (reset details, status outputs; awaiting project-owner approval).

---

## 0. Scope and what this cache is NOT

- M1 is a **tag-only performance-model cache** (D02, APPROVED). It stores valid bits and tags only. There is **no data array, no data path, no write data, no byte enables**. It decides hit/miss, tracks replacement, models memory-fill timing and counts events.
- Consequence: **any synthesis area/timing figure for M1 must never be presented as the area of a complete functional cache.** Every synthesis table must say "tag-only performance model; data array omitted". (4 KiB of data would be roughly 32 Kbit of storage that is absent from these numbers. [REC] estimate, not measured.)
- Out of M1: prefetch datapath/queue, RL, Evaluation Queue, SARSA, hit-under-miss, multiple outstanding misses, flush/invalidate commands, coherence.

### Sources inspected for this version
| Source | Status |
|---|---|
| 8 project docs (CLAUDE, ARCHITECTURE, MASTER_SPEC, TEAM_PLAN, WEEKLY_PLAN, IMPLEMENTATION_BRIEF, DECISIONS, WORKFLOW) | Accessed [SRC] |
| `person_1_trace_files.zip`: 7 traces, `trace_gen.py`, `trace_analysis.py`, `TRACE_FORMAT.md` | Accessed [SRC] |
| Integration Values and Interface Contract; `CACHE_SPEC_DRAFT.md`; `RL_PREFETCHER_SPEC_v0.1.pdf`; `eq_model.py`; any standalone simulator; any RTL; Git history; Person 1 report tables | **Rechecked this session: still NOT available. Not inspected.** `/mnt/project` and `/mnt/user-data/uploads` contain no new files. |

**Reference model:** the only accessible cache reference is `cache_sim()` in `trace_analysis.py` [SRC]. It is the sole reference used below. Whether another simulator exists in the repo is [UNV].

---

## A. Geometry (D01, APPROVED as initial experimental baseline)

| Parameter | Value | Derivation |
|---|---|---|
| Capacity | 4 KiB | |
| Associativity | 2-way | |
| Line size | 64 B | |
| Lines | 64 | 4096 / 64 |
| Sets | 32 | 64 / 2 |
| Address | 32-bit **byte** address | |
| Offset | `addr[5:0]` | 6 bits |
| Set index | `addr[10:6]` | 5 bits (= `line_number % 32`) |
| Tag | `addr[31:11]` | 21 bits |
| Line address | `addr[31:6]` (26 bits) = `byte_addr >> 6` | matches TRACE_FORMAT [DOC][SRC] |
| Sharing | One cache shared by all four streams | `cache_sim()` [SRC] |
| `req_stream` | Statistics only. Never affects lookup, allocation or replacement | |

RTL parameters: `ADDR_W=32`, `LINE_B=64`, `WAYS=2`, `SETS=32`, derived widths in `cache_pkg.sv`. Geometry other than the above is not exercised in M1 and is not claimed to work.

### A.1 Pages, tensor alignment and set aliasing
- Page = 4 KiB (`addr[31:12]`). Each tensor starts on a 4 KiB page boundary and tensors never share a page [SRC][EXEC].
- One **way** holds 32 sets × 64 B = **2 KiB**. A 4 KiB page is an exact multiple of the way size, so **every page-aligned tensor base maps to set 0**: the IFM, WGT and OFM streams alias the same sets starting at their first lines. [derived from layout; base lines 0, 64, 128 in conv_a/conv_b all give set 0]
- In conv_a the IFM alone has 64 unique lines (= the whole cache) and the 36 WGT lines then conflict with it [EXEC].
- Therefore **miss rates are a joint property of this geometry, this tensor layout and this workload. They must not be generalised.** Evidence of sensitivity (no-prefetch, write-allocate, LRU, `cache_sim()` run through the unmodified `trace_analysis.py`) [EXEC]:

| Trace | 4 KiB 2-way (M1) | 8 KiB 2-way | 16 KiB 4-way |
|---|---:|---:|---:|
| debug | 0.79% (103) | 0.79% (103) | 0.14% (18) |
| conv_a | 3.36% (19,136) | 0.16% (907) | 0.04% (228) |
| conv_b | 11.36% (32,259) | 1.51% (4,287) | 0.08% (232) |
| conv_1x1 | 3.72% (15,149) | 3.01% (12,288) | 0.12% (509) |
| dw_a | 0.77% (573) | 0.56% (417) | 0.35% (261) |
| fc_a | 1.68% (552) | 1.63% (536) | 1.59% (522) |
| irregular | 99.62% (19,925) | 99.26% (19,851) | 98.52% (19,705) |

**Methodology requirement (D01 condition):** the capacity/associativity comparison (4 KiB/2-way, 8 KiB/2-way, 16 KiB/4-way, as already produced by Person 1's script) is retained in the evaluation methodology. M1 RTL is built only for 4 KiB/2-way.

---

## B. Cache behaviour

### B.1 State
- `valid[set][way]`: 64 flip-flops, reset to 0.
- `tag[set][way]`: 21 bits × 64, **not reset** (don't-care while `valid=0`; allows LUTRAM/inferred-RAM mapping). All tag comparisons are gated by `valid`, so an uninitialised tag cannot cause a hit.
- `lru_way[set]`: 1 bit per set = the way to replace next when both ways are valid. Reset to 0.
- No dirty bit, no data.

### B.2 Policies (all [REC] equivalent to `cache_sim()` [EXEC: bit-level model matches on all 7 traces])
- **Write-allocate** (D03, APPROVED). A write is looked up and handled exactly like a read: a write miss allocates the line via a memory line fetch. **No dirty bit, no writeback traffic, no write-through traffic.** This is a performance-model convention matching the Python reference [SRC]. It under-models memory traffic for output writes and is a stated limitation. Policy sensitivity [EXEC]: no-write-allocate would change miss rates materially (e.g. dw_a 0.77% → 5.65%, conv_a 3.36% → 2.01%); the policy must not be changed without changing the reference.
- **Hit on way `w`** (set `s`): `lru_way[s] <= ~w` (the other way becomes the victim candidate).
- **Fill into way `v`** (set `s`): `valid[s][v] <= 1; tag[s][v] <= tag; lru_way[s] <= ~v`.
- **Victim selection (made at miss-accept time, from state at that time):** way 0 if `valid[s][0]==0`; else way 1 if `valid[s][1]==0`; else `lru_way[s]`. (Invalid-way-first.)
- **LRU is updated only on a demand hit and on a demand fill.** A miss detection itself does not change `lru_way`. Because the cache is blocking, no other access can alter the set between victim selection and fill, so the victim chosen at accept time is still valid at fill time.
- Prefetch-fill insertion position and LRU write-port priority are deferred (open decision D08, M3).

### B.3 Blocking operation (D04, APPROVED)
One outstanding demand miss. While a miss is outstanding, `req_ready=0`, so no further request (hit or miss) is accepted: no hit-under-miss. Requests are served strictly in order.

### B.4 Reset and invalidation
- Synchronous reset `rst`, **active-high** [PROVISIONAL, REC: matches the Xilinx recommendation of synchronous active-high resets; confirm with owner].
- Reset clears: `valid`, `lru_way`, FSM (to IDLE), pending-miss registers, response register, all counters, sticky error flags.
- There is **no invalidate/flush operation** in M1; reset is the only way to invalidate. Details in §G.

---

## C. Demand interface

| Signal | Dir | Width | Meaning |
|---|---|---|---|
| `clk` | in | 1 | Rising-edge clock |
| `rst` | in | 1 | Synchronous, active-high |
| `req_valid` | in | 1 | Request present |
| `req_ready` | out | 1 | Cache can accept a request this cycle |
| `req_addr` | in | 32 | **Byte** address |
| `req_write` | in | 1 | 1 = write, 0 = read (identical lookup behaviour; counted separately) |
| `req_stream` | in | 2 | 0 IFM, 1 WGT, 2 OFM, 3 IRR; statistics only |
| `resp_valid` | out | 1 | One response-valid cycle per accepted request (adjacent response-valid cycles are allowed) |
| `resp_hit` | out | 1 | Valid only with `resp_valid`: 1 = the request hit at lookup |

**Definitions**
### C.0 Cycle vocabulary (used identically in §C–§H)
| Term | Meaning |
|---|---|
| **Cycle `N`** | The clock period closed by rising edge `N+1`. A signal "in cycle N" is the value present just before that edge. |
| **Event cycle** | The cycle in which a condition is true: acceptance cycle `A` (`req_valid && req_ready`), memory-acceptance cycle `R` (`mem_req_valid && mem_req_ready`), memory-response cycle `F` (`mem_rsp_valid`). |
| **Closing edge** | The rising edge ending the event cycle. **All state changes happen here**: valid/tag/LRU, FSM, pending registers, counters, response register, error flags. |
| **Visible cycle** | The cycle after the closing edge (`N+1`): registered values (FSM state, counters, response register, error flags) show their updated values. |
| **Acceptance cycle** | `A` for a demand request, `R` for a memory request. |
| **Response presentation cycle** | The cycle in which `resp_valid=1`: `A+1` for a hit, `F+1 = R+MEM_LAT+1` for a miss. |

Example: a hit accepted in cycle `A` changes `lru_way` and the counters at the edge closing `A`; the counters are visible in `A+1`, the same cycle in which `resp_valid=1` is presented.

### C.1 Definitions
- **Acceptance:** a request is accepted in cycle `A` iff `req_valid && req_ready && !rst` in cycle `A`. State changes caused by the request take effect at the edge closing `A`.
- **Stable payload:** once `req_valid=1` and not yet accepted, `req_valid`, `req_addr`, `req_write`, `req_stream` must not change (`req_valid` must not drop) until the cycle of acceptance. After acceptance the requester may change them freely. Checked by a testbench assertion; the RTL is not required to defend against violations.
- **`req_ready`:** `req_ready = (state == IDLE) && !rst`. It does not depend on `req_valid` (no combinational valid→ready path).
- **Ordering and identification:** in-order, no ID. The requester pairs responses with requests by order.
- **Response beats:** every accepted request produces **exactly one response-valid cycle** (one response beat), in the presentation cycle of §C.0. **Adjacent response-valid cycles are permitted** (e.g. consecutive hits accepted in `A` and `A+1` present responses in `A+1` and `A+2`; a miss response in `F+1` may be followed by a hit response in `F+2` for a request accepted in `F+1`). **No low cycle is required between responses.** At most one response beat can occur per cycle, because a hit response is created only by an acceptance (FSM IDLE) and a miss response only by a fill (FSM MISS_WAIT); the two cannot happen at the same edge.
- **Default clearing of the response register:** the response-valid register is cleared by default at every clock edge (`resp_q <= 0`) and set only by one of two events at that edge: acceptance of a hit (`resp_q <= 1, resp_hit_q <= 1`) or completion of a fill (`resp_q <= 1, resp_hit_q <= 0`). `resp_hit` is don't-care when `resp_valid=0` (implementation default 0).
- **Response is not backpressurable:** there is no `resp_ready`. The requester must be able to take `resp_valid` in the cycle it appears. [Integration note: if a future requester cannot guarantee this, a `resp_ready` must be added by a decision, not silently.]
- **During a miss:** `req_ready=0` in every cycle in which the FSM is `MISS_REQ` or `MISS_WAIT`, i.e. cycles `A+1 … F` (`F = R+MEM_LAT`). The fill completes at the edge closing `F`. **In cycle `F+1`, `resp_valid=1` and `req_ready=1`**; a new request can be accepted in cycle `F+1` (its state changes at the edge closing `F+1`) and its lookup sees the filled line.
- Any 32-bit address is legal; `req_write` and all four `req_stream` values are legal.

### C.2 Output equations and status outputs
Handshake outputs are functions of registered state and the current `rst`:

| Output | Equation |
|---|---|
| `req_ready` | `(state == IDLE) && !rst` |
| `mem_req_valid` | `(state == MISS_REQ) && !rst` |
| `resp_valid` | `resp_q && !rst` |
| `resp_hit` | `resp_hit_q` (meaningful only with `resp_valid`) |
| `cache_idle` | `(state == IDLE) && !resp_q && !rst` |
| `err_rsp_mismatch`, `err_rsp_unexpected` | registered sticky flags |

- **`cache_idle`** [PROVISIONAL]: high only when the cache is quiescent: FSM in IDLE **and no response is being presented in this cycle** (and `rst=0`). It is **low in the response presentation cycle even if the FSM is already IDLE** (e.g. cycle `F+1`, and `A+1` after a hit). It does not mean "no request is being accepted in this cycle". In a cycle with `cache_idle=1`, the counters already include every request accepted in earlier cycles, and all of those requests have completed (their response cycle has passed), so the F.1 invariants apply to the values sampled in that cycle.
- **`err_rsp_mismatch`** [PROVISIONAL]: sticky; set at the edge closing a cycle in which the controller is in `MISS_WAIT`, `rst=0`, `mem_rsp_valid=1` and `mem_rsp_line != pending_line`; the response is not used for a fill. Visible from the next cycle; cleared only by `rst`.
- **`err_rsp_unexpected`** [PROVISIONAL]: sticky; set at the edge closing a cycle in which `rst=0`, `mem_rsp_valid=1` and the FSM is `IDLE` or `MISS_REQ`; the response is ignored. Visible from the next cycle; cleared only by `rst`.
- Both flags are debug/protocol-checking aids, not functional outputs. The first cycle with `rst=1` may still show a flag set earlier (synchronous reset clears the register at the closing edge); a testbench samples flags before asserting reset.
- **Reset invariant:** while `rst=1`, `req_ready = mem_req_valid = resp_valid = cache_idle = 0`, so no demand acceptance, no memory-request acceptance and no response-valid cycle can occur in a reset cycle.

---

## D. Memory interface

| Signal | Dir (from cache) | Width | Meaning |
|---|---|---|---|
| `mem_req_valid` | out | 1 | Line-fill request present |
| `mem_req_ready` | in | 1 | Memory can accept this cycle |
| `mem_req_line` | out | 26 | **Line** address `= req_addr[31:6]`; not a byte address |
| `mem_rsp_valid` | in | 1 | Fill response present (one-cycle pulse) |
| `mem_rsp_line` | in | 26 | Line address of the response |

Reads only (no writebacks, per D03). No data bus.

- **Request acceptance:** accepted in cycle `R` iff `mem_req_valid && mem_req_ready`, with `mem_req_valid = (state == MISS_REQ) && !rst`. **Therefore a memory request cannot be accepted in a cycle with `rst=1`**: `mem_req_valid` is low in every reset cycle, even if `mem_req_ready` is high and the FSM is in `MISS_REQ`. The testbench memory model must additionally ignore (never start a transaction from) a request in a cycle with `rst=1`. Outside reset, `mem_req_valid` stays high with `mem_req_line` stable until accepted (same hold rule as §C).
- **Response timing:** for a request accepted in cycle `R`, the memory asserts `mem_rsp_valid` for **exactly one cycle, cycle `R + MEM_LAT`**, with `mem_rsp_line` equal to the requested line. `MEM_LAT >= 1`; `MEM_LAT = 0` is unsupported (would need a combinational request→response path).
- The memory handles one transaction at a time in M1; it may keep `mem_req_ready=0` while busy.
- **No response backpressure.** There is no `mem_rsp_ready`. The memory emits the pulse unconditionally.

### D.1 How the controller captures the response and why it cannot be lost [REC; consistency checked in the spec-level model, §H.3]
1. The cache issues `mem_req_valid` only in state `MISS_REQ`; on acceptance (cycle `R`) the FSM moves to `MISS_WAIT` at the edge closing `R`, so it **is in `MISS_WAIT` from cycle `R+1` onward**.
2. The earliest legal response cycle is `R+MEM_LAT >= R+1`. Hence the FSM is always already in `MISS_WAIT` in the response cycle. The response needs no buffer or skid register, and no response can arrive while the FSM is in any other state if the memory obeys the rule.
3. In `MISS_WAIT`, when `mem_rsp_valid` is seen in cycle `F` with `rst=0` (reset has priority): the controller compares `mem_rsp_line` with the **pending line register** (captured at miss acceptance). If equal, it fills at the edge closing `F` (§B.2) and returns to IDLE.
4. **Mismatch or unexpected response (protocol violation by the memory, never expected):**
   - `mem_rsp_valid` in `MISS_WAIT` with `mem_rsp_line != pending_line` → set sticky flag `err_rsp_mismatch`; **no fill**; stay in `MISS_WAIT`.
   - `mem_rsp_valid` in IDLE or `MISS_REQ` → set sticky flag `err_rsp_unexpected`; ignored.
   - Sticky flags are cleared only by `rst`. The testbench must fail on any error flag and must have a watchdog timeout (the mismatch case would otherwise hang).
   - [PROVISIONAL: error handling is a testbench/debug aid, not a functional feature.]
5. Memory model obligations (testbench-only module): one pulse per accepted request, never earlier or later than `R+MEM_LAT`, never without an accepted request, reset together with the cache (§G).

---

## E. Timing — exact cycle convention

Cycle numbering and "accept in cycle A" as in §C. Assumes the requester presents a request in cycle `A`. FSM states: `IDLE`, `MISS_REQ`, `MISS_WAIT` (the earlier review's FILL/RESP stages are not separate states; the fill happens at the closing edge of the response cycle and the response is a registered response-valid cycle; the five-module hierarchy is unchanged).

### E.1 Hit
| Cycle | Event |
|---|---|
| `A` | Request accepted. Tag/valid lookup is **combinational** in this cycle (tags/valid in LUTRAM or FFs; no registered-read RAM in M1). Hit determined. |
| edge closing `A` | `lru_way` updated, counters updated, `resp_valid`/`resp_hit=1` registered |
| `A+1` | `resp_valid=1`, `resp_hit=1`. `req_ready` remains 1, so **hits can be accepted back to back, one per cycle.** |

**Hit latency = 1 cycle** (acceptance to response).

### E.2 Miss
| Cycle | Event |
|---|---|
| `A` | Request accepted; combinational lookup finds a miss. |
| edge closing `A` | Victim way selected and registered; `pending_line` captured; counters (`misses`, etc.) updated; FSM → `MISS_REQ` |
| `A+1 … R` | `MISS_REQ`: `mem_req_valid=1`. `R >= A+1`; `R = A+1` if `mem_req_ready` is high. `req_ready=0`, `cache_idle=0`. |
| `R` | Memory accepts. `mem_reads` increments at the closing edge; FSM → `MISS_WAIT` |
| `R+1 … F` | `MISS_WAIT`, `req_ready=0`, `cache_idle=0` |
| `F = R + MEM_LAT` | `mem_rsp_valid=1` (memory pulse). Controller checks line, writes tag/valid, updates LRU, `fills++`, registers `resp_valid=1, resp_hit=0`, FSM → `IDLE` (all at the closing edge of `F`). |
| `F+1 = R+MEM_LAT+1` | **Response presentation cycle:** `resp_valid=1`, `resp_hit=0`. FSM is IDLE so `req_ready=1` (and `cache_idle=0`, because a response is being presented). A new request **can be accepted in cycle `F+1`**; its state changes at the edge closing `F+1` and its lookup sees the newly filled line. |

**Miss response latency = `R + MEM_LAT + 1 − A`**, which is `MEM_LAT + 2` when `mem_req_ready` is always high (`R = A+1`).
Next possible acceptance after a miss: cycle `A + MEM_LAT + 2` (ready-always case). After a hit: `A+1`.

### E.3 Worked example (test configuration `MEM_LAT = 4`, `mem_req_ready` always 1; LABELLED TEST CONFIGURATION, NOT A PHYSICAL CLAIM)
Miss accepted in cycle 0 (`A=0`), no further request presented until the end of the example, `R=1`, `F=5`, response presented in cycle 6.

| Cycle | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| FSM state during the cycle | IDLE | MISS_REQ | MISS_WAIT | MISS_WAIT | MISS_WAIT | MISS_WAIT | IDLE | IDLE |
| `req_ready` | 1 | 0 | 0 | 0 | 0 | 0 | **1** | 1 |
| `req_valid && req_ready` | accept (`A`) | – | – | – | – | – | next accept possible | – |
| `mem_req_valid` | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 |
| `mem_req_valid && mem_req_ready` | – | accept (`R`) | – | – | – | – | – | – |
| `mem_rsp_valid` | – | – | – | – | – | 1 (`F`) | – | – |
| `resp_valid` | 0 | 0 | 0 | 0 | 0 | 0 | **1** (`resp_hit=0`) | 0 |
| `cache_idle` | 1 | 0 | 0 | 0 | 0 | 0 | **0** | 1 |
| `cnt_misses` / `cnt_mem_reads` / `cnt_fills` visible | 0/0/0 | 1/0/0 | 1/1/0 | 1/1/0 | 1/1/0 | 1/1/0 | 1/1/1 | 1/1/1 |

Closing edges: edge closing 0 changes FSM→MISS_REQ and `misses`; edge closing 1 changes FSM→MISS_WAIT and `mem_reads`; edge closing 5 writes the tag/valid, updates LRU, increments `fills`, sets the response register, FSM→IDLE; edge closing 6 clears the response register (default clearing). If a request is accepted in cycle 6, cycle 7 would present a hit/miss-dependent response/FSM state instead of the idle column shown.

### E.4 Derived throughput formulas [REC, to be confirmed with Person 1]
Assume a requester that presents the next request as soon as `req_ready=1`, first accepted in cycle `A0`, and `mem_req_ready` always 1.
- **Acceptance spacing:** next acceptance is in `A+1` after a hit and in `R+MEM_LAT+1 = A+MEM_LAT+2` after a miss.
- **Last response presentation cycle** `= A0 + hits×1 + misses×(MEM_LAT+2)` (the last access's response latency equals its spacing, so the sum telescopes). `req_ready` is high in that cycle; `cache_idle` is high in the following cycle.
- If `mem_req_ready` has gaps, add `Σ (R − (A+1))` over all misses.
The spec-level model (§H.3) checks these formulas; the RTL testbench (test 16) shall check them on the trace runs. They are the figures Person 1's Python timing model must be able to reproduce (D09).

### E.5 Latency configurations (D06, APPROVED)
- `MEM_LAT` is a **configurable RTL parameter** (testbench memory model parameter; the cache itself has no latency parameter because it only waits for `mem_rsp_valid`).
- **Verification configurations (mandatory): `MEM_LAT ∈ {1, 2, 4, 8, 20}`.** `4` may be used as the default for quick tests. These are **verification settings only; they carry no physical-memory meaning and must not be quoted as memory latency.**
- **Evaluation configurations:** final evaluation shall use **multiple documented memory-latency scenarios**. A primary scenario may be chosen later, justified by the agreed memory-system assumptions. **No value is chosen or claimed in this document.** Verification and evaluation settings are kept as separate named sets (see §J, item 1).
- Ownership: Person 1 aligns the Python reference timing model with §E; Person 2 verifies that reward attribution and Evaluation Queue behaviour stay correct under all configurations; Person 3 provides RTL supporting these configurations (D06 points 6–8).

---

## F. Counters

All counters: **32-bit unsigned, reset to 0, wrap modulo 2^32 on overflow (no saturation, no overflow flag)**. M1 trace runs are far below 2^32 (largest is 569,856 accesses [EXEC]); a regression run exceeding 2^32−1 events is outside M1 scope. Counters are outputs of `cache_top` (flat ports, names PROVISIONAL), updated at the closing edge of the event cycle shown, so they are visible one cycle later (§C.0). `rst` clears them.

| Counter | Increments when |
|---|---|
| `cnt_demand_accesses` | a request is accepted (cycle `A`) |
| `cnt_demand_reads` / `cnt_demand_writes` | accepted request with `req_write=0` / `1` |
| `cnt_hits` | accepted request hits (cycle `A`) |
| `cnt_misses` | accepted request misses (cycle `A`) |
| `cnt_write_misses` | accepted write misses (cycle `A`); read misses = `misses − write_misses` (derived) |
| `cnt_stream_accesses[0..3]`, `cnt_stream_misses[0..3]` | the counter selected by `req_stream` at accept (cycle `A`) for every accepted request; `cnt_stream_misses[s]` also for a miss. **Canonical proposed per-stream counters.** No per-stream hit counter is implemented: `stream_hits[s] = stream_accesses[s] − stream_misses[s]` (derived) |
| `cnt_mem_reads` | memory request accepted (cycle `R`) |
| `cnt_fills` | matching response captured and line filled (cycle `F`) |
| `cnt_evictions` | a fill replaces a valid line (cycle `F`); invalid-way allocations = `fills − evictions` (derived) |

### F.1 Invariants (M1)
Counter values are as **visible** in the sampled cycle (§C.0).
1. `demand_accesses = hits + misses` — **holds in every cycle** (both updated at the same closing edge). Also `demand_accesses = demand_reads + demand_writes`, `Σ stream_accesses[s] = demand_accesses`, `Σ stream_misses[s] = misses`.
2. `fills = misses` and `mem_reads = misses` — **hold in every cycle in which `cache_idle=1`** (cache quiescent: FSM IDLE, no outstanding miss, no response being presented), provided no error flag is set. `rst` clears all counters together, so they hold again after a reset even if the reset interrupted a miss.
   While a miss is outstanding (`cache_idle=0`): `fills ≤ misses ≤ fills+1` and, per visible cycle for a miss accepted in `A`: `misses` is one higher from `A+1`; `mem_reads = misses − 1` in `A+1 … R` and `= misses` from `R+1`; `fills = misses − 1` in `A+1 … F` and `= misses` from `F+1`.
3. `evictions ≤ fills`; `fills − evictions ≤ 64` (at most one invalid-way allocation per line since reset).
- The equalities in 2 do not apply: while a miss is outstanding; in cycles with `rst=1`; or if an error flag is set (protocol violation).
- **Python equivalents** [SRC]: `cache_sim()` returns two `Counter`s keyed by stream: `tot[s]` (accesses) and `miss[s]` (misses); `demand_accesses = len(recs)`, `misses = sum(miss)`. **It provides no per-stream hit count.** The comparison field for RTL `stream_hits[s]` is `tot[s] − miss[s]` computed by the comparison script. Write misses, reads/writes and evictions are not returned by `cache_sim()`; the golden values below were computed by the review models [EXEC] and need an equivalent field from Person 1's log (Q1.4).

---

## G. Reset and exceptional behaviour

- **Reset type** [PROVISIONAL pending project-owner approval]: synchronous, active-high `rst`, applied to cache and memory model **together**.
- **Reset priority:** `rst=1` has priority over every other event in that cycle. In a reset cycle: no demand request is accepted (`req_ready=0`); no memory request is accepted (`mem_req_valid=0`, §D); a `mem_rsp_valid` is discarded (no fill, no error flag); no response-valid cycle is presented (`resp_valid=0`); `cache_idle=0`. Handshake outputs are gated combinationally by `!rst` (§C.2).
- **State cleared at the edge closing each reset cycle:** `valid[*][*]=0`, `lru_way[*]=0`, FSM→IDLE, `pending_line` and victim registers, response register (`resp_q`), error flags, all counters. Tags are not cleared (don't-care while invalid). The first access to every set after reset misses.
- **Reset during an outstanding miss** (`MISS_REQ` or `MISS_WAIT`): the miss is abandoned: no memory request is accepted if reset arrives while in `MISS_REQ` (even when `mem_req_ready=1`), no fill occurs, and no response-valid cycle is generated for it. A response that would have been presented in a reset cycle is cancelled. The requester must hold `req_valid=0` during reset and re-present any abandoned request afterwards.
- **Memory-model coordination:** the testbench memory model is reset by the same `rst`, at the same edge: it clears its transaction and any in-flight response, and never starts a transaction from a request seen in a reset cycle. One reset cycle suffices for both. A memory pulse coinciding with a reset cycle is discarded by the cache. If the memory were *not* reset, its late response would arrive in IDLE and set `err_rsp_unexpected`.
- **Spec-level check** [EXEC; model of this specification, not RTL]: `review_scripts/cycle_model_check.py` sweeps reset (1 and 3 cycles, first reset cycle 10…89, `MEM_LAT=4`, memory ready always and with random gaps) over `debug.trace`. The sweep covered a reset starting in IDLE, in `MISS_REQ` with `mem_req_ready` high, in `MISS_REQ` with `mem_req_ready` low, and in `MISS_WAIT` with the memory busy. In all runs no ready/valid/idle output was high during reset, no response was lost or mismatched, and the post-reset behaviour again satisfied all timing and counter checks. Whether the RTL honours the gating is tested only by directed tests 17 and 21 (not yet run).
- **Illegal / unsupported requests:** M1 has no exception mechanism. Unsupported (undefined behaviour, testbench-asserted): changing/dropping a request payload before acceptance; `X` on payload with `req_valid=1`; presenting requests in the reset cycle; a non-compliant memory (§D.1 item 4).
- **Address width:** 32 bits; `req_addr[31:0]` all significant; no truncation. In all supplied traces the highest address is `0x000ffff8` (irregular), so the top 12 address bits are always 0 [EXEC]. The tag is nevertheless 21 bits; a narrower tag would reduce storage but is not adopted (D11, open; mention in synthesis reports).
- **Line-crossing accesses:** the request carries **no size**; each request addresses exactly the line containing `req_addr`. **Line-crossing accesses are unsupported/unrepresentable in M1.** Trace conformance [SRC][EXEC]: all layer workloads use 2-byte elements (`elem=2` in every `LAYERS` entry); all 7 traces contain only even addresses (0 odd addresses across all 1,402,064 records, checked per file); the irregular generator draws offsets with `randrange(0, 64, 2)` (even, max 62) but **declares no access size** [SRC]. A 2-byte access never crosses a line in any trace. **A 4-byte access at offset 62 would cross a line**, and 10,064 of 20,000 irregular records (and ~50% of every trace) are not 4-byte aligned [EXEC], so the traces are valid only under the "≤ 2 B access" interpretation. This assumption must be stated wherever the traces are described and confirmed by Person 1 (Q1.3).

---

## H. RTL hierarchy and verification

### H.1 Hierarchy (preserved from review)
Synthesizable `rtl/`:
1. `cache_pkg.sv` — parameters and derived widths.
2. `cache_tag_array.sv` — valid + tag storage, 2-way combinational lookup, tag/valid write. Tags not reset.
3. `cache_lru.sv` — 1 bit/set; victim selection and update (kept separate because prefetch insertion policy will change only this block).
4. `cache_ctrl.sv` — FSM `IDLE/MISS_REQ/MISS_WAIT`, pending-line and victim registers, handshakes, counters, error flags.
5. `cache_top.sv` — wiring only.

**Testbench-only** `tb/`: `fixed_latency_mem.sv` (parameter `MEM_LAT`, optional ready gaps, resettable), `tb_cache_directed.sv` (directed tests, embedded reference model, assertions), `tb_trace_replay.sv` (reads `.trace`, skips `#` lines, per-access hit/miss log). These must never be synthesized.

### H.2 Directed verification plan
Self-checking; any failure reports the access index, address and expected-vs-actual. Tests marked ⟂ are run for each `MEM_LAT ∈ {1, 2, 4, 8, 20}`.

| # | Test | Expected / pass criterion |
|---|---|---|
| 1 | Reset and invalid lines: one access per set after reset | 32 misses, 0 hits |
| 2 ⟂ | Read hit: miss then same line | `resp_hit` 0, 1 |
| 3 ⟂ | Read miss timing | `resp_valid` at `R+MEM_LAT+1`; hit response at `A+1` |
| 4 | Same line, 100 accesses, varying offsets | 1 miss, 99 hits |
| 5 | Same set, three tags A, B, C | three misses; C evicts A |
| 6 | LRU: A,B,A,C then B; A,B,C then A | B misses; A misses |
| 7 | Invalid-way allocation | way 0 then way 1; `evictions=0` |
| 8 | Write hit | hit; LRU updated; `write` counters |
| 9 | Write miss | miss; line allocated; next read hits |
| 10 ⟂ | Backpressure: hold `req_valid` during miss, with `mem_req_ready` gaps | `req_ready=0` during miss; payload stable; one response per accept |
| 11 ⟂ | Identical hit/miss sequence across all latencies | sequences equal |
| 12 ⟂ | Sequential replay of `debug.trace` | 12,976 demands, 103 misses |
| 13 ⟂ | All 7 traces (below) | counters equal golden values; zero first-divergence |
| 14 | Miss rate | exact equality with golden counts |
| 15 | Seeded random (fixed seed logged; random `req_valid` gaps, `mem_req_ready` gaps) | equals embedded model |
| 16 ⟂ | Cycle accounting: total cycles vs `hits + misses×(MEM_LAT+2)` (ready always 1) | exact |
| 17 ⟂ | Reset during `MISS_WAIT` (memory busy), and reset in the response presentation cycle `F+1` | no fill after reset, no stray response or error flag; counters/valid cleared; the first access after reset misses |
| 18 | Memory protocol faults (testbench-injected): mismatched line, unexpected response | corresponding sticky flag set; no fill/state corruption |
| 19 | Invariants F.1: `hits+misses==demands` in every cycle; `fills==misses==mem_reads` in every cycle with `cache_idle=1` | hold |
| 20 | Assertions: payload stability, one response-valid cycle per accepted request, no `resp_valid` without acceptance, no `req_ready`/`mem_req_valid`/`resp_valid`/`cache_idle` while `rst=1` | no violation |
| 21 ⟂ | **Reset in `MISS_REQ`:** (a) hold `mem_req_ready=1`, assert `rst` in the cycle the FSM is in `MISS_REQ`; (b) hold `mem_req_ready=0` so the FSM stays in `MISS_REQ`, assert `rst`. Reset lengths 1 and 3 cycles; memory model reset by the same `rst` | A checker asserts that `mem_req_valid && mem_req_ready` **never occurs in a cycle with `rst=1`** (`mem_req_valid=0` in every reset cycle); the memory model starts no transaction; no response arrives later; counters 0; `err_*` flags 0; the first access after reset misses and completes at the normal latency |
| 22 | **Adjacent responses:** N consecutive hits presented back to back; and a miss followed immediately by a hit accepted in `F+1` | one response-valid cycle per accepted request, each in its own presentation cycle (`A+1` for hits); adjacent response-valid cycles with no low cycle between; response-valid count equals accepted count |
| 23 | **`cache_idle` semantics:** sample around hits and misses | low in `A+1` after a hit and in `F+1` after a miss (response presented) even though FSM is IDLE; low in `A+1 … F`; high in the cycle after the last response; counters satisfy F.1 whenever it is high |

Tests 21–23 were added in v0.2. Acceptance for M1: all tests above pass in an installed simulator, commands and logs archived. **None has been run** (no RTL exists).

### H.3 Specification-level evidence (NOT RTL verification)
`review_scripts/cycle_model_check.py` (v0.2) is an executable **Python model of this specification plus a checker**. It does not read, simulate or verify any RTL, waveform or implementation, and it is neither the Python reference model nor a hardware result. Its purpose is to check that the rules written here are internally consistent and that the formulas follow from them. Its checks (assertions; the repaired script has no unconditional assertion):
- per-access hit/miss equals an independent list-LRU model; hit response in `A+1`; miss response in `R+MEM_LAT+1`;
- `req_ready=0` and `cache_idle=0` in `A+1 … F`; `resp_valid=1`, `req_ready=1`, `cache_idle=0` in `F+1`; `mem_req_valid=1` in `A+1 … R`;
- acceptance spacing (`A+1` after a hit; `R+MEM_LAT+1` after a miss); one response-valid cycle per accepted request; adjacent response cycles occur;
- end-to-end elapsed cycles: last response cycle `= A0 + hits + misses×(MEM_LAT+2) + Σ(R−(A+1))`;
- final quiescent state, `cache_idle` high the cycle after the last response, no later activity; counter invariants in every cycle and at every `cache_idle=1` cycle;
- reset sweep with gated handshake outputs (§G) and random `mem_req_ready` gaps;
- a **negative self-test**: three deliberately broken timing variants and a wrong `MEM_LAT` constant must be rejected by the checker.

Execution record [EXEC; spec-level model only]: negative self-test passed; all checks passed for `MEM_LAT ∈ {1, 2, 4, 8, 20}`, with `mem_req_ready` always high and with random gaps, on `debug` (103 misses), `fc_a` (552), `dw_a` (573) and `irregular` (19,925); the reset sweep passed. conv_a, conv_b and conv_1x1 were not run through this checker. These miss counts match the golden values in §H.4 but they come from the same family of Python models and say nothing about RTL.

### H.4 Trace regression targets (golden values) [EXEC — Python models only; not RTL]
No prefetch, 4 KiB 2-way 64 B LRU, write-allocate. Produced by the unmodified `trace_analysis.py` and reproduced exactly by an independent bit-level model (tag `addr[31:11]`, set `addr[10:6]`, 1 LRU bit/set, invalid-way-first) in the M1 review. Comparison against Person 1's own report tables is **[UNV]** (not supplied).

| Trace | Demands | Reads | Writes | Misses | Miss rate | Write misses | Valid-line evictions |
|---|---:|---:|---:|---:|---:|---:|---:|
| debug | 12,976 | 12,720 | 256 | 103 | 0.79% | 39 | 89 |
| conv_a | 569,856 | 565,760 | 4,096 | 19,136 | 3.36% | 4,096 | 19,072 |
| conv_b | 283,904 | 282,880 | 1,024 | 32,259 | 11.36% | 280 | 32,195 |
| conv_1x1 | 407,680 | 401,408 | 6,272 | 15,149 | 3.72% | 2,441 | 15,085 |
| dw_a | 74,816 | 70,720 | 4,096 | 573 | 0.77% | 252 | 509 |
| fc_a | 32,832 | 32,768 | 64 | 552 | 1.68% | 16 | 488 |
| irregular | 20,000 | 17,936 | 2,064 | 19,925 | 99.62% | 2,059 | 19,861 |

Per-stream miss counts (from the script, 4 KiB): debug s0:39 s1:25 s2:39; conv_a s0:13360 s1:1680 s2:4096; conv_b s0:30720 s1:1259 s2:280; conv_1x1 s0:12645 s1:63 s2:2441; dw_a s0:256 s1:65 s2:252; fc_a s0:24 s1:512 s2:16; irregular s3:19925 [EXEC].
Trace files: supplied names carry ` (1)` suffixes for `fc_a`, `irregular`, `trace_gen`, `TRACE_FORMAT`; regeneration with `trace_gen.py` reproduces all 7 traces byte-for-byte [EXEC]. Regression scripts should use normalised names (Q1.5).

---

## I. Interaction with later milestones (informational, no M1 implementation)
- Future fill notice must distinguish demand/prefetch (needs a response tag; not added in M1). Prefetched-line metadata will be a separate per-line array so base behaviour is unchanged.
- Demand/prefetch arbitration: demand priority with a single memory transaction at a time is the candidate; not decided here.
- The memory-response capture rule in §D.1 (FSM already waiting; no buffering) is valid only while there is one outstanding request. Multiple outstanding transactions (prefetch) require a decision on response buffering.

---

## J. Open decisions and review items

1. **Latency naming (D06):** create two named sets: `VERIF_MEM_LAT = {1,2,4,8,20}` (decided) and `EVAL_MEM_LAT_SCENARIOS` (TBD; owner of the justification TBD by ChatGPT/Person 1).
2. **PROVISIONAL, need project-owner approval:** active-high synchronous `rst`; reset priority and gated handshake outputs (§C.2, §G); `cache_idle`, `err_rsp_mismatch`, `err_rsp_unexpected` status outputs (§C.2); flat counter port names; mismatch behaviour (no fill, stay in `MISS_WAIT`); registered 1-cycle hit response; combinational tag lookup (consequence: tags/valid in LUTRAM/FF, not block RAM).
3. D08 prefetch-fill LRU insertion/port priority (deferred to M3). D11 address/tag width. D12 trace file naming.
4. Everything for Persons 1 and 2: see the decision log (`DECISIONS_AND_OPEN_QUESTIONS.md`, Q1.x / Q2.x).

### Specification review checklist
- [ ] Geometry, bit slices and RTL parameters match `cache_sim()` (§A, §B).
- [ ] LRU rules (hit, fill, victim) unambiguous and equal to the reference.
- [ ] D02 tag-only statement present; no synthesis-area claim for a "complete cache".
- [ ] D03 write-allocate, no dirty/writeback/write-through traffic stated, with the limitation.
- [ ] Cycle convention (§E) agreed: hit `A+1`; miss `R+MEM_LAT+1`; `MEM_LAT ≥ 1`.
- [ ] Response capture argument (§D.1) accepted; no response can be lost; error flags acceptable.
- [ ] `req_ready` definition, payload stability, no `resp_ready` accepted.
- [ ] §C/§E agree: `req_ready=0` in `A+1 … F`; in `F+1` `resp_valid=1` and `req_ready=1`; new request may be accepted in `F+1`.
- [ ] No handshake (demand accept, memory-request accept, response-valid cycle) can occur while `rst=1`; `mem_req_valid = (state==MISS_REQ) && !rst`.
- [ ] Response beats: one response-valid cycle per accepted request; adjacent cycles allowed; default clearing of the response register.
- [ ] `cache_idle` definition (low in the response presentation cycle) accepted; status flag definitions accepted.
- [ ] Per-stream counters: only `stream_accesses`/`stream_misses`; `stream_hits` derived.
- [ ] §C.0 vocabulary (event cycle / closing edge / visible cycle) applied consistently in tables and tests.
- [ ] Counter definitions, 32-bit wrap, invariants and their conditions accepted.
- [ ] Reset semantics, memory-model coordination accepted.
- [ ] Line-crossing / ≤2 B access assumption confirmed by Person 1.
- [ ] Latency sets (verification vs evaluation) separated; no physical latency claim.
- [ ] Evidence labels correct: golden values are Python results, not RTL.
- [ ] Verification plan §H.2 covers every behaviour above.
- [ ] Missing sources (integration contract, RL spec, EQ model, standalone simulator) acknowledged as uninspected.
