#!/usr/bin/env python3
"""Stage and simulate an isolated two-layout U44 experiment for a single R6 image."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import measure
import prepare
from overlay import clock_plan

HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(HERE/"sim"))
import bank_mapping
import load11

CLOCK = clock_plan(110,14)
MAGIC = measure.PAIR_MAGIC
STUDY = dict(magic=MAGIC.decode(),rates=list(measure.PAIR_RATES),stripe_bit=11,
             swapped_mib=[16,33],layouts=dict(I="stripes",F="stripes",M="stripes",S="single",D="stripes"))
STRATEGY = "Performance_Explore"


def exploration():
    """Keep the original synthesis, clocks, timing checks and final routed checkpoint."""
    source = (HERE / "board/build.tcl").read_text()
    before = "run_stage impl_1 route_design"
    return bank_mapping.replace(source,before,f"""set_property STRATEGY {STRATEGY} [get_runs impl_1]
if {{[get_property STRATEGY [get_runs impl_1]] ne "{STRATEGY}"}} {{error "Implementation strategy changed"}}
{before}""")


def specialization():
    """M and S use exactly the same rates. Mode S keeps the original address connection."""
    rates,copies = load11.specialization("stripes")
    change = bank_mapping.replace
    if rates["S"] != measure.PAIR_RATES:
        raise ValueError("Reference case 11 changed")
    source = change(copies["u44_source.sv"], "7500 : 5000", "7500 : 7500")
    copies["u44_source.sv"] = source
    # The stimulus is latched at start and held across BIST, window, drain and audit.
    core = change(copies["u44_probe.sv"], "wire swap_row = (", "wire swap_row = !stress && (")
    core = change(core, "Simulation only.", "Paired bank diagnostic.")
    core = change(core, "parameter integer SHORT_MS = 10,", "parameter integer SHORT_MS = 100,")
    core = change(core, "integrity, mixed, stress, 30 min mixed", "integrity, striped, single, 30 min striped")
    hex_tag = f"{int.from_bytes(MAGIC,'little'):016x}"
    copies["u44_probe.sv"] = change(core, '315f_4134_3455_3652; // "R6U44A_1"',
                                    hex_tag+'; // "'+MAGIC.decode()+'"')
    oracle = change(copies["probe.cpp"], "0x315f413434553652ULL", f"0x{hex_tag}ULL")
    oracle = change(oracle,"5000,1297,721,432","7500,1297,721,432")
    copies["probe.cpp"] = change(oracle, "if (logical_byte & (1u << 11))",
                                  "if (mode != 2 && (logical_byte & (1u << 11)))")
    # Both direct schedules are computed separately by load11.py.
    del copies["schedule.cpp"]
    return copies


def verify(config):
    expected = load11.hashes(specialization())
    files = config["probe_files"]
    if (config["clock"] != CLOCK or config["short_ms"] != 100
            or config["cpu_quota"] != 5 or config["long_ms"] != 1_800_000
            or not config["audio_muted"] or config["load11"] != STUDY
            or any(files.get(k) != sha for k,sha in expected.items()
                   if k.endswith((".sv",".svh")) and k != "probe_tb.sv")):
        raise ValueError("Inconsistent two-layout probe")
    # All I/O logic, clocks, ROMs and constraints must be from the reviewed build.
    baseline = json.loads((HERE.parent/"results/phase-a/vivado/110/manifest.json").read_text())
    baseline["short_ms"] = 100
    baseline["load11"] = STUDY
    if "implementation_strategy" in config:
        if baseline["build_tcl_sha256"] != prepare.digest(HERE / "board/build.tcl"):
            raise ValueError("Check original implementation script")
        baseline["implementation_strategy"] = STRATEGY
        baseline["build_tcl_sha256"] = sha256(exploration().encode()).hexdigest()
    for name in ("u44_probe.sv","u44_metrics.sv","u44_source.sv"):
        baseline["probe_files"][name] = expected[name]
    if baseline != config:
        raise ValueError("Unexpected change from 110 MHz reference")


def stage(folder,reference,explore=False):
    prepare.stage(folder,reference,"probe",CLOCK["mhz"],CLOCK["steps"])
    meta = folder/"manifest.json"
    config = json.loads(meta.read_text())
    copies = specialization()
    config.update(load11=STUDY,short_ms=100)
    if explore:
        build = folder/"build.tcl"
        build.write_text(exploration())
        config.update(implementation_strategy=STRATEGY,build_tcl_sha256=prepare.digest(build))
    for name in ("u44_probe.sv","u44_source.sv","u44_metrics.sv"):
        path = folder/"probe"/name
        path.write_text(copies[name])
        config["probe_files"][name] = prepare.digest(path)
    verify(config)
    meta.write_text(json.dumps(config,indent=2,sort_keys=True)+"\n")
    print(meta,prepare.digest(meta))


def simulate(folder,fast):
    folder.mkdir(exist_ok=False,parents=True)
    env = os.environ.copy()
    env["PATH"] = str(prepare.BUILD/"oss-cad-suite/bin")+os.pathsep+env["PATH"]
    copies = specialization()
    manifest = dict(origin="simulation",fast=bool(fast),window_ms=100,clock_mhz=110,
                    load11=STUDY,sources=load11.hashes(copies),raw_sha256={},
                    verilator=subprocess.check_output(["verilator","--version"],text=True,env=env).strip())
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        for key,data in copies.items():
            (root/key).write_text(data)
        obj = root/"obj"
        flags = f"-DTEST_MHZ=110 -DFAST_TEST={int(fast)} -DTEST_MS=100"
        args = ["verilator","--cc","--exe","--build","-j","1","-Wall","-I.",
                "-GMHZ=110",f"-GFAST={int(fast)}","-GCPU_QUOTA=5","-GSHORT_MS=100",
                "--Mdir",obj,"--top-module","probe_tb","-CFLAGS",flags,
                *sorted(p for p in copies if p.endswith(".sv")),root/"probe.cpp"]
        subprocess.run(args,cwd=root,check=True,env=env,stdout=subprocess.DEVNULL)
        for mode in "SM":
            file=folder/(STUDY["layouts"][mode]+".bin")
            subprocess.run([obj/"Vprobe_tb",str(measure.MODES.index(mode)),file.resolve()],
                           check=True,cwd=root)
            report=measure.analyze(file.read_bytes(),framed=False)
            if (report["errors"] or report["profile"]!=mode or report["fast"]!=bool(fast)
                    or report["layout"]!=STUDY["layouts"][mode]):
                raise ValueError(report)
            print(report["layout"],report["useful_MBps"],report["missed_targets"],flush=True)
            manifest["raw_sha256"][file.name]=prepare.digest(file)
    (folder/"manifest.json").write_text(json.dumps(manifest,indent=2,sort_keys=True)+"\n")


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command",choices=("stage","simulate","smoke"))
    parser.add_argument("folder",type=Path)
    parser.add_argument("--source",type=Path,default=prepare.BUILD/"reference")
    parser.add_argument("--explore",action="store_true",help="Select the Performance_Explore implementation strategy")
    args=parser.parse_args()
    if args.command=="stage":
        stage(args.folder.resolve(),args.source.resolve(),args.explore)
    else:
        if args.explore:
            parser.error("--explore applies to stage only")
        simulate(args.folder,args.command=="smoke")
