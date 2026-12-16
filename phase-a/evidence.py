#!/usr/bin/env python3
"""Collect portable Vivado and R6 evidence without shipping bitstreams or user paths."""
import argparse
from collections import Counter
import csv
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import shutil

from check_project import check_stage
from hardware import DEMO_SIGNON, check_artifacts, check_build, check_demo
import io_review
import lanes
from measure import analyze
from prepare import digest


def rows(report):
    for line in report.splitlines():
        if line.startswith("|") and line.strip().endswith("|"):
            yield [v.strip() for v in line.strip("| ").split("|")]


def critical_paths(report):
    paths = []
    for line in report.splitlines():
        if line.startswith("Source Clock:"):
            src = line.split()[-1]
        elif line.startswith("Destination Clock:"):
            dst = line.split()[-1]
        elif re.match(r"^\s*\d+\s+CDC-\d+\s+Critical\b", line):
            fields = line.split()
            paths.append((fields[1], src, dst, fields[-2], fields[-1]))
    counts = {rule: int(n) for rule, n in re.findall(r"^ *(CDC-\d+)\s+Critical\s+(\d+)", report, re.M)}
    if Counter(row[0] for row in paths) != counts:
        raise ValueError("CDC summary and detailed paths differ")
    return sorted(paths)


def delay_inventory(report, coverage):
    """Distinguish missing external delays from asynchronous I/O and clocks."""
    inventory = {side: {} for side in ("input", "output")}
    groups = re.findall(r"^ There (?:are|is) (\d+) [^\n]*with no (input|output) delay[^\n]*"
                        r"\((HIGH|MEDIUM|LOW)\)\s*\n((?:\w+(?:\[\d+\])?\n)+)", report, re.M)
    for count, direction, level, block in groups:
        pins = block.splitlines()
        if len(pins) != int(count) or level in inventory[direction]:
            raise ValueError(f"Incomplete {direction} delay list")
        inventory[direction][level] = pins
    for side, entries in inventory.items():
        if sum(map(len, entries.values())) != coverage[f"no_{side}_delay"]:
            raise ValueError(f"Unmatched {side} delay totals")
    return inventory


def collect(stage):
    config = check_stage(stage)
    reports = stage / "reports"
    synth = stage / "m2m/CORE/CORE-R6.runs/synth_1/mega65_r6_utilization_synth.rpt"
    route = stage / "m2m/CORE/CORE-R6.runs/impl_1/mega65_r6_route_status.rpt"
    files = [synth, route, *sorted(reports.glob("*.rpt")), reports / "vivado-version.txt",
             reports / "timing.tsv", stage / "manifest.json", stage / "build.tcl"]
    if (reports / "dq-registers.tsv").is_file():
        files.append(reports / "dq-registers.tsv")
    labels = {"Slice LUTs": "lut", "Register as Flip Flop": "ff", "RAMB36/FIFO": "ramb36",
              "RAMB18": "ramb18", "DSPs": "dsp", "MMCME2_ADV": "mmcm", "PLLE2_ADV": "pll",
              "BUFGCTRL": "bufg"}
    before = {labels[r[0].strip("*")]: int(r[1]) for r in rows(synth.read_text())
              if len(r) == 6 and r[0].strip("*") in labels}
    if set(before) != set(labels.values()):
        raise ValueError(f"Incomplete synthesis data: {before}")
    keys = ("lut", "logic_lut", "lutram", "srl", "ff", "ramb36", "ramb18", "dsp")
    after = {r[0]: dict(zip(keys, map(int, r[2:]), strict=True))
             for r in rows((reports / "utilization.rpt").read_text())
             if r[0] in ("mega65_r6", "i_framework", "CORE", "i_probe")}
    if "mega65_r6" not in after or ("i_probe" in after) != (config["target"] == "probe"):
        raise ValueError("Unexpected post-route hierarchy")
    with (reports / "timing.tsv").open() as stream:
        timing = {r["metric"]: float(r["value_ns"]) for r in csv.DictReader(stream, delimiter="\t")}
    status = {label: int(re.search(r"# of " + label.replace("_", " ") + r"\.+\s*:\s*(\d+)", route.read_text())[1])
              for label in ("routable_nets", "fully_routed_nets", "nets_with_routing_errors")}
    checks = (reports / "check-timing.rpt").read_text()
    coverage = {label: int(n) for label, n in re.findall(r"checking (\w+) \((\d+)\)", checks)}
    cdc = critical_paths((reports / "cdc.rpt").read_text())
    drc = {r[0]: {"severity": r[1], "description": r[2], "count": int(r[3])}
           for r in rows((reports / "drc.rpt").read_text()) if len(r) == 4 and r[3].isdigit()}
    version = (reports / "vivado-version.txt").read_text().splitlines()[:2]
    bit = stage / (config["target"] + ".bit")
    sha = check_artifacts(stage, config)[1] if bit.is_file() else None
    info = dict(origin="Vivado", version=version, part=config["part"], target=config["target"],
                clock=config.get("clock"), bitstream_sha256=sha, synthesis=before, routed=after,
                routing=status, timing_ns=timing, check_timing=coverage, drc=drc,
                ports_without_delay=delay_inventory(checks, coverage),
                cdc_critical_by_rule=dict(Counter(row[0] for row in cdc)),
                cdc_critical_touching_probe=sum("i_probe/" in row[3] or "i_probe/" in row[4] for row in cdc),
                source_sha256={str(p.relative_to(stage)): digest(p) for p in files})
    if "load11" in config:
        info["load11"] = config["load11"]
    return info, cdc


