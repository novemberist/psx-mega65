#!/usr/bin/env python3
"""Compare uniform demand with groups of 30 long reads at the rate of 1,440 lines per 100 ms."""

import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import struct
import subprocess
import tempfile

import load11
from bank_mapping import replace
import campaign
from prepare import digest
import schedule

CPP=Path(__file__).with_suffix(".cpp")
ROOT=campaign.RESULTS/"interlace"
LAYOUTS=("single","stripes")
WINDOW_MS=100
LINES=1440
RATE=721
GROUP=30


def source(layout):
    # The original counters assume uniformly distributed requests. The long
    # read channel alone needs a general arrival calendar and a prefix count.
    code=load11.specialization(layout)[1]["schedule.cpp"].split("// Sixteen milliseconds of M")[0]
    code=replace(code,"struct Run {","""struct Run {
    const Tick *release, *at_ms, *line, *last;
    Tick offered=0, completed=0, delay_sum=0, late=0, overrun=0;
    std::array<Tick,1440> delay{};
""")
    code=replace(code,"        b[i+3] = std::max", """        if (k==STREAM) {
            while (release[offered] < finish) ++offered;
            offered_before=offered;
            at_boundary=at_ms[std::min(ms,finish/p.period)];
            if (last[n]>=0) {
                Tick group=last[n];
                if (group!=completed || finish<line[group]) throw std::logic_error("Group order");
                delay[completed++]=finish-line[group];
                delay_sum+=finish-line[group];
                if (finish>=line[group+1]) ++late;
                if (finish>=end) ++overrun;
            }
        }
        b[i+3] = std::max""")
    return replace(code,"        arrival[k] = issued[k] == ms*rate[k] ? infinity :",
                   "        arrival[k] = k==STREAM ? release[issued[k]] : issued[k] == ms*rate[k] ? infinity :")


def profile():
    return dict(origin="direct event model",clock_mhz=[100,110],cpu_MBps=[32,48],
                window_ms=WINDOW_MS,lines=LINES,group=GROUP,long_rate=RATE,
                counter_words_1_to_7=["groups","group_ticks","p50_ticks","p99_ticks",
                                      "max_ticks","at_or_after_next_group","at_or_after_end"],
                case=load11.profile(),cpp_sha256=digest(CPP),
                header_sha256={k:sha256(source(k).encode()).hexdigest() for k in LAYOUTS})


def check_release(raw,mhz,grouped):
    # Derive the ordinal within the nominal uniform stream from the
    # corresponding line time. Every other arrival stays at its original time.
    period=mhz*1000
    n=WINDOW_MS*RATE
    times=list(struct.unpack(f"<{n}q",raw))
    if (times[0]!=0 or times[-1]>=period*WINDOW_MS or any(a>=b for a,b in zip(times,times[1:]))):
        raise ValueError("Invalid packet release calendar")
    for j,tick in enumerate(times):
        regular=(j*period+RATE-1)//RATE
        group=j*LINES//n
        origin=(group*n+LINES-1)//LINES
        expected=regular
        if grouped and j-origin<GROUP:
            expected=group*period*WINDOW_MS//LINES+(j-origin)
        if tick!=expected or tick>regular:
            raise ValueError("Unrelated offer changed")
    return sha256(raw).hexdigest()


