#!/usr/bin/env python3
"""Compare GPU demand at the two Phase A frequencies and the study reference."""
import argparse
import csv
import json
from pathlib import Path
import shutil

from replay import ARCHIVE, CASES, EXPERIMENTS, REV, ROOT, digest, run_sdr
from prepare import load_stage

# Use the original service model, source clocks and blanking. No controller RTL.
EXTRA = [(11, 100, 48), (7, 110, 32), (10, 110, 32), (11, 110, 48), (13, 100, 48), (13, 110, 48)]


def name(case):
    return "-".join(map(str, case)) + "-8-true.log"


def validate(stage, replay):
    meta = json.loads((replay / "inputs.json").read_text())
    actual = load_stage(stage)
    if (meta["revision"] != REV or meta["stage_manifest_sha256"] != digest(stage / "manifest.json")
            or meta["executable_sha256"] != digest(replay / "gpu_probe")
            or actual["target"] != "gpu" or actual["standard"] != "ntsc"):
        raise ValueError("GPU stage and replay executable do not agree")
    for path in ("run_sdr.py", "gpu_probe.vhd", "sdr_service.vhd"):
        if meta["sources"]["experiments/" + path] != digest(EXPERIMENTS / path):
            raise ValueError(f"{path} changed")
    return meta


def exercise(work, stage, replay, collect, out):
    meta = validate(stage, replay)
    if not collect:
        work.mkdir(parents=True, exist_ok=False)
        shutil.copy2(replay / "gpu_probe", work / "gpu_probe")
    if meta["executable_sha256"] != digest(work / "gpu_probe"):
        raise ValueError("Different simulation executable")
    values = []
    hashes = {}
    for case in EXTRA + CASES:
        path = work if case in EXTRA else ARCHIVE
        print(name(case), flush=True)
        row = run_sdr.run(path, (*case, 8, True), collect or case in CASES)
        print(row["draw_cycles"], row["draw_ms"], row["fields_crossed"], flush=True)
        values.append(row)
        hashes[name(case)] = digest(path / name(case))
    if {(n["workload"], n["mhz"]) for n in values} != {
            (w, m) for w in (7, 10, 11, 13) for m in (100, 110, 162)}:
        raise ValueError("Missing or repeated scenario")
    out.mkdir(parents=True, exist_ok=False)
    for case in EXTRA:
        log = work / name(case)
        if "/home/" in log.read_text() or "/tmp/" in log.read_text():
            raise ValueError(f"Local path in {log}")
        shutil.copyfile(log, out / log.name)
    with (out / "comparison.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=values[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(sorted(values, key=lambda row: (row["workload"], row["mhz"])))
    record = dict(revision=REV, stage_sha256=meta["stage_manifest_sha256"],
                  simulation_sha256=meta["executable_sha256"], traces=hashes,
                  new_simulations=[name(case) for case in EXTRA],
                  reference=[name(case) for case in CASES], script_sha256=digest(Path(__file__)),
                  comparison_sha256=digest(out / "comparison.csv"))
    (out / "summary.json").write_text(json.dumps(record, indent=2) + "\n")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--stage", type=Path, required=True)
    p.add_argument("--replay", type=Path, required=True)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    exercise(args.work, args.stage, args.replay, args.collect, args.out)
