#!/usr/bin/env python3
"""Extract the inclusive PSX hierarchy and timing data from a Quartus 17 flow."""

import argparse
import csv
from pathlib import Path
import shutil


def report_rows(path):
    for line in path.read_text(encoding="latin1").splitlines():
        if line.startswith(";"):
            yield [field.strip() for field in line.split(";")[1:-1]]


def extract(source, output):
    output.mkdir(exist_ok=True, parents=True)
    for step, name in (("fit", "fit"), ("map", "map"), ("sta", "timing")):
        shutil.copyfile(source / f"PSX.{step}.summary", output / f"quartus-{name}.txt")

    top = "|sys_top"
    wrapper = top + "|emu:emu"
    core = wrapper + "|psx_mister:psx"
    soc = core + "|psx_top:ipsx_top"
    hierarchy = (top, wrapper, core, soc)
    seen = set()
    with (output / "quartus-entities.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(
            [
                "path",
                "alm_needed",
                "alm_placed",
                "alm_memory",
                "comb_alut",
                "logic_regs",
                "io_regs",
                "block_memory_bits",
                "m10k",
                "dsp",
            ]
        )
        for row in report_rows(source / "PSX.fit.rpt"):
            if len(row) != 17 or not row[0].startswith("|"):
                continue
            path = row[14]
            if path not in hierarchy and not (path.startswith(soc + "|") and path.count("|") == 5):
                continue
            # Values in parentheses count only logic directly assigned to the entity.
            writer.writerow([path] + [row[i].split()[0] for i in (1, 2, 5, 6, 7, 8, 9, 10, 11)])
            seen.add(path)
    if not seen.issuperset(hierarchy):
        raise ValueError("Unexpected report format or PSX hierarchy")
    with (output / "quartus-constraints.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["property", "setup", "hold"])
        for row in report_rows(source / "PSX.sta.rpt"):
            if len(row) == 3 and row[0].startswith(("Unconstrained ", "Illegal Clocks")):
                writer.writerow(row)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Quartus output_files directory")
    parser.add_argument("output", type=Path, help="Destination for the CSV and text files")
    args = parser.parse_args()
    extract(args.source, args.output)
