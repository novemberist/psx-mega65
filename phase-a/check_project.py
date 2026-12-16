#!/usr/bin/env python3
"""Verify a staged demo/probe before building or measuring on an R6."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from prepare import BUILD, EXPECTED, M2M, PART, QNICE, ROMS, TOP, VHD, XDC, digest, verify_rom


def check_stage(root):
    data = json.loads((root / "manifest.json").read_text())
    if (data["m2m"], data["qnice"], data["part"]) != (M2M, QNICE, PART):
        raise ValueError("Wrong pinned M2M, QNICE or target")
    if data["top"] != TOP or data["board_revision"] != "R6":
        raise ValueError("Wrong R6 top or board configuration")
    if data["target"] not in ("demo", "probe"):
        raise ValueError("Unknown target")
    if digest(root / "build.tcl") != data["build_tcl_sha256"]:
        raise ValueError("Staged build script was modified")
    tree = root / "m2m"
    if digest(tree / XDC) != EXPECTED[XDC]:
        raise ValueError("R6 pin constraints differ from the pinned board revision")
    if digest(tree / VHD) != data["project_top_sha256"]:
        raise ValueError("Top changed after staging")
    if data["target"] == "demo" and digest(tree / VHD) != EXPECTED[VHD]:
        raise ValueError("Modified reference top")
    for rel, spec in ROMS.items():
        verify_rom(tree / rel, *spec)
    if data["target"] == "probe":
        for name, sha in data["probe_files"].items():
            if digest(root / "probe" / name) != sha:
                raise ValueError(f"Stale staged probe: {name}")
        sources = {p.name for p in (root / "probe").glob("*.sv")}
        if sources != {n for n in data["probe_files"] if n.endswith(".sv")}:
            raise ValueError("Unexpected extra SystemVerilog file")
        if "load11" in data:
            from paired import verify
            verify(data)
    return data


def check_ports(tree, work):
    """Compile real entity declarations without simulating XPM/UNISIM architectures."""
    def analyze(filename):
        subprocess.run(["ghdl", "-a", "--std=08", "-frelaxed", str(filename)], check=True, cwd=work)

    for rel in ("M2M/QNICE/vhdl/tools.vhd", "M2M/vhdl/av_pipeline/video_modes_pkg.vhd",
                "M2M/vhdl/controllers/HDMI/types_pkg.vhd", "CORE/vhdl/globals.vhd"):
        analyze(tree / rel)
    for rel in ("M2M/vhdl/framework.vhd", "M2M/vhdl/controllers/M65/audio.vhd", "CORE/vhdl/mega65.vhd"):
        source = (tree / rel).read_text()
        match = re.search(r"^end entity .*?;", source, re.I | re.M)
        if not match:
            raise ValueError(f"Missing entity: {rel}")
        declaration = re.sub(r"^(?:library|use) (?:unisim|xpm).*?$", "", source[:match.end()], flags=re.I | re.M)
        interface = work / Path(rel).name
        interface.write_text(declaration)
        analyze(interface)
    analyze(tree / VHD)


def synthesize(root, work):
    """Map only the added diagnostic circuit. Do not count M2M resources here."""
    probe = root / "probe"
    log = work / "synth.log"
    stats = work / "stats.json"
    script = (f"read_verilog -sv *.sv; synth_xilinx -family xc7 -top u44_r6 -noiopad; "
              f"check -assert; tee -o {stats} stat -json -tech xilinx")
    subprocess.run(["yosys", "-ql", log, "-p", script], cwd=probe, check=True)
    data = json.loads(stats.read_text())
    design = data["design"]
    counts = design["num_cells_by_type"]
    if counts["IOBUF"] != 16 or counts["ODDR"] != 1 or counts["MMCME2_BASE"] != 1:
        raise ValueError("Missing I/O or clock primitives")
    return dict(tool=data["creator"], scope="u44_r6 only, no M2M, no place and route",
                target="xc7", estimated_num_lc=design["estimated_num_lc"],
                counts={name: val for name, val in sorted(counts.items()) if not name.startswith("$")},
                manifest_sha256=hashlib.sha256((root / "manifest.json").read_bytes()).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--synth", type=Path, help="Write diagnostic-only XC7 estimate to JSON")
    args = parser.parse_args()
    root = args.stage.resolve()
    os.environ["PATH"] = str(BUILD / "oss-cad-suite/bin") + os.pathsep + os.environ["PATH"]
    data = check_stage(root)
    with tempfile.TemporaryDirectory(dir=BUILD) as temp:
        work = Path(temp)
        check_ports(root / "m2m", work)
        print(f"{root.name}: GHDL top and entity interfaces OK")
        if data["target"] == "probe":
            files = sorted((root / "probe").glob("u44_*.sv"))
            files = [p for p in files if p.name != "u44_r6.sv"]
            for top in ("u44_probe", "u44_serial"):
                subprocess.run(["verilator", "-Wall", "--lint-only", "--top-module", top,
                                f"-GMHZ={data['clock']['mhz']}", "-I" + str(root / "probe"),
                                *files], cwd=work, check=True, stdout=subprocess.DEVNULL)
            if args.synth:
                result = synthesize(root, work)
                args.synth.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
                print(f"{root.name}: {result['estimated_num_lc']} estimated logic cells")


if __name__ == "__main__":
    main()
