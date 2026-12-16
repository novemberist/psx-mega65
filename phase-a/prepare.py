#!/usr/bin/env python3
"""Stage an exact R6 reference project or a disposable probe overlay for Vivado."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
BUILD = HERE.parent / "build" / "phase-a"
M2M = "7096eea23c72f0538783e0c6087b0ca4a0f607bd"
QNICE = "2eb27dd58967dd95ffdce15304eb5b7143f14d4d"
PART = "xc7a200tfbg484-2"
TOP = "mega65_r6"
XPR = "CORE/CORE-R6.xpr"
XDC = "M2M/MEGA65-R6.xdc"
VHD = "M2M/vhdl/top_mega65-r6.vhd"
EXPECTED = {
    XPR: "4b462bf8cea371db5f5764fabb37b8d105d2270c6499dcc053b4c8d26de84084",
    XDC: "89a6dbac7688c9630de1394fb6adf4052514a101e55ce2957566d73cb3b416e1",
    VHD: "6e5ab9f5c213e3a6f717ba1b9336858739a96bde0124ca3410dd4de383d8aba4",
}
ROMS = {
    "M2M/QNICE/monitor/monitor.rom": (6866, "b5d095fe98ed303fea6bd48e919172707363c3e8510ddc08943dd9687b2c4d39"),
    "CORE/m2m-rom/m2m-rom.rom": (22911, "27c8f2d7d68392b80bb4cf7265212590f58482eec9466057065ac0d2a01a8f47"),
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(cwd, *args, env=None):
    return subprocess.run(args, cwd=cwd, env=env, check=True,
                          stdout=subprocess.PIPE, text=True).stdout.strip()


def reference(path):
    """Use only the two immutable git trees, ignoring local changes and generated files."""
    if not path.exists():
        path.mkdir(parents=True)
        run(path, "git", "init", "-q")
        run(path, "git", "remote", "add", "origin", "https://github.com/sy2002/MiSTer2MEGA65.git")
        run(path, "git", "fetch", "--depth=1", "origin", M2M)
        run(path, "git", "checkout", "--detach", M2M)
        run(path, "git", "submodule", "update", "--init", "--recursive")
    for root, rev in ((path, M2M), (path / "M2M/QNICE", QNICE)):
        if run(root, "git", "rev-parse", "HEAD") != rev:
            raise ValueError(f"Expected {rev} at {root}")
    if QNICE not in run(path, "git", "ls-tree", M2M, "M2M/QNICE"):
        raise ValueError("Unexpected submodule revision")


def extract(source, rev, dest):
    archive = dest.parent / f"{rev}.tar"
    run(source, "git", "archive", "-o", str(archive), rev)
    run(dest, "tar", "-xf", str(archive))
    archive.unlink()


def verify_project(root):
    for rel, expected in EXPECTED.items():
        if digest(root / rel) != expected:
            raise ValueError(f"Unexpected reference file: {rel}")
    tree = ET.parse(root / XPR)
    if tree.find(".//Option[@Name='Part']").get("Val") != PART:
        raise ValueError("Unexpected FPGA part")
    if tree.find(".//Option[@Name='TopModule']").get("Val") != TOP:
        raise ValueError("Unexpected top module")
    file_counts = {}
    for group in tree.findall("FileSets/FileSet"):
        files = group.findall("File")
        for item in files:
            path = root / item.get("Path").replace("$PPRDIR", "CORE")
            if not path.is_file():
                raise FileNotFoundError(path)
        file_counts[group.get("Name")] = len(files)
    pins = {signal: pin for pin, signal in re.findall(
        r"PACKAGE_PIN\s+(\w+)\s+IOSTANDARD LVCMOS33\} +\[get_ports \{(sdram_[^}]+)\}",
        (root / XDC).read_text())}
    if len(pins) != 39 or len(set(pins.values())) != len(pins):
        raise ValueError(f"Unexpected U44 pin map ({len(pins)} pins)")
    return {"filesets": file_counts, "u44_pins": pins}


def verify_rom(path, size, sha):
    words = path.read_bytes().splitlines()
    if len(words) != size or any(not re.fullmatch(b"[01]{16}", word) for word in words):
        raise ValueError(f"Bad ROM geometry: {path} ({len(words)} words)")
    if digest(path) != sha:
        raise ValueError(f"Bad ROM hash: {path}")
    return {"words": size, "sha256": sha}


def build_roms(root, helpers):
    qnice = root / "M2M/QNICE"
    helpers.mkdir()
    # The upstream assembler otherwise copies its entire output onto a desktop clipboard.
    shim = helpers / "xclip"
    shim.write_text("#!/bin/sh\ncat >/dev/null\n")
    shim.chmod(0o755)
    # Vivado's libstdc++ cannot run Fedora's ccache wrapper. Run the system
    # preprocessor with the system loader inside the original M2M pre-hook.
    compiler = helpers / "cc"
    compiler.write_text('#!/bin/sh\nunset LD_LIBRARY_PATH\nexec "$(command -p -v cc)" "$@"\n')
    compiler.chmod(0o755)
    env = dict(os.environ, PATH=f"{helpers}:{os.environ['PATH']}", LC_ALL="C", QNICE_ASM_NO_ROM="0")
    for name, std in (("qasm", "gnu17"), ("qasm2rom", "c99")):
        run(qnice / "assembler", "cc", f"-std={std}", name + ".c", "-o", name, env=env)
    run(qnice / "monitor", "./compile_and_distribute.sh", env=env)
    run(root / "CORE/m2m-rom", "./make_rom.sh", env=env)
    return {rel: verify_rom(root / rel, *spec) for rel, spec in ROMS.items()}


def stage(destination, source, target, mhz, phase_steps):
    reference(source)
    destination.mkdir(parents=True, exist_ok=False)
    root = destination / "m2m"
    root.mkdir()
    extract(source, M2M, root)
    extract(source / "M2M/QNICE", QNICE, root / "M2M/QNICE")
    info = verify_project(root)
    info.update({
        "target": target, "part": PART, "top": TOP, "m2m": M2M, "qnice": QNICE,
        "reference_hashes": EXPECTED,
        "roms": build_roms(root, destination / "helpers"),
        "board_revision": "R6", "board_test": False,
    })
    if target == "probe":
        from overlay import overlay
        info.update(overlay(root, mhz, phase_steps))
    # A1 predates the probe-only DQ packing checks. Use its recorded wrapper
    # so every stage can be reconstructed from its original manifest.
    script = "demo.tcl" if target=="demo" else "build.tcl"
    shutil.copyfile(HERE / "board" / script, destination / "build.tcl")
    info["build_tcl_sha256"] = digest(destination / "build.tcl")
    info["project_top_sha256"] = digest(root / VHD)
    info["vivado_command"] = f"vivado -mode batch -source build.tcl -tclargs {target}"
    (destination / "manifest.json").write_text(json.dumps(info, indent=2, sort_keys=True) + "\n")
    return info


def main():
    from overlay import CLOCKS, clock_plan

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=("demo", "probe"))
    parser.add_argument("--source", type=Path, default=BUILD / "reference")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--mhz", type=int, choices=tuple(CLOCKS), default=100)
    parser.add_argument("--phase-steps", type=int, default=0,
                        help="Shift U44 clock in 1/8 VCO periods from 180 degrees")
    args = parser.parse_args()
    if args.target == "demo" and (args.mhz != 100 or args.phase_steps):
        parser.error("Clock parameters are probe-only")
    if args.target == "probe":
        try:
            clock_plan(args.mhz, args.phase_steps)
        except ValueError:
            parser.error("Clock phase must stay strictly between 0 and 360 degrees")
    suffix = "demo" if args.target == "demo" else f"probe-{args.mhz}"
    if args.phase_steps:
        suffix += f"-p{args.phase_steps:+d}"
    out = (args.out or BUILD / suffix).resolve()
    if out.exists():
        parser.error(f"Build directory exists: {out}. Choose a new --out path.")
    report = stage(out, args.source.resolve(), args.target, args.mhz, args.phase_steps)
    print(f"{report['part']} · {report['filesets']['sources_1']} original HDL sources")
    print(f"Manifest: {out}/manifest.json")
    print(f"cd {out}\n{report['vivado_command']}")


if __name__ == "__main__":
    main()

