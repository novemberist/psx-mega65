#!/usr/bin/env python3
"""Compute refresh alignments and compare workload counters without fitting data."""

import argparse
from datetime import datetime, timezone
import gzip
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
sys.path.insert(0, str(HERE.parent))
import campaign
from measure import PAYLOAD, decode, percentile
from prepare import digest

# These fields count the actual load. The BIST, launch latency and write
# audit are intentionally excluded. The short-read histogram is included.
FIELDS = (*range(18, 30), *range(32, 320))
CLOCKS = (100, 110, 133, 162)
LONG_CLOCKS = (100, 110)


def signature(b):
    return tuple(b[i] for i in FIELDS)


def stats(b, mhz):
    if (b[23] or sum(b[64:]) != b[20] or sum(k*n for k, n in enumerate(b[64:])) != b[21]
            or b[22] != max(k for k, n in enumerate(b[64:]) if n)):
        raise ValueError("Histogram mismatch")
    for j in range(32, 64, 8):
        if b[j] != b[j+5] or b[j+4] != b[j]-b[j+1] or not b[j+4] <= b[j+7] <= b[j+3]:
            raise ValueError("Unaccounted carry or request")
    per_ms = b[18] // (mhz*1000)
    return dict(useful_MBps=sum(b[34:64:8])/(per_ms*1000), mean_ns=1000*b[21]/(mhz*b[20]),
                p50_ns=percentile(b[64:],50,0)*1000/mhz, p99_ns=percentile(b[64:],99,0)*1000/mhz,
                max_ns=b[22]*1000/mhz, drain_ms=b[19]/(1000*mhz), ms_peak=max(b[39:64:8]),
                min_service_percent=100*min(b[j+2]/b[j+6] for j in range(32,64,8)))


