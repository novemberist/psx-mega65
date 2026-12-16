#!/usr/bin/env python3
"""Check the two-layout experiment separately from the original R6 qualification."""

import argparse
from datetime import datetime
from pathlib import Path

import load11
import schedule
import campaign
import measure
import paired
import series
import sustain
from prepare import digest


def simulation(root):
    """Validate both switch positions against the complete direct schedules."""
    folder = root/"paired"
    info = campaign.read(folder/"manifest.json")
    if (info["sources"] != load11.hashes(paired.specialization()) or info["load11"] != paired.STUDY
            or info["origin"] != "simulation" or info["fast"] or info["clock_mhz"] != 110
            or info["window_ms"] != 100):
        raise ValueError("Unexpected paired simulation")
    rows = []
    for mode in "SM":
        layout = paired.STUDY["layouts"][mode]
        path = folder / f"{layout}.bin"
        r = measure.analyze(path.read_bytes(),framed=False)
        a,_ = measure.decode(path.read_bytes(),framed=False)
        if (info["raw_sha256"][path.name]!=digest(path)
                or r["layout"]!=layout or r["profile"]!=mode or r["errors"] or r["clipped"]
                or r["fast"] or r["window_ms"]!=100 or r["diagnostic"]!="load11"
                or schedule.signature(a) not in offsets(root,layout,False)):
            raise ValueError(f"{layout}: invalid paired simulation or model disagreement")
        rows.append((mode,layout,path,r,a))
    return rows


def replay(root):
    """The two independent builds must agree on every word except mode and protocol ID."""
    rows = []
    for mode,layout,path,r,a in simulation(root):
        single = root/layout/"110-cpu48.bin"
        b,_ = measure.decode(single.read_bytes(),framed=False)
        variant = campaign.read(single.parent/"manifest.json")
        # A self-consistent comparison of two copies of the same experiment is
        # not enough. Check the original source bundle, tag and mode as well.
        rates,sources = load11.specialization(layout)
        expected = {key:list(value) for key,value in rates.items()}
        if (variant["raw_sha256"]["110-cpu48"]!=digest(single)
                or variant.get("layout","single")!=layout or variant["rates"]!=expected
                or variant["sources_sha256"]!=load11.hashes(sources)
                or variant["origin"]!="simulation" or variant["window_ms"]!=100
                or variant["quota"]!=5 or variant["profile"]!=load11.profile()
                or single.read_bytes()[:8]!=measure.MAGIC or b[2]!=measure.MODES.index("S")
                or any(x!=y for n,(x,y) in enumerate(zip(a,b,strict=True)) if n not in (0,2))):
            raise ValueError(f"{layout}: different RTL counters")
        if (layout=="stripes" and variant["schedule_sha256"]["110-cpu48"] !=
                campaign.read(root/"continuous/manifest.json")["raw_sha256"][sustain.FILES[0]]):
            raise ValueError("The direct striped schedules differ")
        rows.append(dict(layout=layout,profile=mode,compared_words=len(a)-2,
                         paired_sha256=digest(path),independent_sha256=digest(single),
                         useful_MBps=r["useful_MBps"],mean_ns=r["mean_ns"],drain_ms=r["drain_ms"]))
    return rows


def offsets(root,layout,continuous):
    if layout=="stripes":
        data=sustain.read(root/"continuous",sustain.FILES[int(continuous)])
    else:
        if continuous:
            raise ValueError("The continuous comparison uses two VRAM banks")
        manifest=campaign.read(root/layout/"manifest.json")
        data=schedule.unpack(root/layout/"110-cpu48.bin.gz",manifest["schedule_sha256"]["110-cpu48"],110)
    table = {}
    for offset,b in enumerate(data,-4):
        table.setdefault(schedule.signature(b),[]).append(offset)
    return table


def prediction(root):
    image = campaign.compare_design(root/"board",campaign.RESULTS/"vivado/demo")
    paired.verify(campaign.read(root/"board/manifest.json"))
    if not image["bitstream_sha256"] or min(image["timing_ns"].values()) < 0:
        raise ValueError("No routed candidate with nonnegative timing")
    if not campaign.read(root/"board/lanes.json")["passed"]:
        raise ValueError("Incomplete review of DQ paths")
    model = root/"continuous"
    simulation(root)
    return dict(subject_bitstream_sha256=image["bitstream_sha256"],
                model_manifest_sha256=digest(model/"manifest.json"),
                rtl_manifest_sha256=digest(root/"paired/manifest.json"),
                single_manifest_sha256=digest(root/"single/manifest.json"),
                fields=list(schedule.FIELDS),layout="stripes",
                prediction=sustain.summarize(model)[1])


