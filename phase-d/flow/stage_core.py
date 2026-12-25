#!/usr/bin/env python3
"""Stage full psx_mister core for Phase D with Phase B1/C adaptations plus retryable memcard save."""
from __future__ import annotations

from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "phase-b1"))
sys.path.insert(0, str(ROOT / "phase-c" / "flow"))

from line_bridge import bridge as line_bridge, check_consumer  # noqa: E402
from port_guard import protect as port_protect  # noqa: E402
from prepare import REV, adapt, verify  # noqa: E402
from settings_bridge import bridge as settings_bridge  # noqa: E402
from specialize import fixed_gpu  # noqa: E402
from stage_core import savestate_cdc  # noqa: E402

SOURCE = ROOT / "build" / "phase-b1" / "psx"
OUT = ROOT / "build" / "phase-d" / "core-stage"


def digest(path: Path) -> str:
    return sha256(path.read_bytes()).hexdigest()


def memcard_retry_fix(data: str, changes: dict) -> str:
    """Make host save retries explicit and never carry a latched request across a core reset."""
    target = "                  elsif (saveLatched = '1') then\n                     if (anyChangeBuf = '1') then"
    repl = "                  elsif (saveLatched = '1') then\n                     if (mounted = '1') then"
    if data.count(target) != 1:
        raise ValueError("Expected unique saveLatched/anyChangeBuf block in memcard.vhd")
    changes["memcard_retry_save"] = (
        "Gate memcard.vhd saveLatched on mounted='1' so d3_memcard_store dirty_latched owns aborted retries"
    )
    data = data.replace(target, repl, 1)

    rst_target = (
        "         if (reset = '1') then\n"
        "         \n"
        "            state          <= IDLE;\n"
    )
    if data.count(rst_target) != 1:
        raise ValueError("Expected unique reset block in memcard.vhd")
    changes["memcard_reset_latches"] = (
        "Clear loadLatched/saveLatched/mem_request under reset='1' in memcard.vhd so a request seen during "
        "reset never starts an unacknowledged save that freezes the core afterwards"
    )
    return data.replace(
        rst_target,
        rst_target
        + "            loadLatched    <= '0';\n"
        + "            saveLatched    <= '0';\n"
        + "            mem_request    <= '0';\n",
        1,
    )


def memorymux_reset_fix(data: str, changes: dict) -> str:
    """Clear readram/writeram in memorymux.vhd reset so SDRAM/core reset never wedges wait state."""
    target = (
        "         if (reset = '1') then\n\n"
        "            state            <= IDLE;\n"
    )
    repl = (
        "         if (reset = '1') then\n\n"
        "            readram          <= '0';\n"
        "            writeram         <= '0';\n"
        "            state            <= IDLE;\n"
    )
    if data.count(target) != 1:
        raise ValueError("Expected unique reset block in memorymux.vhd")
    changes["memorymux_reset_ram"] = (
        "Clear readram and writeram under reset='1' in memorymux.vhd for symmetric SDRAM lock-loss recovery"
    )
    return data.replace(target, repl, 1)


def cd_top_abort_fix(data: str, changes: dict) -> str:
    """Allow SFETCH_HPSACK in cd_top.vhd to abort cleanly when hasCD drops to '0' (H03)."""
    target = (
        "               when SFETCH_HPSACK => \n"
        "                  if (cd_hps_ack = '1') then\n"
    )
    repl = (
        "               when SFETCH_HPSACK => \n"
        "                  if (hasCD = '0') then\n"
        "                     cd_hps_req       <= '0';\n"
        "                     sectorFetchState <= SFETCH_IDLE;\n"
        "                  elsif (cd_hps_ack = '1') then\n"
    )
    if data.count(target) != 1:
        raise ValueError("Expected unique SFETCH_HPSACK block in cd_top.vhd")
    changes["cd_top_abort_hascd0"] = (
        "Abort pending SFETCH_HPSACK cleanly in cd_top.vhd when hasCD='0'"
    )
    return data.replace(target, repl, 1)


