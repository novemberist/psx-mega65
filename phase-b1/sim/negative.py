#!/usr/bin/env python3
"""Replay two historical failures with the unmodified upstream comparison."""
import argparse
from pathlib import Path
import re
import subprocess


def run(folder, reference, polygons):
    folder.mkdir(parents=True, exist_ok=False)
    for name in ("psx", "mem"):
        (folder / name).symlink_to((reference / name).resolve(), target_is_directory=True)
    # Use the same polygon stimuli, without the reference's integer cast.
    source = (polygons / "reference/gpu_probe.vhd").read_bytes()
    if source != (polygons / "native/gpu_probe.vhd").read_bytes():
        raise ValueError("Different GPU test inputs")
    (folder / "gpu_probe.vhd").write_bytes(source)
    flags = ["--std=08", "-frelaxed", "-Pmem", "-Ppsx"]
    service = Path(__file__).resolve().parents[2] / "experiments/sdr_service.vhd"
    subprocess.run(["ghdl", "-a", *flags, service, "gpu_probe.vhd"], cwd=folder, check=True)
    subprocess.run(["ghdl", "-e", *flags, "gpu_probe"], cwd=folder, check=True)
    test = subprocess.run(["./gpu_probe", "-gworkload=22", "--ieee-asserts=disable",
                           "--assert-level=error", "--stop-time=2ms"], cwd=folder, check=False,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    (folder / "reference.log").write_text(test.stdout)
    if not test.returncode:
        raise ValueError("The reference unexpectedly completed a negative-coordinate test")


def extract(work, netlist, out):
    rtl = (work / "reference.log").read_text()
    if ("TRI,11," not in rtl or "TRI,12," in rtl or "bound check failure" not in rtl
            or "gpu_poly.vhd:1024" not in rtl or "simulation failed" not in rtl):
        raise ValueError("The original type error was not reproduced")
    raw = re.sub(r"bound check failure at .+?/rtl/", "bound check failure at rtl/", rtl)
    xs = (netlist / "simulation.log").read_text()
    marker = "Fatal: Clipping: 3 pixels in 2 writes, idle 1"
    if marker not in xs or "PASS,graphics" in xs or xs.count("FILL,") != 2:
        raise ValueError("The 2026.2 pre-fix GPU result was not reproduced")
    events = xs.split("run -all\n")[1].split(marker)[0] + marker + "\n"
    if any("/home/" in text or "/tmp/" in text for text in (raw, events)):
        raise ValueError("Local path in output")
    out.mkdir(parents=True, exist_ok=False)
    (out / "ghdl.log").write_text(raw)
    (out / "xsim.log").write_text(events)
    print("Observed original bound error and three pixels on the baseline netlist")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--reference", type=Path, help="Reference directory from transactions.py")
    p.add_argument("--polygons", type=Path)
    p.add_argument("--baseline-graphics", required=True, type=Path)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    if not args.collect:
        if not (args.reference and args.polygons):
            p.error("Original GPU library and polygon stimuli required")
        run(args.work, args.reference, args.polygons)
    extract(args.work, args.baseline_graphics, args.out)
