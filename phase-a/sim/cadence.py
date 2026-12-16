#!/usr/bin/env python3
"""Replay 240 measured line start offsets six times in the grouped 110 MHz experiment."""

import argparse
from bisect import bisect_left
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile
from unittest.mock import patch

import packet_rtl
import packets
from bank_mapping import replace
import campaign
import load11
import measure
from prepare import digest
import schedule

PROJECT = load11.PROJECT
TRACE = PROJECT/"results/gpu-traces/11-162-48-8-true.log"
PERIOD = 110_000
TICK_FS = 2*7_381_425
FIELD = 1_128_101
FS_PER_MS = 10**12


def offsets(trace=TRACE):
    """The passive observer reports the number of cycles from WAITNEWLINE to WAITREAD."""
    start = end = None
    requests = []
    for stamp,unit,kind,count in re.findall(r"@(\d+)([fp]s):\(report note\): (START|FETCH|SDR),(\d+)",
                                             trace.read_text()):
        now = int(stamp)*(1000 if unit=="ps" else 1)
        if kind=="START":
            if start is not None:
                raise ValueError("Multiple reference intervals")
            start = now
        elif kind=="FETCH" and start is not None:
            elapsed,rem = divmod(now-start,TICK_FS)
            if rem or not 0<int(count)<elapsed:
                raise ValueError("Incomplete or off-grid fetch")
            requests.append(elapsed-int(count))
        elif kind=="SDR":
            end=now
            if int(count)+1!=FIELD:
                raise ValueError("Different field length")
    if (start is None or end is None or end-start!=FIELD*TICK_FS or len(requests)!=240
            or set(b-a for a,b in zip(requests,requests[1:]))!={4305,4306} or requests[-1]>=FIELD):
        raise ValueError("Unexpected line cadence")
    return requests


def calendar():
    # Keep the original synthetic workload and independently locate the first
    # uniform request at or after each start. All other release times are kept.
    starts = [((field*FIELD+q)*TICK_FS*PERIOD+FS_PER_MS-1)//FS_PER_MS
              for field in range(6) for q in offsets()]
    uniform = [(n*PERIOD+720)//721 for n in range(72100)]
    indices = [bisect_left(uniform,t) for t in starts]
    times = uniform.copy()
    for pos,t in zip(indices,starts,strict=True):
        times[pos:pos+30] = range(t,t+30)
    if (len(times)!=72100 or times[0] or times[-1]>=100*PERIOD
            or not all(a<b for a,b in zip(times,times[1:]))
            or not all(a<=b for a,b in zip(times,uniform,strict=True))):
        raise ValueError("Out-of-order offers")
    return starts,indices,times


def sources(layout):
    starts,indices,_ = calendar()
    _,copies = packet_rtl.specialization(layout)
    includes = ("static constexpr unsigned line_start[1440]={"+",".join(map(str,starts))+"};\n"
                "static constexpr unsigned first_offer[1440]={"+",".join(map(str,indices))+"};\n")
    cpp = replace(copies["probe.cpp"],"struct Oracle {",includes+"struct Oracle {")
    cpp = replace(cpp,"    unsigned group_count=0;","    unsigned group_count=0, next_group=0;")
    cpp = replace(cpp,"""                    const uint64_t group=c.arrivals*1440/72100, base=(group*72100+1439)/1440;
                    if (c.arrivals-base<30) deadline=group*100*period/1440+(c.arrivals-base);""",
                  """                    if (next_group<1440 && c.arrivals>=first_offer[next_group]+30) ++next_group;
                    if (next_group<1440 && c.arrivals>=first_offer[next_group])
                        deadline=line_start[next_group]+(c.arrivals-first_offer[next_group]);""")
    cpp = replace(cpp,"""                    const uint64_t ordinal=c.retired-1, g=ordinal*1440/72100;
                    if (ordinal==(g*72100+1439)/1440+29) {""",
                  """                    const uint64_t ordinal=c.retired-1, g=group_count;
                    if (g<1440 && ordinal==first_offer[g]+29) {""")
    copies["probe.cpp"] = replace(cpp,"elapsed[group_count++]=time-g*100*period/1440;",
                                  "elapsed[group_count++]=time-line_start[g];")
    # Reconstruct the controller times a second way, with integer arithmetic in C++.
    cycle_table = "constexpr Tick gpu[240]={"+",".join(map(str,offsets()))+"};"
    program = replace(packets.CPP.read_text(),"struct Plan {",cycle_table+"\nstruct Plan {")
    program = replace(program,"""                Tick first=(i*requests+lines-1)/lines;
                line[i]=i*length_ms*period/lines;""",
                     """                // Convert to 110 MHz without overflowing 64-bit time.
                Tick gpu_cycle=(i/240)*1128101+gpu[i%240];
                line[i]=(gpu_cycle*1476285*11+9999999)/10000000;
                // ceil(n * period / long_rate) >= t iff n * period > (t-1) * long_rate.
                Tick first=((line[i]-1)*long_rate)/period+1;""")
    return copies,{"arrival_model.hpp":packets.source(layout),"model.cpp":program}


def profile():
    _,_,times = calendar()
    return dict(origin="synthetic traffic with GHDL fetch timing",mhz=110,cpu_MBps=48,window_ms=100,
                tick_fs=TICK_FS,reference_cycles=FIELD,fields=6,requests=72100,group_size=30,
                calendar_sha256=sha256(struct.pack("<72100q",*times)).hexdigest(),
                source_sha256={k:load11.hashes({**a,**b}) for k in packets.LAYOUTS for a,b in [sources(k)]},
                trace_sha256=digest(TRACE),observer_sha256=digest(PROJECT/"experiments/build_gpu.sh"),
                stimulus_sha256=digest(PROJECT/"experiments/gpu_probe.vhd"))


def run(folder):
    folder=folder.resolve()
    folder.mkdir(exist_ok=False,parents=True)
    env=packet_rtl.environment()
    meta=profile()
    meta.update(compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0],
                verilator=subprocess.check_output(["verilator","--version"],text=True,env=env).strip(),
                model_sha256={},rtl_sha256={})
    table="".join(f"{n:06x}\n" for n in calendar()[2]+[0xffffff])
    for layout in packets.LAYOUTS:
        copies,model=sources(layout)
        with tempfile.TemporaryDirectory() as work:
            root=Path(work)
            for name,text in model.items():
                (root/name).write_text(text)
            print("Model",layout,flush=True)
            subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-Werror","-O3","model.cpp","-o","model"],
                           cwd=root,check=True)
            subprocess.run([root/"model","110","48","1","schedule","calendar"],cwd=root,check=True)
            if digest(root/"calendar")!=meta["calendar_sha256"]:
                raise ValueError("C++ and Python release times disagree")
            meta["model_sha256"][layout]=digest(root/"schedule")
            (folder/f"{layout}.bin.gz").write_bytes(gzip.compress((root/"schedule").read_bytes(),mtime=0))
            print("RTL",layout,flush=True)
            dut=packet_rtl.build(root,env,copies,110,table)
            raw=folder/f"{layout}.bin"
            subprocess.run([dut,"2",raw],cwd=root,check=True)
            for f in (raw,Path(str(raw)+".groups")):
                meta["rtl_sha256"][f.name]=digest(f)
    (folder/"manifest.json").write_text(json.dumps(meta,sort_keys=True,indent=2)+"\n")


