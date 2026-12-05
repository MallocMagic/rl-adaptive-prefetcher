"""Tests for the M1 building blocks. Run:  python test_m1.py conv_a.trace"""
import os
import sys

from lfsr import SEED, lfsr_step, explore_test, explore_action
from delta_class import delta_class
from state_gen import StateGen
from qtable import QTable, Q0
from trace_io import load


def test_lfsr_sequence():
    s, seq = SEED, []
    for _ in range(8):
        s = lfsr_step(s)
        seq.append("%04X" % s)
    assert seq == ["5670", "AB38", "559C", "2ACE", "1567", "8AB3", "4559", "22AC"]


def test_explore_helpers():
    assert explore_test(0x0040) and not explore_test(0x0041)
    counts = [0] * 12
    for x in range(256):
        counts[(x * 12) >> 8] += 1
    assert set(counts) == {21, 22}
    assert explore_action(0x0000, 12) == 0 and explore_action(0x3FC0, 12) == 11


def test_delta_class_vectors():
    vectors = {1: 0, 2: 1, 5: 1, 6: 2, 7: 3, 8: 4, 9: 5, 63: 5, 200: 5,
               -1: 6, -8: 6, -9: 7, -190: 7}
    for delta, cls in vectors.items():
        assert delta_class(delta) == cls, (delta, cls)


def test_state_generator_synthetic():
    sg = StateGen()
    assert sg.observe(0, 0) == 63            # first event of stream 0: no history
    assert sg.observe(0, 0) is None          # same line: not an event
    assert sg.observe(0, 8) == 39            # +8, previous history empty
    assert sg.observe(0, 16) == 36           # +8 twice
    assert sg.observe(1, 64) == 127          # stream 1 has its own history
    assert sg.observe(1, 65) == 71           # +1
    sg.reset()
    assert sg.observe(0, 5) == 63            # history cleared by reset


def test_qtable():
    qt = QTable()
    assert qt.row(0) == [Q0] * 12 and qt.best_action(0) == 0     # all tied: lowest code
    qt.q[(5, 3)] = 200
    assert qt.best_action(5) == 3
    qt.q[(5, 7)] = 200
    assert qt.best_action(5) == 3                                # tie: lowest code wins
    assert len(qt.dump()) == 256 and len(qt.dump()[0]) == 12


def test_conv_a_trace(path):
    sg = StateGen()
    events = []
    for rec, (kind, stream, addr, line) in enumerate(load(path)):
        st = sg.observe(stream, line)
        if st is not None:
            events.append((rec, st))
    expected = [(0, 127), (4, 63), (17, 39), (30, 36), (43, 36), (46, 71), (56, 36),
                (69, 36), (82, 36), (92, 64), (95, 36), (104, 191), (105, 112), (108, 60)]
    assert events[:14] == expected, events[:14]
    assert len(events) == 73844, len(events)


if __name__ == "__main__":
    for name in ["test_lfsr_sequence", "test_explore_helpers", "test_delta_class_vectors",
                 "test_state_generator_synthetic", "test_qtable"]:
        globals()[name]()
        print("ok  ", name)
    path = sys.argv[1] if len(sys.argv) > 1 else "conv_a.trace"
    if os.path.exists(path):
        test_conv_a_trace(path)
        print("ok   test_conv_a_trace (73,844 events)")
    else:
        print("skip test_conv_a_trace: put conv_a.trace next to these files or pass its path")
    print("all tests passed")
