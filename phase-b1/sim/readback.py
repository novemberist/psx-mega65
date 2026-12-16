#!/usr/bin/env python3
"""Check GP0 C0 reads with held requests, delayed replies and CPU-side stalls."""
import argparse
import csv
from pathlib import Path
import re
import subprocess

from transactions import EXPERIMENTS, HERE, once


def testbench():
    text, _ = (EXPERIMENTS / "gpu_probe.vhd").read_text().split("  fixed : if sdr_mhz = 0 generate")
    text = text.replace("gpu_probe", "readback")
    text = once(text, "  signal clk1x", """  signal cpu_read, stalled : std_logic := '0';
  signal returned : std_logic_vector(31 downto 0);
  signal supplied : std_logic_vector(63 downto 0) := (others => '0');
  signal received : natural := 0;
  function pixel(x : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned(((x+1)*16#1111#) mod 65536,16));
  end function;
  signal clk1x""")
    text = once(text, "bus_read => '0'", "bus_read => cpu_read, bus_dataRead => returned, bus_stall => stalled")
    text = once(text, 'vram_DOUT => x"1234123412341234"', "vram_DOUT => supplied")
    return text + (HERE / "sim/readback.vhd").read_text()


def run(work, name, libraries):
    folder = work / name
    folder.mkdir()
    flags = ["--std=08", "-frelaxed", "-Ppsx", "-Pmem"]
    for lib in ("psx", "mem"):
        (folder / lib).symlink_to((libraries / lib).resolve(), target_is_directory=True)
    (folder / "test.vhd").write_text(testbench())
    subprocess.run(["ghdl", "-a", *flags, "test.vhd"], cwd=folder, check=True)
    subprocess.run(["ghdl", "-e", *flags, "readback"], cwd=folder, check=True)
    with (folder / "test.log").open("w") as log:
        subprocess.run(["./readback", "--ieee-asserts=disable", "--assert-level=error",
                        "--stop-time=2ms"], cwd=folder, check=True, stdout=log, stderr=subprocess.STDOUT)


def check(work):
    data = [(work / name / "test.log").read_text() for name in ("reference", "native")]
    if data[0] != data[1] or "simulation finished" not in data[0]:
        raise ValueError("GPUREAD timing or payload differs")
    captures = [list(map(int, row.split(","))) for row in re.findall(r"note\): READBACK,([0-9,]+)", data[0])]
    if [v[:2] for v in captures] != [[x,w] for x in range(4) for w in range(1,17)]:
        raise ValueError("Incomplete GPUREAD coverage")
    records = []
    for x, width, beats, stalls in captures:
        even = (width + 1) & ~1
        minimum = (x + width + 3)//4
        expected = (even+3)//4 + int(x>0 and x+even>4)
        if beats != expected or beats < minimum or stalls < 1:
            raise ValueError(f"Unexpected result at {x},{width}: {beats}, {stalls}")
        records.append([x, width, beats, stalls, minimum, beats-minimum, even//2])
    return records


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("--reference", type=Path, help="Reference directory from transactions.py")
    p.add_argument("--replay", type=Path, help="Staged GPU directory from replay.py")
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    if not args.collect:
        if not (args.reference and args.replay):
            p.error("Both compiled HDL libraries required")
        args.work.mkdir(parents=True, exist_ok=False)
        run(args.work, "reference", args.reference)
        run(args.work, "native", args.replay)
    results = check(args.work)
    with (args.work / "readback.csv").open("w", newline="") as out:
        writer = csv.writer(out, lineterminator="\n")
        writer.writerow("x,width,beats,stall_cycles,minimum,extra_beats,cpu_words".split(","))
        writer.writerows(results)
    print("GPUREAD", len(results), "cases", sum(row[6] for row in results), "words")
