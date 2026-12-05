"""16-bit LFSR and exploration helpers (RL spec v0.1, Sections 7 and 11)."""
SEED = 0xACE1


def lfsr_step(s):
    """One step: shift right, new top bit = XOR of bits 0, 2, 3 and 5."""
    bit = ((s >> 0) ^ (s >> 2) ^ (s >> 3) ^ (s >> 5)) & 1
    return (s >> 1) | (bit << 15)


def explore_test(s):
    """Explore when the low 6 bits are zero (epsilon = 1/64)."""
    return (s & 0x3F) == 0


def explore_action(s, num_actions):
    """Random action from LFSR bits 13..6, scaled to 0..num_actions-1 (no modulo)."""
    r8 = (s >> 6) & 0xFF
    return (r8 * num_actions) >> 8