def compute(folder,root=ROOT):
    folder.mkdir(exist_ok=False,parents=True)
    spec=profile()
    spec.update(compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0],
                raw_sha256={},control_sha256={},calendar_sha256={})
    with tempfile.TemporaryDirectory() as work:
        path=Path(work)
        program=path/"packets"
        target=path/"output"
        calendar=path/"release"
        for layout in LAYOUTS:
            (path/"arrival_model.hpp").write_text(source(layout))
            subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-Werror","-O3","-I",path,
                            CPP,"-o",program],check=True)
            controls=campaign.read(root/layout/"manifest.json")["schedule_sha256"]
            for mhz in spec["clock_mhz"]:
                for cpu in spec["cpu_MBps"]:
                    name=f"{mhz}-cpu{cpu}"
                    key=layout+"-"+name
                    for grouped in (False,True):
                        subprocess.run([program,str(mhz),str(cpu),str(int(grouped)),target,calendar],check=True)
                        raw=target.read_bytes()
                        control=sha256(raw).hexdigest()
                        slot=f"{mhz}-"+("packet" if grouped else "uniform")
                        identity=check_release(calendar.read_bytes(),mhz,grouped)
                        if spec["calendar_sha256"].setdefault(slot,identity)!=identity:
                            raise ValueError("Different offers at fixed frequency")
                        if grouped:
                            spec["raw_sha256"][key]=control
                            (folder/(key+".bin.gz")).write_bytes(gzip.compress(raw,compresslevel=9,mtime=0))
                        else:
                            if control!=controls[name]:
                                raise ValueError("Uniform schedule differs from the earlier model")
                            spec["control_sha256"][key]=control
                        print(key,slot,control[:16],flush=True)
    (folder/"manifest.json").write_text(json.dumps(spec,indent=2,sort_keys=True)+"\n")


def collect(folder,root=ROOT):
    spec=campaign.read(folder/"manifest.json")
    if any(v!=spec[k] for k,v in profile().items()):
        raise ValueError("Traffic inputs changed")
    matrix=[]
    for layout in LAYOUTS:
        ref=campaign.read(root/layout/"manifest.json")
        for mhz in spec["clock_mhz"]:
            period=mhz*1000
            for grouped in (False,True):
                n=WINDOW_MS*RATE
                times=[(j*period+RATE-1)//RATE for j in range(n)]
                if grouped:
                    for index in range(LINES):
                        origin=(index*n+LINES-1)//LINES
                        t=index*WINDOW_MS*period//LINES
                        times[origin:origin+GROUP]=range(t,t+GROUP)
                digest_value=check_release(struct.pack(f"<{n}q",*times),mhz,grouped)
                slot=f"{mhz}-"+("packet" if grouped else "uniform")
                if spec["calendar_sha256"][slot]!=digest_value:
                    raise ValueError("Calendar checksum changed")
            for cpu in spec["cpu_MBps"]:
                name=f"{mhz}-cpu{cpu}"
                key=layout+"-"+name
                original=ref["schedule_sha256"][name]
                if original!=spec["control_sha256"][key]:
                    raise ValueError("Wrong baseline")
                before=schedule.unpack(root/layout/(name+".bin.gz"),original,mhz)
                trial=schedule.unpack(folder/(key+".bin.gz"),spec["raw_sha256"][key],mhz)
                metrics=[]
                for a,b in zip(before,trial,strict=True):
                    if (a[18]!=b[18] or b[18]!=period*WINDOW_MS or a[32:64:8]!=b[32:64:8]
                            or a[38:64:8]!=b[38:64:8] or b[1]!=LINES or b[2]<b[5]
                            or not 0<b[3]<=b[4]<=b[5] or not 0<=b[7]<=b[6]<=LINES
                            or (b[5]*LINES<period*WINDOW_MS and b[6])
                            or b[5]>b[18]+b[19]):
                        raise ValueError("Bad packet run")
                    entry=schedule.stats(b,mhz)
                    entry.update(group_mean_us=b[2]/(mhz*LINES),group_p50_us=b[3]/mhz,
                                 group_p99_us=b[4]/mhz,group_max_us=b[5]/mhz,
                                 overlaps=b[6],late_at_end=b[7],cpu_peak=b[35],cpu_backlog=b[36],
                                 stream_peak=b[51],stream_backlog=b[52])
                    metrics.append(entry)
                row=dict(layout=layout,mhz=mhz,cpu_MBps=cpu,offsets=len(metrics),
                         all_rates_99=sum(r["min_service_percent"]>=99 for r in metrics))
                for label in metrics[0]:
                    for f in (min,max):
                        row[label+"_"+f.__name__]=round(f(r[label] for r in metrics),7)
                matrix.append(row)
    return matrix


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--collect",action="store_true")
    args=parser.parse_args()
    if not args.collect:
        compute(args.folder)
    rows=collect(args.folder)
    campaign.write_csv(rows,args.folder/"summary.csv")
    print(len(rows),"cases",sum(r["offsets"] for r in rows),"offsets")