def unpack(file, sha, mhz):
    raw = gzip.decompress(file.read_bytes())
    if hashlib.sha256(raw).hexdigest() != sha or len(raw) != (1000*mhz//128-31+4)*PAYLOAD:
        raise ValueError(f"{file}: incomplete phase range or wrong digest")
    return struct.iter_unpack("<320Q", raw)


def prediction(root, design):
    """Derive a long-window forecast from timing data and the intended build only."""
    spec = json.loads((root / "manifest.json").read_text())
    target = json.loads((design / "summary.json").read_text())
    mhz = target["clock"]["mhz"]
    if (spec["source_sha256"] != digest(HERE / "schedule.cpp") or mhz not in LONG_CLOCKS
            or not target["bitstream_sha256"] or target["target"] != "probe"):
        raise ValueError("Check model provenance and selected probe")
    key = f"{mhz}-D"
    sha = spec["raw_sha256"][key]
    samples = [stats(b, mhz) for b in unpack(root / (key+".bin.gz"), sha, mhz)]
    bounds = {k: [min(s[k] for s in samples), max(s[k] for s in samples)] for k in samples[0]}
    return dict(mhz=mhz, profile="D", subject_bitstream_sha256=target["bitstream_sha256"],
                window_ms=1800000, alignments=len(samples), bounds=bounds,
                raw_sha256=sha, source_sha256=spec["source_sha256"])


def analyze(root, results):
    spec = json.loads((root / "manifest.json").read_text())
    keys = {f"{mhz}-{mode}" for mhz in CLOCKS
            for mode in ("MSD" if mhz in LONG_CLOCKS else "MS")}
    if (spec["source_sha256"] != digest(HERE / "schedule.cpp")
            or set(spec["raw_sha256"]) != keys or spec["fields"] != list(FIELDS)):
        raise ValueError("Regenerate workload bounds for this source and coverage")
    board = results / "vivado"
    frames = [board / row["frame"] for row in campaign.collect(board)
              if row["profile"] in "MSD" and not row["faults"]]
    frames.extend(sorted((results / "full/raw").glob("q5-*-M.bin")))
    frames.extend(sorted((results / "full/raw").glob("q5-*-S.bin")))
    if (results / "full-110/raw").is_dir():
        frames.extend(sorted((results / "full-110/raw").glob("q5-110-[MS].bin")))
    requests = {}
    for file in frames:
        b, _ = decode(file.read_bytes(), framed=file.suffix == ".frame")
        key = f"{b[1] & 0xFFFFFFFF}-{'IMSDF'[b[2]]}"
        requests.setdefault(key, []).append((file, signature(b)))
    if set(requests)-set(spec["raw_sha256"]):
        raise ValueError("Missing refresh phase coverage")
    summary, matches = [], []
    for key, sha in spec["raw_sha256"].items():
        clock, mode = key.split("-")
        mhz = int(clock)
        group, offsets = [], {}
        for offset, b in enumerate(unpack(root / (key+".bin.gz"), sha, mhz), -4):
            group.append(stats(b, mhz))
            offsets.setdefault(signature(b), []).append(offset)
        row = dict(mhz=mhz, profile=mode, window_ms=1800000 if mode=="D" else 10,
                   offsets=len(group), distinct=len(offsets))
        for name in group[0]:
            values = [entry[name] for entry in group]
            row[name+"_min"] = round(min(values),8)
            row[name+"_max"] = round(max(values),8)
        summary.append(row)
        for file, target in requests.get(key, ()):
            candidates = offsets.get(target, [])
            if not candidates:
                raise ValueError(f"Unexplained {key} timing: {file}")
            matches.append(dict(file=file.relative_to(results).as_posix(), counters=len(target),
                                compatible_offsets=len(candidates),
                                first_refresh_due_ck=" ".join(map(str,candidates))))
    return summary, matches


def simulate(root):
    root.mkdir(exist_ok=False, parents=True)
    metadata = dict(scope="event-level schedule, excludes data and physical signal timing",
                    source_sha256=digest(HERE / "schedule.cpp"), raw_sha256={},
                    fields=list(FIELDS), build="g++ -std=c++17 -Wall -Wextra -Werror -O3",
                    compiler=subprocess.check_output(["g++", "--version"], text=True).splitlines()[0])
    with tempfile.TemporaryDirectory() as work:
        model = Path(work) / "schedule"
        output = Path(work) / "timing.bin"
        subprocess.run([*metadata["build"].split(), HERE / "schedule.cpp", "-o", model], check=True)

        def run(mhz, mode, period):
            report = subprocess.check_output([model, str(mhz), mode, str(period), output], text=True)
            return output.read_bytes(), report.strip()

        for mhz in CLOCKS:
            for mode in ("MSD" if mhz in LONG_CLOCKS else "MS"):
                period = 1800000 if mode == "D" else 10
                data, note = run(mhz, mode, period)
                key = f"{mhz}-{mode}"
                print(key, note, flush=True)
                if note:
                    metadata.setdefault("long_run", {})[key] = note
                metadata["raw_sha256"][key] = hashlib.sha256(data).hexdigest()
                (root / f"{key}.bin.gz").write_bytes(gzip.compress(data, compresslevel=9, mtime=0))
        for mhz in LONG_CLOCKS:
            direct, _ = run(mhz, "M", 64)
            folded, _ = run(mhz, "D", 64)
            if direct != folded:
                raise ValueError(f"{mhz} MHz: folded and direct 64 ms runs disagree")
            metadata[f"crosscheck_{mhz}mhz_64ms_sha256"] = hashlib.sha256(direct).hexdigest()
    (root / "manifest.json").write_text(json.dumps(metadata, indent=2, sort_keys=True) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--collect", action="store_true")
    action.add_argument("--forecast-for", type=Path, help="Print forecast for a Vivado export and exit")
    parser.add_argument("--results", type=Path, default=PROJECT / "results/phase-a")
    args = parser.parse_args()
    if args.forecast_for:
        forecast = prediction(args.destination, args.forecast_for)
        forecast["issued_utc"] = datetime.now(timezone.utc).isoformat()
        print(json.dumps(forecast, indent=2, sort_keys=True))
        return
    if not args.collect:
        simulate(args.destination)
    summary, matches = analyze(args.destination, args.results)
    campaign.write_csv(summary, args.destination / "bounds.csv")
    campaign.write_csv(matches, args.destination / "matches.csv")
    print(f"{len(matches)} captures matched in all {len(FIELDS)} load fields")


if __name__ == "__main__":
    main()
