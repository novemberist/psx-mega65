#!/usr/bin/env python3
"""Check timing-path coverage against report_timing_summary from the same route."""
import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re
import shutil

from prepare import HERE, digest


def classify(row):
    start, end = row["STARTPOINT_PIN"], row["ENDPOINT_PIN"]
    if re.fullmatch(r"(bus_(addr|read|write|data_write)|video_enable)(\[\d+\])?", start):
        return "bus_input"
    if re.fullmatch(r"vram_(dout|dout_ready|busy)(\[\d+\])?", start):
        return "vram_input"
    if "/" not in end:
        return "output"
    if "/" not in start:
        return "other_input"
    return "internal"


def analyze(folder, design):
    expected = json.loads((design / "summary.json").read_text())
    if "PASS,endpoints" not in (folder / "review.log").read_text().splitlines():
        raise ValueError("Missing completion marker")
    inputs = {name: h for h, name in (s.split() for s in (folder / "inputs.sha256").read_text().splitlines())}
    if inputs["routed.dcp"] != expected["hashes"]["routed.dcp"]:
        raise ValueError("The checkpoint does not match the implementation reports")
    for path in (design / "manifest.json", folder / "endpoints.tsv", HERE / "flow/review.tcl", HERE / "review.sh"):
        if inputs[path.name] != digest(path):
            raise ValueError(f"{path.name} changed")
    with (folder / "endpoints.tsv").open(newline="") as src:
        data = list(csv.DictReader(src, delimiter="\t"))
    summary = dict(inputs=inputs)
    summary["inputs"]["review.py"] = digest(Path(__file__))
    summary["inputs"]["summary.json"] = digest(design / "summary.json")
    for mode, name, key in (("min", "hold", "whs_ns"), ("max", "setup", "wns_ns")):
        timing = expected["route"]["timing"]
        group = [row for row in data if row["mode"] == mode]
        bad = [row for row in group if row["group"] == "violation"]
        total = timing[name + "_failed"]
        if len(bad) != total:
            raise ValueError(f"{name}: {len(bad)} failing paths, expected {total}")
        if bad and min(float(row["SLACK"]) for row in bad) != timing[key]:
            raise ValueError(f"{name}: different worst slack")
        sections = {row["group"]: float(row["SLACK"]) for row in group
                    if row["group"] == "registers" or row["group"].startswith(("launch_", "capture_"))}
        if set(sections) != {"registers", "launch_bus", "launch_vram", "capture_bus",
                             "capture_vram", "capture_video"}:
            raise ValueError(f"Incomplete interface data for {mode}")
        summary[name] = dict(failed=total, categories=dict(sorted(Counter(map(classify, bad)).items())),
                             slack_ns=sections)
    manifest = json.loads((design / "manifest.json").read_text())
    with (design / "receivers.tsv").open(newline="") as src:
        receivers = {r["group"]: int(r["sources"]) for r in csv.DictReader(src, delimiter="\t")}
    groups = {}
    if "line_request" in manifest["changes"]:
        groups.update(payload=("pixel", "psx2", "b1_line_capture", 20, 8),
                      line_tag=("pixel", "psx2", "videoout_request_s1", 1, 8))
    if "gp1_settings" in manifest["changes"]:
        groups["settings_tag"] = ("psx1", "pixel", "videoout_settings_s2", 1, 4)
        for side in ("a", "b"):
            bank = f"b1_taken_{side}"
            groups[f"settings_{side}"] = ("psx1", "pixel", bank, receivers[bank], 8)
            for mode in ("min", "max"):
                r, = [r for r in data if r["group"] == f"publish_{side}" and r["mode"] == mode]
                if r["STARTPOINT_CLOCK"] != "psx1" or r["ENDPOINT_CLOCK"] != "psx1":
                    raise ValueError("Wrong launch clock for GP1 source bank")
                summary.setdefault("publish", {})[side + "_" + mode] = float(r["SLACK"])
    for label, (source, dest, receiver, count, limit) in groups.items():
        bundle = [r for r in data if r["group"] == label]
        if (len(bundle) != count or len({r["ENDPOINT_PIN"] for r in bundle}) != count or
                any(r["STARTPOINT_CLOCK"] != source or r["ENDPOINT_CLOCK"] != dest or
                    receiver + "_reg" not in r["ENDPOINT_PIN"] or
                    float(r["REQUIREMENT"]) != limit for r in bundle)):
            raise ValueError(f"{label}: expected {count} paths timed to {limit} ns, saw {len(bundle)}")
        summary[label] = dict(endpoints=len(bundle), max_data_ns=max(float(r["DATAPATH_DELAY"]) for r in bundle),
                              min_slack_ns=min(float(r["SLACK"]) for r in bundle))
    return summary


def collect(folder, design, output):
    result = analyze(folder, design)
    output.mkdir(parents=True, exist_ok=False)
    shutil.copyfile(folder / "endpoints.tsv", output / "endpoints.tsv")
    (output / "summary.json").write_text(json.dumps(result, indent=2) + "\n")
    print(output.name, {k: v for k, v in result.items() if k != "inputs"})


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path, help="Output of review.sh")
    p.add_argument("design", type=Path, help="Output of collect.py")
    p.add_argument("out", type=Path, help="New evidence directory")
    args = p.parse_args()
    collect(args.work, args.design, args.out)
