#!/usr/bin/env python3
"""Stage pinned HDL and build scripts for an isolated, reproducible Vivado run."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import subprocess

from line_bridge import bridge, check_consumer
from port_guard import protect
from profile import generate
from settings_bridge import bridge as transfer_settings
from specialize import fixed_gpu

REV = "94c0dec69e6c062b0790851d1ea0e68974f80726"
PART = "xc7a200tfbg484-2"
HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
DEFAULT = ROOT / "build/phase-b1/psx"
GRAPHICS = ("gpu", "fixture")
TARGETS = (*GRAPHICS, "profile", "buffers", "memory")


def git(path, *args):
    return subprocess.check_output(["git", "-C", path, *args])


def verify(path):
    if git(path, "rev-parse", "HEAD").decode().strip() != REV:
        raise ValueError(f"Expected PSX_MiSTer {REV}")
    if git(path, "status", "--porcelain", "--untracked-files=normal", "--",
           "rtl", "sim/system/src/mem", "LICENSE"):
        raise ValueError("Modified PSX_MiSTer input. Use a clean, separate checkout.")


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def inventory(folder):
    return {f.relative_to(folder).as_posix(): digest(f)
            for f in sorted(folder.rglob("*")) if f.is_file()}


def load_stage(out):
    manifest = json.loads((out / "manifest.json").read_text())
    if (manifest["part"] != PART or manifest["revision"] != REV
            or manifest["target"] not in TARGETS or manifest["standard"] not in ("ntsc", "pal")):
        raise ValueError("Invalid stage settings")
    if inventory(out / "inputs") != manifest["inputs"]:
        raise ValueError("Staged sources have changed")
    return manifest


def adapt(name, data, changes):
    # Use one library for all memories. The upstream instances use named ports.
    data, count = re.subn(r"\bentity\s+work\.(dpram(?:_dif)?)\b", r"entity mem.\1",
                         data, flags=re.I)
    if count:
        changes["library_bindings"][name] = count
        if not re.search(r"^library mem;", data, re.I | re.M):
            data = "library mem;\n" + data
    if name == "spu_ram.vhd":
        data, count = re.subn(r"^(?:LIBRARY altera_mf;|USE altera_mf\.altera_mf_components\.all;)[ \t]*$",
                              "", data, flags=re.I | re.M)
        if count != 2:
            raise ValueError("Unexpected Altera dependency")
        changes["unused_imports_removed"][name] = count
    if name == "gpu_videoout_async.vhd":
        # Preserve the existing two flip-flop stages in both directions.
        # Vivado otherwise replaces many of the chains by SRL16E LUTs.
        sync = re.findall(r"^\s*signal\s+(\w+_s[12])\s*:", data, re.I | re.M)
        if len(sync) != 18:
            raise ValueError(f"Unexpected video synchronizers: {sync}")
        attributes = ""
        for attr, value in (("ASYNC_REG", "TRUE"), ("SHREG_EXTRACT", "NO")):
            attributes += f"   attribute {attr} : string;\n"
            for signal in sync:
                attributes += f'   attribute {attr} of {signal} : signal is "{value}";\n'
        data, count = re.subn(r"^begin\s*$", attributes + "begin\n", data, count=1, flags=re.M)
        if count != 1:
            raise ValueError("Missing video architecture")
        changes["synchronizers"] = sync
    return data


def prepare(source, out, target, standard, baseline=False, legacy_lines=False, legacy_settings=False,
            legacy_reads=False):
    verify(source)
    if target not in GRAPHICS and standard != "ntsc":
        raise ValueError("The PAL switch applies only to the clocked GPU")
    if target not in GRAPHICS and baseline:
        raise ValueError("Baseline is the unoptimized GPU")
    if (legacy_lines or legacy_settings or legacy_reads) and (target not in GRAPHICS or baseline):
        raise ValueError("Legacy crossings apply only to the optimized GPU or fixture")
    out.mkdir(parents=True, exist_ok=False)
    staged = out / "inputs"
    staged.mkdir()
    upstream = staged / "rtl"
    upstream.mkdir()
    changes = {"library_bindings": {}, "unused_imports_removed": {}}
    raw = {}
    paths = []

    def read(name):
        src = source / "rtl" / name
        raw["rtl/" + name] = digest(src)
        return src.read_text()

    def copy(name):
        dest = staged / name
        dest.parent.mkdir(exist_ok=True, parents=True)
        if baseline and name == "rtl/clocks.sv":
            # Reproduce the original reset fan-in as a negative control.
            shutil.copyfile(HERE / "sim/baseline_clocks.sv", dest)
        else:
            shutil.copyfile(HERE / name, dest)

    names = re.findall(r" (\w+\.vhd) \]", read("psx.qip"))
    if len(names) != 54 or names[:2] != ["dpram.vhd", "RamMLAB.vhd"]:
        raise ValueError("Unexpected QIP")
    if target == "memory":
        names = []
    elif target in GRAPHICS:
        names = [name for name in names[2:names.index("gpu.vhd") + 1]
                 if name not in ("cheats.vhd", "export.vhd")]
    else:
        names = names[2:]
    for name in names:
        data = read(name)
        if target in GRAPHICS and not baseline:
            data = fixed_gpu(name, data, changes)
            if not legacy_lines and name == "gpu_videoout.vhd":
                check_consumer(data)
            if not legacy_lines and name == "gpu_videoout_async.vhd":
                data = bridge(data)
                changes["line_request"] = "One synchronized toggle, 20-bit registered payload"
            if not legacy_settings and name == "gpu_videoout_async.vhd":
                data = transfer_settings(data)
                changes["gp1_settings"] = "Alternating banks, synchronized selector, free-running clocks"
        data = adapt(name, data, changes)
        if target in GRAPHICS and not (baseline or legacy_reads):
            data = protect(name, data, changes)
        (upstream / name).write_text(data)
        paths.append(f"rtl/{name}")
    (staged / "psx.lst").write_text("".join(path + "\n" for path in paths))
    if target in ("profile", "buffers", "memory"):
        name = "SyncFifoFallThroughMLAB.vhd"
        (upstream / name).write_text(read(name))
    if target in ("profile", "buffers"):
        options = generate((upstream / "psx_mister.vhd").read_text(), staged)
        (staged / "ports.json").write_text(json.dumps(options, indent=2) + "\n")
    for name in ["rtl/memories.vhd", "rtl/fifos.vhd", "flow/build.tcl", "flow/metrics.tcl"]:
        copy(name)
    if target in GRAPHICS:
        if "interlaced480pHack => '0'" not in (HERE / "rtl/graphics.vhd").read_text():
            raise ValueError("The B1 GPU requires the optional secondary framebuffer to be off")
        for name in ["rtl/clocks.sv", "rtl/graphics.vhd", "flow/gpu.xdc", "flow/crossings.tcl"]:
            copy(name)
    if target == "fixture":
        copy("rtl/timing_fixture.sv")
    if target == "memory":
        for name in ["sim/storage.sv", "sim/storage_tb.sv"]:
            copy(name)
    manifest = dict(revision=REV, part=PART, target=target, standard=standard, sources=raw,
                    changes=changes, inputs=inventory(staged),
                    baseline=baseline, tools={str(p.relative_to(ROOT)): digest(p) for p in
                           (HERE / "prepare.py", HERE / "profile.py", HERE / "vivado.sh",
                            HERE / "specialize.py", HERE / "line_bridge.py", HERE / "settings_bridge.py",
                            HERE / "port_guard.py", HERE / "flow/environment.sh",
                            ROOT / "experiments/make_profile.py")})
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    load_stage(out)
    print(f"Prepared {target} {standard} at {out}")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source", type=Path, default=DEFAULT)
    group = p.add_mutually_exclusive_group(required=True)
    group.add_argument("--revision", action="store_true")
    group.add_argument("--verify", action="store_true")
    group.add_argument("--check", type=Path, metavar="STAGE")
    group.add_argument("--out", type=Path)
    p.add_argument("--target", choices=TARGETS, default="gpu")
    p.add_argument("--standard", choices=("ntsc", "pal"), default="ntsc")
    p.add_argument("--baseline", action="store_true",
                   help="Reproduce the initial reset logic, polygon timing and optional framebuffer")
    p.add_argument("--legacy-lines", action="store_true",
                   help="Keep the original multi-bit line sampler for the arrival-skew control")
    p.add_argument("--legacy-settings", action="store_true",
                   help="Keep the original GP1 multi-bit sampler for comparison")
    p.add_argument("--legacy-reads", action="store_true",
                   help="Reproduce speculative reads of a line or texture word being filled")
    args = p.parse_args()
    if args.revision:
        print(REV)
    elif args.verify:
        verify(args.source)
        print(f"Verified PSX_MiSTer {REV}")
    elif args.check:
        stage = load_stage(args.check)
        print(stage["target"], stage["standard"])
    else:
        prepare(args.source, args.out, args.target, args.standard, args.baseline, args.legacy_lines,
                args.legacy_settings, args.legacy_reads)
