#!/usr/bin/env python3
"""Check how selecting alternate VRAM rows can defeat a two-bank layout.

All results are direct event schedules. No line addresses from an actual GPU
are assumed. Do not mix these files with RTL dumps or R6 measurements.
"""

import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile

import load11
import schedule
import bank_mapping
import campaign
import sustain

# Each pair is (stride, first row), in logical 2 KiB rows. Ordering is
# SHORT, STREAM, DRAW. The CPU and all arrival times are left unchanged.
PATTERNS = {
    "linear": ((1,0),(1,0),(1,0)),
    "even": ((2,0),(2,0),(2,0)),
    "odd": ((2,1),(2,1),(2,1)),
    "long_even": ((1,0),(2,0),(2,0)),
    "opposite": ((1,0),(2,0),(2,1)),
    "fourth": ((4,0),(4,0),(4,0)),
}
# Mask bits 0 and 1 of the row address are byte-address bits 11 and 12.
POLICIES = {"bit11":1, "bit12":2, "xor":3}
MHZ = 110
WINDOW = 100
ROOT = campaign.RESULTS/"interlace"


def source():
    code = sustain.model()
    code = bank_mapping.replace(code, "struct Run {", """
struct Choice { int stride[3], first[3], mask; };
Choice policy;
struct Run {""")
    code = bank_mapping.replace(code, "        if (bank && (row & 1)) {", """
        if (bank) {
            int base = k == SHORT ? 0 : k == STREAM ? 256 : 384;
            int width = k == SHORT ? 256 : 128;
            int index = k - 1;
            row = base + ((row-base)*policy.stride[index] + policy.first[index]) % width;
        }
        int bits = row & policy.mask;
        if (bank && (bits == 1 || bits == 2)) {""")
    return code + """
int main(int argc, char **argv) {
    if (argc != 9) throw std::runtime_error("Need strides, first rows, bank mask and file");
    for (int i=0; i<3; ++i) {
        policy.stride[i]=std::stoi(argv[i+1]);
        policy.first[i]=std::stoi(argv[i+4]);
    }
    policy.mask=std::stoi(argv[7]);
    std::ofstream out(argv[8], std::ios::binary);
    for (Tick offset=-4; offset<Timing(110).refresh; ++offset) {
        Run r(110,true,100,offset);
        r.execute();
        out.write(reinterpret_cast<const char*>(r.b.data()),sizeof(Counters));
    }
    if (!out) throw std::runtime_error("Failed to write schedule");
}
"""


def spec():
    return dict(origin="direct event model",mhz=MHZ,window_ms=WINDOW,
                rate=list(load11.specialization("stripes")[0]["S"]),
                policies=POLICIES,patterns=json.loads(json.dumps(PATTERNS)),
                source_sha256=sha256(source().encode()).hexdigest())


def cases():
    for pattern, settings in PATTERNS.items():
        for policy, mask in POLICIES.items():
            yield pattern,policy,mask,[n for field in zip(*settings) for n in field]


def compute(folder):
    folder.mkdir(exist_ok=False,parents=True)
    data = spec()
    data["raw_sha256"] = {}
    data["compiler"] = subprocess.check_output(["g++","--version"],text=True).splitlines()[0]
    with tempfile.TemporaryDirectory() as work:
        path = Path(work)
        program = path/"model"
        tmp = path/"raw"
        (path/"model.cpp").write_text(source())
        subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-Werror","-O3",
                        path/"model.cpp","-o",program],check=True)
        for pattern,policy,mask,settings in cases():
            stem = pattern+"-"+policy
            subprocess.run([program,*map(str,settings),str(mask),tmp],check=True)
            raw = tmp.read_bytes()
            data["raw_sha256"][stem] = sha256(raw).hexdigest()
            (folder/(stem+".bin.gz")).write_bytes(gzip.compress(raw,compresslevel=9,mtime=0))
            print(stem, data["raw_sha256"][stem][:16], flush=True)
    (folder/"manifest.json").write_text(json.dumps(data,indent=2,sort_keys=True)+"\n")


def collect(folder,root=ROOT):
    data = campaign.read(folder/"manifest.json")
    if any(data[k] != v for k,v in spec().items()):
        raise ValueError("Unexpected stride experiment")
    controls = {}
    for layout in ("single","stripes"):
        if layout == "single":
            manifest = campaign.read(root/layout/"manifest.json")
            digest = manifest["schedule_sha256"]["110-cpu48"]
            file = root/layout/"110-cpu48.bin.gz"
        else:
            manifest = campaign.read(root/"continuous/manifest.json")
            digest = manifest["raw_sha256"][sustain.FILES[0]]
            file = root/"continuous"/(sustain.FILES[0]+".bin.gz")
        schedule.unpack(file,digest,MHZ)
        controls[layout] = digest
    rows = []
    for pattern,policy,mask,_ in cases():
        name = pattern+"-"+policy
        key = data["raw_sha256"][name]
        match = next((k for k,v in controls.items() if v==key),"")
        if ((pattern=="linear" and mask==1 and match!="stripes")
                or (pattern in ("even","odd") and mask==1 and match!="single")
                or (pattern=="fourth" and match!="single")
                or (pattern in ("even","odd") and mask!=1 and match!="stripes")):
            raise ValueError(f"{name}: mismatch with calibrated reference")
        metrics = []
        for b in schedule.unpack(folder/(name+".bin.gz"),key,MHZ):
            if (b[18]!=WINDOW*MHZ*1000 or b[32:64:8]!=tuple(n*WINDOW for n in data["rate"])
                    or b[38:64:8]!=(48000*WINDOW,10376*WINDOW,46144*WINDOW,27648*WINDOW)):
                raise ValueError("Arrival rate or payload changed")
            row = schedule.stats(b,MHZ)
            row.update(cpu_percent=100*b[34]/b[38],cpu_peak=b[35],cpu_end=b[36],
                       activations=b[27],direction_changes=b[29])
            metrics.append(row)
        total = dict(pattern=pattern,policy=policy,identical_to=match,offsets=len(metrics),
                     all_99=sum(item["min_service_percent"]>=99 for item in metrics))
        for key in metrics[0]:
            for f in (min,max):
                total[key+"_"+f.__name__]=round(f(r[key] for r in metrics),6)
        rows.append(total)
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
    print(len(rows),"cases",sum(r["offsets"] for r in rows),"offsets")
