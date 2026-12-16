#!/usr/bin/env python3
"""Run the isolated GHDL traffic probe or collect existing results."""

import argparse
import csv
from pathlib import Path
import subprocess

NAMES = [
    "fill",
    "copy",
    "blend",
    "opaque_x1",
    "scan320",
    "scan640i",
    "scan640i24",
    "texture15",
    "blend_texture15",
    "texture4",
]
COLUMNS = [
    "workload",
    "width",
    "lines",
    "write_interval",
    "read_interval",
    "read_latency",
    "cycles",
    "requests",
    "read_words",
    "max_burst",
    "write_words",
    "write_bytes",
    "write_span",
]


def run(build, workload, interval, collect, latency=8):
    log = build / (
        f"i{interval}-w{workload}.log" if latency == 8 else f"l{latency}-w{workload}.log"
    )
    if not collect:
        with log.open("w") as stream:
            subprocess.run(
                [
                    "./gpu_probe",
                    "--ieee-asserts=disable",
                    f"-gworkload={workload}",
                    f"-gwrite_interval={interval}",
                    f"-gread_interval={interval}",
                    f"-gread_latency={latency}",
                ],
                stdout=stream,
                stderr=subprocess.STDOUT,
                cwd=build,
                check=True,
            )
    raw = log.read_text()
    assert "simulation finished" in raw, log
    values = raw.split("PROBE,", 1)[1].splitlines()[0].split(",")
    assert len(values) == len(COLUMNS)
    row = dict(zip(COLUMNS, map(int, values)))
    assert row["workload"] == workload and row["write_interval"] == interval
    assert row["read_interval"] == interval and row["read_latency"] == latency
    if 4 <= workload <= 6:
        # The scan tests use GP1 registers. The rectangle size generics do not apply.
        row["width"] = row["lines"] = row["write_span"] = ""
    else:
        assert row["write_bytes"] == 2 * 320 * 240
    row["name"] = NAMES[workload]
    row["bus_bytes"] = (row["read_words"] + row["write_words"]) * 8
    row["nominal_us"] = round(row["cycles"] / 67.7376, 3)
    return row


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("--collect", action="store_true", help="Only parse completed log files")
    args = parser.parse_args()
    rows = []
    for case in range(len(NAMES)):
        for delay in ([1] if 4 <= case <= 6 else [1, 3, 5]):
            rows.append(run(args.build, case, delay, args.collect))
    with (args.build / "gpu-probe.csv").open("w") as stream:
        writer = csv.DictWriter(
            stream, fieldnames=COLUMNS + ["name", "bus_bytes", "nominal_us"], lineterminator="\n"
        )
        writer.writeheader()
        writer.writerows(rows)
    with (args.build / "gpu-latency.csv").open("w") as stream:
        writer = csv.DictWriter(
            stream, fieldnames=COLUMNS + ["name", "bus_bytes", "nominal_us"], lineterminator="\n"
        )
        writer.writeheader()
        for latency in [4, 8, 16, 24]:
            writer.writerow(run(args.build, 7, 3, args.collect or latency == 8, latency))
