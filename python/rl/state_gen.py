"""State generator (RL spec v0.1, Section 4).

state = stream*64 + d1*8 + d2, where d1 is the class of the newest line delta of the
stream and d2 the class of the one before it. Both start at 7 (no history).
"""
from delta_class import delta_class

NUM_STREAMS = 4
RESET_CLASS = 7


class StateGen:
    def __init__(self):
        self.reset()

    def reset(self):
        """Used at reset and at the end of every pass."""
        self.last_line = [None] * NUM_STREAMS
        self.d1 = [RESET_CLASS] * NUM_STREAMS
        self.d2 = [RESET_CLASS] * NUM_STREAMS

    def observe(self, stream, line):
        """Return the state number if this demand is an event, otherwise None."""
        last = self.last_line[stream]
        if last is not None and line == last:
            return None                                # same line as before: not an event
        if last is not None:                           # first access of a stream has no delta
            self.d2[stream] = self.d1[stream]
            self.d1[stream] = delta_class(line - last)
        self.last_line[stream] = line
        return (stream << 6) | (self.d1[stream] << 3) | self.d2[stream]
