#!/usr/bin/env python3
"""Compare routed U44 pad timing in isolation. No bitstream is produced."""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re
import shutil

from check_project import check_stage
import io_review
from overlay import clock_plan, replace_once
from prepare import HERE, XDC, digest


def make(root, stage, shared):
    config = check_stage(stage)
    if config["target"] != "probe":
        raise ValueError("A staged R6 probe is required")
    clock = config["clock"]
    if clock != clock_plan(clock["mhz"], clock["steps"]) or (shared and clock["steps"]):
        raise ValueError("A common ODDR clock requires 180 degrees")
    name = ("shared" if shared else "standard") + str(clock["mhz"])
    work = root / name
    work.mkdir()
    port = (stage / "probe/u44_r6.sv").read_text()
    pins = (stage / "m2m" / XDC).read_text().splitlines()
    pintext = "\n".join(line for line in pins if re.search(
        r"^set_property .*get_ports \{(sdram_|clk_i\}|reset_button_i\}|uart_txd_o\})", line))
    if pintext.count("PACKAGE_PIN") != 42:
        raise ValueError("Incomplete R6 pin constraints")
    excluded = ("# Asynchronous console", "uart_rxd_i", "qnice_clk", "slow toggle")
    lines = (stage / "probe/u44.xdc").read_text().splitlines()
    constraints = pintext + "\ncreate_clock -period 10.000 -name clk [get_ports {clk_i}]\n"
    constraints += "\n".join(line for line in lines if not any(t in line for t in excluded)) + "\n"
    prefix, _ = port.split("    wire busy, finished, go;")
    prefix = replace_once(prefix, "reference_i, reset_button_i, uart_rxd_i,", "reset_button_i,")
    if shared:
        # Invert the forwarded waveform at the ODDR. Both data and clock
        # registers now use the same BUFG. Describe the actual falling edge.
        prefix = replace_once(prefix, ".CLKOUT1(forward_raw)", ".CLKOUT1()")
        prefix = replace_once(prefix, "BUFG clock_buf (.I(forward_raw), .O(forward));",
                              "assign forward = clk;")
        prefix = replace_once(prefix, ".D1(1'b1), .D2(1'b0)", ".D1(1'b0), .D2(1'b1)")
        prefix = replace_once(prefix, "forward_raw, feedback", "feedback")
        constraints = replace_once(constraints,
            "create_generated_clock -name u44_forward [get_pins i_probe/u_mmcm/CLKOUT1]\n", "")
        constraints = replace_once(constraints, "-divide_by 1 [get_ports sdram_clk_o]",
                                   "-edges {2 3 4} [get_ports sdram_clk_o]")
    top = prefix.split("    localparam integer MHZ")[0].replace("module u44_r6", "module io_trial")
    template = (HERE / "board/screen.sv.in").read_text()
    (work / "fixture.sv").write_text(template.replace("@TOP@", top).replace("@PADS@", prefix))
    shutil.copyfile(stage / "probe/u44_controller.sv", work / "u44_controller.sv")
    (work / "pads.xdc").write_text(constraints)
    spec = dict(clock=clock, shared=shared, pins=config["u44_pins"],
                manifest_sha256=digest(stage / "manifest.json"),
                inputs={n: digest(work / n) for n in ("fixture.sv", "u44_controller.sv", "pads.xdc")})
    (work / "source.json").write_text(json.dumps(spec, indent=2, sort_keys=True) + "\n")
    return name


