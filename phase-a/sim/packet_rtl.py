#!/usr/bin/env python3
"""Check grouped read demand against the full probe RTL and the pin-level memory model."""

import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
from unittest.mock import patch

import packets
from bank_mapping import replace
import campaign
import load11
import measure
from prepare import digest
import schedule

SIM = packets.ROOT / "packets"
N = 72100
LINES = 1440
BURST = 30


def calendar(mhz):
    """Expand a list of line starts into a ROM of ordered request times."""
    ticks = mhz*1000
    times = [(i*ticks+720)//721 for i in range(N)]
    for line in range(LINES):
        index = (line*N+LINES-1)//LINES
        start = line*100*ticks//LINES
        times[index:index+BURST] = range(start,start+BURST)
    identity = packets.check_release(struct.pack(f"<{N}q",*times),mhz,True)
    return "".join(f"{n:06x}\n" for n in times+[0xFFFFFF]), identity


def specialization(layout):
    rates, copies = load11.specialization(layout)
    del copies["schedule.cpp"]
    source = replace(copies["u44_source.sv"],"    genvar i;","""    // Simulation only. The last ROM entry is a sentinel outside the window.
    reg [23:0] release_time [0:72100];
    initial $readmemh("packet_times.hex",release_time);
    reg [23:0] packet_tick;
    reg [16:0] packet_index;
    always @(posedge clk) begin
        if (rst || !run) begin
            packet_tick <= 0;
            packet_index <= 0;
        end else if (window) begin
            packet_tick <= packet_tick+1'b1;
            if (offer[STREAM]) packet_index <= packet_index+1'b1;
        end
    end
    genvar i;""")
    copies["u44_source.sv"] = replace(source,
        "assign offer[i] = run && window && sum >= PERIOD;",
        "assign offer[i] = run && window && (i == 2 ? packet_tick == release_time[packet_index] : sum >= PERIOD);")
    cpp = replace(copies["probe.cpp"],"    int direction=-1;","""    int direction=-1;
    std::array<uint64_t,1440> elapsed{};
    unsigned group_count=0;""")
    cpp = replace(cpp,"                m.check(((d.arrivals >> k)", """                // Recover the expected group directly from its request ordinal.
                if (k==2 && c.arrivals<72100) {
                    const uint64_t group=c.arrivals*1440/72100, base=(group*72100+1439)/1440;
                    if (c.arrivals-base<30) deadline=group*100*period/1440+(c.arrivals-base);
                }
                m.check(((d.arrivals >> k)""")
    cpp = replace(cpp,"                ++c.retired;","""                ++c.retired;
                if (q.kind==2) {
                    const uint64_t ordinal=c.retired-1, g=ordinal*1440/72100;
                    if (ordinal==(g*72100+1439)/1440+29) {
                        m.check(g==group_count && g<elapsed.size(), "wrong group order");
                        elapsed[group_count++]=time-g*100*period/1440;
                    }
                }""")
    copies["probe.cpp"] = replace(cpp,"    dut.final();","""    ram.check(stats.group_count==stats.elapsed.size(), "missing groups");
    std::ofstream detail(std::string(argv[2])+".groups",std::ios::binary);
    detail.write(reinterpret_cast<const char*>(stats.elapsed.data()),sizeof(stats.elapsed));
    detail.close();
    if (!detail) throw std::runtime_error("delay dump failed");
    dut.final();""")
    return rates, copies


def spec():
    return dict(origin="full RTL simulation",window_ms=100,quota=5,
                layouts=list(packets.LAYOUTS),profile=load11.profile(),
                sources_sha256={k:load11.hashes(specialization(k)[1]) for k in packets.LAYOUTS},
                calendars={str(mhz):calendar(mhz)[1] for mhz in load11.CLOCKS})


def environment():
    env = os.environ.copy()
    env["PATH"] = str(load11.PROJECT/"build/phase-a/oss-cad-suite/bin")+os.pathsep+env["PATH"]
    return env


def build(root,env,copies,mhz,table):
    for key,source in copies.items():
        (root/key).write_text(source)
    (root/"packet_times.hex").write_text(table)
    out = root/f"obj_{mhz}"
    args = ["verilator","--cc","--exe","--build","-j","1","-Wall","-I.",
            f"-GMHZ={mhz}","-GFAST=0","-GCPU_QUOTA=5","-GSHORT_MS=100",
            "--Mdir",out,"--top-module","probe_tb","-CFLAGS",
            f"-DTEST_MHZ={mhz} -DFAST_TEST=0 -DTEST_MS=100",
            *sorted(p for p in copies if p.endswith(".sv")),root/"probe.cpp"]
    subprocess.run(args,cwd=root,check=True,env=env,stdout=subprocess.DEVNULL)
    return out/"Vprobe_tb"


def run(folder):
    folder = folder.resolve()
    folder.mkdir(exist_ok=False,parents=True)
    env = environment()
    manifest = spec()
    manifest.update(compiler=subprocess.check_output(["g++","--version"],text=True).splitlines()[0],
                    verilator=subprocess.check_output(["verilator","--version"],text=True,env=env).strip(),
                    raw_sha256={})
    for layout in packets.LAYOUTS:
        rates, copies = specialization(layout)
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for mhz in load11.CLOCKS:
                print("Compile",layout,mhz,flush=True)
                program = build(root,env,copies,mhz,calendar(mhz)[0])
                for slot,rate in rates.items():
                    stem = layout+"-"+load11.label(mhz,rate)
                    raw = folder/f"{stem}.bin"
                    print("Simulate",stem,flush=True)
                    subprocess.run([program,str(measure.MODES.index(slot)),raw],cwd=root,check=True)
                    for path in (raw,Path(str(raw)+".groups")):
                        manifest["raw_sha256"][path.name] = digest(path)
    (folder/"manifest.json").write_text(json.dumps(manifest,indent=2,sort_keys=True)+"\n")


def group_stats(data,mhz,starts=None):
    groups = struct.unpack(f"<{LINES}Q",data)
    end = mhz*100000
    if not min(groups) or max(groups)>end*2:
        raise ValueError("Invalid group delay")
    ordered = sorted(groups)
    if starts is None:
        starts = [g*end//LINES for g in range(LINES)]
    finish = [start+t for start,t in zip(starts,groups,strict=True)]
    if not all(b>a for a,b in zip(finish,finish[1:])):
        raise ValueError("Out-of-order completion")
    return (LINES,sum(groups),ordered[719],ordered[1425],ordered[-1],
            sum(t>=d for t,d in zip(finish,starts[1:]+[end],strict=True)),sum(t>=end for t in finish))


def collect(folder,models=SIM):
    manifest = campaign.read(folder/"manifest.json")
    model = campaign.read(models/"manifest.json")
    if (any(manifest[k]!=v for k,v in spec().items())
            or any(model[k]!=v for k,v in packets.profile().items())):
        raise ValueError("Stale experiment")
    rows = []
    for layout in packets.LAYOUTS:
        rates,_ = specialization(layout)
        for mhz in load11.CLOCKS:
            if manifest["calendars"][str(mhz)]!=model["calendar_sha256"][f"{mhz}-packet"]:
                raise ValueError("Release times disagree")
            for slot, rate in rates.items():
                stem = layout+"-"+load11.label(mhz,rate)
                raw = folder/f"{stem}.bin"
                detail = folder/(raw.name+".groups")
                if any(digest(f)!=manifest["raw_sha256"][f.name] for f in (raw,detail)):
                    raise ValueError("Corrupt packet simulation")
                with patch.dict(measure.RATES,rates):
                    r = measure.analyze(raw.read_bytes(),framed=False,expected_ms=100)
                if (r["errors"] or r["clipped"] or r["fast"] or r["profile"]!=slot
                        or r["mhz"]!=mhz or r["long_run_candidate"]):
                    raise ValueError(f"{stem}: invalid diagnostic capture {r['errors']}")
                counters,_ = measure.decode(raw.read_bytes(),framed=False)
                groups = group_stats(detail.read_bytes(),mhz)
                samples = schedule.unpack(models/(stem+".bin.gz"),model["raw_sha256"][stem],mhz)
                matched = [o for o,s in enumerate(samples,-4)
                           if schedule.signature(counters)==schedule.signature(s) and tuple(s[1:8])==groups]
                if not matched:
                    raise ValueError(f"{stem}: incompatible refresh phase, counters or group records")
                rows.append(dict(layout=layout,mhz=mhz,cpu_MBps=rate[0]*32//5000,rtl_MBps=r["useful_MBps"],
                                 rtl_drain_ms=r["drain_ms"],group_mean_us=round(groups[1]/(LINES*mhz),6),
                                 group_p50_us=round(groups[2]/mhz,6),group_p99_us=round(groups[3]/mhz,6),
                                 group_max_us=round(groups[4]/mhz,6),overlaps=groups[5],late_at_end=groups[6],
                                 data_errors=r["data_errors"],matched_offsets=" ".join(map(str,matched))))
    return rows


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--collect",action="store_true")
    parser.add_argument("--models",type=Path,default=SIM)
    args=parser.parse_args()
    if not args.collect:
        run(args.folder)
    rows=collect(args.folder,args.models)
    campaign.write_csv(rows,args.folder/"summary.csv")
    print(len(rows),"matched RTL trials",len(rows)*LINES,"individual group delays")