def board(root):
    """Compare every short and continuous workload against its complete 300-counter signature."""
    directory = root/"board"
    config = campaign.read(directory/"manifest.json")
    paired.verify(config)
    if (campaign.read(directory/"summary.json")["load11"] != paired.STUDY
            or not campaign.read(directory/"lanes.json")["passed"]):
        raise ValueError("Expected reviewed bank diagnostic")
    rows = campaign.collect(root,load11=True)
    tables = {}
    for r in rows:
        mode = r["profile"]
        file = root/r["frame"]
        if (file.parent.parent!=directory or r["faults"] or r["clipped"] or r["long_run_candidate"]
                or r["layout"]!=paired.STUDY["layouts"][mode]
                or r["bist_reads"]!=25_166_849 or r["data_errors"]!=int(mode=="F")
                or (r["mhz"],r["phase_steps"])!=(110,14)):
            raise ValueError(f"{file}: unexpected board result")
        r["model_offsets"] = ""
        if mode in "MS":
            if r["window_ms"]!=100 or r["target_MBps"]!=132.168:
                raise ValueError("Incorrect comparison window")
        elif mode=="D":
            forecast=campaign.read(root/"prediction.json")
            issued=datetime.fromisoformat(forecast.pop("issued_utc"))
            start=datetime.fromisoformat(campaign.read(file.parent/"run.json")["start_utc"])
            if (r["window_ms"]!=1_800_000 or not 1799 <= r["host_file_interval_s"] < 1810
                    or issued>=start or prediction(root)!=forecast
                    or r["target_MBps"]!=132.168 or r["short_reads"]!=2_334_600_000):
                raise ValueError(f"{file}: invalid continuous workload")
        else:
            continue
        key=r["layout"],mode=="D"
        if key not in tables:
            tables[key]=offsets(root,*key)
        b,_=measure.decode(file.read_bytes())
        matched=tables[key].get(schedule.signature(b),[])
        if not matched:
            raise ValueError(f"{file}: no matching refresh alignment")
        r["model_offsets"]=" ".join(map(str,matched))
    if not set("IFMS") <= {r["profile"] for r in rows}:
        raise ValueError("Missing I, F, M or S run")
    return rows


def windows(root,records):
    """Do not round a six-request shortfall in 30 minutes to a perfect result."""
    for item in series.aggregate(root,records):
        mode = item["profile"]
        rows = [r for r in records if r["profile"]==mode and
                r["bitstream_sha256"]==item["bitstream_sha256"]]
        total_ms = item["each_ms"]*item["windows"]
        cpu_bytes = 48_000*total_ms
        missing = 132_168*total_ms - sum(r["useful_bytes"] for r in rows)
        if (len(rows)!=item["windows"] or any(
                r["layout"]!=paired.STUDY["layouts"][mode] or not r["model_offsets"] or
                any(r[name+"_served_percent"]!=100 for name in measure.NAMES[1:]) for r in rows)):
            raise ValueError("Check layout or VRAM rate before assigning the entire deficit to the CPU")
        # Re-read the unrounded payload and target byte counts before
        # attributing the throughput gap to one class.
        exact = 0
        for r in rows:
            b,_ = measure.decode((root/r["frame"]).read_bytes())
            exact += b[38]-b[34]
        if missing!=exact:
            raise ValueError("Traffic deficit is not attributable to the CPU")
        yield dict(layout=paired.STUDY["layouts"][mode],**item,
                   total_missing_bytes=missing,cpu_service_exact_percent=round(100*(cpu_bytes-missing)/cpu_bytes,10),
                   total_useful_MBps=round((132_168*total_ms-missing)/(1000*total_ms),10),
                   **{key+"_"+f.__name__:f(r[key] for r in rows)
                      for key in ("workload_activations","cpu_backlog","cpu_peak_outstanding")
                      for f in (min,max)})


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=campaign.RESULTS/"interlace")
    parser.add_argument("--out",type=Path,required=True)
    parser.add_argument("--windows",type=Path,help="Also summarize the verified board windows")
    group=parser.add_mutually_exclusive_group()
    group.add_argument("--board",action="store_true",help="Verify the separate board campaign")
    group.add_argument("--forecast",action="store_true",help="Bind the forecast to a reviewed image")
    args=parser.parse_args()
    if args.windows and not args.board:
        parser.error("--windows requires --board")
    if args.forecast:
        from datetime import timezone
        import json
        data=prediction(args.root)
        data["issued_utc"]=datetime.now(timezone.utc).isoformat()
        with args.out.open("x") as stream:
            print(json.dumps(data,indent=2,sort_keys=True),file=stream)
        print(args.out,data["issued_utc"])
        raise SystemExit(0)
    rows=(board if args.board else replay)(args.root)
    campaign.write_csv(rows,args.out)
    if args.windows:
        campaign.write_csv(list(windows(args.root,rows)),args.windows)
    print(len(rows),"verified records")