def export_run(directory, out, info, display=None):
    """Keep counters and JTAG evidence. Export only public boot markers from the console."""
    meta = json.loads((directory / "run.json").read_text())
    sha = info["bitstream_sha256"]
    if (not sha or meta["origin"] != "board" or meta["revision"] != "R6"
            or meta["bitstream_sha256"] != sha
            or (directory / "reports/bitstream.sha256").read_text().split()[0] != sha
            or digest(directory / "manifest.json") != info["source_sha256"]["manifest.json"]
            or digest(directory / "reports/timing.tsv") != info["source_sha256"]["reports/timing.tsv"]):
        raise ValueError("Run and routed project do not match")
    target = out / directory.name
    target.mkdir()
    (target / "reports").mkdir()
    for name in ("manifest.json", "reports/timing.tsv", "reports/bitstream.sha256"):
        shutil.copyfile(directory / name, target / name)
    if meta["programmed_this_session"]:
        shutil.copyfile(directory / "jtag.log", target / "jtag.log")
        meta["load_log_sha256"] = digest(directory / "load.log")
    meta["commands"] = [s.replace(str(Path.home()), "~") for s in meta["commands"]]
    if info["target"] == "demo":
        boot = directory / "demo.uart"
        data = boot.read_bytes()
        check_demo(data)
        markers = [line for line in data.splitlines(keepends=True)
                   if any(text in line for text in DEMO_SIGNON)]
        (target / boot.name).write_bytes(b"".join(markers))
        meta.update(original_uart_bytes=len(data), original_uart_sha256=digest(boot),
                    console_export="Only firmware and core identity lines", display_confirmation=display)
    else:
        if display:
            raise ValueError("Display verification applies to the demo")
        frames = sorted(directory.glob("*.frame"))
        if not frames:
            raise ValueError("No telemetry captured")
        previous = None
        records = {}
        for frame in frames:
            packet = frame.read_bytes()
            uart = frame.with_suffix(".uart")
            if packet not in uart.read_bytes():
                raise ValueError(f"Original UART log does not contain {frame.name}")
            records[frame.name] = dict(uart_bytes=uart.stat().st_size, uart_sha256=digest(uart),
                file_mtime_utc=datetime.fromtimestamp(uart.stat().st_mtime, timezone.utc).isoformat())
            r = analyze(packet, origin="board")
            if ("diagnostic" in r) != ("load11" in info):
                raise ValueError("Incorrect telemetry protocol for this build")
            recorded = json.loads(frame.with_suffix(".json").read_text())
            if recorded.get("corrupt_frames") != 0 or any(recorded[k] != v for k, v in r.items()):
                raise ValueError(f"Unmatched frame: {frame}")
            if (r["mhz"], r["phase_steps"]) != (info["clock"]["mhz"], info["clock"]["steps"]):
                raise ValueError(f"Incorrect frequency or phase in {frame}")
            sequence = r["sequence"]
            if previous is not None and sequence != (previous + 1) & 0xFFFFFFFF:
                raise ValueError(f"Nonconsecutive UART sequence in {frame}")
            previous = sequence
            for item in (frame, frame.with_suffix(".json")):
                shutil.copyfile(item, target / item.name)
        meta["frame_sha256"] = {p.name: digest(p) for p in frames}
        meta["capture_files"] = records
    (target / "run.json").write_text(json.dumps(meta, indent=2, sort_keys=True) + "\n")


def clock_tables(report, info):
    """Keep clock-group timing for rejected routes without exporting local path headers."""
    if digest(report)!=info["source_sha256"]["reports/timing.rpt"]:
        raise ValueError("Timing report changed since collection")
    source=report.read_text()
    start=source.index("| Intra Clock Table\n")
    end=source.index("| User Ignored Path Table\n",start)
    body=source[start:end]
    if "| Inter Clock Table\n" not in body or "| Other Path Groups Table\n" not in body:
        raise ValueError("Missing groups in timing report")
    return "\n".join(line.rstrip() for line in body.splitlines())+"\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--run", type=Path, action="append", default=[])
    parser.add_argument("--display", choices=("VGA", "HDMI"))
    args = parser.parse_args()
    info, cdc = collect(args.stage)
    if args.run:
        check_build(args.stage, check_stage(args.stage))
    args.out.mkdir(parents=True, exist_ok=False)
    if info["target"] == "probe":
        reports = args.stage / "reports"
        io_review.export(reports, check_stage(args.stage), args.out)
        if (args.stage / "lanes/provenance.tsv").is_file():
            lanes.export(args.stage, args.out)
            if min(info["timing_ns"].values()) < 0:
                (args.out/"clock-groups.txt").write_text(clock_tables(reports/"timing.rpt",info))
        for name in ("dq-registers.tsv", "timing.tsv"):
            if (reports / name).is_file():
                shutil.copyfile(reports / name, args.out / name)
        shutil.copyfile(args.stage / "manifest.json", args.out / "manifest.json")
    (args.out / "summary.json").write_text(json.dumps(info, indent=2, sort_keys=True) + "\n")
    with (args.out / "critical.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(("rule", "source_clock", "destination_clock", "source", "destination"))
        writer.writerows(cdc)
    for run in args.run:
        export_run(run, args.out, info, args.display)
    print(info["target"], info["timing_ns"], len(cdc), "critical CDC paths,", len(args.run), "R6 runs")


if __name__ == "__main__":
    main()
