#!/usr/bin/env python3
"""Exercise the actual GPU with a blocking SDRAM timing model and collect log counters."""

import argparse
import csv
from pathlib import Path
import subprocess

CASES = (
    (7, 100, 32, 8, True),
    (7, 133, 32, 8, True),
    (7, 162, 32, 8, True),
    (7, 162, 32, 8, False),
    (7, 162, 32, 1, True),
    (10, 100, 32, 8, True),
    (10, 133, 32, 8, True),
    (10, 162, 32, 8, True),
    (11, 162, 48, 8, True),
    (13, 162, 48, 8, True),
)
SHARED = [(10, 162, 32, 8, True), (11, 162, 48, 8, True), (13, 162, 48, 8, True)]
NAMES = {7: "texture15", 10: "mixed", 11: "interlace_skip", 13: "stress"}
FIELDS = (
    "core_cycles sdr_ticks cpu_bytes peak_cpu_queue gpu_read_words gpu_write_words "
    "write_groups peak_write_queue single_word_reads total_single_latency "
    "p99_single_latency max_single_latency row_opens refreshes occupied_ticks"
).split()


def counters(line, prefix):
    return [int(n) for n in line.split(prefix + ",", 1)[1].split(",")]


def run(path, case, collect, shared=False):
    workload, rate, target, row_run, bypass = case
    allowance = str(bypass).lower()
    suffix = "-all" if shared else ""
    extra = (460800 if workload == 10 else 864000) if shared else 0
    log = path / f"{workload}-{rate}-{target}-{row_run}-{allowance}{suffix}.log"
    if not collect:
        with log.open("w") as stream:
            subprocess.run(
                [
                    "./gpu_probe",
                    f"-gworkload={workload}",
                    f"-gsdr_mhz={rate}",
                    f"-gcpu_mb={target}",
                    f"-grow_run={row_run}",
                    f"-gbypass_writes={allowance}",
                    f"-gscaler_hz={extra}",
                    "--ieee-asserts=disable",
                    "--assert-level=error",
                ],
                stdout=stream,
                stderr=subprocess.STDOUT,
                cwd=path,
                check=True,
            )
    text = log.read_text()
    if "simulation finished" not in text or "START," not in text:
        raise ValueError(f"Incomplete run {log}")
    lines = text.split("START,", 1)[1].splitlines()
    info = next(counters(line, "SDR") for line in lines if "SDR," in line)
    draw, frames = next(counters(line, "COMPLETED") for line in lines if "COMPLETED," in line)
    fetch = [counters(line, "FETCH")[0] for line in lines if "FETCH," in line]
    scaler, spu = next((counters(line, "EXTRA") for line in lines if "EXTRA," in line), (0, 0))
    assert (scaler > 0) == shared and (spu > 0) == shared
    row = dict(
        name=NAMES[workload],
        workload=workload,
        mhz=rate,
        target_MB_s=target,
        layout="shared" if shared else "split",
        scaler_bytes=scaler,
        spu_bytes=spu,
        cpu_row_run=row_run,
        bypass=int(bypass),
        draw_cycles=draw,
        fields_crossed=frames,
        completed_line_fetches=len(fetch),
        max_fetch_cycles=max(fetch, default=0),
    )
    row.update(dict(zip(FIELDS, info, strict=True)))
    # Service starts before advancing the START edge and includes the FINISH edge.
    # The VHDL counter reports the difference between the two edge indices.
    row["core_cycles"] += 1
    assert row["gpu_write_words"] > 0 and row["single_word_reads"] > 0
    assert row["occupied_ticks"] <= row["sdr_ticks"]
    assert abs(row["core_cycles"] * rate / 67.7376 - row["sdr_ticks"]) < 1
    row.update(
        draw_ms=round(draw / 67737.6, 4),
        window_ms=round(row["core_cycles"] / 67737.6, 4),
        cpu_MB_s=round(row["cpu_bytes"] * rate / row["sdr_ticks"], 4),
        mean_single_latency=round(row["total_single_latency"] / row["single_word_reads"], 4),
        max_fetch_us=round(row["max_fetch_cycles"] / 67.7376, 4),
        busy_pct=round(100 * row["occupied_ticks"] / row["sdr_ticks"], 4),
    )
    return row


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("--collect", action="store_true", help="Read existing log files")
    args = parser.parse_args()
    rows = [run(args.build, case, args.collect) for case in CASES]
    rows += [run(args.build, case, args.collect, True) for case in SHARED]
    with (args.build / "sdr-probe.csv").open("w") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
