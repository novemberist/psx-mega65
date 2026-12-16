#!/usr/bin/env python3
"""Perturb one line-number bit and observe the accepted requests of the full GPU."""
import argparse
import csv
import json
from pathlib import Path
import re
import shutil
import subprocess

from transactions import DEFAULT, EXPERIMENTS, ROOT, REV, digest, once
from prepare import load_stage, prepare
import replay


def perturb(text, picoseconds, bit):
    for label, signal in [("SRC", "videoout_request"), ("DST", "videoout_request_2x")]:
        marker = "   -- video timing\n"
        text = once(text, marker, f"""   process({signal}.lineInNext)
   begin
      if now > 0 ns and {signal}.fetch = '1' then
         report "{label}," & integer'image(to_integer({signal}.lineInNext));
      end if;
   end process;

""" + marker)
    if not picoseconds:
        return text
    # Change only the physical arrival time at the receiving register.
    # The pixel-domain request and the reference video timing remain intact.
    tag = "   videoout_request_vid <= videoout_request;"
    text = once(text, "   signal videoout_request_s2", """   signal b1_slow_x : std_logic := '0';
   signal videoout_request_s2""")
    text = once(text, tag, tag + f"""
   b1_slow_x <= transport videoout_request.lineInNext({bit}) after {picoseconds} ps;""")
    if "b1_line_capture" in text:
        anchor = "            b1_line_capture <= videoout_request.fetch & b1_line_width & videoout_request.lineInNext;"
        extra = f"            b1_line_capture({bit}) <= b1_slow_x;"
    else:
        anchor = "         videoout_request_s1  <= videoout_request;"
        extra = f"         videoout_request_s1.lineInNext({bit}) <= b1_slow_x;"
    return once(text, anchor, anchor + "\n" + extra)


def build(folder, lib, delay, bit):
    folder.mkdir(parents=True, exist_ok=False)
    for name in ("psx", "mem"):
        shutil.copytree(lib / name, folder / name)
    for name in ("gpu_videoout.vhd", "gpu.vhd"):
        shutil.copyfile(lib / name, folder / name)
    video = perturb((lib / "gpu_videoout_async.vhd").read_text(), delay, bit)
    (folder / "gpu_videoout_async.vhd").write_text(video)
    tb = (EXPERIMENTS / "gpu_probe.vhd").read_text()
    tb = once(tb, "        wait until frames = 2;", """        wait until requests>=24;
        wait for 1 us;
        std.env.finish;
        wait until frames = 2;""")
    tb = once(tb, "            requests <= requests + 1;", """            requests <= requests + 1;
            report "LINE," & integer'image(cycles) & "," & to_hstring(address_bus) &
              "," & integer'image(to_integer(unsigned(burst)));""")
    (folder / "test.vhd").write_text(tb)
    flags = ["-O3", "--std=08", "-frelaxed", "-Pmem", "-Ppsx"]
    subprocess.run(["ghdl", "-a", *flags, "--work=psx", "--workdir=psx",
                    "gpu_videoout_async.vhd", "gpu_videoout.vhd", "gpu.vhd"], cwd=folder, check=True)
    subprocess.run(["ghdl", "-a", *flags, EXPERIMENTS / "sdr_service.vhd", "test.vhd"],
                   cwd=folder, check=True)
    subprocess.run(["ghdl", "-e", *flags, "gpu_probe"], cwd=folder, check=True)


def run(folder, workload, collect):
    log = folder / f"{workload}.log"
    if not collect:
        with log.open("w") as stream:
            subprocess.run(["./gpu_probe", f"-gworkload={workload}", "--stop-time=6ms",
                            "--ieee-asserts=disable", "--assert-level=error"],
                           cwd=folder, check=True, stdout=stream, stderr=subprocess.STDOUT)
    text = log.read_text()
    data = [(int(t), int(addr, 16), int(size)) for t, addr, size in
            re.findall(r"note\): LINE,(\d+),([0-9A-F]+),(\d+)", text)]
    if len(data) != 24 or "simulation finished" not in text:
        raise ValueError(f"Incomplete scanout: {log}")
    fs = {"fs": 1, "ps": 1000, "ns": 1000000, "us": 10**9, "ms": 10**12}
    changes = [(int(t) * fs[unit], side, int(y)) for t, unit, side, y in
               re.findall(r"@(\d+)([a-z]+):\(report note\): (SRC|DST),(\d+)", text)]
    source = [y for _, side, y in changes if side == "SRC"]
    if len(source) < 10:
        raise ValueError(f"Too few source lines in {log}")
    wrong = []
    previous = current = None
    for t, side, y in changes:
        if side == "SRC":
            previous, current = current, y
        elif y not in (previous, current):
            wrong.append([t, previous, current, y])
    print(folder.name, workload, "intermediate", wrong, flush=True)
    return data, source, changes, wrong


