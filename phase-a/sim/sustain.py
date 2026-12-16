#!/usr/bin/env python3
"""Compute and cross-check 30 minutes of the separate striped traffic experiment."""

import argparse
from datetime import datetime, timezone
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile

import load11
import schedule
import campaign
from prepare import digest

HERE = Path(__file__).parent
FILES = ("direct-100ms","striped-30min","direct-8192ms")


def model():
    source = load11.specialization("stripes")[1]["schedule.cpp"]
    return source.split("// Sixteen milliseconds of M")[0]


def compute(root):
    root.mkdir(exist_ok=False,parents=True)
    spec = dict(origin="offline model of striped 110 MHz diagnostic",clock_mhz=110,
                window_ms=1_800_000,rates=list(load11.specialization("stripes")[0]["S"]),
                cpp_sha256=digest(HERE/"sustain.cpp"),model_sha256=sha256(model().encode()).hexdigest(),
                raw_sha256={},crosscheck_offsets=[-4,137,827],
                compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0])
    with tempfile.TemporaryDirectory() as work:
        path=Path(work)
        (path/"stripe_model.hpp").write_text(model())
        binary=path/"sustain"
        subprocess.run(["g++","-std=c++17","-O3","-Wall","-Wextra","-Werror","-I",path,
                        HERE/"sustain.cpp","-o",binary],check=True)
        with subprocess.Popen([binary,*(path/name for name in FILES)],stdout=subprocess.PIPE,text=True) as proc:
            log=[]
            for line in proc.stdout:
                print(line.rstrip(),flush=True)
                log.append(line)
        if proc.returncode:
            raise RuntimeError("Counter cross-check failed")
        spec["state_graph"]={k:int(v) for k,v in re.findall(r"(\w+)=(\d+)","".join(log))}
        spec["max_skipped_in_8192ms"]=int(re.search(r"most skipped (\d+) ms","".join(log))[1])
        for name in FILES:
            raw=(path/name).read_bytes()
            spec["raw_sha256"][name]=sha256(raw).hexdigest()
            (root/(name+".bin.gz")).write_bytes(gzip.compress(raw,compresslevel=9,mtime=0))
    spec["issued_utc"]=datetime.now(timezone.utc).isoformat()
    (root/"manifest.json").write_text(json.dumps(spec,indent=2,sort_keys=True)+"\n")


def read(root,name):
    spec=campaign.read(root/"manifest.json")
    if (spec["model_sha256"]!=sha256(model().encode()).hexdigest()
            or spec["cpp_sha256"]!=digest(HERE/"sustain.cpp") or spec["clock_mhz"]!=110
            or spec["window_ms"]!=1_800_000 or spec["rates"]!=[7500,1297,721,432]):
        raise ValueError("Unexpected sustained load model")
    raw=gzip.decompress((root/(name+".bin.gz")).read_bytes())
    if (sha256(raw).hexdigest()!=spec["raw_sha256"][name] or
            len(raw)!=(3 if name==FILES[-1] else 832)*2560):
        raise ValueError("Incomplete sustained run data")
    return struct.iter_unpack("<320Q",raw)


def summarize(root):
    result=[]
    for name,ms in zip(FILES,(100,1_800_000,8192)):
        rows=[]
        for b in read(root,name):
            metrics=schedule.stats(b,110)
            if (b[18]!=ms*110000 or b[32:64:8]!=(7500*ms,1297*ms,721*ms,432*ms)
                    or b[38:64:8]!=(48000*ms,10376*ms,46144*ms,27648*ms)):
                raise ValueError(f"{name}: wrong duration or arrival volume")
            for j,label in enumerate(("cpu","short","stream","draw")):
                metrics[label+"_peak"]=b[35+8*j]
                metrics[label+"_boundary"]=b[39+8*j]
                metrics[label+"_backlog"]=b[36+8*j]
            rows.append(metrics)
        item=dict(model=name,ms=ms,offsets=len(rows))
        for key in rows[0]:
            item.update({key+"_"+f.__name__:f(r[key] for r in rows) for f in (min,max)})
        result.append(item)
    return result


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--collect",action="store_true")
    args=parser.parse_args()
    if not args.collect:
        compute(args.folder)
    rows=summarize(args.folder)
    campaign.write_csv(rows,args.folder/"bounds.csv")
    print(rows[1])
