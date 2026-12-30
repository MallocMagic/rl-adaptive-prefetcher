# Team Decisions and Open Questions

**Status:** Initial decision log  
**Rule:** An item is not approved merely because a proposed answer appears here.

## Decision Log

| ID | Question | Proposed owner(s) | Status |
|---|---|---|---|
| D01 | Confirm cache capacity, associativity, line size, and replacement policy. | All; Person 3 coordinates | Open |
| D02 | Define cache read/write behavior and write policy. | Person 3; team review | Open |
| D03 | Define demand request/response handshake and backpressure. | Person 3; team review | Open |
| D04 | Fix memory latency, request acceptance, and response ordering. | Person 3; team review | Open |
| D05 | Confirm maximum outstanding demand misses. | Person 3; team review | Open |
| D06 | Define prefetch queue-full, duplicate, and demand-priority behavior. | Person 3; Person 2 review | Open |
| D07 | Define fill metadata, prefetch usefulness, and unused-eviction accounting. | Person 3; Person 2 review | Open |
| D08 | Agree on state/action/reward encodings and the RL module interface. | Person 2; Person 3 review | Open |
| D09 | Decide who owns the Evaluation Queue and reward/update datapath. | Person 2 and Person 3 | Open |
| D10 | Resolve the stride RTL delivery deadline and fallback ownership. | Person 1, Person 3, team | Open |
| D11 | Resolve the cache-specification deadline conflict. | All | Open |
| D12 | Define the trace format and address-width assumptions. | Person 1; team review | Open |
| D13 | Confirm target FPGA, legitimate Vivado access, and evaluation plan. | All; supervisor input if needed | Open |
| D14 | Validate the claimed research contribution against prior work. | All; supervisor input | Open |

## M1 Working Baseline (2026-12-30)

M1 (demand-only cache) is implemented against a working baseline so that work can proceed.
**Nothing in this section is a team or supervisor approval**, and D01-D14 above stay Open.
Sources: `INTEGRATION_CONTRACT_v0.1.pdf` (draft, "proposal only"), Person 2's answers as
relayed by Person 3, Person 1's `cache_sim.py` package, and the M1 architecture proposal v0.5
(not stored in this repository). Behaviour as built: [M1_CACHE.md](M1_CACHE.md).

### Confirmed by Person 2

These are Person 2's answers. Items that also concern Person 1 still need Person 1's agreement.

| Topic | Answer | Related |
|---|---|---|
| RL event cycle 0 | The demand acceptance cycle `A_n` | D04, D08 |
| Demand spacing | At least 8 cycles between demand acceptances in all modes. Enforced by the replay driver; the cache itself may support back-to-back hits. | D03 |
| `MEM_LAT` | Main value 32; sweep 16, 32, 64 | D04 |
| Miss latency | Response `MEM_LAT + 2` cycles after acceptance | D04 |
| M1 tracker | One entry is sufficient | D05 |
| Fill event | Keep the interface `valid`, `line[25:0]`, `is_prefetch` | D07 |
| Reset and flush | Reset clears everything. Flush clears the cache and preserves the Q-table and LFSR. | D03, D08 |
| Next pass | Starts only after the cache flush **and** the EQ drain are complete | D08, D09 |
| Future concurrency | One demand plus two prefetches outstanding (see Deferred) | D05, D06 |

### Proposed working baseline (Person 3, used by the M1 RTL)

