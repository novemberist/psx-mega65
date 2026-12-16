#!/usr/bin/env python3
"""Check Vivado output and export portable evidence without installation paths or bitstreams."""
import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re
import shutil

from prepare import GRAPHICS, digest, load_stage

LABELS = {
    "Slice LUTs": "lut", "LUT as Logic": "logic_lut", "LUT as Distributed RAM": "lutram",
    "LUT as Shift Register": "srl", "Register as Flip Flop": "ff", "Register as Latch": "latch",
    "RAMB36/FIFO": "ramb36", "RAMB18": "ramb18", "DSPs": "dsp", "MMCME2_ADV": "mmcm",
    "PLLE2_ADV": "pll", "BUFGCTRL": "bufg"
}
TOPS = {"gpu": "b1_gpu", "fixture": "b1_fixture", "profile": "profile", "buffers": "with_buffers", "memory": "b1_storage"}


def rows(data):
    for line in data.splitlines():
        if line.startswith("|") and line.strip().endswith("|"):
            yield [v.strip() for v in line.strip()[1:-1].split("|")]


def utilization(data):
    keys = [(r[0].strip("*"), r[1]) for r in rows(data) if len(r) == 6 and r[1].isdigit()]
    result = {LABELS[key]: int(n) for key, n in keys if key in LABELS}
    if set(result) != set(LABELS.values()):
        raise ValueError(f"Incomplete resource summary: {result}")
    result["bram36_equivalent"] = result["ramb36"] + result["ramb18"] / 2
    if result["latch"] or result["lut"] != result["logic_lut"] + result["lutram"] + result["srl"]:
        raise ValueError(f"Unexpected storage or LUT counts: {result}")
    return result


def hierarchy(data, top):
    labels = ("lut", "logic_lut", "lutram", "srl", "ff", "ramb36", "ramb18", "dsp")
    cells = []
    for row in rows(data):
        if len(row) == len(labels)+2 and all(r.isdigit() for r in row[2:]):
            cells.append(dict(name=row[0], module=row[1], **dict(zip(labels, map(int, row[2:]), strict=True))))
    if not cells or cells[0]["name"] != top:
        raise ValueError(f"Missing hierarchy for {top}")
    return cells


def parse_timing(data):
    labels = ("wns_ns", "tns_ns", "setup_failed", "setup_total", "whs_ns", "ths_ns",
              "hold_failed", "hold_total", "wpws_ns", "tpws_ns", "pulse_failed", "pulse_total")
    block = data.split("| Design Timing Summary", 1)[1]
    row = re.search(r"^ +WNS\(ns\).*\n.+\n(.+)", block, re.M)[1].split()
    metrics = {k: (float(v) if k.endswith("_ns") else int(v))
               for k, v in zip(labels, row, strict=True)}
    paths = []
    for group in re.split(r"^From Clock:[ \t]*", data, flags=re.M)[1:]:
        source, target = re.match(r"([^\n]*)\n\s*To Clock:[ \t]*([^\n]*)", group).groups()
        for case in re.split(r"^Slack \(", group, flags=re.M)[1:]:
            detail = case.split("\n\n", 1)[0]
            def field(name, pattern, default=None):
                m = re.search(r"^\s+" + name + r":\s+" + pattern, detail, re.M)
                return m[1] if m else default
            analysis = field("Path Type", r"(\w+)")
            if analysis not in ("Setup", "Hold", "Recovery", "Removal", "Max", "Min"):
                continue
            paths.append(dict(
                start_clock=source, end_clock=target, analysis=analysis.lower(),
                slack_ns=float(re.search(r":\s+(-?\d+\.\d+)ns", detail)[1]),
                requirement_ns=float(field("Requirement", r"(-?[\d.]+)ns", "0")),
                data_ns=float(field("Data Path Delay", r"([\d.]+)ns", "0")),
                logic_ns=float(field("Data Path Delay", r".*?logic ([\d.]+)ns", "0")),
                route_ns=float(field("Data Path Delay", r".*?route ([\d.]+)ns", "0")),
                levels=int(field("Logic Levels", r"(\d+)", "0")),
                start=field("Source", r"(.+)"), end=field("Destination", r"(.+)")))
    if not paths or any(p["start"] is None or p["end"] is None for p in paths):
        raise ValueError("Incomplete critical path details")
    return metrics, paths


def cdc(data):
    counts = {(rule, severity): int(n) for rule, severity, n in
              re.findall(r"^ *(CDC-\d+)\s+(\w+)\s+(\d+)", data, re.M)}
    details = []
    for line in data.splitlines():
        if line.startswith("Source Clock:"):
            src = line.split()[-1]
        elif line.startswith("Destination Clock:"):
            dst = line.split()[-1]
        elif re.match(r"^\s*\d+\s+CDC-\d+\s+\w+\b", line):
            fields = line.split()
            details.append(dict(rule=fields[1], severity=fields[2], start_clock=src, end_clock=dst,
                                start=fields[-2], end=fields[-1]))
    actual = Counter((item["rule"], item["severity"]) for item in details)
    if actual != counts:
        raise ValueError(f"CDC counts disagree: {actual} vs {counts}")
    return {rule: {"severity": grade, "count": n} for (rule, grade), n in counts.items()}, details


def rules(data):
    return {r[0]: dict(severity=r[1], description=r[2], count=int(r[3]))
            for r in rows(data) if len(r) == 4 and r[3].isdigit()}


