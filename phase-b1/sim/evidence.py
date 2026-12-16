#!/usr/bin/env python3
"""Verify the separate simulations and collect the portable B1 test evidence."""
import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re
import shutil

import polygons
import readback
import replay
import transactions
from transactions import HERE, ROOT, REV, digest
from prepare import load_stage


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def read(path):
    return json.loads(path.read_text())


def store(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n")


def check_sources(sources):
    for name, value in sources.items():
        if name.startswith(("phase-b1/", "experiments/")):
            require(digest(ROOT / name) == value, f"Source changed: {name}")


def probes(folder, out):
    check_sources(read(folder / "probes.json")["sources"])
    require((folder / "ram.log").read_bytes() == (ROOT / "results/ram-probe.log").read_bytes(),
            "RAM probe differs from study")
    require("PASS,PORTS,256x64,256x10,CS,CE,WRITE_FIRST" in (folder / "ports.log").read_text(),
            "Missing extra port checks")
    with (folder / "fifo.csv").open(newline="") as stream:
        cases = list(csv.DictReader(stream))
    actual = {tuple(int(row[k]) for k in ("mode", "depth", "bits", "near_full", "near_empty"))
              for row in cases}
    require(len(cases) == len(actual) == 19, "Incomplete FIFO coverage")
    totals = Counter()
    for row in cases:
        require(int(row["cycles"]) >= int(row["checked"]) > int(row["depth"]), "Short FIFO run")
        require(int(row["wraps"]) > 0 and int(row["simultaneous"]) > 0, "Missing FIFO boundary")
        totals["clients"] += len(row["clients"].split())
        for key in ("cycles", "checked", "wraps", "simultaneous"):
            totals[key] += int(row[key])
    for name in ("probes.json", "ram.log", "ports.log", "fifo.csv"):
        shutil.copyfile(folder / name, out / name)
    return dict(rams=8, fifos=len(cases), **totals)


def records(folder, out, which):
    name = which.__name__ + ".json"
    meta = read(folder / name)
    check_sources(meta["sources"])
    require(meta["revision"] == REV, "Unexpected upstream revision")
    cases = which.check(folder, True)
    require(meta["cases"] == cases, "Input traces and summary disagree")
    store(out / name, meta)
    details = {}
    if which is transactions:
        overlaps = Counter()
        for case in cases:
            overlaps.update(case["overlapping_reads"])
            case_id = f"{case['case']}-{case['interval']}"
            details[case_id] = which.run(folder, "native", case["case"], case["interval"], True)[0]
        counts = dict(cases=len(cases), transfers=sum(n["accesses"] for n in cases),
                      writes=sum(n["writes"] for n in cases), injected=dict(overlaps))
    else:
        for i in range(len(cases)):
            log = (folder / "native" / f"case-{i+20}.log").read_text()
            details[str(i+20)] = re.findall(r"note\): ((?:TRI|B1),.+)", log)
        counts = dict(cases=len(cases), commands=[len(n["cycles"]) for n in cases],
                      writes=[n["writes"] for n in cases])
    store(out / (which.__name__ + "-traces.json"), details)
    return counts


def supervisor(folder, out):
    events = (folder / "guard.log").read_text().split("PASS,supervisor\n")
    require(len(events) == 2 and events[0].splitlines() ==
            ["WATCHDOG,131072", "LOCK_LOSS,0", "LOCK_LOSS,1", "LOCK_LOSS,2"], "Reset coverage")
    (out / "guard.log").write_text(events[0] + "PASS,supervisor\n")
    expected = (HERE / "sim/guards.sh").read_text().split("<<'EXPECTED'\n")[1].split("EXPECTED\n")[0]
    require((folder / "model.log").read_text() == expected, "SMT results")
    for name in ("solver.txt", "model.log"):
        shutil.copyfile(folder / name, out / name)


def vendor(path, out, marker):
    text = (path / "simulation.log").read_text()
    require("****** xsim v" in text and "run -all\n" in text, "Missing XSim banner")
    require(not re.search(r"^(Fatal:|Error:|.*Collision Error)", text, re.M | re.I), "Simulation error")
    events = text.split("run -all\n", 1)[1].split("$finish called at time", 1)
    require(len(events) == 2 and events[0].strip().splitlines()[-1].startswith("PASS," + marker),
            f"Missing completion marker for {path.name}")
    banner = "\n".join(text.strip().splitlines()[:2])
    out.write_text(banner + "\n" + events[0])
    return events[0].splitlines()


def clocks(folder, out):
    results = {}
    for value, name in enumerate(("ntsc", "pal")):
        events = vendor(folder / name, out / f"clocks-{name}.log", f"clocks,{value},")
        require("WARM_RESET,8" in events and any(s.startswith("RELOCK,") for s in events)
                and int(events[-1].split(",")[-1]) >= 127, "Clock/reset checks")
        periods = {}
        for row in events:
            if row.startswith("PERIOD,"):
                _, clock, observed, target = row.split(",")
                periods[clock] = float(observed)
                require(abs(float(observed) / float(target) - 1) < 0.0005, "Period outside tolerance")
        require(set(periods) == {"clk1x", "clk2x", "clk3x", "clkvid"}, "Clock coverage")
        results[name] = periods
    return results


def check_netlist(folder, stage, bench, out):
    meta = load_stage(stage)
    if meta["target"] != ("memory" if bench == "storage" else "gpu"):
        raise ValueError(f"{bench}: unexpected synthesis target")
    files = (stage / "manifest.json", stage / "post_synth.dcp", HERE / "sim/netlist.sh",
             HERE / f"sim/{bench}_tb.sv", (stage if bench == "storage" else folder) / "netlist.v")
    recorded = {name: h for h, name in (s.split() for s in (folder / "inputs.sha256").read_text().splitlines())}
    require(recorded == {f.name: digest(f) for f in files}, f"Incorrect {bench} netlist or test inputs")
    store(out / f"{bench}-inputs.json", recorded)


def netlists(memory, gpu, out, memory_stage, gpu_stage):
    check_netlist(memory, memory_stage, "storage", out)
    check_netlist(gpu, gpu_stage, "graphics", out)
    test = vendor(memory, out / "storage.log", "storage")
    rams = [s for s in test if s.startswith("PASS,RAM,")]
    fifos = [list(map(int, s.split(",")[2:])) for s in test if s.startswith("PASS,FIFO,")]
    require(len(rams) == 9 and len(fifos) == 6 and "PASS,MLAB,256,10" in test, "UNISIM storage coverage")
    events = vendor(gpu, out / "graphics.log", "graphics")
    require("FILL,0,32,001f,0000000" in events and "FILL,1,32,7c00,0001820" in events, "Fill words")
    require([s.split(",")[2] for s in events if s.startswith("STATUS,")] == list("101101"), "GP1 status")
    require("CLIP,11,30,0103070f1f3f3f07" in events, "Clipped pixels")
    require([s.split(",")[1] for s in events if s.startswith("GPUREAD,")] ==
            ["33332222", "55554444", "77776666"], "Wrong readback data")
    require(any(s.startswith("READBACK,1,3,") and int(s.split(",")[-1]) > 0 for s in events),
            "Missing backpressure on GPUREAD")
    require([s for s in events if s.startswith("SCANOUT,")] ==
            ["SCANOUT,1,0000800,80", "SCANOUT,2,0001000,80"], "Unexpected initial line requests")
    return dict(rams=len(rams), fifos=len(fifos), cycles=sum(n[-2] for n in fifos),
                checked=sum(n[-1] for n in fifos), netlist_sha256=digest(gpu / "netlist.v"))


def burst_checks(folder, out):
    results = readback.check(folder)
    with (folder / "readback.csv").open(newline="") as stream:
        rows = list(csv.reader(stream))
        require([[int(n) for n in row] for row in rows[1:]] == results, "Different readback data")
    shutil.copyfile(folder / "readback.csv", out / "readback.csv")
    shutil.copyfile(folder / "native/test.log", out / "readback.log")
    return dict(cases=len(results), requested=sum(v[2] for v in results),
                extra_beats=sum(v[5] for v in results), cpu_words=sum(v[6] for v in results))


def compare_expression(folder, out):
    events = vendor(folder, out / "clipping.log", "clipping")
    row, = [v for v in events if v.startswith("COMPARE,")]
    count, below, above, revised = map(int, row.split(",")[1:])
    require(count == 4096 * 1024 and revised == 0, "Signed coordinate comparison failed")
    return dict(pairs=count, original_negative_errors=below, original_nonnegative_errors=above,
                revised_errors=revised, source_sha256=digest(folder / "clipping.vhd"),
                netlist_sha256=digest(folder / "netlist.v"))


def replays(folder, stage, out):
    meta = read(folder / "inputs.json")
    check_sources(meta["sources"])
    manifest = load_stage(stage)
    require(meta["revision"] == REV and meta["stage_manifest_sha256"] == digest(stage / "manifest.json"),
            "Wrong replay source")
    require(all(manifest["inputs"][k] == v for k, v in meta["staged_rtl"].items()),
            "Inconsistent staged VHDL")
    data = replay.check(folder, False)
    require(data == read(folder / "replay.json"), "Inconsistent replay")
    shutil.copyfile(stage / "manifest.json", out / "replay-stage.json")
    store(out / "replay-inputs.json", meta)
    store(out / "replay.json", data)
    return dict(cases=len(data), events=sum(r["records"] for r in data))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="New results directory")
    for name in ("probes", "transactions", "polygons", "guard", "clocks", "storage", "graphics",
                 "replay", "stage", "memory-stage", "readback", "clipping"):
        parser.add_argument("--" + name, type=Path, required=True)
    opt = parser.parse_args()
    out = opt.out
    out.mkdir(parents=True, exist_ok=False)
    supervisor(opt.guard, out)
    summary = dict(revision=REV,
                   rtl=probes(opt.probes, out),
                   transactions=records(opt.transactions, out, transactions),
                   polygons=records(opt.polygons, out, polygons),
                   periods_ps=clocks(opt.clocks, out),
                   netlists=netlists(opt.storage, opt.graphics, out, opt.memory_stage, opt.stage),
                   readback=burst_checks(opt.readback, out),
                   comparison=compare_expression(opt.clipping, out),
                   replay=replays(opt.replay, opt.stage, out))
    sources = [HERE / "rtl/clocks.sv", *(HERE / "sim" / name for name in
               ("guard_tb.sv", "invariants.smt2", "clocks_tb.sv", "graphics_tb.sv",
                "storage_tb.sv", "netlist.sh", "clocks.sh", "guards.sh", "evidence.py",
                "readback.py", "readback.vhd", "clipping.py", "clipping.sh", "clipping_tb.sv"))]
    summary["sources"] = {str(f.relative_to(ROOT)): digest(f) for f in sources}
    for path in out.iterdir():
        require(not re.search(r"/home/|/tmp/|/run/user/", path.read_text()), "Local path in evidence")
    summary["files"] = {p.name: digest(p) for p in sorted(out.iterdir())}
    store(out / "summary.json", summary)
    print("Validated", len(summary["files"]), "evidence files")


if __name__ == "__main__":
    main()