def inspect(work):
    spec = json.loads((work / "source.json").read_text())
    for name, sha in spec["inputs"].items():
        if digest(work / name) != sha:
            raise ValueError(f"{work.name}: modified {name}")
    clock = spec["clock"]
    report = (work / "timing.rpt").read_text()
    if not re.search(r"^\| Design State\s*:\s*Routed\s*$", report, re.M):
        raise ValueError("Only routed fixtures can be compared")
    version = re.search(r"^\| Tool Version\s*:\s*(Vivado v\.\S+ \(\w+\) Build \d+)", report, re.M)[1]
    routed = {}
    for line in (work / "io.rpt").read_text().splitlines():
        if not (line.startswith("|") and "sdram_" in line):
            continue
        row = [s.strip() for s in line.strip("| ").split("|")]
        pin = row[1]
        routed[pin] = row[0]
        if row[5] != "LVCMOS33" or row[7:9] != ["16", "FAST"] or not row[16]:
            raise ValueError(f"{work.name}: check {pin}")
        if pin.startswith("sdram_dq_io["):
            index = pin.split("[")[1]
            if set(row[16].split()) != {f"i_probe/controller/{r}_reg[{index}"
                                        for r in ("sample", "dq_out", "tristate")}:
                raise ValueError(f"{work.name}: unpacked {pin}")
    if len(routed) != 39 or routed != spec["pins"]:
        raise ValueError("Fixture differs from R6 manifest")
    slacks = {}
    paths = []
    for side in ("input", "output"):
        pins = ({f"sdram_dq_io[{n}]" for n in range(16)} if side == "input"
                else set(routed) - {"sdram_clk_o"})
        for edge in ("min", "max"):
            key = f"{side}-{edge}"
            readout = (work / (key + ".rpt")).read_text()
            records = list(io_review.paths(readout, side, edge, clock, controller="i_probe/controller/"))
            if Counter(r["pin"] for r in records) != Counter(pins):
                raise ValueError(f"{work.name}: incomplete coverage {key}")
            paths.extend(records)
            slacks[key] = min(r["slack_ns"] for r in records)
    row = dict(fixture=work.name, mhz=clock["mhz"], phase_deg=clock["phase"],
               paths=len(paths), in_hold_ns=slacks["input-min"], in_setup_ns=slacks["input-max"],
               out_hold_ns=slacks["output-min"], out_setup_ns=slacks["output-max"],
               **io_review.window(slacks), all_io_met=min(slacks.values()) >= 0)
    spec.update(tool=version, reports={p.name: digest(p) for p in sorted(work.glob("*.rpt"))})
    return row, spec, paths


def collect(root):
    variants = (root / "variants.txt").read_text().splitlines()
    if not variants or any(not re.fullmatch("(standard|shared)[0-9]+", v) for v in variants):
        raise ValueError("Unexpected variant")
    rows, sources, paths = [], {}, []
    for name in variants:
        row, source, details = inspect(root / name)
        rows.append(row)
        sources[name] = source
        paths.extend(dict(fixture=name, **entry) for entry in details)
        print(name, row["in_hold_ns"], row["in_setup_ns"], "ns; joint width", row["width_ns"], "ns")
    for filename, records in (("summary.csv", rows), ("paths.csv", paths)):
        with (root / filename).open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=records[0].keys(), lineterminator="\n")
            writer.writeheader()
            writer.writerows(records)
    data = dict(scope="routed I/O fixture only, no bitstream or board", variants=sources,
                script_sha256=digest(HERE / "board/screen.tcl"))
    (root / "sources.json").write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "collect"))
    parser.add_argument("work", type=Path)
    parser.add_argument("stages", type=Path, nargs="*")
    args = parser.parse_args()
    if args.action == "prepare":
        if not args.stages:
            parser.error("Pass one or more probe stages")
        args.work.mkdir(parents=True, exist_ok=False)
        variants = []
        for stage in args.stages:
            variants.append(make(args.work, stage, False))
            if check_stage(stage)["clock"]["steps"] == 0:
                variants.append(make(args.work, stage, True))
        (args.work / "variants.txt").write_text("\n".join(variants) + "\n")
        print("Prepared", *variants)
    else:
        if args.stages:
            parser.error("Pass only the work directory for collection")
        collect(args.work)


if __name__ == "__main__":
    main()
