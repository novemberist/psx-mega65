#!/usr/bin/env python3
"""Replay only the mean traffic rates derived from the study's synthetic interlace case."""

import argparse
import csv
from fractions import Fraction
import gzip
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
sys.path.insert(0, str(HERE.parent))
import campaign
import bank_mapping
import measure
from prepare import digest
import schedule

CLOCKS = (100,110)
WINDOW_MS = 100
SOURCE = PROJECT / "results/sdr-probe.csv"


def profile():
    """Derive mean rates from one complete reference interval in case 11."""
    with SOURCE.open() as stream:
        row, = [r for r in csv.DictReader(stream)
                if (r["workload"],r["layout"],r["cpu_row_run"],r["bypass"]) == ("11","split","8","1")]
    if (row["fields_crossed"],row["completed_line_fetches"],row["target_MB_s"]) != ("0","240","48"):
        raise ValueError("Reference field or CPU traffic has changed")
    single = int(row["single_word_reads"])
    stream_words = int(row["gpu_read_words"])-single
    draw_words = int(row["gpu_write_words"])
    duration = Fraction(int(row["core_cycles"])*1000, measure.GPU_HZ)
    # BL4 is 8 bytes. The two bulk streams offer 8 BL4 per request.
    rates = [round(n/duration/block) for n,block in ((single,1),(stream_words,8),(draw_words,8))]
    return dict(reference="results/sdr-probe.csv", reference_sha256=digest(SOURCE),
                reference_mhz=int(row["mhz"]), reference_cycles=int(row["core_cycles"]),
                reference_ms=float(duration), single_words=single, stream_words=stream_words,
                draw_words=draw_words, vram_MBps=float((single+stream_words+draw_words)*8/duration/1000),
                vram_requests_per_ms=rates)


def specialization(layout="single"):
    """Change only the request rates in isolated copies. Leave the calibrated core untouched."""
    gpu = tuple(profile()["vram_requests_per_ms"])
    rates = {k:(old[0],*gpu) for k,old in measure.RATES.items()}
    files = sorted((HERE.parent/"rtl").glob("*.sv*")) + [
        HERE/name for name in ("probe.cpp","sdram.hpp","probe_tb.sv","schedule.cpp")]
    copies = {p.name:p.read_text() for p in files}
    repl = {str(a):str(b) for k,old in measure.RATES.items() for a,b in zip(old[1:],gpu)}
    for name, count in (("u44_source.sv",6),("u44_metrics.sv",6)):
        copies[name], n = re.subn(r"\b("+"|".join(repl)+r")\b",lambda m:repl[m[0]],copies[name])
        if n != count:
            raise ValueError(f"{name}: unexpected rate literals")
    for name in ("probe.cpp","schedule.cpp"):
        for key in rates:
            old = ",".join(map(str,measure.RATES[key]))
            if copies[name].count(old) != 1:
                raise ValueError(f"{name}: missing rate tuple")
            copies[name] = copies[name].replace(old,",".join(map(str,rates[key])))
    # Address translation in the accelerated 30-minute path is specific to M.
    # This experiment always steps through the entire 100 ms directly.
    copies["schedule.cpp"] = copies["schedule.cpp"].replace(
        "Periodic cache;", 'if (mode == "D") throw std::runtime_error("M-only accelerator");\n    Periodic cache;')
    if layout != "single":
        bank_mapping.specialize(copies, layout)
    return rates, copies


def hashes(copies):
    return {key:sha256(data.encode()).hexdigest() for key,data in copies.items()}


def label(mhz, rates):
    return f"{mhz}-cpu{rates[0]*32//5000}"


