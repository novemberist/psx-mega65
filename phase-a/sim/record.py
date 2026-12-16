#!/usr/bin/env python3
"""Build a reproducible campaign from a new simulation run or existing raw counters."""

import argparse
import concurrent.futures
import csv
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent.parent
sys.path.insert(0, str(HERE.parent))
from measure import NAMES, analyze  # noqa: E402

CLOCKS = (100, 133, 162)
COLUMNS = ["variant", "mhz", "profile", "fast", "window_ms", "commands", "bist_reads",
           "audit_reads", "data_errors", "total_refreshes", "max_refresh_gap", "useful_MBps",
           "target_MBps", "workload_physical_bytes", "masked_write_bytes", "drain_ms",
           "mean_ns", "median_ns", "p99_ns", "max_ns", "mean_gpu_cycles", "missed_targets"]
COLUMNS.extend(name + "_percent" for name in NAMES)


def command(*args):
    return subprocess.check_output(args, cwd=PROJECT, text=True).strip()


def fingerprints():
    paths = sorted(list((HERE.parent / "rtl").glob("*.sv*")) +
                   [HERE / name for name in ("probe.cpp", "probe_tb.sv", "sdram.hpp", "build.sh")])
    return {str(p.relative_to(PROJECT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}


def simulate(dest, mhz, short_ms, fast, quota, modes):
    binary = command(HERE / "build.sh", str(mhz), str(int(fast)), str(short_ms), str(quota))
    for mode in modes:
        name = f"q{quota}-{mhz}-{mode}"
        raw = dest / "raw" / (name + ".bin")
        summary = command(binary, str("IMSDFX".index(mode)), raw)
        print(name, summary, flush=True)


def collect(dest):
    manifest = json.loads((dest / "manifest.json").read_text())
    rows, results = [], {}
    for stem, sha in sorted(manifest["captures"].items()):
        path = dest / "raw" / (stem + ".bin")
        data = path.read_bytes()
        if hashlib.sha256(data).hexdigest() != sha:
            raise ValueError(f"{path}: hash mismatch")
        variant, mhz, profile = stem.split("-")
        r = analyze(data, framed=False, origin="simulation", expected_ms=manifest["window_ms"])
        if r["mhz"] != int(mhz) or r["fast"] != manifest["fast"]:
            raise ValueError(f"{path}: wrong configuration")
        if profile == "X":
            if r["errors"] != ["data_mismatch"] or r["first_error"]["step"] != 7:
                raise ValueError("Stuck bank bit went undetected")
            r["profile"] = "X"
        elif r["profile"] != profile or r["errors"]:
            raise ValueError(f"{path}: {r['errors']}")
        results[stem] = r
        row = {k: r.get(k) for k in COLUMNS}
        row["variant"] = variant
        row["missed_targets"] = "|".join(r["missed_targets"])
        for name, stats in r["classes"].items():
            row[name + "_percent"] = stats["served_percent"]
        rows.append(row)
    with (dest / "summary.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=COLUMNS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    (dest / "metrics.json").write_text(json.dumps(results, indent=2, sort_keys=True) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--collect", action="store_true", help="Regenerate summary from raw counters")
    parser.add_argument("--fast", action="store_true", help="Four sampled rows per bank plus prefill")
    parser.add_argument("--compare", action="store_true", help="Also run the unweighted arbiter")
    parser.add_argument("--faults", action="store_true", help="Inject comparator and address faults at 100 MHz")
    parser.add_argument("--ms", type=int, default=10)
    parser.add_argument("--clocks", type=int, choices=(100, 110, 133, 162),
                        nargs="+", default=CLOCKS)
    parser.add_argument("--jobs", type=int, choices=(1, 2, 3), default=1)
    args = parser.parse_args()
    dest = args.destination.resolve()
    if args.collect:
        collect(dest)
        return
    if not 10 <= args.ms <= 1_800_000 or len(set(args.clocks)) != len(args.clocks):
        parser.error("Use a 10..1800000 ms window and unique clocks")
    if args.faults and 100 not in args.clocks:
        parser.error("Counterexamples require the 100 MHz simulation")
    os.environ["PATH"] = str(PROJECT / "build/phase-a/oss-cad-suite/bin") + os.pathsep + os.environ["PATH"]
    if not shutil.which("verilator"):
        parser.error("Please run phase-a/bootstrap.sh first")
    provenance = dict(origin="simulation", model="CL3 driven after CK(n+2), digital capture at n+4", fast=args.fast,
                      clocks=list(args.clocks), window_ms=args.ms, compare=args.compare,
                      faults=args.faults, sources=fingerprints(), seed="65a15eed",
                      verilator=command("verilator", "--version"),
                      compiler=command("g++", "--version").splitlines()[0])
    dest.mkdir(parents=True, exist_ok=False)
    (dest / "raw").mkdir()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = []
        for quota in ([5, 0] if args.compare else [5]):
            for mhz in args.clocks:
                modes = "IMS" if quota else "MS"
                if quota and mhz == 100 and args.faults:
                    modes += "FX"
                futures.append(pool.submit(simulate, dest, mhz, args.ms, args.fast, quota, modes))
        for future in futures:
            future.result()
    if provenance["sources"] != fingerprints():
        raise ValueError("Simulator sources changed during run")
    provenance["captures"] = {p.stem: hashlib.sha256(p.read_bytes()).hexdigest()
                              for p in sorted((dest / "raw").glob("*.bin"))}
    (dest / "manifest.json").write_text(json.dumps(provenance, indent=2, sort_keys=True) + "\n")
    collect(dest)


if __name__ == "__main__":
    main()
