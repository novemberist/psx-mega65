#!/usr/bin/env python3
"""Verify portable R6 captures and summarize independent hardware measurements."""

import argparse
from collections import Counter
import csv
from datetime import datetime
import json
from pathlib import Path

from measure import NAMES, analyze
from prepare import digest
from status import provenance

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results/phase-a"
SCALARS = (
    "mhz", "phase_steps", "measured_mhz", "sequence", "profile", "window_ms",
    "commands", "bist_reads", "audit_reads", "data_errors", "total_refreshes", "max_refresh_gap",
    "short_reads", "mean_ns", "median_ns", "p99_ns", "max_ns", "mean_gpu_cycles",
    "useful_bytes", "useful_MBps", "target_MBps", "workload_physical_bytes", "masked_write_bytes",
    "workload_refreshes", "workload_activations", "workload_precharges", "direction_changes",
    "drain_ms", "clipped", "long_run_candidate",
)


def read(path):
    return json.loads(path.read_text())


def endpoints(folder):
    with (folder / "critical.csv").open() as stream:
        return Counter((r["rule"], r["source_clock"], r["destination_clock"], r["destination"])
                       for r in csv.DictReader(stream))


def check_paths(path, expected, slack):
    """Reconstruct corner minima and coverage from the portable path lists."""
    with path.open() as stream:
        rows = list(csv.DictReader(stream))
    for kind, pins in expected.items():
        for corner in ("min", "max"):
            group = [r for r in rows if r.get("register_type", r["side"]) == kind
                     and r["corner"] == corner]
            if (Counter(r["pin"] for r in group) != Counter(pins)
                    or min(float(r["slack_ns"]) for r in group) != slack[kind+"-"+corner]
                    or slack[kind+"-"+corner] < 0):
                raise ValueError(f"{path}: invalid {kind} {corner} paths")
    if len(rows) != 2 * sum(map(len, expected.values())):
        raise ValueError(f"{path}: unexpected additional paths")


def compare_design(folder, baseline):
    summary = read(folder / "summary.json")
    info = read(folder / "io-review.json")
    manifest = read(folder / "manifest.json")
    critical = endpoints(folder)
    if (summary["target"] != "probe" or info["pins"] != 39 or info["paths"] != 108
            or info["issues"] or not info["bus_skew_passed"] or info["cdc_probe_entries"] != 3
            or summary["cdc_critical_touching_probe"] or critical - endpoints(baseline)
            or sum(critical.values()) != sum(summary["cdc_critical_by_rule"].values())
            or summary["routing"]["nets_with_routing_errors"] != 0
            or summary["routing"]["routable_nets"] != summary["routing"]["fully_routed_nets"]
            or info["clock"] != summary["clock"] or info["clock"] != manifest["clock"]
            or not manifest["audio_muted"] or info["pulse_failing"] or info["wpws_ns"] < 0
            or any(v for k, v in summary["check_timing"].items()
                   if k not in ("no_input_delay", "no_output_delay"))):
        raise ValueError(f"{folder}: examine timing, clock crossings and routing")
    dq = {f"sdram_dq_io[{n}]" for n in range(16)}
    tx = set(manifest["u44_pins"]) - {"sdram_clk_o"}
    if len(tx) != 38 or not dq <= tx:
        raise ValueError("Incomplete SDRAM pin list")
    check_paths(folder / "io-paths.csv", {"input": dq, "output": tx}, info["worst_slack_ns"])
    for section, count in (("input", 19), ("output", 49)):
        high = summary["ports_without_delay"][section]["HIGH"]
        original = read(baseline / "summary.json")["ports_without_delay"][section]["HIGH"]
        if len(high) != count or set(high) - set(original):
            raise ValueError("Additional external I/O without delay constraints")
    if summary["ports_without_delay"]["output"]["LOW"] != ["hr_clk_p_o", "sdram_clk_o"]:
        raise ValueError("Missing or unexpected output clocks")
    if (set(summary["ports_without_delay"]["input"]["MEDIUM"]) != {"reset_button_i", "uart_rxd_i"}
            or summary["ports_without_delay"]["output"]["MEDIUM"] != ["uart_txd_o"]):
        raise ValueError("Unexpected asynchronous signals without delays")
    if (folder / "lanes.json").is_file():
        outputs = read(folder / "lanes.json")
        if (outputs["paths"] != 64 or not outputs["passed"] or min(outputs["worst_slack_ns"].values()) < 0
                or min(outputs["logic_wns_ns"], outputs["logic_whs_ns"]) < 0
                or outputs["checkpoint"]["timing.tsv"] != digest(folder / "timing.tsv")
                or outputs["checkpoint"]["manifest.json"] != digest(folder / "manifest.json")):
            raise ValueError("Invalid separate drive timing")
        check_paths(folder / "drive-paths.csv", {"dq_out": dq, "tristate": dq},
                    outputs["worst_slack_ns"])
    for name in ("manifest.json", "timing.tsv", "dq-registers.tsv"):
        key = name if name == "manifest.json" else "reports/" + name
        if digest(folder / name) != summary["source_sha256"][key]:
            raise ValueError(f"{folder}: mismatched {name}")
    return summary