def run(folder,layout="single"):
    folder.mkdir(exist_ok=False, parents=True)
    env = os.environ.copy()
    env["PATH"] = str(PROJECT/"build/phase-a/oss-cad-suite/bin")+os.pathsep+env["PATH"]
    rates, copies = specialization(layout)
    manifest = dict(profile=profile(),origin="simulation",window_ms=WINDOW_MS, quota=5,
                    rates=rates, sources_sha256=hashes(copies),
                    compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0],
                    verilator=subprocess.check_output(["verilator","--version"],text=True,env=env).strip(),
                    raw_sha256={}, schedule_sha256={})
    if layout != "single":
        manifest["layout"] = layout
    with tempfile.TemporaryDirectory() as work:
        root=Path(work)
        for key,source in copies.items():
            (root/key).write_text(source)
        model = root/"schedule"
        subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-Werror","-O3","schedule.cpp","-o",model],
                       cwd=root,check=True)
        for mhz in CLOCKS:
            out = root/f"obj_{mhz}"
            for slot,rate in rates.items():
                stem = label(mhz,rate)
                print("Model",stem,flush=True)
                scratch = root/"raw.bin"
                subprocess.run([model,str(mhz),slot,str(WINDOW_MS),scratch],check=True)
                data = scratch.read_bytes()
                manifest["schedule_sha256"][stem] = sha256(data).hexdigest()
                (folder / f"{stem}.bin.gz").write_bytes(gzip.compress(data,compresslevel=9,mtime=0))
            print("RTL",mhz,flush=True)
            args = ["verilator","--cc","--exe","--build","-j","1","-Wall","-I.",
                    f"-GMHZ={mhz}","-GFAST=0","-GCPU_QUOTA=5",f"-GSHORT_MS={WINDOW_MS}",
                    "--Mdir",out,"--top-module","probe_tb","-CFLAGS",
                    f"-DTEST_MHZ={mhz} -DFAST_TEST=0 -DTEST_MS={WINDOW_MS}",
                    *sorted(p for p in copies if p.endswith(".sv")),root/"probe.cpp"]
            subprocess.run(args,cwd=root,check=True,env=env,stdout=subprocess.DEVNULL)
            for slot,rate in rates.items():
                stem = label(mhz,rate)
                raw = folder/f"{stem}.bin"
                subprocess.run([out/"Vprobe_tb",str(measure.MODES.index(slot)),raw.resolve()],check=True)
                manifest["raw_sha256"][stem] = digest(raw)
    (folder/"manifest.json").write_text(json.dumps(manifest,indent=2,sort_keys=True)+"\n")


def collect(folder,layout="single"):
    manifest = campaign.read(folder/"manifest.json")
    rates, copies = specialization(layout)
    if manifest.get("layout","single") != layout:
        raise ValueError("Mismatched bank mapping")
    if (manifest["profile"] != profile() or manifest["sources_sha256"] != hashes(copies)
            or manifest["origin"] != "simulation" or manifest["window_ms"] != WINDOW_MS
            or manifest["quota"] != 5 or {k:tuple(v) for k,v in manifest["rates"].items()} != rates):
        raise ValueError("Experiment provenance mismatch")
    rows = []
    for mhz in CLOCKS:
        for slot,rate in rates.items():
            stem = label(mhz,rate)
            raw = folder/f"{stem}.bin"
            if digest(raw) != manifest["raw_sha256"][stem]:
                raise ValueError("Corrupt RTL capture")
            with patch.dict(measure.RATES, rates):
                r = measure.analyze(raw.read_bytes(),framed=False,expected_ms=WINDOW_MS)
            if (r["errors"] or r["clipped"] or r["fast"] or r["profile"] != slot
                    or r["mhz"] != mhz or r["long_run_candidate"]):
                raise ValueError(f"{stem}: invalid diagnostic capture {r['errors']}")
            counters,_ = measure.decode(raw.read_bytes(),framed=False)
            matched = []
            bounds = []
            for offset, sample in enumerate(schedule.unpack(folder/f"{stem}.bin.gz",
                                             manifest["schedule_sha256"][stem],mhz),-4):
                if schedule.signature(counters) == schedule.signature(sample):
                    matched.append(offset)
                stats = schedule.stats(sample,mhz)
                for i,kind in enumerate(measure.NAMES):
                    stats[kind+"_percent"] = sample[34+i*8]*100/sample[38+i*8]
                    if sample[32+i*8] != rate[i]*WINDOW_MS:
                        raise ValueError("Different offers in event schedule")
                bounds.append(stats)
            if not matched:
                raise ValueError("No compatible refresh alignment")
            row = dict(mhz=mhz,cpu_MBps=rate[0]*32//5000,rtl_MBps=r["useful_MBps"],
                       target_MBps=r["target_MBps"],rtl_mean_ns=r["mean_ns"],rtl_p99_ns=r["p99_ns"],
                       rtl_drain_ms=r["drain_ms"],data_errors=r["data_errors"],alignments=len(bounds),
                       matched_offsets=" ".join(map(str,matched)))
            for key in bounds[0]:
                for f in (min,max):
                    row[key+"_"+f.__name__]=round(f(s[key] for s in bounds),6)
            rows.append(row)
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--layout",choices=("single",*bank_mapping.SELECT),default="single")
    parser.add_argument("--collect",action="store_true",help="Recompute using archived models and RTL counters")
    args = parser.parse_args()
    if not args.collect:
        run(args.folder,args.layout)
    rows = collect(args.folder,args.layout)
    campaign.write_csv(rows,args.folder/"summary.csv")
    for r in rows:
        print(r["mhz"],r["cpu_MBps"],r["rtl_MBps"],r["min_service_percent_min"],r["drain_ms_max"])
