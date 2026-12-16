#!/usr/bin/env python3
"""Summarize short and continuous workload windows without double-counting UART repeats."""

import argparse
from collections import defaultdict
from pathlib import Path
from statistics import median

import campaign
from io_review import window
from measure import GPU_HZ, NAMES, decode, percentile
from prepare import digest


def routed(root=campaign.RESULTS / "vivado"):
    """Include timing-only results. A failed clock must never have a board capture."""
    data = []
    for path in sorted(root.glob("*/lanes.json")):
        folder = path.parent
        summary = campaign.read(folder / "summary.json")
        lane = campaign.read(path)
        io = campaign.read(folder / "io-review.json")
        io_slack = io["worst_slack_ns"]
        counts = lane["endpoints"]
        clock, timing = summary["clock"], summary["timing_ns"]
        n_runs = len(list(folder.glob("*/run.json")))
        valid = min(timing.values()) >= 0 and timing["TNS"] == timing["THS"] == 0
        no_violations = counts["all"]["setup_fail"] == counts["all"]["hold_fail"] == 0
        ok = valid and not io["issues"] and lane["passed"]
        if (io["clock"] != clock or io["linear_estimate"] != window(io_slack)
                or lane["checkpoint"]["manifest.json"] != digest(folder/"manifest.json")
                or lane["checkpoint"]["timing.tsv"] != digest(folder/"timing.tsv")
                or no_violations != valid
                or (n_runs and not ok) or (not valid and summary["bitstream_sha256"])):
            raise ValueError(f"{folder}: inconsistent routed evidence")
        for side in ("setup", "hold"):
            if (counts["rx"][side+"_total"] != 16 or counts["tx"][side+"_total"] != 38
                    or counts["all"][side+"_fail"] <
                    sum(counts[g][side+"_fail"] for g in ("internal", "rx", "tx"))):
                raise ValueError(f"{folder}: check endpoint totals")
        if ok:
            campaign.compare_design(folder, root/"demo")
        record = dict(folder=folder.name, mhz=clock["mhz"], phase_steps=clock["steps"],
                      phase_deg=clock["phase"], timing_passed=ok, r6_sessions=n_runs,
                      bitstream_sha256=summary["bitstream_sha256"],
                      **{k.lower()+"_ns":v for k,v in timing.items()},
                      logic_setup_ns=lane["logic_wns_ns"], logic_hold_ns=lane["logic_whs_ns"],
                      in_setup_ns=io_slack["input-max"], in_hold_ns=io_slack["input-min"],
                      out_setup_ns=io_slack["output-max"], out_hold_ns=io_slack["output-min"],
                      **io["linear_estimate"])
        for group, values in counts.items():
            record.update((group+"_"+key,value) for key,value in values.items())
        data.append(record)
    if not data:
        raise ValueError("No complete post-route projects")
    return sorted(data, key=lambda row: (row["mhz"],row["phase_steps"],row["folder"]))


def collect(root=campaign.RESULTS / "vivado"):
    yield from aggregate(root,campaign.collect(root))


def aggregate(root, records):
    """Pool histograms within a single validated bitstream and profile."""
    groups = defaultdict(list)
    for row in records:
        if row["profile"] in ("M", "S", "D"):
            if row["faults"] or row["clipped"]:
                raise ValueError(f"{row['frame']}: cannot summarize incomplete data")
            key = row["mhz"], row["phase_steps"], row["profile"], row["bitstream_sha256"]
            groups[key].append(row)
    for (mhz, steps, profile, sha), rows in sorted(groups.items()):
        spans = {r["window_ms"] for r in rows}
        if len(spans) != 1:
            raise ValueError("Different window lengths in one group")
        hist = [0]*256
        for row in rows:
            words, _ = decode((root / row["frame"]).read_bytes())
            hist = [n+count for n, count in zip(hist, words[64:], strict=True)]
        # 16 GPU cycles is a mean target. Report its exceedance rate for
        # individual read requests separately, without treating it as a deadline.
        count = sum(hist)
        threshold = (16*mhz*1_000_000)//GPU_HZ
        later = sum(hist[threshold+1:])
        if count != sum(r["short_reads"] for r in rows):
            raise ValueError("Different histogram and counter totals")
        fields = dict(mhz=mhz, phase_steps=steps, profile=profile, windows=len(rows),
                      each_ms=spans.pop(), bitstream_sha256=sha, short_reads=count,
                      mean_ns=round(sum(i*n for i,n in enumerate(hist))*1000/(mhz*count), 8),
                      p50_ns=round(percentile(hist,50)*1000/mhz, 8),
                      p99_ns=round(percentile(hist,99)*1000/mhz, 8),
                      max_ns=max(r["max_ns"] for r in rows),
                      reads_over_16_gpu_cycles=later,
                      fraction_over_16_percent=round(100*later/count, 6),
                      max_refresh_gap=max(r["max_refresh_gap"] for r in rows),
                      max_outstanding=max(r[k+"_peak_outstanding"] for r in rows for k in NAMES),
                      max_ms_peak=max(r[k+"_peak_at_ms_end"] for r in rows for k in NAMES),
                      min_rate_percent=min(r[k+"_served_percent"] for r in rows for k in NAMES))
        for metric in ("useful_MBps", "mean_ns", "drain_ms"):
            values = [r[metric] for r in rows]
            fields.update((metric+"_"+f.__name__, round(f(values),8)) for f in (min,median,max))
        yield fields


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=campaign.RESULTS / "vivado")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--routed", type=Path, help="Also write timing results including rejected clocks")
    args = parser.parse_args()
    groups = list(collect(args.root))
    if args.out:
        campaign.write_csv(groups, args.out)
    if args.routed:
        campaign.write_csv(routed(args.root), args.routed)
    for row in groups:
        print("{mhz} MHz {phase_steps:+d} {profile} | {windows} windows | "
              "{useful_MBps_min:.3f}..{useful_MBps_max:.3f} MB/s | "
              "{mean_ns:.4f} ns | {fraction_over_16_percent:.3f}% above 16 cycles".format(**row))
