"""Writes lfsr_golden.hex: the first 1024 LFSR values after the seed, from python/rl/lfsr.py."""
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parents[1] / "python" / "rl"))
from lfsr import SEED, lfsr_step

s = SEED
with open(here / "lfsr_golden.hex", "w", newline="\n") as f:
    for _ in range(1024):
        s = lfsr_step(s)
        f.write("%04X\n" % s)
print("written lfsr_golden.hex (1024 values)")
