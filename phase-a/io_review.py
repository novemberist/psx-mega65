#!/usr/bin/env python3
"""Check routed R6 SDRAM paths, clock relationships and pad registers."""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re

from overlay import clock_plan


def field(text, label):
    value = re.search(r"^ +" + re.escape(label) + r":\s*(\S+)", text, re.M)
    if not value:
        raise ValueError(f"No {label} in timing report")
    return value[1]


def ns(value):
    if not re.fullmatch(r"-?\d+\.\d+ns", value):
        raise ValueError(f"Unrecognized time: {value}")
    return float(value[:-2])


def paths(text, side, corner, clock, *, controller="i_probe/engine/controller/"):
    """Check individual paths, including the paired hold edge of the CL3 read."""
    inbound = side == "input"
    setup = corner == "max"
    period = 1000 / clock["mhz"]
    phase = period * clock["phase"] / 360
    expected = (period - phase if inbound else phase - period) + (period if setup else 0)
    delay = {"input": {"min": 2.50, "max": 6.40}, "output": {"min": -1.10, "max": 1.80}}[side][corner]
    blocks = re.split(r"^Slack \((?:MET|VIOLATED)\)\s*:\s*", text, flags=re.M)
    for block in blocks[1:]:
        start, end = field(block, "Source"), field(block, "Destination")
        req = ns(field(block, "Requirement"))
        ext = ns(field(block, side.title() + " Delay"))
        if abs(req - expected) > 0.003 or ext != delay:
            raise ValueError(f"Unexpected constraint at {start} -> {end}: {req} ns, {ext} ns")
        first, second = ("u44_ck", "u44_logic") if inbound else ("u44_logic", "u44_ck")
        if not re.search(rf"Requirement:\s*\S+\s+\({second} rise@.* - {first} rise@", block):
            raise ValueError("Wrong launch/capture clocks")
        if inbound and not re.search(r"MultiCycle Path\s+Setup -end\s+2", block):
            raise ValueError(f"Missing CL3 capture exception at {start}")
        pin, register = (start, end) if inbound else (end, start)
        if not register.startswith(controller):
            raise ValueError(f"Unexpected path to the device: {register}")
        yield dict(side=side, corner=corner, pin=pin, register=register,
                   slack_ns=ns(block.split()[0]), requirement_ns=req, external_ns=ext,
                   data_path_ns=ns(field(block, "Data Path Delay")),
                   uncertainty_ns=ns(field(block, "Clock Uncertainty")))


def window(slacks):
    """Predicted CK movement with fixed placement and skew, never an STA waiver."""
    low = -min(slacks["input-min"], slacks["output-max"])
    high = min(slacks["input-max"], slacks["output-min"])
    return dict(min_shift_ns=round(low, 3), max_shift_ns=round(high, 3),
                width_ns=round(high - low, 3))


def extra_checks(timing, skew):
    """Keep clock pulse widths and the four upstream XPM skew checks visible."""
    header = re.search(r"^ +WNS\(ns\).*WPWS\(ns\).*TPWS\(ns\).*\n[- ]+\n([^\n]+)", timing, re.M)
    if not header:
        raise ValueError("Missing pulse-width summary")
    fields = header[1].split()
    if (len(fields) != 12 or int(fields[-1]) <= 0 or int(fields[-2]) < 0
            or not all(re.fullmatch(r"-?\d+\.\d+", x) for x in fields[8:10])):
        raise ValueError("Invalid pulse-width summary")
    slacks = re.findall(r"^Slack \((\w+)\)\s*:\s*(\S+)", skew, re.M)
    if len(slacks) != 4:
        raise ValueError("Expected four XPM skew paths")
    values = [ns(value) for _, value in slacks]
    return dict(wpws_ns=float(fields[8]), tpws_ns=float(fields[9]),
                pulse_failing=int(fields[-2]), bus_skew_slacks_ns=values,
                bus_skew_passed=all(label == "MET" for label, _ in slacks) and min(values) >= 0)