def check_reception(directory, meta):
    """Reconcile the capture log with the requested test order and any documented UART gap."""
    captures = meta["capture_files"]
    hashes = meta["frame_sha256"]
    if not captures or set(hashes) != set(captures):
        raise ValueError(f"{directory}: missing capture log")
    args = meta["commands"]
    tests = ""
    for i, option in enumerate(args):
        if option == "--commands":
            tests = args[i+1]
        elif option.startswith("--commands="):
            tests = option.partition("=")[2]
    expected = ["00-initial.frame", *(f"{i:02d}-{mode}.frame" for i, mode in enumerate(tests, 1))]
    ordered = sorted(captures)
    if ordered != expected:
        # A failed comparison aborts hardware.py before further commands go out.
        if ordered != expected[:len(ordered)] or not read((directory / ordered[-1]).with_suffix(".json"))["errors"]:
            raise ValueError(f"{directory}: unaccounted command or missing response")
    start = datetime.fromisoformat(meta["start_utc"])
    times = [datetime.fromisoformat(captures[key]["file_mtime_utc"]) for key in ordered]
    if start.tzinfo is None or any(a >= b for a,b in zip([start, *times], times)):
        raise ValueError(f"{directory}: capture timestamps out of order")
    for key in ordered:
        count = captures[key]["uart_bytes"]
        length = (directory/key).stat().st_size
        if count < length or count == length and hashes[key] != captures[key]["uart_sha256"]:
            raise ValueError(f"{directory}: invalid UART size or hash")
    gap = meta.get("uart_recovery")
    if gap is None:
        return None
    # Only the single-command, read-only recovery of a previously started
    # long test has been validated. Keep the absent bytes explicit.
    stop, listen, received = (datetime.fromisoformat(gap[k]) for k in
                              ("interrupted_utc", "listen_start_utc", "received_utc"))
    if (tests != "D" or len(ordered) != 2 or meta["programmed_this_session"]
            or not times[0] < stop < listen <= times[1]
            or abs((received - times[1]).total_seconds()) > 1
            or gap["received_before_interruption"] != 0
            or gap["received_bytes"] != captures[ordered[1]]["uart_bytes"]
            or gap["received_bytes"] != (directory/ordered[1]).stat().st_size
            or not gap["mode"].startswith("passive") or not gap["reason"]):
        raise ValueError(f"{directory}: inconsistent UART recovery record")
    return ordered[1]


def collect(root=RESULTS / "vivado", *, load11=False):
    """Do not count the idle retransmission at the start of a follow-up session."""
    sessions = []
    for folder in root.iterdir():
        if (folder / "io-review.json").is_file() and list(folder.glob("*/run.json")):
            if load11 != ("load11" in read(folder/"manifest.json")):
                raise ValueError("Analyze load11 diagnostics in their own campaign")
            summary = compare_design(folder, RESULTS/"vivado/demo" if load11 else root/"demo")
            for session in sorted(folder.glob("*/run.json")):
                sessions.append((session.parent, read(session), summary))
    rows = []
    last = None
    for directory, meta, summary in sorted(sessions, key=lambda group: group[1]["start_utc"]):
        manifest, timing, sha = provenance(directory, "probe")
        if (sha != summary["bitstream_sha256"] or timing != summary["timing_ns"]
                or manifest != read(directory.parent / "manifest.json")):
            raise ValueError("Unmatched build or timing record")
        hashes = meta["frame_sha256"]
        if set(hashes) != {p.name for p in directory.glob("*.frame")}:
            raise ValueError("Missing or extra UART frames")
        recovered = check_reception(directory, meta)
        previous_time = None
        for index, name in enumerate(sorted(hashes)):
            frame = directory / name
            recorded = read(frame.with_suffix(".json"))
            if hashes[name] != digest(frame) or recorded.get("corrupt_frames") != 0:
                raise ValueError(f"{frame}: capture hash or serial integrity failure")
            result = analyze(frame.read_bytes(), origin="board")
            if load11 != ("diagnostic" in result) or load11 != ("load11" in manifest):
                raise ValueError("Analyze load11 diagnostics in their own campaign")
            hz, steps, sequence = (result[k] for k in ("mhz", "phase_steps", "sequence"))
            if (any(recorded[k] != value for k, value in result.items())
                    or (hz, steps) != (manifest["clock"]["mhz"], manifest["clock"]["steps"])):
                raise ValueError(f"{frame}: decode mismatch")
            timestamp = datetime.fromisoformat(meta["capture_files"][name]["file_mtime_utc"])
            elapsed = None if previous_time is None else round((timestamp - previous_time).total_seconds(), 3)
            previous_time = timestamp
            if index == 0:
                if name != "00-initial.frame":
                    raise ValueError("Initial frame missing")
                if not meta["programmed_this_session"]:
                    if last != (sha, sequence, hashes[name]):
                        raise ValueError("Serial handover cannot be verified")
                    continue
                if sequence != 1 or result["profile"] != "I":
                    raise ValueError("Unexpected boot frame")
            elif (name != f"{index:02d}-{result['profile']}.frame"
                    or sequence != (last[1] + 1) & 0xFFFFFFFF):
                raise ValueError(f"{frame}: out-of-order UART response")
            last = (sha, sequence, hashes[name])
            row = dict(frame=frame.relative_to(root).as_posix(), bitstream_sha256=sha,
                       **{k: result[k] for k in SCALARS}, host_file_interval_s=elapsed,
                       after_uart_gap=name == recovered)
            if load11:
                row["layout"] = result["layout"]
            for kind in NAMES:
                cls = result["classes"].get(kind, {})
                for field in ("served_percent", "peak_outstanding", "peak_at_ms_end", "backlog"):
                    row[f"{kind}_{field}"] = cls.get(field)
            row["faults"] = "|".join(result["errors"])
            row["missed_targets"] = "|".join(result["missed_targets"])
            rows.append(row)
    if not rows:
        raise ValueError("No hardware measurements")
    return rows


def write_csv(rows, path):
    with path.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=RESULTS / "vivado")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    records = collect(args.root)
    for row in records:
        print(row["frame"], row["mhz"], "MHz", row["profile"], row["data_errors"], "errors",
              row["faults"], row["missed_targets"])
    if args.out:
        write_csv(records, args.out)