| ID | Working interpretation | Reason |
|---|---|---|
| W1 | Miss timing: accept in `A`, memory request in `A+1`, memory response and fill in `A+1+MEM_LAT`, demand response in `A+MEM_LAT+2`. Hit response in `A+1`. | v0.5 gave `MEM_LAT + 1` (response in the fill cycle). Person 2 and `cache_sim.py` both use `MEM_LAT + 2`. The extra cycle is the registered response after the fill. `MEM_LAT` itself still means memory acceptance to memory response. |
| W2 | A new demand can be accepted in the cycle of the previous response, so hits can be accepted every cycle. **Replaces the "no overlap" rule of v0.5 (P0-08).** | The rule existed because a demand accepted in the fill cycle would miss the line being filled. With W1 the fill is visible one cycle before the response, so that hazard cannot occur. This is also the acceptance rule of `cache_sim.py`. |
| W3 | The fill event is asserted in the fill cycle `t`; the line and any state updated from the event are visible from `t+1` | RL specification section 9 |
| W4 | `fill_is_prefetch` (1 bit) instead of the four fill classes of v0.5 | Interface confirmed by Person 2 |
| W5 | 4 KiB, 2-way, 32 sets, 64-byte lines, LRU, write-allocate, writes treated as reads, no write-back traffic, one outstanding miss | Contract sections 5 and 6.1 |
| W6 | Tag-only cache: no line data is stored | v0.5 P0-16; no trace or reference model carries data |
| W7 | Byte address on the subsystem port, 26-bit line address inside | Contract section 3 |

### Still requiring team or supervisor approval

- D01-D05, D07 and D12 as used by the baseline above (contract section 11 is unsigned).
- Tag-only storage and "writes treated as reads" as project scope (supervisor).
- **`MEM_LAT` values (Person 1).** `cache_sim.py` calls {1, 2, 4, 8, 20} the "approved set" with
  default 4, and its baselines use those values. No approval is recorded here, and Person 2's
  values are 16/32/64. The baselines need to be regenerated once the values are agreed.
- **Spacing in the simulator (Person 1).** `cache_sim.py` has no 8-cycle demand spacing: it issues
  the next demand in the cycle of the previous response.
- **Spacing after a miss (Persons 1 and 2).** "At least 8 cycles between acceptances" does not say
  when the demand after a miss is issued. The contract metric "demands x spacing + stall cycles"
  implies 7 cycles after the miss response; `max(A+8, response)` would give fewer total cycles.
  The replay testbench takes the gap as an argument and is checked with 7. This affects reported
  cycle counts, not the cache.

### Deferred to M2 or later

- Multi-request tracking for one demand plus two prefetches: IDs, issue order, merging, promotion.
  To be resolved before the prefetch milestone.
- Prefetch queue and filter, duplicate probe, prefetched-line marker, EQ, reward, RL agent.
- The pass sequencer that waits for flush and EQ drain. M1 provides `flush_done` only.
- The 16 KiB 4-way sensitivity configuration (contract section 6.1). The RTL is 2-way only and
  rejects other values.

## Schedule Conflicts to Resolve

### Stride baseline

The current team plan places the Person 3 fallback takeover of stride RTL at
Week 10 if Person 1 has not delivered it. The Person 3 weekly plan expects
stride integration by Week 8.

The team must agree whether:
- Person 1 owns delivery by Week 8, with Person 3 responsible for integration;
- Person 3 takes over implementation at an earlier agreed trigger; or
- the schedule is revised.

Do not silently transfer implementation ownership.

### Cache specification

One plan places cache specification work in Week 3, while the Person 3 plan
starts cache-contract work in Week 1. Agree on a single milestone and
distinguish an initial draft from an approved specification.

## Research Novelty

The use of reinforcement learning, SARSA, FPGA RTL, or CNN-style traces alone
does not establish novelty. Prior work, including Pythia, must be examined.

The team should identify a specific, testable contribution and support it
with a literature review and reproducible measurements. Do not claim novelty
or superiority before the evidence supports it.

## Decision Record Template

For each resolved item, record:

- ID:
- Decision:
- Alternatives considered:
- Reason:
- Owner:
- Approvers:
- Date:
- Documents or modules affected:
- Verification required:

## Meeting Rule

Keep unresolved questions visible. Record the final agreement, not merely
the first suggestion. Update the specification and tests whenever an approved
decision changes observable behavior.
