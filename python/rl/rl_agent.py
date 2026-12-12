
"""
rl_agent.py: first run of the RL prefetcher agent on one trace (RL spec v0.1, Section 7).

What it does:
- Reads a trace file record by record.
- Generates an RL state for each event.
- Selects a prefetch action.
- Uses the Evaluation Queue (EQ) to calculate rewards.
- Learns using SARSA.

There is no actual cache yet: accepted prefetches are assumed to fill instantly.

Run:
python rl_agent.py "path_to_trace_file"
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


def run(path, report_every=10000):
    qtable = QTable()
    eq = EQ(EQ_DEPTH, q=qtable.q)
    states = StateGen()
    lfsr = SEED

    events = 0
    window = Counter()
    history = []

    for kind, stream, addr, line in load(path):

        # Check whether this demand access matches a previous prefetch.
        if eq.match(line):
            window["useful"] += 1

        # Generate the current RL state.
        state = states.observe(stream, line)

        # The first events may not have enough history to generate a state.
        if state is None:
            continue

        # Select an action using exploration or the best known Q-value.
        lfsr = lfsr_step(lfsr)

        if explore_test(lfsr):
            action = explore_action(lfsr, NUM_ACTIONS)
        else:
            action = qtable.best_action(state)

        # Convert the selected action into a prefetch offset.
        offset = OFFSETS[action]
        target = line + offset

        # Determine whether the prefetch can be accepted.
        outcome = classify_outcome(
            offset,
            line,
            False,
            False,
            eq.pending_line(target),
            False
        )

        # Insert the decision into the Evaluation Queue.
        eq.insert(state, action, target, outcome)

        # Simplified model: accepted prefetches fill instantly.
        if outcome == ACCEPTED:
            eq.fill(target)
            window["issued"] += 1

        events += 1

        # Save statistics after every reporting interval.
        if events % report_every == 0:
            history.append(
                (events, window["issued"], window["useful"])
            )
            window.clear()

    # NEW: Include the remaining events after the last full interval.
    if window["issued"] or window["useful"]:
        history.append(
            (events, window["issued"], window["useful"])
        )

    return qtable, eq, history, events


if __name__ == "__main__":

    if len(sys.argv) < 2:
        print('Usage: python rl_agent.py "path_to_trace_file"')
        sys.exit(1)

    qtable, eq, history, events = run(sys.argv[1])

    # NEW: Drain the EQ BEFORE printing the Q-table.
    # This allows the final pending learning updates to happen first.
    eq.drain()

    print("events:", events)
    print()
    print("events  issued  useful  useful/issued")

    for e, issued, useful in history:
        percentage = 100 * useful / issued if issued else 0
        print(e, issued, useful, "%.0f%%" % percentage)

    print()
    print("Final Q-table values after EQ drain:")

    for s in (36, 39, 70):
        print(
            "state", s,
            qtable.row(s),
            "best offset", OFFSETS[qtable.best_action(s)]
        )
