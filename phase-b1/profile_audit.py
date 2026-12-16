#!/usr/bin/env python3
"""Check all native port sizes and reductions against an independent GHDL/Yosys import."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

from prepare import load_stage, digest, REV
from profile import ports


def parse_rtlil(text):
    block = text.split("# \\psx_mister\n", 1)[1].split("\nend\n", 1)[0]
    table = {}
    for line in block.splitlines():
        match = re.match(r"  wire (?:width (\d+) )?(input|output) \d+ ", line)
        if match:
            name = line.split()[-1].removeprefix("\\")
            if name in table:
                raise ValueError(f"Duplicate port {name}")
            table[name] = match[2].removesuffix("put"), int(match[1] or "1")
    return table


def connections(text):
    return dict(re.findall(r"^\.(\w+)\(([^)]*)\)", text, re.M))


def declarations(text):
    return set(re.findall(r"^(?:input|output|wire) [^\n;]+?(?=[,;]?$)", text, re.M))


def audit(stage, imported):
    if load_stage(stage)["target"] not in ("profile", "buffers"):
        raise ValueError("A profile or buffers build is required")
    inputs = stage / "inputs"
    source = inputs / "rtl/psx_mister.vhd"
    native = {k: (direction, bits) for k, (direction, _, bits) in ports(source.read_text()).items()}
    reference = parse_rtlil((imported / "psx.il").read_text())
    if native != reference:
        raise ValueError(f"Port shapes differ: {list(native.items() ^ reference.items())[:10]}")
    binding = json.loads((inputs / "ports.json").read_text())
    if binding != connections((imported / "profile.v").read_text()) or binding.keys() != native.keys():
        raise ValueError("Different option selection")
    outer = (inputs / "with_buffers.v").read_text()
    old = (imported / "with_buffers.v").read_text()
    if (connections(outer) != connections(old) or declarations(outer) != declarations(old)
            or len(declarations(outer)) != 112 or len(connections(outer)) != 108):
        raise ValueError("Different buffer boundary")
    totals = Counter()
    for key, value in binding.items():
        direction, width = native[key]
        if key == value:
            totals[direction] += 1
        elif not value and direction == "out":
            totals["open"] += 1
        elif direction == "in" and value == f"{width}'d0":
            totals["zero"] += 1
        elif direction == "in" and value == "1'd1":
            totals["one"] += 1
        else:
            raise ValueError(f"Unexpected binding {key} {value}")
    return dict(revision=REV, ports=len(native), profile=dict(totals),
                array_bits=sum(width for _, width in native.values()),
                buffer_connections=len(connections(outer)), buffer_declarations=len(declarations(outer)),
                upstream_import={name: digest(imported / name) for name in ("psx.il", "profile.v", "with_buffers.v")},
                vivado_inputs={name: digest(inputs / name) for name in
                               ("rtl/psx_mister.vhd", "ports.json", "profile.vhd", "with_buffers.v")})


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("stage", type=Path)
    p.add_argument("imported", type=Path, help="work/ directory from build_xc7.sh ... import")
    p.add_argument("output", type=Path)
    args = p.parse_args()
    result = audit(args.stage, args.imported)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(result["ports"], result["profile"])
