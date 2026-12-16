#!/usr/bin/env python3
"""Replay archived GPU workloads with the 7-series memory and FIFO replacements."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parent
EXPERIMENTS = ROOT/"experiments"
ARCHIVE = ROOT/"results/gpu-traces"
sys.path.insert(0,str(EXPERIMENTS))
sys.path.insert(0,str(HERE))
import run_sdr
from prepare import REV, load_stage, verify

CASES = [(7,100,32), (10,100,32), (11,162,48), (13,162,48), (7,162,32), (10,162,32)]


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def canonical(path):
    # Source positions changed when shared-memory diagnostics were added.
    # Preserve simulation times, every line fetch and all numeric counters.
    lines = path.read_text().splitlines()
    if not lines or not lines[-1].startswith("simulation finished @"):
        raise ValueError(f"{path}: missing finish")
    return [re.sub(r"^.*?\.vhd:\d+:\d+:@", "@", s) for s in lines]


def build(psx, work, stage=None):
    libraries = HERE / "rtl"
    if stage is None:
        verify(psx)
    else:
        manifest = load_stage(stage)
        if manifest["target"] not in ("fixture", "gpu") or manifest["standard"] != "ntsc":
            raise ValueError("The study's workloads require a staged NTSC GPU")
        psx = stage / "inputs"
        libraries = psx / "rtl"
        for name in ("memories.vhd", "fifos.vhd"):
            if digest(libraries / name) != digest(HERE / "rtl" / name):
                raise ValueError(f"{name} differs from the synthesis stage")
    work.mkdir(parents=True,exist_ok=False)
    base = (EXPERIMENTS/"build_gpu.sh").read_text()
    # Reuse the study's VHDL harness preparation verbatim. Substitute the
    # library bindings only. The checkout and the original experiment stay intact.
    head,tail = base.split('ghdl -a "${args[@]}" --work=mem')
    head = head.replace('base=$(cd "$(dirname "$0")" && pwd)','base=$3')
    head = head.replace('args=(--std=08', 'args=(-O3 --std=08')
    _,end = tail.split('"$sim/dpram.vhd"')
    cmd = head + """ghdl -a "${args[@]}" --work=mem --workdir=mem "$4/memories.vhd" "$4/fifos.vhd"
ghdl -a "${args[@]}" --work=psx --workdir=psx "$4/memories.vhd" """ + end
    subprocess.run(["bash","-s","--",psx.resolve(),work.resolve(),EXPERIMENTS,libraries.resolve()],
                   input=cmd,check=True,text=True)
    files = [HERE/"rtl/memories.vhd", HERE/"rtl/fifos.vhd", Path(__file__).resolve(),
             *(EXPERIMENTS/name for name in ("build_gpu.sh","gpu_probe.vhd","sdr_service.vhd","run_sdr.py"))]
    meta = dict(revision=REV, sources={str(path.relative_to(ROOT)):digest(path) for path in files},
                version=subprocess.check_output(["ghdl","--version"],text=True).splitlines()[0],
                executable_sha256=digest(work/"gpu_probe"))
    if stage is not None:
        meta["stage_manifest_sha256"] = digest(stage / "manifest.json")
        meta["staged_rtl"] = {key: value for key, value in manifest["inputs"].items()
                              if key.startswith("rtl/") and key.endswith(".vhd") and not key.endswith("/graphics.vhd")}
    (work/"inputs.json").write_text(json.dumps(meta,indent=2)+"\n")


def check(work,run):
    records=[]
    for case in CASES:
        name = "-".join(map(str,case))+"-8-true.log"
        args = (*case,8,True)
        print(name,flush=True)
        values = run_sdr.run(work,args,not run)
        reference = run_sdr.run(ARCHIVE,args,True)
        a,b = canonical(work/name),canonical(ARCHIVE/name)
        if values!=reference or a!=b:
            first = next((i for i in range(min(len(a),len(b))) if a[i]!=b[i]),min(len(a),len(b)))
            raise ValueError(f"{name}: mismatch at {first}: {a[first:first+1]} vs {b[first:first+1]}")
        rec = dict(case=case[0],model_mhz=case[1],cpu_MBps=case[2],name=name,
                   records=len(a),trace_sha256=sha256("\n".join(a).encode()).hexdigest(),
                   reference_sha256=digest(ARCHIVE/name),draw_cycles=values["draw_cycles"],
                   line_fetches=values["completed_line_fetches"])
        records.append(rec)
        print("Matched",rec["records"],"records",flush=True)
    return records


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("work",type=Path)
    group = p.add_mutually_exclusive_group()
    group.add_argument("--source",type=Path,default=ROOT/"build/phase-b1/psx")
    group.add_argument("--stage",type=Path,help="Use the actual staged VHDL for the final comparison")
    p.add_argument("--collect",action="store_true")
    args=p.parse_args()
    if not args.collect:
        build(args.source,args.work,args.stage)
    data=check(args.work,not args.collect)
    (args.work/"replay.json").write_text(json.dumps(data,indent=2)+"\n")
