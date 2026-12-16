#!/usr/bin/env python3
"""Compare routed 100 MHz phases at fixed board delays against the central R6 build."""

import argparse
from collections import Counter
import csv
from hashlib import sha256
from pathlib import Path

import campaign
from overlay import clock_plan
from prepare import digest
from series import routed

CENTER = "100"
BOARD = Path(__file__).parent / "board"


def shared_inputs(folder):
    """Check that the only changed source is the expected clock specialization."""
    manifest = campaign.read(folder / "manifest.json")
    clock = manifest.pop("clock")
    if clock != clock_plan(100, clock["steps"]):
        raise ValueError(f"{folder}: unexpected clock plan")
    template = (BOARD / "u44_r6.sv.in").read_text()
    for key, value in clock.items():
        template = template.replace(f"@{key.upper()}@", str(value))
    files = manifest["probe_files"]
    if files.pop("u44_r6.sv") != sha256(template.encode()).hexdigest():
        raise ValueError(f"{folder}: unknown board wrapper")
    for name, fingerprint in files.items():
        code = BOARD / name if name in ("u44_meter.sv", "u44.xdc") else BOARD.parent / "rtl" / name
        if fingerprint != digest(code):
            raise ValueError(f"{folder}: changed {name}")
    return manifest


def unique_paths(folder):
    """Use each DQ driver and enable once, replacing the default worst-only output report."""
    result = {}
    generic = {}
    for filename in ("io-paths.csv", "drive-paths.csv"):
        with (folder / filename).open() as stream:
            for record in csv.DictReader(stream):
                pin, corner = record["pin"], record["corner"]
                kind = record.get("register_type", record["side"])
                if kind == "output" and pin.startswith("sdram_dq_io["):
                    generic[corner, pin] = float(record["slack_ns"])
                    continue
                key = kind, corner, pin
                if key in result:
                    raise ValueError(f"{folder}: duplicate {key}")
                result[key] = record
    expected = {"input": 16, "output": 22, "dq_out": 16, "tristate": 16}
    if (Counter((k,c) for k,c,p in result) != Counter({(k,c):n for k,n in expected.items()
                                                      for c in ("min","max")})
            or len(generic) != 32):
        raise ValueError(f"{folder}: incomplete pin coverage")
    for (corner, pin), reported in generic.items():
        worst = min(float(result[k,corner,pin]["slack_ns"]) for k in ("dq_out","tristate"))
        if worst != reported:
            raise ValueError(f"{folder}: mismatched drive slack at {pin}")
    return result


def compare_paths(center, candidate, shift_ns):
    """Return the largest departure from an ideal CK translation, including reporting roundoff."""
    if candidate.keys() != center.keys():
        raise ValueError("Different pin set")
    errors = []
    for (kind, corner, pin), before in center.items():
        after = candidate[kind, corner, pin]
        if before["register"] != after["register"] or before["external_ns"] != after["external_ns"]:
            raise ValueError(f"Different endpoints or delays at {pin}")
        delta = shift_ns if kind != "input" else -shift_ns
        if abs(float(after["requirement_ns"]) - float(before["requirement_ns"]) - delta) > 0.002:
            raise ValueError(f"Wrong displacement of clock edges at {pin}")
        actual = float(after["slack_ns"]) - float(before["slack_ns"])
        errors.append(abs(actual - (delta if corner == "max" else -delta)))
    return round(max(errors)*1000, 3)


def collect(root=campaign.RESULTS / "vivado"):
    # Only measured operating points enter the hardware margin comparison.
    # A second offline build at the center remains in the routing ledger.
    designs = [r for r in routed(root) if r["mhz"] == 100 and r["timing_passed"] and r["r6_sessions"]]
    middle, = [r for r in designs if r["folder"] == CENTER]
    manifest = shared_inputs(root/CENTER)
    paths = unique_paths(root/CENTER)
    records = campaign.collect(root)
    rows = []
    for design in designs:
        folder = root/design["folder"]
        if shared_inputs(folder) != manifest:
            raise ValueError("Different source revisions or timing constraints")
        shift = (design["phase_deg"] - middle["phase_deg"])*10/360
        max_error = compare_paths(paths, unique_paths(folder), shift)
        board = [r for r in records if r["bitstream_sha256"] == design["bitstream_sha256"]]
        tests = Counter(r["profile"] for r in board)
        compared = sum(r["bist_reads"] for r in board if r["profile"] != "F")
        if any(r["faults"] or r["data_errors"] != int(r["profile"] == "F")
               or r["profile"] in "MD" and r["missed_targets"] for r in board):
            raise ValueError("Inspect unexpected hardware results before comparing phase settings")
        low, high = design["min_shift_ns"], design["max_shift_ns"]
        rows.append(dict(folder=folder.name, steps=design["phase_steps"], phase_deg=design["phase_deg"],
                         ck_ns=round(design["phase_deg"]*10/360,6), shift_ps=round(shift*1000,3),
                         earlier_ps=round(-low*1000), later_ps=round(high*1000),
                         worst_ps=round(min(-low,high)*1000), max_slack_deviation_ps=max_error,
                         paths=len(paths), checks_without_injection=compared,
                         **{f"runs_{mode}":tests[mode] for mode in "IFMSD"}))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=campaign.RESULTS/"vivado")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    rows = collect(args.root)
    for row in rows:
        print(row)
    if args.out:
        campaign.write_csv(rows, args.out)
