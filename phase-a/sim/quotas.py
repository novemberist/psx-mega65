#!/usr/bin/env python3
"""Check all CPU priority settings in the ten-millisecond, single-VRAM-bank model."""

import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile

import load11
import schedule
from bank_mapping import replace
import campaign
import measure
from prepare import digest

HERE = Path(__file__).parent
CLOCKS = (100,110)


def priority_model():
    """Expose the 4-bit parameter used by u44_source without changing baseline source files."""
    source = (HERE / "schedule.cpp").read_text().split("// Sixteen milliseconds of M")[0]
    source = replace(source,"struct Run {","int quota;\nstruct Run {")
    source = replace(source,"int credit = 5, previous = -1;","int credit = quota, previous = -1, next = CPU;")
    source = replace(source,"            credit = 5;","            credit = quota;")
    # Keep short-read preemption and continuation of in-flight requests.
    marker = "        bool have_stream = arrival[STREAM] < select, have_draw = arrival[DRAW] < select;"
    source = replace(source,marker,"""        if (!quota) {
            int k = next;
            for (int i=0; i<3; ++i) {
                if (arrival[k] < select) return k;
                k = k == CPU ? STREAM : k == STREAM ? DRAW : CPU;
            }
            throw std::logic_error("Round robin without an offer");
        }
"""+marker)
    source = replace(source,"        if (k == CPU && credit) --credit;","""        if (k == CPU && credit) --credit;
        if (k != SHORT) next = k == CPU ? STREAM : k == STREAM ? DRAW : CPU;""")
    return source


def fingerprints():
    return dict(model=sha256(priority_model().encode()).hexdigest(),
                driver=digest(HERE/"quotas.cpp"), rtl=digest(HERE.parent/"rtl/u44_source.sv"))


def compute(root):
    root.mkdir(exist_ok=False,parents=True)
    spec = dict(origin="event simulation",window_ms=10,layout="single",sources=fingerprints(),
                profile=load11.profile(), calibration={}, raw_sha256={},
                compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0])
    with tempfile.TemporaryDirectory() as work:
        path = Path(work)
        (path/"priority_model.hpp").write_text(priority_model())
        binary, raw = path/"quotas", path/"sample.bin"
        subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-Werror","-O3","-I",path,
                        HERE/"quotas.cpp","-o",binary],check=True)
        for mhz in CLOCKS:
            refs = [(5,"M"),(5,"S")]
            if mhz == 100:
                refs.extend([(0,"M"),(0,"S")])
            for quota,mode in refs+[(q,"interlace") for q in range(16)]:
                reference = mode != "interlace"
                rates = measure.RATES[mode] if reference else (7500,*spec["profile"]["vram_requests_per_ms"])
                subprocess.run([binary,str(mhz),str(quota),str(int(not reference)),str(int(mode!="M")),
                                *map(str,rates),raw],check=True)
                name = f"q{quota}-{mhz}-{mode}"
                data = raw.read_bytes()
                spec["raw_sha256"][name] = sha256(data).hexdigest()
                target = root/(name+".bin.gz")
                target.write_bytes(gzip.compress(data,compresslevel=9,mtime=0))
                if reference:
                    spec["calibration"][name] = crosscheck(root,spec,name,mhz)
                print(name,flush=True)
    (root/"manifest.json").write_text(json.dumps(spec,indent=2,sort_keys=True)+"\n")


def crosscheck(root,spec,name,mhz):
    group = "full" if mhz==100 else "full-110"
    ref = campaign.RESULTS/group/"raw"/(name+".bin")
    rtl,_ = measure.decode(ref.read_bytes(),framed=False)
    offsets = [k for k,s in enumerate(schedule.unpack(root/(name+".bin.gz"),spec["raw_sha256"][name],mhz),-4)
               if schedule.signature(s)==schedule.signature(rtl)]
    if not offsets:
        raise ValueError(f"{name}: no model alignment matches all RTL load counters")
    if name.startswith("q5-"):
        baseline = campaign.RESULTS/"refresh"/(name[3:]+".bin.gz")
        if gzip.decompress(baseline.read_bytes()) != gzip.decompress((root/(name+".bin.gz")).read_bytes()):
            raise ValueError(f"{name}: adjustable priorities changed q5")
    return dict(rtl_file=ref.relative_to(campaign.RESULTS).as_posix(),rtl_sha256=digest(ref),
                matched_offsets=offsets)


def collect(root):
    spec = campaign.read(root/"manifest.json")
    if (spec["origin"]!="event simulation" or spec["layout"]!="single" or spec["window_ms"]!=10
            or spec["sources"]!=fingerprints() or spec["profile"]!=load11.profile()):
        raise ValueError("Unexpected priority model")
    refs = {f"q{q}-{f}-{m}" for f in CLOCKS for m in "MS" for q in ([0,5] if f==100 else [5])}
    if set(spec["calibration"]) != refs:
        raise ValueError("Incomplete priority cross-check")
    for name in sorted(refs):
        if crosscheck(root,spec,name,int(name.split("-")[1]))!=spec["calibration"][name]:
            raise ValueError("Changed RTL calibration")
    rows = []
    for mhz in CLOCKS:
        for q in range(16):
            name = f"q{q}-{mhz}-interlace"
            data = schedule.unpack(root/(name+".bin.gz"),spec["raw_sha256"][name],mhz)
            checks = []
            for offset, sample in enumerate(data,-4):
                if (sample[18] != mhz*10_000 or sample[32:64:8] !=
                        tuple(r*10 for r in (7500,*spec["profile"]["vram_requests_per_ms"]))):
                    raise ValueError("Unexpected arrivals")
                # Every class must be served within the same window and refresh alignment.
                service = tuple(100*sample[i]/sample[i+4] for i in (34,42,50,58))
                if any(sample[i]!=sample[i+5] for i in (32,40,48,56)) or max(service)>100:
                    raise ValueError("Invalid workload totals")
                checks.append((min(service),offset,service))
            best,when,rates=max(checks)
            row=dict(mhz=mhz,quota=q,alignments=len(checks),
                     met_all_99=sum(low>=99 for low,_,_ in checks),
                     weakest_min_percent=round(min(checks)[0],6),
                     weakest_max_percent=round(best,6),one_best_offset=when)
            row.update({k+"_percent_at_best":round(value,6) for k,value in zip(measure.NAMES,rates)})
            rows.append(row)
    return rows


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--collect",action="store_true")
    args=parser.parse_args()
    if not args.collect:
        compute(args.folder)
    rows=collect(args.folder)
    campaign.write_csv(rows,args.folder/"summary.csv")
    for hz in CLOCKS:
        print(max((r for r in rows if r["mhz"]==hz),key=lambda r:r["weakest_max_percent"]))
