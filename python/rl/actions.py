"""Action table (RL spec v0.1, Section 5). Action code -> prefetch offset in lines."""
OFFSETS = [0, 1, 2, 3, 4, 6, 7, 8, 12, 16, 18, 24]   # code 0 = no prefetch
NUM_ACTIONS = len(OFFSETS)
