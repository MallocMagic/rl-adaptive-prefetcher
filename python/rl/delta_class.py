"""Delta classes (RL spec v0.1, Section 4.2). A delta is a change in cache-line number."""


def delta_class(d):
    if d == 1:
        return 0
    if 2 <= d <= 5:
        return 1
    if d == 6:
        return 2
    if d == 7:
        return 3
    if d == 8:
        return 4
    if d >= 9:
        return 5
    if -8 <= d <= -1:
        return 6
    return 7          # -9 or lower (also the 'no history yet' value)
