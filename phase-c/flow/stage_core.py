#!/usr/bin/env python3
"""Stage full psx_mister core from pinned PSX_MiSTer checkout with Phase B1 Vivado/7-series adaptations."""
from __future__ import annotations

from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "phase-b1"))

from line_bridge import bridge as line_bridge, check_consumer  # noqa: E402
from port_guard import protect as port_protect  # noqa: E402
from prepare import REV, adapt, verify  # noqa: E402
from settings_bridge import bridge as settings_bridge  # noqa: E402
from specialize import fixed_gpu  # noqa: E402

SOURCE = ROOT / "build" / "phase-b1" / "psx"
OUT = ROOT / "build" / "phase-c" / "core-stage"


def digest(path: Path) -> str:
    return sha256(path.read_bytes()).hexdigest()


def savestate_cdc(data: str, changes: dict) -> str:
    """Register savestate pause on clk1x and capture reset-only ss_in on clkvid."""
    decl_target = '   attribute DONT_TOUCH of b1_line_capture : signal is "TRUE";\n'
    decl_insert = (
        decl_target
        + "   signal c_savestate_pause_1x : std_logic := '0';\n"
        + "   signal c_ss_in_cap          : tvideoout_ss := ('0', (others => '0'), (others => '0'), (others => '0'), '0', '0', '0', '0');\n"
        + '   attribute DONT_TOUCH of c_savestate_pause_1x : signal is "TRUE";\n'
        + '   attribute DONT_TOUCH of c_ss_in_cap          : signal is "TRUE";\n'
    )
    if data.count(decl_target) != 1:
        raise ValueError("Expected unique b1_line_capture DONT_TOUCH declaration")
    data = data.replace(decl_target, decl_insert, 1)

    clk1x_target = "      if rising_edge(clk1x) then\n         b1_cfg_tag <= not b1_cfg_tag;\n      end if;"
    clk1x_insert = "      if rising_edge(clk1x) then\n         b1_cfg_tag <= not b1_cfg_tag;\n         c_savestate_pause_1x <= savestate_pause_1x;\n      end if;"
    if data.count(clk1x_target) != 1:
        raise ValueError("Expected unique clk1x b1_cfg_tag process")
    data = data.replace(clk1x_target, clk1x_insert, 1)

    pause_target = "         savestate_pause_s2   <= savestate_pause_1x;"
    pause_insert = "         savestate_pause_s2   <= c_savestate_pause_1x;"
    if data.count(pause_target) != 1:
        raise ValueError("Expected unique savestate_pause_s2 assignment")
    data = data.replace(pause_target, pause_insert, 1)

    cap_target = "         system_paused        <= system_paused_s1;   \n   \n      end if;"
    cap_insert = (
        "         system_paused        <= system_paused_s1;   \n"
        "         if (reset = '1') then\n"
        "            c_ss_in_cap <= videoout_ss_in;\n"
        "         end if;\n"
        "   \n      end if;"
    )
    if data.count(cap_target) != 1:
        raise ValueError("Expected unique system_paused clkvid process tail")
    data = data.replace(cap_target, cap_insert, 1)

    if data.count("videoout_ss_in.") != 9:
        raise ValueError(f"Expected 9 videoout_ss_in field reads, found {data.count('videoout_ss_in.')}")
    data = data.replace("videoout_ss_in.", "c_ss_in_cap.")
    changes["savestate_video_cdc"] = "Registered savestate_pause on clk1x; CE-captured videoout_ss_in on clkvid"
    return data


def main() -> None:
    verify(SOURCE)
    if OUT.exists():
        shutil.rmtree(OUT)
    staged = OUT / "inputs"
    rtl_dir = staged / "rtl"
    rtl_dir.mkdir(parents=True, exist_ok=True)

    qip = (SOURCE / "rtl" / "psx.qip").read_text()
    names = re.findall(r" (\w+\.vhd) \]", qip)
    if len(names) != 54 or names[:2] != ["dpram.vhd", "RamMLAB.vhd"]:
        raise ValueError(f"Unexpected psx.qip layout: {names[:5]}")

    changes: dict = {"library_bindings": {}, "unused_imports_removed": {}}
    raw: dict[str, str] = {}
    paths: list[str] = []

    gpu_files = set(names[2 : names.index("gpu.vhd") + 1])

    # Include SyncFifoFallThroughMLAB.vhd before spu_ram / savestates
    core_names = ["SyncFifoFallThroughMLAB.vhd"] + [n for n in names[2:] if n != "SyncFifoFallThroughMLAB.vhd"]

    for name in core_names:
        src = SOURCE / "rtl" / name
        raw["rtl/" + name] = digest(src)
        data = src.read_text()
        if name in gpu_files:
            data = fixed_gpu(name, data, changes)
            if name == "gpu_videoout.vhd":
                check_consumer(data)
            if name == "gpu_videoout_async.vhd":
                data = line_bridge(data)
                changes["line_request"] = "One synchronized toggle, 20-bit registered payload"
                data = settings_bridge(data)
                changes["gp1_settings"] = "Alternating banks, synchronized selector, free-running clocks"
                data = savestate_cdc(data, changes)
        data = adapt(name, data, changes)
        if name == "psx_top.vhd":
            target_export = "   gexport : if is_simu = '1' generate"
            if target_export not in data:
                raise ValueError("Expected gexport generate block in psx_top.vhd")
            data = data.replace(target_export, "   gexport : if false generate", 1)
            changes["export_file_io"] = "Disabled export.vhd host file dumper when is_simu=1"
        if name in gpu_files:
            data = port_protect(name, data, changes)
        (rtl_dir / name).write_text(data)
        if name != "SyncFifoFallThroughMLAB.vhd":
            paths.append(f"rtl/{name}")

    (staged / "psx.lst").write_text("".join(p + "\n" for p in paths))

    for name in ["rtl/memories.vhd", "rtl/fifos.vhd", "rtl/clocks.sv"]:
        shutil.copyfile(ROOT / "phase-b1" / name, staged / name)

    inputs_hash = {
        f.relative_to(staged).as_posix(): digest(f)
        for f in sorted(staged.rglob("*"))
        if f.is_file()
    }
    manifest = {
        "phase": "phase-c1",
        "revision": REV,
        "part": "xc7a200tfbg484-2",
        "changes": changes,
        "sources": raw,
        "inputs": inputs_hash,
    }
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Staged full psx_mister ({len(paths)} VHDL files + mem/clocks) at {OUT}")


if __name__ == "__main__":
    main()
