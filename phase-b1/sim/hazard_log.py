#!/usr/bin/env python3
"""Preserve the expected BRAM collision in the pre-guard netlist without local paths."""
import argparse
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from prepare import HERE, REV, digest, load_stage


def collect(stage, work, out):
    manifest = load_stage(stage)
    required = {"signed_clip", "secondary_framebuffer", "span_register"}
    if (manifest["target"] != "gpu" or manifest["standard"] != "ntsc"
            or not required.issubset(manifest["changes"]) or "line_read_enable" in manifest["changes"]):
        raise ValueError("Use the pre-guard graphics stage")
    hashes = {name: h for h, name in (s.split() for s in (work / "inputs.sha256").read_text().splitlines())}
    for path in (stage / "manifest.json", stage / "post_synth.dcp", work / "netlist.v",
                 HERE / "sim/netlist.sh", HERE / "sim/graphics_tb.sv"):
        if hashes[path.name] != digest(path):
            raise ValueError(f"{path.name} changed")
    text = (work / "simulation.log").read_text()
    events = text.split("run -all\n")[1].split("$finish called at time")[0]
    window = events.split("CLIP,11,30,0103070f1f3f3f07\n")[1].split("READBACK,")[0]
    errors = re.findall(r"^Memory Collision Error on RAMB36E1 : (.+) at simulation time (.+)\.$", window, re.M)
    if (len(errors) != 2 or any(".core.ilineram." not in inst for inst, _ in errors)
            or errors[0][1] != errors[1][1] or window.count("of port B while a write") != 2
            or re.findall(r"^GPUREAD,(\w+)", window, re.M) != ["33332222", "55554444", "77776666"]):
        raise ValueError("The GPUREAD collision control was not reproduced")
    if "/home/" in events or "/tmp/" in events or "PASS,graphics" not in events:
        raise ValueError("Incomplete simulation or local paths")
    out.mkdir(parents=True, exist_ok=False)
    (out / "unprotected.log").write_text(events)
    data = dict(revision=REV, inputs=hashes, script_sha256=digest(Path(__file__)),
                hdl={k: v for k, v in manifest["inputs"].items() if k.endswith((".sv", ".vhd"))},
                errors_at_readback=len(errors), log_sha256=digest(out / "unprotected.log"))
    (out / "summary.json").write_text(json.dumps(data, indent=2) + "\n")
    print("Detected both RAM primitives of the same line-buffer write", errors[0][1])


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("stage", type=Path)
    p.add_argument("simulation", type=Path)
    p.add_argument("out", type=Path)
    args = p.parse_args()
    collect(args.stage, args.simulation, args.out)
