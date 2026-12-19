#!/usr/bin/env python3
"""Compare GPU demand at the two Phase A frequencies and the study reference."""
import argparse
import csv
import json
from pathlib import Path
import re
import shutil
import subprocess

from replay import ARCHIVE, CASES, EXPERIMENTS, REV, ROOT, digest, run_sdr
from prepare import load_stage

# Use the original service model, source clocks and blanking. No controller RTL.
EXTRA = [(11, 100, 48), (7, 110, 32), (10, 110, 32), (11, 110, 48), (13, 100, 48), (13, 110, 48)]
COMPLETION_FIELDS = (
    "draw_cycles fields_crossed core_cycles sdr_ticks cpu_bytes peak_cpu_queue "
    "gpu_read_words gpu_write_words write_groups peak_write_queue single_word_reads "
    "total_single_latency p99_single_latency max_single_latency row_opens refreshes "
    "occupied_ticks draw_ms window_ms cpu_MB_s mean_single_latency busy_pct"
).split()


def name(case):
    return "-".join(map(str, case)) + "-8-true.log"


def sanitize(text):
    cleaned = text.replace(str(EXPERIMENTS) + "/", "").replace(str(ROOT) + "/", "")
    if "/home/" in cleaned or "/tmp/" in cleaned:
        raise ValueError("Local path remained after sanitizing log")
    return cleaned


def parse_abort(log, case):
    text = log.read_text()
    if "simulation finished" in text or "(assertion failure): GPU error" not in text or "START," not in text:
        raise ValueError(f"Incomplete or unexpected failure in {log}")
    workload, rate, target = case
    tail = text.split("START,", 1)[1]
    lines = tail.splitlines()
    fetch = [run_sdr.counters(line, "FETCH")[0] for line in lines if "FETCH," in line]
    draws = [int(n) for n in re.findall(r":\(report note\): DRAW,(\d+),", tail)]
    time_match = re.search(r"@(\d+)fs:\(assertion failure\): GPU error", tail)
    row = dict(
        name=run_sdr.NAMES[workload],
        workload=workload,
        mhz=rate,
        target_MB_s=target,
        layout="split",
        scaler_bytes=0,
        spu_bytes=0,
        cpu_row_run=8,
        bypass=1,
        completed_line_fetches=len(fetch),
        max_fetch_cycles=max(fetch, default=0),
        max_fetch_us=round(max(fetch, default=0) / 67.7376, 4),
        status="gpu_error",
    )
    for field in COMPLETION_FIELDS:
        row[field] = ""
    meta = dict(
        reason="GPU error",
        time_fs=int(time_match.group(1)) if time_match else None,
        draws_completed=draws,
    )
    return row, meta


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
    aborted = {}
    for case in EXTRA + CASES:
        path = work if case in EXTRA else ARCHIVE
        log_name = name(case)
        print(log_name, flush=True)
        try:
            row = run_sdr.run(path, (*case, 8, True), collect or case in CASES)
            row["status"] = "ok"
            print(row["draw_cycles"], row["draw_ms"], row["fields_crossed"], flush=True)
        except (subprocess.CalledProcessError, ValueError):
            if case not in EXTRA:
                raise
            row, info = parse_abort(path / log_name, case)
            aborted[log_name] = info
            print("gpu_error", info["time_fs"], "fs", info["draws_completed"], flush=True)
        values.append(row)
        if case not in EXTRA:
            hashes[log_name] = digest(path / log_name)
    if {(n["workload"], n["mhz"]) for n in values} != {
            (w, m) for w in (7, 10, 11, 13) for m in (100, 110, 162)}:
        raise ValueError("Missing or repeated scenario")
    out.mkdir(parents=True, exist_ok=False)
    for case in EXTRA:
        log = work / name(case)
        dest = out / log.name
        dest.write_text(sanitize(log.read_text()))
        hashes[log.name] = digest(dest)
    fieldnames = [*run_sdr.run(ARCHIVE, (*CASES[0], 8, True), True).keys(), "status"]
    with (out / "comparison.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fieldnames, lineterminator="\n")
        writer.writeheader()
        writer.writerows(sorted(values, key=lambda row: (row["workload"], row["mhz"])))
    record = dict(revision=REV, stage_sha256=meta["stage_manifest_sha256"],
                  simulation_sha256=meta["executable_sha256"], traces=hashes,
                  new_simulations=[name(case) for case in EXTRA],
                  reference=[name(case) for case in CASES], aborted=aborted,
                  script_sha256=digest(Path(__file__)),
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
