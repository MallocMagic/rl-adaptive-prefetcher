
def classify_delta(delta):
    """
    Convert a non-zero memory line delta into one of 8 classes.

    Delta classes:
    0: +1
    1: +2 to +5
    2: +6
    3: +7
    4: +8
    5: +9 to +63
    6: -1 to -8
    7: -9 or lower
    """

    if delta == 0:
        raise ValueError("Delta must be non-zero")

    if delta == 1:
        return 0

    elif 2 <= delta <= 5:
        return 1

    elif delta == 6:
        return 2

    elif delta == 7:
        return 3

    elif delta == 8:
        return 4

    elif 9 <= delta <= 63:
        return 5

    elif -8 <= delta <= -1:
        return 6

    elif delta <= -9:
        return 7

    else:
        raise ValueError("Positive delta greater than 63 is not defined in Spec v0.1")
