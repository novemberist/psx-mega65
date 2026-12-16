#!/usr/bin/env python3
"""Check exact-edge collision injection on both sides of the GPU read-enable change."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

import readback
import transactions
from transactions import DEFAULT, HERE, ROOT, REV, digest
from prepare import load_stage, prepare


def transfers(work, control, collect):
    result = []
    for case in transactions.CASES:
        for interval in (1, 3):
            ref, _ = transactions.run(control, "reference", case, interval, True)
            stats = dict(case=case, interval=interval, requests=len(ref))
            for mode in ("original", "protected"):
                seen, overlaps = transactions.run(work / mode, "collision", case, interval, collect)
                if ref != seen:
                    raise ValueError(f"{mode}: changed VRAM timing or content at {case}/{interval}")
                if mode == "protected" and overlaps:
                    raise ValueError(f"GPU memory collision with read enables: {overlaps}")
                stats[mode] = overlaps
            result.append(stats)
    return result


def compare_readback(work, control, collect):
    files = {"reference": control / "reference", "original": work / "original/collision",
             "protected": work / "protected/collision"}
    counts = {}
    for mode, library in files.items():
        name = "cpu-" + mode
        if not collect:
            readback.run(work, name, library)
        text = (work / name / "test.log").read_text()
        matches = re.findall(r"note\): B1,OVERLAP,(.+)", text)
        counts[mode] = dict(Counter(map(transactions.overlap_group, matches)))
        filtered = [s for s in text.splitlines() if "B1,OVERLAP," not in s]
        if mode == "reference":
            reference = filtered
            if len(re.findall(r"note\): READBACK,", text)) != 64 or "simulation finished" not in text:
                raise ValueError("Incomplete readback reference")
        elif filtered != reference:
            raise ValueError("Unknowns changed the observed GPUREAD words or timings")
    if not counts["original"].get("ilineram") or counts["protected"]:
        raise ValueError(f"GPUREAD read-enable check failed: {counts}")
    return counts


def exercise(work, stage, control, source, collect, out):
    current = load_stage(stage)
    before = work / "before"
    if not collect:
        work.mkdir(parents=True, exist_ok=False)
        prepare(source, before, "gpu", "ntsc", legacy_reads=True)
    old = load_stage(before)
    differences = {k for k, v in old["inputs"].items() if k.endswith(".vhd") and current["inputs"].get(k) != v}
    if differences != {"rtl/gpu.vhd", "rtl/gpu_pixelpipeline.vhd", "rtl/gpu_videoout_async.vhd"}:
        raise ValueError("Only RAM enables and the disabled output dither should change")
    if "dither24 => '0'" not in (ROOT / "experiments/gpu_probe.vhd").read_text():
        raise ValueError("The probe must use the same fixed dither mode as the wrapper")
    for mode, design in (("protected", stage), ("original", before)):
        for f in ("memories.vhd", "fifos.vhd"):
            if digest(design / "inputs/rtl" / f) != digest(HERE / "rtl" / f):
                raise ValueError("Memory library differs from the synthesis inputs")
        folder = work / mode
        if not collect:
            folder.mkdir()
            transactions.build(design / "inputs", folder, "collision")
        instrumented = transactions.pessimistic((HERE / "rtl/memories.vhd").read_text())
        if (folder / "collision/memories.vhd").read_text() != instrumented:
            raise ValueError("Fault-injection library changed")
    result = transfers(work, control, collect)
    cpu = compare_readback(work, control, collect)
    counts = Counter()
    for case in result:
        counts.update(case["original"])
    if counts != {"icache": 256, "ilineram": 22} or sum(r["requests"] for r in result) != 692:
        raise ValueError(f"Control did not match the independent memory experiment: {counts}")
    locations = Counter()
    for case in result:
        log = work / "original/collision" / f"{case['case']}-{case['interval']}.log"
        locations.update(re.findall(r"note\): B1,OVERLAP,(.+)", log.read_text()))
    if sum(locations.values()) != 278 or sum(v for k, v in locations.items() if ":igpu_dither:" in k) != 4:
        raise ValueError("Unexpected overlap sources in the negative control")
    scripts = [HERE / "port_guard.py", ROOT / "experiments/gpu_probe.vhd", *(HERE / "sim" / name for name in
               ("transactions.py", "readback.py", "readback.vhd", "hazards.py"))]
    meta = dict(revision=REV, stage_sha256=digest(stage / "manifest.json"),
                sources={str(p.relative_to(ROOT)): digest(p) for p in scripts},
                control={k: old["inputs"][k] for k in sorted(differences)},
                control_instances=dict(sorted(locations.items())), transactions=result, readback=cpu)
    out.mkdir(parents=True, exist_ok=False)
    (out / "summary.json").write_text(json.dumps(meta, indent=2) + "\n")
    print("Matched 14 workloads and 64 readback cases", counts, cpu)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--stage", type=Path, required=True)
    p.add_argument("--transactions", type=Path, required=True)
    p.add_argument("--source", type=Path, default=DEFAULT)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    exercise(args.work.resolve(), args.stage.resolve(), args.transactions.resolve(),
             args.source, args.collect, args.out)
