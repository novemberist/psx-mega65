#!/usr/bin/env python3
"""Check DQ data and output-enable paths from the saved Vivado checkpoint."""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re

from check_project import check_stage
from io_review import field, ns, paths
from prepare import digest


def timing_summary(report):
    """Include endpoint totals to detect an open checkpoint missing constraints."""
    data = {}
    for line in report.splitlines():
        terms = line.split()
        if (len(terms) == 12 and re.fullmatch(r"-?\d+\.\d+", terms[0])
                and not data.get("all")):
            data["all"] = terms
        elif len(terms) == 13 and terms[0] == "u44_logic":
            data["internal"] = terms[1:]
        elif len(terms) == 10 and terms[:2] in (["u44_logic", "u44_ck"], ["u44_ck", "u44_logic"]):
            data["tx" if terms[0] == "u44_logic" else "rx"] = terms[2:]
    if set(data) != {"all", "internal", "tx", "rx"}:
        raise ValueError(f"Missing timing groups: {list(data)}")
    if any(int(data[group][i]) != width for group, width in (("tx", 38), ("rx", 16)) for i in (3, 7)):
        raise ValueError("Unexpected endpoint count")
    return data


def critical_logic(text, edge):
    result = []
    for block in re.split(r"^Slack \((?:MET|VIOLATED)\)\s*:\s*", text, flags=re.M)[1:]:
        a, b = field(block, "Source"), field(block, "Destination")
        if field(block, "Path Group") != "u44_logic" or not all(p.startswith("i_probe/") for p in (a, b)):
            raise ValueError("Unexpected internal path")
        result.append(dict(corner=edge, slack_ns=ns(block.split()[0]), start=a, end=b,
                           data_path_ns=ns(field(block, "Data Path Delay")),
                           levels=int(field(block, "Logic Levels"))))
    if not result:
        raise ValueError("Empty internal timing report")
    return result


def inspect(stage):
    config = check_stage(stage)
    work = stage / "lanes"
    dcp = stage / "m2m/CORE/CORE-R6.runs/impl_1/mega65_r6_routed.dcp"
    with (work / "provenance.tsv").open() as stream:
        hashes = dict(csv.reader(stream, delimiter="\t"))
    for item in (dcp, stage / "manifest.json", stage / "reports/timing.tsv"):
        if hashes[item.name] != digest(item):
            raise ValueError(f"Checkpoint mismatch: {item.name}")
    summary = timing_summary((work / "summary.rpt").read_text())
    if summary != timing_summary((stage / "reports/timing.rpt").read_text()):
        raise ValueError("Different timing after reopening routed design")
    slacks = {}
    analysis, logic = [], []
    for corner, column in (("max", 0), ("min", 4)):
        critical = critical_logic((work / f"logic-{corner}.rpt").read_text(), corner)
        if min(p["slack_ns"] for p in critical) != float(summary["internal"][column]):
            raise ValueError("Internal timing mismatch")
        logic.extend(critical)
        for bank in ("dq_out", "tristate"):
            key = bank + "-" + corner
            block = (work / f"{key}.rpt").read_text()
            group = list(paths(block, "output", corner, config["clock"]))
            expected = {(f"sdram_dq_io[{n}]", f"i_probe/engine/controller/{bank}_reg[{n}]/C")
                        for n in range(16)}
            if Counter((p["pin"], p["register"]) for p in group) != Counter(expected):
                raise ValueError(f"{key}: incomplete DQ paths")
            slacks[key] = min(p["slack_ns"] for p in group)
            if slacks[key] < float(summary["tx"][column]):
                raise ValueError(f"{key}: worse than aggregate output timing")
            analysis.extend(dict(register_type=bank, **p) for p in group)
    setup, hold = (float(summary["internal"][i]) for i in (0, 4))
    drive_ok, logic_ok = min(slacks.values()) >= 0, min(setup, hold) >= 0
    counts = {key: {"setup_fail": int(row[2]), "setup_total": int(row[3]),
                    "hold_fail": int(row[6]), "hold_total": int(row[7])}
              for key, row in summary.items()}
    info = dict(checkpoint=hashes, paths=len(analysis), worst_slack_ns=slacks, endpoints=counts,
                logic_wns_ns=setup, logic_whs_ns=hold, drive_passed=drive_ok, logic_passed=logic_ok,
                passed=drive_ok and logic_ok, script_sha256=digest(Path(__file__).parent / "board/lanes.tcl"),
                report_sha256={p.name: digest(p) for p in sorted(work.glob("*.rpt"))})
    return info, analysis, logic


def export(stage, out):
    info, signals, logic = inspect(stage)
    out.mkdir(exist_ok=True, parents=True)
    (out / "lanes.json").write_text(json.dumps(info, indent=2, sort_keys=True) + "\n")
    for filename, rows in (("drive-paths.csv", signals), ("logic-paths.csv", logic)):
        with (out / filename).open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)
    return info


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    info = export(args.stage, args.out) if args.out else inspect(args.stage)[0]
    print(info["paths"], "DQ drive paths,", info["worst_slack_ns"])
    print("Internal WNS / WHS (ns)", info["logic_wns_ns"], info["logic_whs_ns"])
    raise SystemExit(0 if info["passed"] else 1)
