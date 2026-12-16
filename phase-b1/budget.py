#!/usr/bin/env python3
"""Compute additive planning scenarios. No result here is an integrated implementation."""
import argparse
import csv
import json
from pathlib import Path

from prepare import PART, REV, ROOT, digest

KEYS = ("lut", "ff", "dsp", "ramb36", "ramb18")
LIMITS = dict(lut=134600, ff=269200, dsp=740, bram36_equivalent=365)
CLOCKS = dict(mmcm=10, pll=10, bufg=32)


def linear(*terms):
    out = {k: sum(factor * int(row[k]) for factor, row in terms) for k in KEYS}
    if any(n < 0 for n in out.values()):
        raise ValueError(f"Bad subtraction: {out}")
    out["bram36_equivalent"] = out["ramb36"] + out["ramb18"] / 2
    return out


def scenario(*terms):
    used = linear(*[(1, row) for row in terms])
    return {"used": used,
            "free": {k: n - used[k] for k, n in LIMITS.items()},
            "percent": {k: round(100 * used[k] / n, 2) for k, n in LIMITS.items()}}


def evaluate(base):
    hashes = {}

    def fetch(folder, name, key):
        p = folder / name
        hashes[key] = digest(p)
        return json.loads(p.read_text())

    def stage(name):
        value = fetch(base, name + "/summary.json", name)
        if value["target"] != name or value["part"] != PART or value["revision"] != REV:
            raise ValueError(f"Unexpected {name} run")
        return value

    def yosys(name):
        meta = fetch(ROOT / "results", name + ".json", name)
        counts = meta["design"]["num_cells_by_type"]
        return dict(bram36_equivalent=counts.get("RAMB36E1", 0) + counts.get("RAMB18E1", 0) / 2,
                    dsp=counts.get("DSP48E1", 0))

    board = fetch(ROOT / "results", "phase-a/vivado/100/summary.json", "phase-a-100")
    previous = board["routed"]
    # Preserve the whole Phase A tester in the estimate, excluding only the demo core.
    shell = linear((1, previous["mega65_r6"]), (-1, previous["CORE"]))
    gpu = stage("gpu")["route"]["resources"]
    profile = stage("profile")["synth"]["resources"]
    buffers = stage("buffers")["synth"]["resources"]
    path = base / "gpu/route/hierarchy.csv"
    hashes["gpu-hierarchy"] = digest(path)
    with path.open(newline="") as stream:
        core, = [r for r in csv.DictReader(stream) if r["name"] == "core" and r["module"] == "gpu"]
    remainder = linear((1, gpu), (-1, core))
    clocks = {k: int(board["synthesis"][k]) + int(gpu[k]) for k in CLOCKS}
    prior = {name: yosys(name) for name in ("xc7-profile", "xc7-buffers", "audio-fir-112")}
    integrated = scenario(shell, buffers, remainder)
    fir = prior["audio-fir-112"]
    return dict(part=PART, revision=REV, inputs=hashes, limits=LIMITS, yosys=prior,
                phase_a_minus_demo=shell, standalone_gpu=gpu,
                gpu_boundary_only=remainder, profile=profile, buffers=buffers,
                clock_limits=CLOCKS, clock_sum=clocks,
                phase_b=scenario(shell, gpu), core_with_buffers=integrated,
                remaining_after_fir={k: integrated["free"][k] - n for k, n in fir.items()},
                vram_tiles_16bit=1024 * 512 * 16 // 32768)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("reports", type=Path)
    opt = p.parse_args()
    result = evaluate(opt.reports)
    (opt.reports / "budget.json").write_text(json.dumps(result, indent=2) + "\n")
    for title in ("phase_b", "core_with_buffers"):
        print(title, result[title]["percent"])
