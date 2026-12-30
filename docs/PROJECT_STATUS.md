# Project Status

## Project

**Title:** RL-Based Adaptive Prefetcher for Edge Medical-Imaging AI Inference

**Stage:** Milestone 1 (demand-only cache) implemented and tested in simulation; team approval pending

**Primary objective:** Develop and evaluate a lightweight hardware prefetcher using online tabular SARSA reinforcement learning against a no-prefetch baseline and a stride-prefetching baseline.

## Current Environment

- OS: Fedora Linux 44
- Python: 3.14.8
- Git: 2.56.0
- Verilator: 5.046
- Icarus Verilog: 13.0
- GNU Make: 4.4.1
- G++: 16.2.1
- Vivado: Not currently detected in PATH
- Repository: Local repository; no remote configured or required yet

Tool versions describe the environment at the time this file was written.
Recheck them if the environment changes.

## Scope Boundaries

The initial system is a simplified cache/memory model driven by documented
or generated CNN-style inference memory-access traces.

The project does not currently claim to implement or evaluate a complete CPU,
GPU, SoC, coherent multicore system, or full medical-imaging inference pipeline.

Potential metrics include:
- Cache miss rate
- Prefetch accuracy and coverage
- Prefetch timeliness
- Modeled stall cycles or AMAT under documented assumptions
- Unused prefetched-line evictions and cache pollution
- RTL resource use and timing, if a supported synthesis flow is available

Modeled cache metrics must not be presented as proof of end-to-end inference
speedup or energy savings.

## Team Roles

- Person 1: Trace generation, Python baseline simulator, stride baseline,
  experiments, comparison scripts, and report contributions.
- Person 2: RL state/action/reward specification, Python SARSA reference,
  RL simulator mode, Q-table/action-selection logic, SARSA RTL, and tests.
- Person 3: Cache subsystem, prefetch datapath and integration, fill tracking,
  verification, and integrated hardware evaluation.

These roles and the boundaries between modules must be confirmed by the team.

## Current Milestone

Milestone 1: demand-only cache RTL. Implemented and verified in simulation on 2026-12-30; see
[M1_CACHE.md](M1_CACHE.md). It follows a working baseline that the team has not approved yet
([TEAM_DECISIONS.md](TEAM_DECISIONS.md)). It has not been synthesized.

## Milestone 0: Environment and Interface-Contract Preparation

Completed:
- Python and Git available.
- Verilator and Icarus Verilog installed and version-checked.
- GNU Make and G++ installed and version-checked.
- Local Git repository initialized on branch `main`.
- Initial directory structure created.
- Initial documentation committed.

Not yet completed:
- Cache/memory interface contract approved.
- Cache parameters and memory timing approved.
- RL and reward/update interfaces approved.
- Team ownership and schedule conflicts resolved.
- Vivado availability and target-device compatibility confirmed.

## Next Actions

1. Review the M1 working baseline and open decisions with the team and supervisors.
2. Approve a versioned cache/interface contract.
3. Agree the `MEM_LAT` values and demand spacing with Person 1 and regenerate the baselines.
4. Define multi-request tracking (one demand plus two prefetches) before starting the
   prefetch milestone.
