"""
rl_agent.py: run of the RL prefetcher agent on one trace (RL spec v0.1, Sections 7, 13 and 14).

What it does:
- Reads a trace file record by record.
- Generates an RL state for each event.
- Selects a prefetch action.
- Uses the Evaluation Queue (EQ) to calculate rewards.
- Learns using SARSA.
- Optionally writes the golden log (one row per event) and the final Q-table dump.

There is no actual cache yet: accepted prefetches are assumed to fill instantly.

Run:
python rl_agent.py conv_a.trace
python rl_agent.py conv_a.trace --log logs\\golden_conv_a.csv --qdump logs\\qtable_conv_a.txt
"""

import sys
from collections import Counter

from actions import OFFSETS, NUM_ACTIONS
from eq_model import EQ, classify_outcome, ACCEPTED
from lfsr import SEED, lfsr_step, explore_test, explore_action
from qtable import QTable
from state_gen import StateGen
from trace_io import load

EQ_DEPTH = 16

# Golden log columns. The first 11 describe the decision made at an event.
# The last 8 describe an EQ entry that retired during that event (empty if none)
# or, for the rows written at the end of the pass, during the drain (drain = 1).
HEADER = ("event_idx,stream,line,d1,d2,state,explore,action,offset,pf_line,outcome,"
          "ret_s1,ret_a1,ret_r1,ret_s2,ret_a2,ret_q_old,ret_q_new,ret_drain")


def retirement_fields(ret):
    """Turn a retirement record from the EQ into the 8 log columns."""
    if ret is None:
        return [""] * 8
    return [ret["s1"], ret["a1"], ret["r1"], ret["s2"], ret["a2"],
            ret["q1_old"], ret["q1_new"], int(ret["drain"])]


def write_qdump(qtable, path):
    """One line per state (0..255): the 12 Q-values as 4-digit hex (16-bit two's complement)."""
    with open(path, "w", newline="\n") as f:
        for state in range(qtable.num_states):
            f.write(" ".join("%04X" % (v & 0xFFFF) for v in qtable.row(state)) + "\n")


def run(path, report_every=10000, log_path=None):
    qtable = QTable()
    eq = EQ(EQ_DEPTH, q=qtable.q)
    states = StateGen()
    lfsr = SEED

    events = 0
    window = Counter()
    history = []

    log = open(log_path, "w", newline="\n") if log_path else None
    if log:
        log.write(HEADER + "\n")

    for kind, stream, addr, line in load(path):

        # Check whether this demand access matches a previous prefetch.
        if eq.match(line):
            window["useful"] += 1

        # Generate the current RL state. None means this record is not an event
        # (the stream is still in the same cache line as before), so nothing is decided.
        state = states.observe(stream, line)
        if state is None:
            continue

        # Select an action using exploration or the best known Q-value.
        lfsr = lfsr_step(lfsr)
        explore = explore_test(lfsr)
        if explore:
            action = explore_action(lfsr, NUM_ACTIONS)
        else:
            action = qtable.best_action(state)

        # Convert the selected action into a prefetch offset.
        offset = OFFSETS[action]
        target = line + offset

        # Determine whether the prefetch can be accepted.
        outcome = classify_outcome(offset, line, False, False, eq.pending_line(target), False)

        # Insert the decision into the Evaluation Queue. If the queue was full, the oldest
        # entry retires inside insert and the SARSA update runs. Remember if that happened.
        rows_before = len(eq.log)
        eq.insert(state, action, target, outcome)
        ret = eq.log[-1] if len(eq.log) > rows_before else None

        # Simplified model: accepted prefetches fill instantly.
        if outcome == ACCEPTED:
            eq.fill(target)
            window["issued"] += 1

        if log:
            fields = [events, stream, line, states.d1[stream], states.d2[stream], state,
                      int(explore), action, offset, target, outcome] + retirement_fields(ret)
            log.write(",".join(str(x) for x in fields) + "\n")

        events += 1

        # Save statistics after every reporting interval.
        if events % report_every == 0:
            history.append((events, window["issued"], window["useful"]))
            window.clear()

    # Include the remaining events after the last full interval.
    if window["issued"] or window["useful"]:
        history.append((events, window["issued"], window["useful"]))

    # End of the pass: drain the EQ (spec Section 13). Retire the remaining entries in order.
    # Each updates with the entry behind it. The last entry has no successor and is discarded.
    rows_before = len(eq.log)
    eq.drain()
    if log:
        for ret in eq.log[rows_before:]:
            log.write(",".join(str(x) for x in [""] * 11 + retirement_fields(ret)) + "\n")
        log.close()

    return qtable, eq, history, events


def parse_args(argv):
    usage = 'Usage: python rl_agent.py "trace_file" [--log log.csv] [--qdump qtable.txt]'
    if len(argv) < 2:
        print(usage)
        sys.exit(1)
    path, log_path, qdump_path, i = argv[1], None, None, 2
    while i < len(argv):
        if argv[i] == "--log" and i + 1 < len(argv):
            log_path = argv[i + 1]
            i += 2
        elif argv[i] == "--qdump" and i + 1 < len(argv):
            qdump_path = argv[i + 1]
            i += 2
        else:
            print(usage)
            sys.exit(1)
    return path, log_path, qdump_path


if __name__ == "__main__":
    path, log_path, qdump_path = parse_args(sys.argv)

    qtable, eq, history, events = run(path, log_path=log_path)

    print("events:", events)
    print()
    print("events  issued  useful  useful/issued")
    for e, issued, useful in history:
        percentage = 100 * useful / issued if issued else 0
        print(e, issued, useful, "%.0f%%" % percentage)

    print()
    print("Final Q-table values after EQ drain:")
    for s in (36, 39, 70):
        print("state", s, qtable.row(s), "best offset", OFFSETS[qtable.best_action(s)])

    # Sanity check from the spec: a pass with n events performs exactly n - 1 updates.
    updates = eq.stats["updates_in_run"] + eq.stats["updates_drain"]
    print()
    print("updates:", updates, "(events - 1 =", events - 1, ")",
          "| in run:", eq.stats["updates_in_run"], "| drain:", eq.stats["updates_drain"],
          "| discarded:", eq.stats["discarded"])

    if qdump_path:
        write_qdump(qtable, qdump_path)
        print("Q-table dump written to", qdump_path)
    if log_path:
        print("golden log written to", log_path)
