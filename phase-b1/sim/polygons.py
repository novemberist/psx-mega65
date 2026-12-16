#!/usr/bin/env python3
"""Exercise the retimed polygon path in the actual GPU, with and without timing emulation."""
import argparse
from hashlib import sha256
from itertools import permutations
import json
from pathlib import Path
import re
import subprocess

from transactions import HERE, ROOT, DEFAULT, REV, build, digest, once, verify
from prepare import adapt
from specialize import fixed_gpu, signed_clip

MODES = ("reference", "native")


def commands():
    def xy(x, y):
        return ((y & 0x7ff) << 16) | (x & 0x7ff)

    vertices = [xy(3, 5), xy(19, 8), xy(5, 16)]
    triangles = [(0x200000ff, *v) for v in permutations(vertices)]
    return [*triangles,
            (0x2800ff00, xy(21, 10), xy(33, 13), xy(21, 21), xy(36, 20)),
            (0x300000ff, xy(12, 9), 0x00ff00, xy(17, 14), 0xff0000, xy(0, 20)),
            (0x200000ff, xy(0, 9), xy(6, 12), xy(1, 19)),
            (0x2000ff00, xy(2, 5), xy(21, 5), xy(8, 24)),
            (0x200000ff, xy(2, 2), xy(14, 14), xy(16, 16)),
            (0x200000ff, xy(-1024, 4), xy(1023, 5), xy(9, 6)),
            (0x200000ff, xy(-4, 9), xy(6, 12), xy(0, 19))]


def prepare_sources(psx, work):
    # Use the same specialization and library rewrites as Vivado. Keep the
    # upstream tree read-only, including during GHDL-specific trace adjustments.
    src = work / "staged/rtl"
    src.mkdir(parents=True)
    for path in (psx / "rtl").glob("*.vhd"):
        changes = dict(library_bindings={}, unused_imports_removed={})
        if path.name.startswith("gpu"):
            data = fixed_gpu(path.name, path.read_text(), changes)
            (src / path.name).write_text(adapt(path.name, data, changes))
        else:
            (src / path.name).symlink_to(path)
    return src.parent


def harness(folder):
    path = folder / "gpu_probe.vhd"
    text = path.read_text()
    text = once(text, "assert workload < 10", "assert workload>=20 and workload<=23")
    text = once(text, "  signal video_enable", "  signal emulate : std_logic;\n  signal video_enable")
    text = once(text, "  clk1x <= not clk1x", "  emulate <= '1' when workload mod 2=1 else '0';\n  clk1x <= not clk1x")
    text = once(text, "REPRODUCIBLEGPUTIMING => '0'", "REPRODUCIBLEGPUTIMING => emulate")
    trials = []
    for index, words in enumerate(commands()):
        if index == len(commands())-1:
            trials.append("    if workload<22 then std.env.finish; end if;")
        trials.append("    t0 := cycles;")
        trials.extend(f'    send_word(0,x"{value:08X}");' for value in words)
        trials.extend([
            "    wait for 2 us;",
            "    for k in 1 to 25 loop",
            "      wait until rising_edge(clk1x) and idle='1' and busy='0';",
            "    end loop;",
            f'    report "TRI,{index}," & integer\'image(cycles-t0) & "," & integer\'image(write_words);',
        ])
    trials.append("    std.env.finish;")
    text = once(text, "    if sdr_mhz > 0 then", "\n".join(trials) + "\n    if sdr_mhz > 0 then")
    path.write_text(text)
    flags = ["--std=08", "-frelaxed", "-Pmem", "-Ppsx"]
    subprocess.run(["ghdl", "-a", *flags, path.name], cwd=folder, check=True)
    subprocess.run(["ghdl", "-e", *flags, "gpu_probe"], cwd=folder, check=True)


def typed_reference(folder):
    # Repeat with just the integer conversion, leaving the old timing expression in place.
    path = folder / "gpu_poly.vhd"
    path.write_text(signed_clip((folder.parent / "original.vhd").read_text()))
    flags = ["--std=08", "-frelaxed", "-Pmem", "-Ppsx"]
    subprocess.run(["ghdl", "-a", *flags, "--work=psx", "--workdir=psx",
                    "gpu_poly.vhd", "gpu.vhd"], cwd=folder, check=True)
    subprocess.run(["ghdl", "-a", *flags, "gpu_probe.vhd"], cwd=folder, check=True)
    subprocess.run(["ghdl", "-e", *flags, "gpu_probe"], cwd=folder, check=True)


def check(work, collect):
    results = []
    for setting in (20, 21, 22, 23):
        if setting == 22 and not collect:
            typed_reference(work / "reference")
        traces = {}
        for mode in MODES:
            folder = work / mode
            path = folder / f"case-{setting}.log"
            if not collect:
                with path.open("w") as stream:
                    subprocess.run(["./gpu_probe", f"-gworkload={setting}", "--ieee-asserts=disable",
                                    "--assert-level=error", "--stop-time=2ms"], cwd=folder, check=True,
                                   stdout=stream, stderr=subprocess.STDOUT)
            data = path.read_text()
            if "simulation finished" not in data:
                raise ValueError(f"Unfinished run {path}")
            traces[mode] = re.findall(r"note\): ((?:TRI|B1),.+)", data)
        a, b = [traces[key] for key in MODES]
        if a != b:
            first = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            raise ValueError(f"{setting} at {first}: {a[first:first+1]} vs {b[first:first+1]}")
        draws = [list(map(int, row.split(",")[1:])) for row in a if row.startswith("TRI,")]
        if len(draws) != len(commands())-int(setting<22) or draws[-1][2] < 100:
            raise ValueError(f"Incomplete polygon results: {draws}")
        if setting>=22 and draws[-1][2] <= draws[-2][2]:
            raise ValueError("Partially visible triangle did not draw")
        writes = [row for row in a if row.startswith("B1,W,")]
        if any("X" in row or "U" in row for row in writes):
            raise ValueError("Undefined pixel value")
        print("Matched", setting, len(draws), "polygons,", len(writes), "writes", flush=True)
        results.append(dict(timed=bool(setting%2), signed_reference=setting>=22,
                            cycles=[s[1] for s in draws], writes=len(writes),
                            trace_sha256=sha256("\n".join(a).encode()).hexdigest()))
    if results[0]["cycles"] == results[1]["cycles"]:
        raise ValueError("Optional timing logic was not exercised")
    return results


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("--source", type=Path, default=DEFAULT)
    p.add_argument("--collect", action="store_true")
    args = p.parse_args()
    work = args.work.resolve()
    psx = args.source.resolve()
    verify(psx)
    if not args.collect:
        work.mkdir(parents=True, exist_ok=False)
        (work / "original.vhd").write_bytes((psx / "rtl/gpu_poly.vhd").read_bytes())
        staged = prepare_sources(psx, work)
        for mode in MODES:
            build(psx if mode == "reference" else staged, work, mode)
            harness(work / mode)
    files = [HERE / "rtl/memories.vhd", HERE / "rtl/fifos.vhd", Path(__file__).resolve(),
             HERE / "specialize.py", HERE / "sim/transactions.py"]
    meta = dict(revision=REV, sources={str(path.relative_to(ROOT)): digest(path) for path in files},
                cases=check(work, args.collect))
    (work / "polygons.json").write_text(json.dumps(meta, indent=2) + "\n")
