#!/usr/bin/env python3
"""Check both sides of the CL3 data aperture with an independent 4-state simulator."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "phase-a"))
from overlay import CLOCKS, clock_plan


def edges(mhz, phase_steps=0):
    t = (1_000_000 + mhz // 2) // mhz
    div = clock_plan(mhz, phase_steps)["out"]
    ck = round(t * (0.5 + phase_steps / (8 * div)))
    return ck, t - ck - 2500, 2 * t - ck - 5400


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mhz", type=int, nargs="+", choices=tuple(CLOCKS), default=(100, 133, 162))
    parser.add_argument("--steps", type=int, nargs="+", default=(-4, 0, 4))
    args = parser.parse_args()
    if any(abs(s) >= 4 * CLOCKS[m][2] for m in args.mhz for s in args.steps):
        parser.error("CK must remain between two consecutive data edges")
    os.environ["PATH"] = str(ROOT / "build/phase-a/oss-cad-suite/bin") + os.pathsep + os.environ["PATH"]
    print("mhz,phase_ps,path_ps,reads,mismatches")
    with tempfile.TemporaryDirectory() as work:
        for mhz in args.mhz:
            sim = str(Path(work) / "phase")
            subprocess.run(["iverilog", "-g2012", "-o", sim, "-s", "phase_tb",
                            f"-Pphase_tb.MHZ={mhz}", "phase-a/rtl/u44_controller.sv",
                            "phase-a/sim/phase_tb.sv"], cwd=ROOT, check=True)
            for steps in args.steps:
                ck, low, high = edges(mhz, steps)
                for path in (low-100, low+100, (low+high)//2, high-100, high+100):
                    if path < 0:
                        continue
                    expect_bad = int(not low < path < high)
                    raw = subprocess.check_output(["vvp", sim, f"+path={path}", f"+phase={ck}",
                                                   f"+bad={expect_bad}"], text=True)
                    print(next(line[5:] for line in raw.splitlines() if line.startswith("EDGE,")))


if __name__ == "__main__":
    main()
