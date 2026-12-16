#!/usr/bin/env python3
"""Locate packing differences by replaying the study's Yosys synthesis with named RAMs."""
import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re
import subprocess

from prepare import ROOT

SCRIPT = """read_rtlil psx.il; read_verilog -overwrite tdp.v; read_verilog profile.v;
hierarchy -check -top profile; synth_xilinx -flatten -family xc7 -top profile -noiopad -noclkbuf;
check -assert; tee -o xc7-profile.json stat -json -tech xilinx;
select -write y18.txt t:RAMB18E1; select -write y36.txt t:RAMB36E1; stat -tech xilinx"""


def compare(work, memory, output):
    old = json.loads((ROOT / "results/xc7-profile.json").read_text())
    replay = json.loads((work / "xc7-profile.json").read_text())
    required = old["design"]["num_cells_by_type"]
    if required != replay["design"]["num_cells_by_type"]:
        raise ValueError("The study's Yosys resource counts were not reproduced")
    by_block = {}
    records = []

    def record(tool, block, prim, path):
        by_block.setdefault(block.lower(), Counter())[(tool, prim)] += 1
        records.append(dict(tool=tool, block=block.lower(), primitive=prim, name=path))

    for size in (18, 36):
        name = f"RAMB{size}E1"
        cells = (work / f"y{size}.txt").read_text().splitlines()
        if len(set(cells)) != len(cells) or len(cells) != required[name]:
            raise ValueError(f"Incomplete Yosys {size} Kb instance list")
        for path in cells:
            found = re.search(r"dut\.ipsx_top\.(\w+)\.", path, re.I)
            if not found:
                raise ValueError(f"Unknown Yosys memory owner: {path}")
            record("yosys", found[1], name, path)
    with memory.open(newline="") as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            prefix, top, block, rest = row["name"].split("/", 3)
            if (prefix, top) != ("dut", "ipsx_top") or not rest:
                raise ValueError(row)
            record("vivado", block, row["primitive"], row["name"])

    output.mkdir(parents=True, exist_ok=False)
    with (output / "cells.csv").open("w", newline="") as stream:
        table = csv.DictWriter(stream, fieldnames=records[0].keys(), lineterminator="\n")
        table.writeheader()
        table.writerows(records)
    with (output / "blocks.csv").open("w", newline="") as stream:
        table = csv.writer(stream, lineterminator="\n")
        table.writerow(["block", "yosys36", "yosys18", "vivado36", "vivado18", "yosys", "vivado", "delta"])
        for block, data in sorted(by_block.items()):
            fields = [data[tool, f"RAMB{size}E1"] for tool in ("yosys", "vivado") for size in (36, 18)]
            before = fields[0] + fields[1] / 2
            after = fields[2] + fields[3] / 2
            table.writerow([block, *fields, before, after, after-before])
    print("Compared", len(records), "primitive names in", len(by_block), "blocks")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path, help="work/ directory from build_xc7.sh ... import")
    p.add_argument("memory", type=Path, help="memory.tsv from the Vivado profile")
    p.add_argument("output", type=Path)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    if not args.collect:
        with (args.work / "profile.log").open("x") as log:
            subprocess.run(["yosys", "-Q", "-p", SCRIPT], cwd=args.work, check=True,
                           stdout=log, stderr=subprocess.STDOUT)
    compare(args.work, args.memory, args.output)
