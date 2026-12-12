
# def classify_delta(delta):
#     """
#     Convert a non-zero memory line delta into one of 8 classes.

#     Delta classes:
#     0: +1
#     1: +2 to +5
#     2: +6
#     3: +7
#     4: +8
#     5: +9 to +63
#     6: -1 to -8
#     7: -9 or lower
#     """

#     if delta == 0:
#         raise ValueError("Delta must be non-zero")

#     if delta == 1:
#         return 0

#     elif 2 <= delta <= 5:
#         return 1

#     elif delta == 6:
#         return 2

#     elif delta == 7:
#         return 3

#     elif delta == 8:
#         return 4

#     elif 9 <= delta <= 63:
#         return 5

#     elif -8 <= delta <= -1:
#         return 6

#     elif delta <= -9:
#         return 7

#     else:
#         raise ValueError("Positive delta greater than 63 is not defined in Spec v0.1")




# gpt implementation:

"""State-model helpers for RL Prefetcher Specification v0.1.

This module reuses delta_class.py so there is only one implementation
of delta classification. It also provides the 8-bit state encoder.
"""

from delta_class import delta_class


def classify_delta(delta):
    """Classify a non-zero cache-line delta using the RL spec v0.1 rules."""
    if delta == 0:
        raise ValueError("Delta must be non-zero")

    return delta_class(delta)


def encode_state(stream, d1, d2):
    """Encode stream and its two delta classes into an 8-bit RL state.

    state = (stream << 6) | (d1 << 3) | d2

    stream: 0 to 3
    d1, d2: 0 to 7
    """
    if not 0 <= stream < 4:
        raise ValueError("stream must be between 0 and 3")

    if not 0 <= d1 < 8:
        raise ValueError("d1 must be between 0 and 7")

    if not 0 <= d2 < 8:
        raise ValueError("d2 must be between 0 and 7")

    return (stream << 6) | (d1 << 3) | d2