def checks(data):
    seen = {key: int(n) for key, n in re.findall(r"checking (\w+) \((\d+)\)", data)}
    for label in ("no_clock", "multiple_clock", "no_input_delay", "no_output_delay",
                  "unconstrained_internal_endpoints"):
        if label not in seen:
            raise ValueError(f"Missing timing coverage: {label}")
    return seen


def skew(data):
    results = [(status, float(value)) for status, value in
               re.findall(r"^Slack \((\w+)\)\s*:\s*([-\d.]+)ns", data, re.M)]
    if not results:
        raise ValueError("Missing bus skew measurements")
    return dict(slacks_ns=[slack for status, slack in results],
                passed=all(status == "MET" and slack >= 0 for status, slack in results))


def save_table(path, records):
    if not records:
        return
    with path.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=records[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(records)


def portable(src, dst):
    data = src.read_text()
    data = re.sub(r"^\| Host +:.*\n", "", data, flags=re.M)
    if re.search(r"/home/|/tmp/|/run/user/|[A-Za-z]:\\\\", data):
        raise ValueError(f"Found local path in {src}")
    dst.write_text(data)


def extract(stage, out):
    conf = load_stage(stage)
    target = conf["target"]
    src = stage / "reports"
    if (src / "done.txt").read_text().split() != [target, conf["standard"], conf["part"]]:
        raise ValueError("Missing or stale completion marker")
    log = (stage / "build.log").read_text()
    if re.search(r"^ERROR:", log, re.M):
        raise ValueError("Failed build")
    result = dict(target=target, standard=conf["standard"], part=conf["part"], revision=conf["revision"],
                  version=(src / "version.txt").read_text().splitlines()[:2],
                  warnings=dict(sorted(Counter(re.findall(r"^WARNING: \[([^\]]+)\]", log, re.M)).items())),
                  critical=[s.replace(str(stage) + "/", "") for s in log.splitlines()
                            if s.startswith("CRITICAL WARNING:")])
    if target in GRAPHICS:
        result["baseline"] = conf.get("baseline", "span_register" not in conf["changes"])
    result["suppressed"] = sorted(set(re.findall(r"Message '([^']+)' appears \d+ times", log)))
    result["hashes"] = {str(f.relative_to(stage)): digest(f)
                        for f in [stage / "manifest.json", stage / "build.log", *sorted(src.rglob("*"))]
                        if f.is_file()}
    result["hashes"]["post_synth.dcp"] = digest(stage / "post_synth.dcp")
    if target in GRAPHICS:
        result["hashes"]["routed.dcp"] = digest(stage / "routed.dcp")
    out.mkdir(parents=True, exist_ok=False)
    shutil.copyfile(stage / "manifest.json", out / "manifest.json")
    if target in ("profile", "buffers"):
        shutil.copyfile(stage / "inputs/ports.json", out / "ports.json")
    if target == "memory":
        result["synth"] = {"resources": utilization((src / "utilization.rpt").read_text())}
        result["hashes"]["netlist.v"] = digest(stage / "netlist.v")
        portable(src / "utilization.rpt", out / "utilization.rpt")
    else:
        for folder in (("synth", "route") if target in GRAPHICS else ("synth",)):
            current = src / folder
            rendered = out / folder
            rendered.mkdir()
            resources = utilization((current / "utilization.rpt").read_text())
            cells = hierarchy((current / "hierarchy.rpt").read_text(), TOPS[target])
            for k in ("ff", "ramb18", "ramb36", "dsp"):
                if resources[k] != cells[0][k]:
                    raise ValueError(f"Inconsistent hierarchy: {k}")
            save_table(rendered / "hierarchy.csv", cells)
            text = (current / "timing.rpt").read_text()
            timing, paths = parse_timing(text)
            save_table(rendered / "paths.csv", paths)
            result[folder] = dict(resources=resources, timing=timing, checks=checks(text),
                                  drc=rules((current / "drc.rpt").read_text()))
            for name in ("utilization.rpt", "clocks.rpt", "memory.tsv", "timing.rpt", "interaction.rpt",
                         "hierarchy.rpt", "drc.rpt"):
                portable(current / name, rendered / name)
        if target in GRAPHICS:
            route = src / "route"
            details, endpoints = cdc((route / "cdc.rpt").read_text())
            save_table(out / "route/cdc.csv", endpoints)
            result["cdc"] = details
            result["check_timing"] = checks((route / "check.rpt").read_text())
            if result["check_timing"] != result["route"]["checks"]:
                raise ValueError("Different timing coverage reports")
            result["bus_skew"] = skew((route / "skew.rpt").read_text())
            result["methodology"] = rules((route / "methodology.rpt").read_text())
            route_status = (route / "route.rpt").read_text()
            result["nets"] = {k: int(re.search(r"# of " + k.replace("_", " ") + r"\.+\s*:\s*(\d+)",
                                                route_status)[1])
                              for k in ("routable_nets", "fully_routed_nets", "nets_with_routing_errors")}
            for name in ("skew.rpt", "route.rpt", "check.rpt", "cdc.rpt", "methodology.rpt",
                         "exceptions.rpt", "ignored.rpt"):
                portable(route / name, out / "route" / name)
            portable(src / "receivers.tsv", out / "receivers.tsv")
    result["portable"] = {str(f.relative_to(out)): digest(f)
                          for f in sorted(out.rglob("*")) if f.is_file()}
    report = json.dumps(result, indent=2) + "\n"
    if "/home/" in report:
        raise ValueError("Do not export personal paths")
    (out / "summary.json").write_text(report)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    evidence = extract(args.stage.resolve(), args.out.resolve())
    print(evidence["target"], evidence.get("route", evidence["synth"])["resources"])
