#!/usr/bin/env python3
"""Exercise the GP1 word crossing between both supported free-running clocks."""
import argparse
import csv
import json
from pathlib import Path
import re
import subprocess

from transactions import DEFAULT, HERE, ROOT, REV, digest, once, verify
from settings_bridge import bridge, DECL, PUBLISH, RECEIVE, ORIGINAL_DECL, ORIGINAL_INPUT

PHASES = (0, 1000, 4670, 8990, 13000, 18500)


def unit(original, revised):
    bridge(original)
    if revised:
        name, decl, logic, sample = "crossing", DECL, PUBLISH, RECEIVE
        for bank in "ab":
            decl += f"\n   signal slow_{bank} : std_logic;"
            logic += f"   slow_{bank} <= transport b1_cfg_{bank}.hDisplayRange(0) after arrival;\n"
            patch = f"               b1_taken_{bank} <= b1_cfg_{bank};"
            sample = once(sample, patch, patch + f"\n               b1_taken_{bank}.hDisplayRange(0) <= slow_{bank};")
        decl += "\n   signal late : std_logic;"
        logic += "   late <= transport b1_cfg_tag after tag_delay;\n"
        sample = once(sample, "videoout_settings_s2 <= b1_cfg_tag;", "videoout_settings_s2 <= late;")
    else:
        name = "control"
        decl = ORIGINAL_DECL + "\n   signal slow : std_logic;"
        logic = "   slow <= transport videoout_settings_1x.hDisplayRange(0) after arrival;\n"
        sample = ORIGINAL_INPUT + "\n         videoout_settings_s2.hDisplayRange(0) <= slow;"
    return f"""library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.pGPU.all;
entity {name} is
   generic(arrival, tag_delay : time);
   port(clk1x, clkvid : in std_logic;
        videoout_settings_1x : in tvideoout_settings;
        videoout_settings : out tvideoout_settings);
end entity;
architecture rtl of {name} is
{decl}
begin
{logic}
   process(clkvid)
   begin
      if rising_edge(clkvid) then
{sample}
      end if;
   end process;
end architecture;
"""


def exercise(work, source, collect, out):
    verify(source)
    raw = source / "rtl/gpu_videoout_async.vhd"
    package = source / "rtl/pGPU.vhd"
    test = HERE / "sim/settings_tb.vhd"
    proof = HERE / "sim/crossing_windows.smt2"
    vhdl = "".join(unit(raw.read_text(), mode) for mode in [False, True])
    def run(*cmd):
        subprocess.run(["ghdl", *cmd], cwd=work, check=True)
    if not collect:
        work.mkdir(parents=True, exist_ok=False)
        with (work / "windows.log").open("w") as stream:
            subprocess.run(["z3", "-smt2", proof], check=True, stdout=stream)
        (work / "stages.vhd").write_text(vhdl)
        run("-a", "--std=08", package.resolve(), "stages.vhd", test)
        run("-e", "--std=08", "settings_probe")
    if (work / "stages.vhd").read_text() != vhdl:
        raise ValueError("GP1 test inputs changed")
    checked = (work / "windows.log").read_text()
    if checked.splitlines() != [
        "gp1_lost_tag_or_outside_window", "unsat", "gp1_reachable_earliest_margin", "sat",
        "gp1_reachable_latest_margin", "sat", "line_outside_window", "unsat",
        "line_reachable_latest", "sat",
    ]:
        raise ValueError("Unexpected crossing proof or coverage result")
    rows = []
    for pal in ("false", "true"):
        for phase in PHASES:
            path = work / f"{pal}-{phase}.log"
            if not collect:
                with path.open("w") as stream:
                    subprocess.run(["./settings_probe", f"-gpal={pal}", f"-gphase_ps={phase}",
                                    "--assert-level=error", "--ieee-asserts=disable"],
                                   cwd=work, check=True, stdout=stream, stderr=subprocess.STDOUT)
            text = path.read_text()
            values, = re.findall(rf"PASS,GP1,{pal},{phase},(\d+),(\d+),(\d+)", text)
            count, wrong, delayed = map(int, values)
            if count != 4096 or count != delayed or wrong <= 0 or "simulation finished" not in text:
                raise ValueError(f"Incomplete GP1 transfer test: {path.name}")
            rows.append(["pal" if pal == "true" else "ntsc", phase, count, wrong, 0, delayed])
            print(*rows[-1], flush=True)
    out.mkdir(parents=True, exist_ok=False)
    (out / "windows.log").write_text(checked)
    with (out / "gp1.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["standard", "phase_ps", "words", "original_mixed_samples", "revised_errors", "delayed_words"])
        writer.writerows(rows)
    sources = {str(f.relative_to(ROOT)): digest(f)
               for f in (test, proof, HERE / "settings_bridge.py", Path(__file__).resolve())}
    meta = dict(revision=REV, sources=sources, upstream={p.name: digest(p) for p in (raw, package)},
                generated_sha256=digest(work / "stages.vhd"), csv_sha256=digest(out / "gp1.csv"),
                proof_sha256=digest(out / "windows.log"))
    (out / "summary.json").write_text(json.dumps(meta, indent=2) + "\n")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--source", type=Path, default=DEFAULT)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    exercise(args.work, args.source, args.collect, args.out)
