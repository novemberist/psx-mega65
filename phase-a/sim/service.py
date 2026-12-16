#!/usr/bin/env python3
"""Prove a tight service-time limit for one stable request at the SDRAM controller."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from formal import CLOCKS, HERE, PROJECT, RTL, digest, execute, write

PROBES = HERE / "service_assumptions.svh"
WITNESS = HERE / "service_witness.sv"
SOURCES = (RTL, PROBES, WITNESS, Path(__file__).resolve(), HERE / "formal.py")
PREP = ("read_verilog -sv -formal monitor.sv; chparam -set MHZ {mhz} u44_controller; "
        "hierarchy -top u44_controller; proc; opt; memory; opt; delete -output o:*; "
        "opt_clean -purge; check -assert; ")
# f_legal at t+1 follows after any reset and from any legal state at t.
INVARIANT = ("sat -seq 2 -set-at 1 rst 1 -prove f_legal 1 -prove-skip 1 -verify; "
             "sat -seq 2 -set-at 1 f_legal 1 -prove f_legal 1 -prove-skip 1 -verify; ")
# Forbid acceptance from edge zero through the bound inclusive. This must
# be UNSAT. Allow acceptance only on the last edge. This must be SAT.
BASE = ("sat -seq {count} -set-at 1 f_entry 1 -set valid 1 -set rst 0 -set write {op} "
        "-set f_same 1 -set f_ready 0 -show f_cmd,f_ready")
QUERY = BASE + "; " + BASE + " -set-at {count} f_ready 1"
NAMES = {0:"MRS", 1:"REF", 2:"PRE", 3:"ACT", 4:"WRITE", 5:"READ", 7:"NOP"}


def sources():
    return {str(p.relative_to(PROJECT)): digest(p) for p in SOURCES}


def instrument():
    original = RTL.read_text()
    if original.count("endmodule") != 1 or not original.endswith("endmodule\n"):
        raise ValueError("Check controller boundaries")
    return original.removesuffix("endmodule\n") + PROBES.read_text() + "endmodule\n"


def limit(mhz):
    rp, ras, rc = ((ns*mhz+999)//1000 for ns in (18, 42, 60))
    return 6 + 3*rp + ras + rc


def check_trace(log, wait, op):
    if (log.count("SAT proof finished - no model found: SUCCESS!") != 2 or
            re.findall(r"^SAT solving finished - (.+)$", log, re.M) != ["no model found.", "model found:"]):
        raise ValueError("Missing invariant, upper bound or equality witness")
    def values(signal):
        return [(int(t)-1, int(v)) for t,v in re.findall(
            r"^\s*(\d+)\s+\\" + signal + r"\s+(\d+)\s+", log, re.M)]
    commands = values("f_cmd")
    if (values("f_ready") != [(i,int(i==wait)) for i in range(wait+1)]
            or [t for t,_ in commands] != list(range(wait+1))
            or commands[-1][1] != (4 if op else 5)):
        raise ValueError("SAT response mismatch")
    return commands


def simulate(folder, mhz, op, wait):
    execute(folder, "build.log", ["iverilog", "-g2012", "-s", "service_witness",
            f"-Pservice_witness.MHZ={mhz}", f"-Pservice_witness.WRITE={op}",
            "-o", "test.vvp", RTL, WITNESS])
    log = execute(folder, "witness.log", ["vvp", "test.vvp"])
    data, = re.findall(r"^RESULT (.+)", log, re.M)
    actual = list(map(int, data.split()))
    if actual != [mhz,op,wait,wait+(4 if op else 9)]:
        raise ValueError(f"{mhz}: witness failed: {actual}")
    return [(int(t),int(cmd)) for t,cmd in re.findall(r"^EDGE (\d+) (\d+)$", log, re.M)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    os.environ["PATH"] = str(PROJECT / "build/phase-a/oss-cad-suite/bin")+os.pathsep+os.environ["PATH"]
    root = args.out.resolve()
    root.mkdir(exist_ok=False, parents=True)
    metadata = dict(sources=sources(), prepare=PREP, invariant=INVARIANT, query=QUERY, log_sha256={},
                    yosys=subprocess.check_output(["yosys", "-V"], text=True).strip())
    summaries, edges = [], []
    for mhz in CLOCKS:
        wait = limit(mhz)
        for op, label in enumerate(("READ","WRITE")):
            folder = root / f"{mhz}-{label}"
            folder.mkdir()
            (folder / "monitor.sv").write_text(instrument())
            simulated = simulate(folder, mhz, op, wait)
            program = PREP.format(mhz=mhz) + INVARIANT + QUERY.format(count=wait+1, op=op)
            log = execute(folder, "proof.log", ["yosys", "-Q", "-p", program])
            commands = check_trace(log, wait, op)
            if commands != simulated:
                raise ValueError("Check the two longest paths independently")
            for t, code in commands:
                edges.append(dict(mhz=mhz, operation=label, edge=t, command=NAMES[code]))
            complete = wait + (4 if op else 9)
            summaries.append(dict(mhz=mhz, operation=label, accepted_by_ck=wait, done_by_ck=complete,
                                  done_by_ns=round(complete*1000/mhz,6), invariant="PASS",
                                  upper_bound="UNSAT", equality="SAT", from_reset="PASS"))
            print(mhz,label,wait,complete,"cycles. Bound proved and attained.",flush=True)
            for name in ("proof.log","witness.log"):
                metadata["log_sha256"][folder.name+"/"+name] = digest(folder / name)
    if sources() != metadata["sources"]:
        raise ValueError("Inputs changed during verification")
    out = root / "export"
    out.mkdir()
    write(summaries, out / "limits.csv")
    write(edges, out / "commands.csv")
    (out / "manifest.json").write_text(json.dumps(metadata, indent=2, sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
