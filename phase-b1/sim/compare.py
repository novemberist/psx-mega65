#!/usr/bin/env python3
"""Compare all RAM width pairs and FIFO geometries against the pinned upstream."""
import argparse
from collections import defaultdict
import csv
import json
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from prepare import DEFAULT, digest, verify

PRIMITIVES = {"syncfifo": 0, "syncfifofallthrough": 1, "syncfifofallthroughmlab": 2}


def geometries(rtl):
    rams, queues = set(), defaultdict(list)
    for path in sorted(rtl.glob("*.vhd")):
        code = re.sub(r"--.*", "", path.read_text())
        for match in re.finditer(r"entity (?:work|mem)\.(dpram_dif|syncfifo\w*)\s+"
                                 r"generic map\s*\((.*?)\)", code, re.I | re.S):
            kind, settings = match[1].lower(), match[2]
            if "CHEATCOUNT" in settings:
                count = re.search(r"constant CHEATCOUNT\s*:\s*integer := (\d+);", code)[1]
                settings = settings.replace("CHEATCOUNT", count)
            numbers = [sum(map(int, option.split("=>")[1].split("+")))
                       for option in settings.split(",")]
            if kind == "dpram_dif":
                if len(numbers) != 4:
                    raise ValueError(settings)
                rams.add(tuple(numbers))
            else:
                if len(numbers) == 3:
                    numbers.append(0)
                if len(numbers) != 4:
                    raise ValueError(settings)
                queues[(PRIMITIVES[kind], *numbers)].append(path.stem)
    if len(rams) != 8 or len(queues) != 19 or sum(map(len, queues.values())) != 21:
        raise ValueError("Unexpected upstream memory geometry")
    return sorted(rams), queues


def run(psx, work):
    verify(psx)
    ref = psx / "sim/system/src/mem"
    rtl = psx / "rtl"
    rams, queues = geometries(rtl)
    work.mkdir(parents=True, exist_ok=False)
    args = ["--std=08", "-frelaxed", "-Preference", "-Pcandidate"]
    mlab = rtl / "SyncFifoFallThroughMLAB.vhd"
    inputs = {
        "reference": [ref / "dpram.vhd", ref / "RamMLAB.vhd", rtl / "SyncFifo.vhd",
                      rtl / "SyncFifoFallThrough.vhd", mlab],
        "candidate": [HERE / "rtl/memories.vhd", HERE / "rtl/fifos.vhd", mlab],
    }
    bench = [ROOT / "experiments/ram_probe.vhd", HERE / "sim/port_probe.vhd",
             HERE / "sim/fifo_probe.vhd"]
    provenance = {
        "version": subprocess.check_output(["ghdl", "--version"], text=True).splitlines()[0],
        "sources": {str(src.relative_to(ROOT) if src.is_relative_to(HERE) or src in bench
                         else src.relative_to(psx)): digest(src)
                    for group in [*inputs.values(), bench, [Path(__file__).resolve()]] for src in group}
    }
    (work / "probes.json").write_text(json.dumps(provenance, indent=2) + "\n")
    for lib, files in inputs.items():
        (work / lib).mkdir()
        subprocess.run(["ghdl", "-a", *args, f"--work={lib}", f"--workdir={lib}", *files],
                       cwd=work, check=True)
    subprocess.run(["ghdl", "-a", *args, *bench], cwd=work, check=True)
    for path in bench:
        subprocess.run(["ghdl", "-e", *args, path.stem], cwd=work, check=True)

    def simulate(name, keys="", numbers=()):
        flags = [f"-g{k}={v}" for k, v in zip(keys.split(), numbers, strict=True)]
        result = subprocess.run([f"./{name}", *flags, "--ieee-asserts=disable", "--assert-level=error"],
                                cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        log = re.sub(r"^/.*/(\w+\.vhd:)", r"\1", result.stdout, flags=re.M)
        if result.returncode or log.count("PASS,") != 1 or "simulation finished" not in log:
            raise ValueError(f"{name} {flags}\n{log}")
        return log

    ram_log = "".join(simulate("ram_probe", "aa wa ab wb", pair) for pair in rams)
    (work / "ram.log").write_text(ram_log)
    if ram_log != (ROOT / "results/ram-probe.log").read_text():
        raise ValueError("RAM results differ from the study")
    (work / "ports.log").write_text(simulate("port_probe"))
    print("PASS: RAM geometries and extra port checks", flush=True)
    with (work / "fifo.csv").open("w", newline="") as table:
        writer = csv.writer(table, lineterminator="\n")
        writer.writerow("mode depth bits near_full near_empty cycles checked wraps simultaneous clients".split())
        for params, clients in sorted(queues.items()):
            result = simulate("fifo_probe", "mode depth bits hi lo", params)
            record = [int(x) for x in result.split("PASS,FIFO,")[1].splitlines()[0].split(",")]
            if tuple(record[:5]) != params or len(record) != 9:
                raise ValueError(record)
            writer.writerow([*record, " ".join(clients)])
            print(*record, *clients, flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("--source", type=Path, default=DEFAULT)
    args = p.parse_args()
    run(args.source.resolve(), args.work.resolve())