def collect(folder):
    meta=campaign.read(folder/"manifest.json")
    if any(v!=meta[k] for k,v in profile().items()):
        raise ValueError("Different cadence experiment")
    starts,_,_=calendar()
    rows=[]
    for layout in packets.LAYOUTS:
        raw=folder/f"{layout}.bin"
        detail=Path(str(raw)+".groups")
        if any(digest(f)!=meta["rtl_sha256"][f.name] for f in (raw,detail)):
            raise ValueError("Damaged RTL record")
        rates=load11.specialization(layout)[0]
        with patch.dict(measure.RATES,rates):
            result=measure.analyze(raw.read_bytes(),framed=False,expected_ms=100)
        if (result["mhz"]!=110 or result["profile"]!="S" or result["errors"] or result["fast"]
                or result["clipped"] or result["long_run_candidate"]):
            raise ValueError("Bad RTL replay")
        counters,_=measure.decode(raw.read_bytes(),framed=False)
        groups=packet_rtl.group_stats(detail.read_bytes(),110,starts)
        data=schedule.unpack(folder/f"{layout}.bin.gz",meta["model_sha256"][layout],110)
        matched=[]
        metrics=[]
        for phase,b in enumerate(data,-4):
            if (b[32:64:8]!=counters[32:64:8] or b[38:64:8]!=counters[38:64:8]
                    or b[1]!=1440 or not 0<b[3]<=b[4]<=b[5] or not 0<=b[7]<=b[6]<=1440):
                raise ValueError("Different totals or invalid group delays")
            if schedule.signature(b)==schedule.signature(counters) and tuple(b[1:8])==groups:
                matched.append(phase)
            stats=schedule.stats(b,110)
            stats.update(peak_cpu=b[35],cpu_backlog=b[36],stream_peak=b[51],stream_backlog=b[52],
                         group_p99_us=b[4]/110,group_max_us=b[5]/110,overlaps=b[6],late_at_end=b[7])
            metrics.append(stats)
        if not matched:
            raise ValueError("Missing refresh match for replay")
        row=dict(layout=layout,offsets=len(metrics),rtl_MBps=result["useful_MBps"],
                 rtl_mean_ns=result["mean_ns"],rtl_group_max_us=round(groups[4]/110,7),
                 data_errors=result["data_errors"],matched_offsets=" ".join(map(str,matched)))
        for key in metrics[0]:
            for f in (min,max):
                row[key+"_"+f.__name__]=round(f(m[key] for m in metrics),7)
        rows.append(row)
    return rows


def lines(folder):
    """Make every captured line delay accessible without reading the raw binary."""
    meta=campaign.read(folder/"manifest.json")
    timings={}
    starts,indices,_=calendar()
    for layout in packets.LAYOUTS:
        detail=folder/f"{layout}.bin.groups"
        if digest(detail)!=meta["rtl_sha256"][detail.name]:
            raise ValueError("Invalid group delay file")
        packet_rtl.group_stats(detail.read_bytes(),110,starts)
        timings[layout]=struct.unpack("<1440Q",detail.read_bytes())
    ref=offsets()
    for i,(release,ordinal) in enumerate(zip(starts,indices,strict=True)):
        field,line=divmod(i,240)
        row=dict(field=field,line=line,source_tick=ref[line],first_request=ordinal,
                 release_ck=release,next_ck=starts[i+1] if i+1<len(starts) else PERIOD*100)
        for layout,ticks in timings.items():
            row[layout+"_duration_ck"]=ticks[i]
            row[layout+"_duration_us"]=round(ticks[i]/110,7)
        yield row


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--collect",action="store_true")
    args=parser.parse_args()
    if not args.collect:
        run(args.folder)
    rows=collect(args.folder)
    campaign.write_csv(rows,args.folder/"summary.csv")
    campaign.write_csv(list(lines(args.folder)),args.folder/"lines.csv")
    print(len(rows),"matched replays",sum(r["offsets"] for r in rows),"refresh offsets")