def cd_top_track_index01(data: str, changes: dict) -> str:
    """Play <track> must start at the track's own INDEX 01, not at a fixed start + 150 frames.

    TOC word 3 of a track row carries the absolute INDEX 01 LBA (0 = unknown). It lives in its own RAM, and
    the main table is written with word 2, so the host can add the words in a second pass over the rows.
    """
    edits = (
        ("   signal trackInfo_DataOutB        : std_logic_vector(54 downto 0);\n",
         "   signal trackInfo_DataOutB        : std_logic_vector(54 downto 0);\n"
         "   signal trackIndex_wrenA          : std_logic := '0';\n"
         "   signal trackIndex_DataA          : std_logic_vector(18 downto 0) := (others => '0');\n"
         "   signal trackIndex_DataOutA       : std_logic_vector(18 downto 0);\n"),
        ("                              playLBA   <= to_integer(unsigned(trackInfo_DataOutA(18 downto 0))) + PREGAPSIZE;\n"
         "                              playTrack <= '1';\n",
         "                              if (unsigned(trackIndex_DataOutA) /= 0) then\n"
         "                                 playLBA <= to_integer(unsigned(trackIndex_DataOutA));\n"
         "                              else\n"
         "                                 playLBA <= to_integer(unsigned(trackInfo_DataOutA(18 downto 0))) + PREGAPSIZE;\n"
         "                              end if;\n"
         "                              playTrack <= '1';\n"),
        ("                  trackInfo_DataA(54)           <= trackinfo_data(16);          -- isAudio\n",
         "                  trackInfo_DataA(54)           <= trackinfo_data(16);          -- isAudio\n"
         "                  trackInfo_addrA               <= trackinfo_addr(8 downto 2);\n"
         "                  trackInfo_wrenA               <= '1';\n"),
        ("                  trackInfo_addrA <= trackinfo_addr(8 downto 2);\n"
         "                  trackInfo_wrenA <= '1';\n",
         "                  trackIndex_DataA <= trackinfo_data(18 downto 0);\n"
         "                  if (unsigned(trackinfo_addr(8 downto 2)) = 0) then -- row 0: region and LibCrypt key\n"
         "                     trackIndex_DataA <= (others => '0');\n"
         "                  end if;\n"
         "                  trackIndex_wrenA <= '1';\n"
         "                  trackInfo_addrA  <= trackinfo_addr(8 downto 2);\n"),
        ("   iramTrackInfos: entity mem.dpram\n",
         "   iramTrackIndex: entity mem.dpram\n"
         "   generic map \n"
         "   ( \n"
         "      addr_width => 7, \n"
         "      data_width => 19\n"
         "   )\n"
         "   port map\n"
         "   (\n"
         "      clock_a     => clk1x,\n"
         "      address_a   => trackInfo_addrA,\n"
         "      data_a      => trackIndex_DataA,\n"
         "      wren_a      => trackIndex_wrenA,\n"
         "      q_a         => trackIndex_DataOutA,\n"
         "      \n"
         "      clock_b     => clk1x,\n"
         "      address_b   => trackInfo_addrB,\n"
         "      data_b      => (18 downto 0 => '0'),\n"
         "      wren_b      => '0',\n"
         "      q_b         => open\n"
         "   );\n"
         "\n"
         "   iramTrackInfos: entity mem.dpram\n"),
    )
    for old, new in edits:
        if data.count(old) != 1:
            raise ValueError(f"cd_top INDEX 01 patch: expected 1 match for {old!r}, found {data.count(old)}")
        data = data.replace(old, new, 1)
    pulse = "trackInfo_wrenA <= '0';"
    if data.count(pulse) != 1:
        raise ValueError(f"cd_top INDEX 01 patch: expected 1 default for trackInfo_wrenA, found {data.count(pulse)}")
    data = data.replace(pulse, pulse + " trackIndex_wrenA <= '0';", 1)
    changes["cd_top_track_index01"] = (
        "Start Play <track> at INDEX 01 from TOC word 3; fall back to start + 150 when the word is zero"
    )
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
        if name == "memcard.vhd":
            data = memcard_retry_fix(data, changes)
        if name == "cd_top.vhd":
            data = cd_top_abort_fix(data, changes)
            data = cd_top_track_index01(data, changes)
        if name == "memorymux.vhd":
            data = memorymux_reset_fix(data, changes)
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
        "phase": "phase-d",
        "revision": REV,
        "part": "xc7a200tfbg484-2",
        "changes": changes,
        "sources": raw,
        "inputs": inputs_hash,
    }
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Staged Phase D full psx_mister ({len(paths)} VHDL files + mem/clocks) at {OUT}")


if __name__ == "__main__":
    main()
