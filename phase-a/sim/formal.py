#!/usr/bin/env python3
"""Prove the U44 command invariants and run directed positive and negative witnesses."""

import argparse
from collections import Counter
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
RTL = HERE.parent / "rtl/u44_controller.sv"
OBSERVER = HERE / "controller_assertions.svh"
WITNESS = HERE / "formal_witness.sv"
CLOCKS = (100, 110, 133, 162)
SOURCES = (RTL, OBSERVER, WITNESS, Path(__file__).resolve())
FIELDS = ("mhz", "cycles", "mrs", "refreshes", "max_refresh_gap", "reads", "writes",
          "replies", "activations", "precharges", "read_to_write", "write_to_read", "peak_pending")
ALTER = {
    "original": None,
    "early": ("write_gap <= 8;", "write_gap <= 7;"),
    "late": ("LIMIT - 32", "LIMIT - 0"),
}
PROOF = ("read_verilog -sv -formal monitor.sv; chparam -set MHZ {mhz} u44_controller; "
         "hierarchy -top u44_controller; proc; opt; memory; opt; chformal -lower; opt_clean; "
         "check -assert; sat -tempinduct -maxsteps 16 -timeout 120 -prove-asserts -verify "
         "-show rst,state,cmd,f_started,refresh_age,command_gap,pre_gap,f_read,f_write,"
         "write_gap,f_live,f_age,f_open,opened -dump_vcd fail.vcd")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    return {str(p.relative_to(PROJECT)): digest(p) for p in SOURCES}


def instrument(variant):
    """Only add a monitor for the proof. Mutations never enter the proof or FPGA sources."""
    original = RTL.read_text()
    if original.count("endmodule") != 1 or not original.endswith("endmodule\n"):
        raise ValueError("Check controller boundaries")
    if ALTER[variant]:
        before, after = ALTER[variant]
        if original.count(before) != 1:
            raise ValueError("Mutation site has changed")
        original = original.replace(before, after)
    return original.removesuffix("endmodule\n") + OBSERVER.read_text() + "endmodule\n"


def execute(folder, log, args):
    with (folder / log).open("x") as stream:
        result = subprocess.run(args, cwd=folder, stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(f"Check {folder/log}")
    return (folder / log).read_text()


def witness(folder, mhz, variant):
    source = instrument(variant)
    name = variant + ".sv"
    (folder / name).write_text(source)
    (folder / "test.sv").write_text(WITNESS.read_text())
    execute(folder, variant+".build", ["iverilog", "-g2012", "-s", "formal_witness",
            f"-Pformal_witness.MHZ={mhz}", "-o", "test.vvp", name, "test.sv"])
    output = execute(folder, variant+".log", ["vvp", "test.vvp"])
    data, = re.findall(r"^RESULT (.+)", output, re.M)
    row = dict(zip(FIELDS, map(int, data.split()), strict=True))
    lines = Counter(map(int, re.findall(r"^ERROR: \w+\.sv:(\d+):", output, re.M)))
    if (sum(lines.values()) != output.count("ERROR:") or row["mhz"] != mhz
            or row["mrs"] != 1 or row["refreshes"] < 2 or row["write_to_read"] != 4
            or min(row["reads"],row["writes"],row["replies"],row["activations"],row["precharges"]) < 8
            or row["peak_pending"] != 3):
        raise ValueError(f"{mhz}: incomplete stimulus for {variant}")
    checks = {source.splitlines()[i-1].strip() for i in lines}
    overdue = row["max_refresh_gap"] > mhz*1000//128
    if (row["read_to_write"] != (8 if variant == "early" else 9)
            or overdue != (variant == "late") or bool(lines) != (variant != "original")
            or variant == "early" and not any("f_read[7:0]" in x for x in checks)
            or variant == "late" and not any("f_age < F_REF" in x for x in checks)):
        raise ValueError(f"{mhz}: incorrect mutation detection for {variant}: {checks}")
    return dict(variant=variant, **row, assertion_failures=sum(lines.values()),
                failed_lines=" ".join(map(str, sorted(lines))))


def prove(folder, mhz):
    monitor = folder / "monitor.sv"
    monitor.write_text(instrument("original"))
    if monitor.read_bytes() != (folder / "original.sv").read_bytes():
        raise ValueError("Proof and original witness have different inputs")
    output = execute(folder, "proof.log", ["yosys", "-Q", "-p", PROOF.format(mhz=mhz)])
    base = re.findall(r"Base case for induction length (\d+) proven\.", output)
    final = re.findall(r"\[induction step (\d+)\] Solving problem with (\d+) variables and (\d+) clauses", output)
    checks = set(re.findall(r"^Import proof for assert: .+", output, re.M))
    if (not base or not final or base[-1] != final[-1][0] or len(checks) < 40
            or "Induction step proven: SUCCESS!" not in output or "ERROR:" in output):
        raise ValueError(f"{mhz}: incomplete proof")
    return dict(mhz=mhz, checks=len(checks), base_steps=int(base[-1]),
                induction_steps=int(final[-1][0]), variables=int(final[-1][1]),
                clauses=int(final[-1][2]), result="PASS", monitor_sha256=digest(monitor))


def write(rows, path):
    with path.open("x", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    os.environ["PATH"] = str(PROJECT / "build/phase-a/oss-cad-suite/bin")+os.pathsep+os.environ["PATH"]
    root = args.out.resolve()
    root.mkdir(exist_ok=False, parents=True)
    records, proofs, log_hashes = [], [], {}
    artifacts = root / "export"
    artifacts.mkdir()
    original = sources()
    for mhz in CLOCKS:
        work = root / str(mhz)
        work.mkdir()
        for case in ALTER:
            records.append(witness(work, mhz, case))
        print(mhz, "MHz: positive and negative witnesses checked", flush=True)
        proofs.append(prove(work, mhz))
        print(mhz, "MHz:", proofs[-1]["checks"], "checks, induction length",
              proofs[-1]["induction_steps"], flush=True)
        for log in sorted(work.glob("*.log")):
            log_hashes[str(log.relative_to(root))] = digest(log)
    if sources() != original:
        raise ValueError("Changed inputs during proof")
    write(proofs, artifacts / "proofs.csv")
    write(records, artifacts / "witnesses.csv")
    spec = dict(sources=original, proof_command=PROOF, mutations=ALTER, log_sha256=log_hashes,
                yosys=subprocess.check_output(["yosys", "-V"], text=True).strip(),
                iverilog=subprocess.check_output(["iverilog", "-V"], stderr=subprocess.STDOUT,
                                                 text=True).splitlines()[0])
    (artifacts / "manifest.json").write_text(json.dumps(spec, sort_keys=True, indent=2)+"\n")


if __name__ == "__main__":
    main()