def review(directory, manifest):
    issues = []
    clock = manifest["clock"]
    if clock != clock_plan(clock["mhz"], clock["steps"]):
        raise ValueError("Clock manifest mismatch")
    pins = manifest["u44_pins"]
    dq = {f"sdram_dq_io[{n}]" for n in range(16)}
    tx = set(pins) - {"sdram_clk_o"}
    if not dq <= tx or len(tx) != 38:
        raise ValueError("Missing SDRAM ports")
    actual = {}
    pads = {}
    for line in (directory / "io.rpt").read_text().splitlines():
        if line.startswith("|") and "sdram_" in line:
            cols = [s.strip() for s in line.strip("| ").split("|")]
            pin = cols[1]
            actual[pin] = cols[0]
            if (cols[4] != ("BIDIR" if pin in dq else "OUTPUT") or cols[5] != "LVCMOS33"
                    or cols[7:9] != ["16", "FAST"]):
                issues.append(f"Unexpected I/O configuration on {pin}")
            pads[pin] = cols[16].split()
    if actual != pins:
        issues.append("Routed U44 pinout differs from the R6 manifest")
    if any(not names for names in pads.values()) or pads.get("sdram_clk_o") != ["i_probe/u_ck"]:
        issues.append("Missing I/O register or CK forwarding primitive")
    # CK is itself an output reference. It requires a generated clock,
    # whereas the other 38 outgoing paths are constrained relative to CK.
    missing = set(re.findall(r"^[ \t]*(sdram_\S+)", (directory / "check-timing.rpt").read_text(), re.M))
    if missing - {"sdram_clk_o"}:
        issues.append("Missing external timing on " + ", ".join(sorted(missing)))
    clocks = (directory / "clocks.rpt").read_text()
    period = 1000 / clock["mhz"]
    phase = period * clock["phase"] / 360.0
    for name in ("u44_logic", "u44_forward", "u44_ck"):
        info = re.search(rf"^{name}\s+([\d.]+)\s+\{{([\d.]+) +([\d.]+)\}}(.+)", clocks, re.M)
        if not info or (name == "u44_ck" and "{sdram_clk_o}" not in info[4]):
            issues.append("Missing clock " + name)
            continue
        p, rise, fall = map(float, info.groups()[:3])
        if (abs(period - p) > 0.002 or abs(rise - (0 if name == "u44_logic" else phase)) > 0.002
                or abs(((fall - rise) % p) - period / 2) > 0.002):
            issues.append("Unexpected period, phase or duty cycle on " + name)
    stats, records = {}, []
    for side, expected in (("input", dq), ("output", tx)):
        for corner in ("min", "max"):
            key = f"{side}-{corner}"
            data = list(paths((directory / (key + ".rpt")).read_text(), side, corner, clock))
            if Counter(r["pin"] for r in data) != Counter(expected):
                issues.append(f"{key}: expected one worst path per pin, found {len(data)} paths")
            if not data:
                raise ValueError(f"Empty {key} timing")
            stats[key] = min(r["slack_ns"] for r in data)
            if stats[key] < 0:
                issues.append(f"{key}: negative slack")
            records.extend(data)
    placement = directory / "dq-registers.tsv"
    if placement.is_file():
        with placement.open() as stream:
            rows = list(csv.DictReader(stream, delimiter="\t"))
        for kind, prefix, bel in (("sample", "ILOGIC", "IFF"), ("tristate", "OLOGIC", "TFF"),
                                  ("dq_out", "OLOGIC", "OUTFF")):
            group = [r for r in rows if r["register"] == kind]
            expected = {f"i_probe/engine/controller/{kind}_reg[{i}]" for i in range(16)}
            if (len(group) != 16 or len({r["site"] for r in group}) != 16
                    or {r["cell"] for r in group} != expected
                    or any(not r["site"].startswith(prefix + "_") or not r["bel"].endswith("." + bel)
                           for r in group)):
                issues.append(f"Incorrect number or position of {kind} registers")
            for i in range(16):
                if f"i_probe/engine/controller/{kind}_reg[{i}]" not in pads.get(f"sdram_dq_io[{i}]", []):
                    issues.append(f"Unexpected {kind} register mapping on DQ{i}")
    else:
        issues.append("DQ placement table unavailable")
    cdc = [line.split() for line in (directory / "cdc.rpt").read_text().splitlines()
           if "i_probe/" in line and re.match(r"\s*\d+\s+CDC-", line)]
    observed = {(f[1], f[2], f[-2], f[-1]) for f in cdc}
    fixed = {("CDC-3", "Info", "uart_rxd_i", "i_probe/link/rx_pipe_reg[0]/D"),
             ("CDC-3", "Info", "i_probe/u_meter/tick_reg/C", "i_probe/u_meter/tick_pipe_reg[0]/D")}
    previous = ("CDC-9", "Info", "reset_button_i", "i_probe/sync_reset_reg[3]/PRE")
    current = ("CDC-3", "Info", "reset_button_i", "i_probe/button_pipe_reg[0]/D")
    if len(cdc) != 3 or observed not in (fixed | {previous}, fixed | {current}):
        issues.append("Review unexpected CDC entry for the probe")
    if "i_probe/" in (directory / "drc.rpt").read_text():
        issues.append("DRC entry in the diagnostic module")
    extra = {}
    skew = directory / "bus-skew.rpt"
    if not skew.is_file():
        issues.append("Missing XPM bus skew report")
    else:
        extra = extra_checks((directory / "timing.rpt").read_text(), skew.read_text())
        if extra["wpws_ns"] < 0 or extra["tpws_ns"] or extra["pulse_failing"]:
            issues.append("Unmet clock pulse width")
        if not extra["bus_skew_passed"]:
            issues.append("Unmet XPM bus skew")
    return dict(clock=clock, pins=len(actual), paths=len(records), worst_slack_ns=stats,
                linear_estimate=window(stats), cdc_probe_entries=len(cdc), issues=issues, **extra), records


def export(directory, manifest, out):
    info, records = review(directory, manifest)
    out.mkdir(exist_ok=True, parents=True)
    (out / "io-review.json").write_text(json.dumps(info, indent=2, sort_keys=True) + "\n")
    with (out / "io-paths.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=records[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(records)
    return info


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    directory = args.stage / "reports"
    config = json.loads((args.stage / "manifest.json").read_text())
    info = export(directory, config, args.out) if args.out else review(directory, config)[0]
    print(json.dumps(info, indent=2))
    raise SystemExit(1 if info["issues"] else 0)
