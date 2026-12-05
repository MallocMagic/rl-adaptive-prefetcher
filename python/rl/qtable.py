"""Q-table (RL spec v0.1, Section 6). Raw values: reward x 64, initial value 2.0 = 128.

The table is a dict {(state, action): value}. Missing entries read as the initial value,
so it can be passed to eq_model.EQ(q=table.q) and shared with the SARSA update.
"""
from actions import NUM_ACTIONS

Q0 = 128


class QTable:
    def __init__(self, num_states=256, num_actions=NUM_ACTIONS):
        self.num_states = num_states
        self.num_actions = num_actions
        self.q = {}

    def get(self, state, action):
        return self.q.get((state, action), Q0)

    def row(self, state):
        return [self.get(state, a) for a in range(self.num_actions)]

    def best_action(self, state):
        """Argmax over the row. Ties go to the lowest action code."""
        row = self.row(state)
        return row.index(max(row))

    def dump(self):
        """One row per state, as the final Q-table dump of the golden log."""
        return [self.row(s) for s in range(self.num_states)]
