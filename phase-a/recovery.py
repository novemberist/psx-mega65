#!/usr/bin/env python3
"""Passively receive one interrupted D report and rebuild a separate evidence folder."""

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil
import subprocess
import time

import campaign
import hardware
import measure
import status


def pending(session):
    manifest, _, _ = status.provenance(session,"probe")
    info = campaign.read(session/"run.json")
    args = info["commands"]
    if (info["programmed_this_session"] or args[-2:] != ["--commands","D"]
            or args.count("--commands") != 1 or (session/"01-D.uart").stat().st_size != 0
            or sorted(f.name for f in session.glob("*.frame")) != ["00-initial.frame"]
            or (session/"01-D.json").exists()):
        raise ValueError("Expected one previously started D with an empty receive file")
    packet = (session/"00-initial.frame").read_bytes()
    before = measure.analyze(packet,origin="board")
    recorded = campaign.read(session/"00-initial.json")
    if (before["errors"] or recorded["corrupt_frames"] or before["profile"] not in "MS"
            or any(recorded[k]!=v for k,v in before.items())
            or ("load11" in manifest) != ("diagnostic" in before)
            or (before["mhz"],before["phase_steps"]) !=
               (manifest["clock"]["mhz"],manifest["clock"]["steps"])):
        raise ValueError("Bad initial capture")
    return packet


def validate(previous,packet):
    a=measure.analyze(previous,origin="board")
    b=measure.analyze(packet,origin="board",expected_ms=1_800_000)
    if (b["errors"] or packet[:8]!=previous[:8] or b["profile"]!="D"
            or b["sequence"]!=(a["sequence"]+1)&0xffffffff
            or b["mhz"]!=a["mhz"] or b["phase_steps"]!=a["phase_steps"]):
        raise ValueError("Unexpected report after interruption")
    return dict(b,corrupt_frames=0)


def receive(link,previous,seconds):
    """Do not transmit, retain unrelated bytes, retry a command or accept a reset."""
    parser=measure.Framer(previous[:8])
    until=time.monotonic()+seconds
    while time.monotonic() < until:
        frames=parser.feed(link.read(max(1,min(4096,link.in_waiting))))
        if parser.bad_frames:
            raise ValueError("Invalid UART frame while listening")
        if frames:
            return frames[0], validate(previous,frames[0])
    raise TimeoutError("No matching report")


def listen(session,out,seconds):
    previous=pending(session)
    if out.exists():
        raise FileExistsError(out)
    port,_,_=hardware.usb_pair()
    if shutil.which("fuser") and subprocess.run(["fuser",port],capture_output=True).returncode==0:
        raise RuntimeError("Device in use")
    import serial
    link=serial.Serial(port=None,baudrate=115200,timeout=0.1,exclusive=True)
    link.dtr=False
    link.rts=False
    link.port=port
    with link:
        start=datetime.now(timezone.utc).isoformat()
        packet,data=receive(link,previous,seconds)
        finish=datetime.now(timezone.utc).isoformat()
    out.mkdir(exist_ok=False)
    for name in ("01-D.frame","01-D.uart"):
        (out/name).write_bytes(packet)
    (out/"01-D.json").write_text(json.dumps(data,indent=2)+"\n")
    meta=dict(listen_start_utc=start,received_utc=finish,received_bytes=len(packet),
              mode="passive reception without a command or JTAG")
    (out/"reception.json").write_text(json.dumps(meta,indent=2)+"\n")
    print(out,finish)


def merge(session,reception,out,interrupted,reason):
    """Preserve both the original zero-byte capture and the recovered data, including mtimes."""
    previous=pending(session)
    packet=(reception/"01-D.frame").read_bytes()
    checked=validate(previous,packet)
    if (campaign.read(reception/"01-D.json")!=checked or (reception/"01-D.uart").read_bytes()!=packet):
        raise ValueError("Capture and recovered report differ")
    info=campaign.read(session/"run.json")
    gap=campaign.read(reception/"reception.json")
    def mtime(path):
        return datetime.fromtimestamp(path.stat().st_mtime,timezone.utc)
    stopped=datetime.fromisoformat(interrupted)
    resumed=datetime.fromisoformat(gap["listen_start_utc"])
    received=datetime.fromisoformat(gap["received_utc"])
    stamp=mtime(reception/"01-D.uart")
    if (not reason.strip() or not gap["mode"].startswith("passive") or gap["received_bytes"]!=len(packet)
            or not mtime(session/"00-initial.uart")<stopped<resumed<=received
            or abs((stamp-received).total_seconds())>1 or session.resolve() in out.resolve().parents
            or reception.resolve() in out.resolve().parents):
        raise ValueError("Check capture times, scope and output location")
    gap.update(interrupted_utc=interrupted,reason=reason,received_before_interruption=0,
               capture_scope="Complete recovered CRC frame only. No retransmitted command.")
    info["uart_recovery"]=gap
    shutil.copytree(session,out,ignore=shutil.ignore_patterns("01-D.uart","reception"))
    for name in ("01-D.frame","01-D.uart","01-D.json"):
        shutil.copy2(reception/name,out/name)
    (out/"run.json").write_text(json.dumps(info,indent=2)+"\n")
    return out


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parts=parser.add_subparsers(dest="action",required=True)
    listener=parts.add_parser("listen",help="UART receive only, after verifying that the earlier process ended")
    listener.add_argument("session",type=Path)
    listener.add_argument("reception",type=Path)
    listener.add_argument("--seconds",type=int,default=1900)
    merger=parts.add_parser("merge",help="Offline reconstruction in a new directory")
    merger.add_argument("session",type=Path)
    merger.add_argument("reception",type=Path)
    merger.add_argument("out",type=Path)
    merger.add_argument("--interrupted",required=True,help="Recorded interruption time, ISO 8601 with offset")
    merger.add_argument("--reason",required=True)
    args=parser.parse_args()
    if args.action=="listen":
        listen(args.session,args.reception,args.seconds)
    else:
        print(merge(args.session,args.reception,args.out,args.interrupted,args.reason))