def validate(results, inputs, out):
    out.mkdir(parents=True, exist_ok=False)
    summary = []
    with (out / "requests.csv").open("w", newline="") as stream, \
            (out / "changes.csv").open("w", newline="") as events:
        values = csv.writer(stream, lineterminator="\n")
        changes = csv.writer(events, lineterminator="\n")
        values.writerow(("mode", "workload", "bit", "delay_ps", "cycle", "address_bytes", "beats"))
        changes.writerow(("mode", "workload", "bit", "delay_ps", "time_fs", "side", "line"))
        for case in (4, 5, 6):
            expected, source, _, _ = results["original", case, 0]
            bit = 0 if case == 4 else 1
            for mode in ("original", "toggle"):
                for delay in (0, 2300):
                    requests, src, sequence, wrong = results[mode, case, delay]
                    if src != source:
                        raise ValueError(f"Different source events: {mode}, {case}, {delay}")
                    if any(ref[1:] != actual[1:] for ref, actual in zip(expected, requests)):
                        raise ValueError(f"Wrong address or burst: {mode}, {case}, {delay}")
                    delta = [actual[0] - ref[0] for ref, actual in zip(expected, requests)]
                    dst = [y for _, side, y in sequence if side == "DST"]
                    if (mode == "toggle" or delay == 0) and (src != dst or wrong or any(delta)):
                        raise ValueError(f"Lost coherence: {mode}, {case}, {delay}: {src}, {dst}, {delta}")
                    meta = (mode, case, bit, delay)
                    values.writerows(meta + row for row in requests)
                    changes.writerows(meta + row for row in sequence)
                    summary.append(dict(mode=mode, workload=case, bit=bit, delay_ps=delay,
                                        requests=len(requests), intermediate=wrong,
                                        shifted=sum(t != 0 for t in delta), max_cycles=max(map(abs, delta))))
    if not any(r["intermediate"] for r in summary):
        raise ValueError("The negative control did not expose a mixed word")
    result = dict(revision=REV, cases=summary, inputs=inputs,
                  traces={p.name: digest(p) for p in sorted(out.glob("*.csv"))})
    (out / "summary.json").write_text(json.dumps(result, indent=2) + "\n")


def matrix(work, stage, native, source, collect, out):
    config = load_stage(stage)
    native_info = json.loads((native / "inputs.json").read_text())
    if native_info["stage_manifest_sha256"] != digest(stage / "manifest.json"):
        raise ValueError("The compiled library does not belong to this stage")
    if "line_request" not in config["changes"] or config["standard"] != "ntsc":
        raise ValueError("Use the NTSC stage with a registered line payload")
    legacy = work / "original-stage"
    original = work / "original-library"
    if not collect:
        work.mkdir(parents=True, exist_ok=False)
        prepare(source, legacy, "gpu", "ntsc", legacy_lines=True)
        replay.build(None, original, legacy)
    ref = load_stage(legacy)
    changed = {key for key, value in ref["inputs"].items()
               if key.endswith(".vhd") and value != config["inputs"].get(key)}
    if changed != {"rtl/gpu_videoout_async.vhd"}:
        raise ValueError("The controls must differ only in the scanline crossing")
    results = {}
    inputs = dict(stage_sha256=digest(stage / "manifest.json"), scripts={
        str(path.relative_to(ROOT)): digest(path) for path in
        (Path(__file__).resolve(), EXPERIMENTS / "gpu_probe.vhd", Path(replay.__file__),
         Path(replay.HERE) / "line_bridge.py", Path(replay.HERE) / "prepare.py")})
    for mode, lib in (("original", original), ("toggle", native)):
        inputs[mode] = {}
        for delay, bit, runs in [(0, 0, (4, 5, 6)), (2300, 0, (4,)), (2300, 1, (5, 6))]:
            folder = work / f"{mode}-{delay}-{bit}"
            if not collect:
                build(folder, lib, delay, bit)
            video = folder / "gpu_videoout_async.vhd"
            if video.read_text() != perturb((lib / video.name).read_text(), delay, bit):
                raise ValueError("The modified video source does not match the recorded delay")
            inputs[mode][folder.name] = {name: digest(folder / name)
                                         for name in ("test.vhd", video.name, "gpu_probe")}
            for case in runs:
                results[mode, case, delay] = run(folder, case, collect)
    validate(results, inputs, out)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("out", type=Path, help="New results directory")
    p.add_argument("--stage", type=Path, required=True, help="Prepared NTSC GPU")
    p.add_argument("--replay", type=Path, required=True, help="Directory from replay.py")
    p.add_argument("--source", type=Path, default=DEFAULT)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    matrix(args.work, args.stage, args.replay, args.source, args.collect, args.out)
