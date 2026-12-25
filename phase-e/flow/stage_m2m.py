#!/usr/bin/env python3
"""Stage clean Phase E M2M R6 tree and Phase D PSX core inputs under build/phase-e/.

Never modifies build/phase-a/demo/m2m/, phase-a/, phase-b1/, phase-b2/, phase-b3/,
phase-c/, phase-d/, or external local fixtures.
"""
from __future__ import annotations

from hashlib import sha256
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "phase-b1"))

def _load_mod(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(mod)
    return mod

from line_bridge import bridge as line_bridge, check_consumer  # noqa: E402
from port_guard import protect as port_protect  # noqa: E402
from prepare import REV, adapt, verify  # noqa: E402
from settings_bridge import bridge as settings_bridge  # noqa: E402
from specialize import fixed_gpu  # noqa: E402

sys.path.insert(0, str(ROOT / "phase-c" / "flow"))
_c_stage = _load_mod("phase_c_stage_core", ROOT / "phase-c" / "flow" / "stage_core.py")
_d_stage = _load_mod("phase_d_stage_core", ROOT / "phase-d" / "flow" / "stage_core.py")
savestate_cdc = _c_stage.savestate_cdc
memcard_retry_fix = _d_stage.memcard_retry_fix
memorymux_reset_fix = _d_stage.memorymux_reset_fix
cd_top_abort_fix = _d_stage.cd_top_abort_fix
cd_top_track_index01 = _d_stage.cd_top_track_index01

M2M_SRC = ROOT / "build" / "phase-a" / "demo" / "m2m"
M2M_DIGEST_FILE = ROOT / "phase-e" / "flow" / "m2m_source.sha256"
PSX_SRC = ROOT / "build" / "phase-b1" / "psx"

STAGE_ROOT = ROOT / "build" / "phase-e"
M2M_STAGE = STAGE_ROOT / "m2m-stage"
PSX_STAGE = STAGE_ROOT / "psx-stage"


def digest(path: Path) -> str:
    return sha256(path.read_bytes()).hexdigest()


def m2m_source_digest(root: Path) -> str:
    """Digest over every M2M file that can influence the build (path and content)."""
    acc = sha256()
    skip = (".runs", ".cache", ".ip_user_files", ".sim", ".hw")
    for p in sorted(root.rglob("*")):
        rel = p.relative_to(root)
        if p.suffix not in {".vhd", ".vhdl", ".v", ".sv", ".asm", ".def", ".xdc", ".xpr", ".sh", ".c", ".h"}:
            continue
        if not p.is_file() or any(part.endswith(skip) for part in rel.parts):
            continue
        acc.update(f"{digest(p)}  {rel.as_posix()}\n".encode())
    return acc.hexdigest()


def replace_once(text: str, old: str, new: str, label: str) -> str:
    cnt = text.count(old)
    if cnt != 1:
        raise ValueError(f"{label}: expected 1 match for {old!r}, found {cnt}")
    return text.replace(old, new, 1)


def stage_psx_core() -> dict:
    verify(PSX_SRC)
    if PSX_STAGE.exists():
        shutil.rmtree(PSX_STAGE)
    staged = PSX_STAGE / "inputs"
    rtl_dir = staged / "rtl"
    rtl_dir.mkdir(parents=True, exist_ok=True)

    qip = (PSX_SRC / "rtl" / "psx.qip").read_text()
    names = re.findall(r" (\w+\.vhd) \]", qip)
    if len(names) != 54 or names[:2] != ["dpram.vhd", "RamMLAB.vhd"]:
        raise ValueError(f"Unexpected psx.qip layout: {names[:5]}")

    changes: dict = {"library_bindings": {}, "unused_imports_removed": {}}
    paths: list[str] = []
    gpu_files = set(names[2 : names.index("gpu.vhd") + 1])
    core_names = ["SyncFifoFallThroughMLAB.vhd"] + [n for n in names[2:] if n != "SyncFifoFallThroughMLAB.vhd"]

    for name in core_names:
        src = PSX_SRC / "rtl" / name
        data = src.read_text()
        if name in gpu_files:
            data = fixed_gpu(name, data, changes)
            if name == "gpu_videoout.vhd":
                check_consumer(data)
            if name == "gpu_videoout_async.vhd":
                data = line_bridge(data)
                data = settings_bridge(data)
                data = savestate_cdc(data, changes)
        data = adapt(name, data, changes)
        if name == "memorymux.vhd":
            data = replace_once(
                data,
                "elsif (mem_addressInstr(28 downto 0) >= 16#1FC00000# and mem_addressInstr(28 downto 0) < 16#1FC80000#) then -- BIOS\n"
                "                           ram_ena         <= '1';\n"
                "                           ram_cache       <= '0';",
                "elsif (mem_addressInstr(28 downto 0) >= 16#1FC00000# and mem_addressInstr(28 downto 0) < 16#1FC80000#) then -- BIOS\n"
                "                           ram_ena         <= '1';\n"
                "                           ram_cache       <= mem_isCache;",
                "memorymux bios icache fill",
            )
            changes["bios_icache_fill"] = "Propagate mem_isCache on KSEG0 BIOS instruction fetches"
            data = memorymux_reset_fix(data, changes)
        if name == "dma.vhd":
            data = replace_once(
                data,
                '   ram_cnt <= "00" when (directionNeg = \'1\' and ram_adr(9 downto 2) = x"01") else\n'
                '              "01" when (directionNeg = \'1\' and ram_adr(9 downto 2) = x"02") else\n'
                '              "10" when (directionNeg = \'1\' and ram_adr(9 downto 2) = x"03") else\n',
                '   ram_cnt <= "00" when (directionNeg = \'1\') else\n',
                "dma descending single word",
            )
            changes["dma_desc_read"] = "Restrict directionNeg=1 DMA reads to 1-word requests so c2_cpu_bridge preserves descending order"
            data = replace_once(
                data,
                "            dmaState       <= OFF;\n"
                "            gpuDrawMeta    <= '0';\n",
                "            dmaState       <= OFF;\n"
                "            ram_ena        <= '0';\n"
                "            gpuDrawMeta    <= '0';\n",
                "dma clear ram_ena under reset",
            )
            changes["dma_reset_ram_ena"] = (
                "Clear ram_ena when the delayed internal reset reaches dma.vhd; e1_psx_m2m_core masks ram_ena "
                "for the 3 clk1x cycles before that"
            )
        if name == "psx_top.vhd":
            data = replace_once(
                data,
                "   gexport : if is_simu = '1' generate",
                "   gexport : if false generate",
                "psx_top export",
            )
        if name == "memcard.vhd":
            data = memcard_retry_fix(data, changes)
        if name == "cd_top.vhd":
            data = cd_top_abort_fix(data, changes)
            data = cd_top_track_index01(data, changes)
            data = replace_once(
                data,
                "            -- reset cached sector on CD switch\n"
                "            if (newCD = '1' and newCD_1 = '0') then\n"
                "               cd_hps_lba <= (others => '1');\n"
                "            end if;",
                "            -- reset cached sector on CD switch or whenever hasCD drops\n"
                "            if ((newCD = '1' and newCD_1 = '0') or hasCD = '0') then\n"
                "               cd_hps_lba <= (others => '1');\n"
                "            end if;",
                "cd_top clear cached lba when hasCD=0",
            )
            changes["cd_top_clear_lba_hascd0"] = (
                "Clear cd_hps_lba whenever hasCD='0' in cd_top.vhd so lid close never relies on a newCD edge"
            )
            data = replace_once(
                data,
                "            newCD <= '0';\n"
                "            if (ce = '1') then\n"
                "               if (newCDCounter > 0) then\n"
                "                  newCDCounter <= newCDCounter - 1;\n"
                "                  newCD        <= '1';\n"
                "               end if;\n"
                "            end if;\n",
                "            newCD <= '0';\n"
                "            if (ce = '1') then\n"
                "               if (hasCD = '1') then\n"
                "                  newCDCounter <= (others => '0');\n"
                "               elsif (newCDCounter > 0) then\n"
                "                  newCDCounter <= newCDCounter - 1;\n"
                "                  newCD        <= '1';\n"
                "               end if;\n"
                "            end if;\n",
                "cd_top rearm newCDCounter on hasCD=1",
            )
            changes["cd_top_rearm_newcd_on_hascd"] = (
                "Clear newCDCounter once hasCD='1' so rapid subsequent disc swaps (<1.98s) always trigger a fresh newCD rising edge"
            )
        if name in gpu_files:
            data = port_protect(name, data, changes)
        (rtl_dir / name).write_text(data)
        if name != "SyncFifoFallThroughMLAB.vhd":
            paths.append(f"rtl/{name}")

    (staged / "psx.lst").write_text("".join(p + "\n" for p in paths))
    for name in ["rtl/memories.vhd", "rtl/fifos.vhd", "rtl/clocks.sv"]:
        shutil.copyfile(ROOT / "phase-b1" / name, staged / name)

    shutil.copyfile(ROOT / "phase-d" / "rtl" / "audio_coeff_112.hex", staged / "audio_coeff_112.hex")
    return {"psx_files": len(paths), "changes": changes}


def patch_framework(path: Path) -> None:
    text = path.read_text()
    text = replace_once(
        text,
        "   main_audio_l_i          : in    signed(15 downto 0);\n"
        "   main_audio_r_i          : in    signed(15 downto 0);\n",
        "   main_audio_l_i          : in    signed(15 downto 0);\n"
        "   main_audio_r_i          : in    signed(15 downto 0);\n"
        "   audio_clk_core_o        : out   std_logic;\n"
        "   audio_rst_core_o        : out   std_logic;\n"
        "   audio_clk_pcm_l_i       : in    signed(15 downto 0) := (others => '0');\n"
        "   audio_clk_pcm_r_i       : in    signed(15 downto 0) := (others => '0');\n"
        "   audio_clk_pcm_en_i      : in    std_logic := '0';\n"
        "   main_osd_open_o         : out   std_logic;\n",
        "framework ports",
    )
    text = replace_once(
        text,
        "signal audio_left             : std_logic_vector(15 downto 0);\n"
        "signal audio_right            : std_logic_vector(15 downto 0);\n",
        "signal audio_left             : std_logic_vector(15 downto 0);\n"
        "signal audio_right            : std_logic_vector(15 downto 0);\n"
        "signal audio_av_l             : std_logic_vector(15 downto 0);\n"
        "signal audio_av_r             : std_logic_vector(15 downto 0);\n"
        "signal main_osm_control_s     : std_logic_vector(255 downto 0);\n"
        "signal amiga_mouse_active     : std_logic;\n"
        "signal amiga_phys_p2          : std_logic;\n",
        "framework signals",
    )
    text = replace_once(
        text,
        "         flip_joys_i          => main_flip_joyports,\n"
        "         joy_1_on             => main_csr_joy1_on,\n",
        "         flip_joys_i          => main_flip_joyports,\n"
        "         fast_joy1_i          => amiga_mouse_active and (not amiga_phys_p2),\n"
        "         fast_joy2_i          => amiga_mouse_active and amiga_phys_p2,\n"
        "         joy_1_on             => main_csr_joy1_on,\n",
        "framework joy debouncer fast ports",
    )
    text = replace_once(
        text,
        "   i_main2audio: entity work.cdc_stable\n",
        "   audio_clk_core_o     <= audio_clk;\n"
        "   audio_rst_core_o     <= audio_rst;\n"
        "   main_osd_open_o      <= not main_csr_keyboard_on;\n"
        "   main_osm_control_m_o <= main_osm_control_s;\n"
        "   amiga_mouse_active   <= (main_osm_control_s(40) or main_osm_control_s(41)) and main_osm_control_s(44);\n"
        "   amiga_phys_p2        <= main_osm_control_s(47) xor main_flip_joyports;\n"
        "   audio_av_l           <= std_logic_vector(audio_clk_pcm_l_i) when audio_clk_pcm_en_i = '1' else audio_left;\n"
        "   audio_av_r           <= std_logic_vector(audio_clk_pcm_r_i) when audio_clk_pcm_en_i = '1' else audio_right;\n\n"
        "   i_main2audio: entity work.cdc_stable\n",
        "framework audio/osd assign",
    )
    text = replace_once(
        text,
        "         dest_out(261 downto 6)     => main_osm_control_m_o,\n",
        "         dest_out(261 downto 6)     => main_osm_control_s,\n",
        "framework i_qnice2main main_osm_control_s",
    )
    text = replace_once(
        text,
        "         audio_left_i            => audio_left,\n"
        "         audio_right_i           => audio_right,\n",
        "         audio_left_i            => audio_av_l,\n"
        "         audio_right_i           => audio_av_r,\n",
        "framework av_pipeline audio",
    )
    path.write_text(text)


def patch_top_r6(path: Path) -> None:
    text = path.read_text()
    text = replace_once(
        text,
        "library work;\nuse work.video_modes_pkg.all;\n",
        "library unisim;\nuse unisim.vcomponents.all;\n\nlibrary work;\nuse work.video_modes_pkg.all;\n",
        "top_r6 unisim",
    )
    text = replace_once(
        text,
        "   signal audio_clk              : std_logic;\n"
        "   signal audio_reset            : std_logic;\n"
        "   signal audio_left             : signed(15 downto 0);\n"
        "   signal audio_right            : signed(15 downto 0);\n",
        "   signal clk100_buf             : std_logic;\n"
        "   signal audio_clk              : std_logic;\n"
        "   signal audio_reset            : std_logic;\n"
        "   signal audio_left             : signed(15 downto 0);\n"
        "   signal audio_right            : signed(15 downto 0);\n"
        "   signal core_audio_clk         : std_logic;\n"
        "   signal core_audio_rst         : std_logic;\n"
        "   signal audio_pcm_l            : signed(15 downto 0);\n"
        "   signal audio_pcm_r            : signed(15 downto 0);\n"
        "   signal audio_pcm_en           : std_logic;\n"
        "   signal main_osd_open          : std_logic;\n"
        "   signal core_db9_5v_disable    : std_logic;\n",
        "top_r6 signals",
    )
    text = replace_once(
        text,
        "begin\n\n   -- Driver for the audio DAC (AK4432VT).\n",
        "begin\n\n   u_clk100_bufg : BUFG port map (I => clk_i, O => clk100_buf);\n\n   -- Driver for the audio DAC (AK4432VT).\n",
        "top_r6 clk100_bufg",
    )
    text = replace_once(
        text,
        "      -- Connect to I/O ports\n      clk_i                   => clk_i,\n",
        "      -- Connect to I/O ports\n      clk_i                   => clk100_buf,\n",
        "top_r6 framework clk_i",
    )
    text = replace_once(
        text,
        "      port map (\n         clk_i                   => clk_i,\n",
        "      port map (\n         clk_i                   => clk100_buf,\n",
        "top_r6 CORE clk_i",
    )
    lines = text.splitlines(keepends=True)
    sdram_ties = [ln for ln in lines if re.match(r"^   sdram_\w+\s*<=", ln)]
    if len(sdram_ties) != 11:
        raise ValueError(f"Expected 11 R6 SDRAM tie-offs, found {len(sdram_ties)}")
    text = replace_once(
        text,
        "".join(sdram_ties),
        "   -- U44 SDRAM pins driven by CORE (e1_psx_m2m_core)\n",
        "top_r6 sdram tie removal",
    )
    text = replace_once(
        text,
        "      main_audio_l_i          => main_audio_l,\n"
        "      main_audio_r_i          => main_audio_r,\n",
        "      main_audio_l_i          => main_audio_l,\n"
        "      main_audio_r_i          => main_audio_r,\n"
        "      audio_clk_core_o        => core_audio_clk,\n"
        "      audio_rst_core_o        => core_audio_rst,\n"
        "      audio_clk_pcm_l_i       => audio_pcm_l,\n"
        "      audio_clk_pcm_r_i       => audio_pcm_r,\n"
        "      audio_clk_pcm_en_i      => audio_pcm_en,\n"
        "      main_osd_open_o         => main_osd_open,\n",
        "top_r6 framework map",
    )
    text = replace_once(
        text,
        "   joystick_5v_disable_o <= '0'; -- Enable 5V power supply to joysticks\n",
        "   joystick_5v_disable_o <= core_db9_5v_disable; -- 0: Enable 5V; 1: 1351 mouse WDT power-cycle\n",
        "top_r6 db9 5v wdt",
    )
    text = replace_once(
        text,
        "         main_reset_m2m_i        => main_reset_m2m  or main_qnice_reset or main_rst,\n"
        "         main_reset_core_i       => main_reset_core or main_qnice_reset,\n"
        "         main_pause_core_i       => main_qnice_pause,\n",
        "         main_reset_m2m_i        => main_reset_m2m  or main_qnice_reset,\n"
        "         main_reset_core_i       => main_reset_core or main_qnice_reset,\n"
        "         main_pause_core_i       => main_qnice_pause,\n"
        "         main_osd_open_i         => main_osd_open,\n"
        "         db9_5v_disable_o        => core_db9_5v_disable,\n",
        "top_r6 CORE reset/osd",
    )
    text = replace_once(
        text,
        "         -- Audio output (Signed PCM)\n"
        "         main_audio_left_o       => main_audio_l,\n"
        "         main_audio_right_o      => main_audio_r,\n",
        "         audio_clk_i             => core_audio_clk,\n"
        "         audio_rst_i             => core_audio_rst,\n"
        "         audio_pcm_left_o        => audio_pcm_l,\n"
        "         audio_pcm_right_o       => audio_pcm_r,\n"
        "         audio_pcm_en_o          => audio_pcm_en,\n"
        "         -- Audio output (Signed PCM)\n"
        "         main_audio_left_o       => main_audio_l,\n"
        "         main_audio_right_o      => main_audio_r,\n",
        "top_r6 CORE audio",
    )
    text = replace_once(
        text,
        "         cart_a_o                => cart_a_out\n"
        "      ); -- CORE\n",
        "         cart_a_o                => cart_a_out,\n"
        "         sdram_clk_o             => sdram_clk_o,\n"
        "         sdram_cke_o             => sdram_cke_o,\n"
        "         sdram_ras_n_o           => sdram_ras_n_o,\n"
        "         sdram_cas_n_o           => sdram_cas_n_o,\n"
        "         sdram_we_n_o            => sdram_we_n_o,\n"
        "         sdram_cs_n_o            => sdram_cs_n_o,\n"
        "         sdram_ba_o              => sdram_ba_o,\n"
        "         sdram_a_o               => sdram_a_o,\n"
        "         sdram_dqml_o            => sdram_dqml_o,\n"
        "         sdram_dqmh_o            => sdram_dqmh_o,\n"
        "         sdram_dq_io             => sdram_dq_io\n"
        "      ); -- CORE\n",
        "top_r6 CORE sdram",
    )
    text = replace_once(
        text,
        "         video_ce_o              => video_ce,\n",
        "         video_ce_o              => video_ce,\n"
        "         video_field_o           => video_field,\n",
        "top_r6 CORE video field",
    )
    path.write_text(text)


def patch_ascal_and_hdmi_and_xdc(m2m_root: Path) -> None:
    """Eliminate ascal boundary CDC-7, HDMI REQP-1580, and common.xdc [Vivado 12-4739]."""
    ascal_p = m2m_root / "vhdl" / "av_pipeline" / "ascal.vhd"
    ascal = ascal_p.read_text()
    ascal = replace_once(
        ascal,
        "  ATTRIBUTE ramstyle : string;\n",
        "  ATTRIBUTE ramstyle : string;\n  ATTRIBUTE ASYNC_REG : string;\n",
        "ascal ASYNC_REG attr decl",
    )
    for sig in ("i_reset_na", "avl_reset_na", "o_reset_na"):
        extra = "  SIGNAL avl_armed : std_logic;\n" if sig == "avl_reset_na" else ""
        ascal = replace_once(
            ascal,
            f"  SIGNAL {sig} : std_logic;\n",
            f"  SIGNAL {sig}_s1 : std_logic;\n"
            f"  SIGNAL {sig} : std_logic;\n"
            f"{extra}"
            f'  ATTRIBUTE ASYNC_REG OF {sig}_s1 : SIGNAL IS "TRUE";\n'
            f'  ATTRIBUTE ASYNC_REG OF {sig} : SIGNAL IS "TRUE";\n',
            f"ascal {sig} sync decl",
        )
    ascal = replace_once(
        ascal,
        "  i_reset_na<='0'   WHEN reset_na='0' ELSE '1' WHEN rising_edge(i_clk);\n"
        "  o_reset_na<='0'   WHEN reset_na='0' ELSE '1' WHEN rising_edge(o_clk);\n"
        "  avl_reset_na<='0' WHEN reset_na='0' ELSE '1' WHEN rising_edge(avl_clk);\n",
        "  i_reset_na_s1   <= '0' WHEN reset_na='0' ELSE '1' WHEN rising_edge(i_clk);\n"
        "  i_reset_na      <= '0' WHEN reset_na='0' ELSE i_reset_na_s1 WHEN rising_edge(i_clk);\n"
        "  o_reset_na_s1   <= '0' WHEN reset_na='0' ELSE '1' WHEN rising_edge(o_clk);\n"
        "  o_reset_na      <= '0' WHEN reset_na='0' ELSE o_reset_na_s1 WHEN rising_edge(o_clk);\n"
        "  avl_reset_na_s1 <= '0' WHEN reset_na='0' ELSE '1' WHEN rising_edge(avl_clk);\n"
        "  avl_reset_na    <= '0' WHEN reset_na='0' ELSE avl_reset_na_s1 WHEN rising_edge(avl_clk);\n",
        "ascal 2-ff reset syncs",
    )
    ascal = replace_once(
        ascal,
        "      avl_read_i<='0';\n      --avl_write_i<='0';\n",
        "      avl_read_i<='0';\n      --avl_write_i<='0';\n      avl_armed<='0';\n",
        "ascal clear avl_armed on async reset",
    )
    ascal = replace_once(
        ascal,
        "    ELSIF rising_edge(avl_clk) THEN\n"
        "      ----------------------------------\n",
        "    ELSIF rising_edge(avl_clk) THEN\n"
        "      avl_armed<='1';\n"
        "      ----------------------------------\n",
        "ascal arm avl_write synchronously after reset",
    )
    ascal = replace_once(
        ascal,
        "  avl_read<=avl_read_i;\n"
        "  avl_write<=avl_write_i;\n",
        "  avl_read<=avl_read_i;\n"
        "  avl_write<=avl_write_i AND avl_armed;\n",
        "ascal gate avl_write with avl_armed",
    )
    ascal_p.write_text(ascal)

    dig_p = m2m_root / "vhdl" / "av_pipeline" / "digital_pipeline.vhd"
    dig = dig_p.read_text()
    dig = replace_once(
        dig,
        "   signal reset_na               : std_logic;            -- Asynchronous reset, active low\n",
        "   attribute ASYNC_REG           : string;\n"
        "   signal vid_rst_hr_s1          : std_logic := '1';\n"
        "   signal vid_rst_hr_s2          : std_logic := '1';\n"
        '   attribute ASYNC_REG of vid_rst_hr_s1 : signal is "TRUE";\n'
        '   attribute ASYNC_REG of vid_rst_hr_s2 : signal is "TRUE";\n'
        "   signal reset_na               : std_logic := '0';     -- Registered in hr_clk_i, active low\n",
        "digital_pipeline ascal reset decl",
    )
    dig = replace_once(
        dig,
        "   reset_na <= not (video_rst_i or hr_rst_i);\n",
        "   p_ascal_reset_na : process (hr_clk_i)\n"
        "   begin\n"
        "      if rising_edge(hr_clk_i) then\n"
        "         if hr_rst_i = '1' then\n"
        "            vid_rst_hr_s1 <= '1';\n"
        "            vid_rst_hr_s2 <= '1';\n"
        "            reset_na      <= '0';\n"
        "         else\n"
        "            vid_rst_hr_s1 <= video_rst_i;\n"
        "            vid_rst_hr_s2 <= vid_rst_hr_s1;\n"
        "            reset_na      <= not vid_rst_hr_s2;\n"
        "         end if;\n"
        "      end if;\n"
        "   end process p_ascal_reset_na;\n",
        "digital_pipeline registered reset_na",
    )
    dig_p.write_text(dig)

    xdc_p = m2m_root / "common.xdc"
    xdc = xdc_p.read_text()
    xdc = replace_once(
        xdc,
        "set_false_path -through [get_pins i_framework/i_av_pipeline/i_digital_pipeline/i_ascal/reset_na]\n",
        "# Replaced post-synth by crossings.tcl on i_ascal/*_reset_na*_reg/CLR (avoids [Vivado 12-4739])\n",
        "common.xdc ascal reset_na false_path",
    )
    xdc_p.write_text(xdc)

    vclk_p = m2m_root / "vhdl" / "controllers" / "HDMI" / "video_out_clock.vhd"
    vclk = vclk_p.read_text()
    vclk = replace_once(
        vclk,
        "  signal clki_div     : std_logic;                     -- Input clock divided by 2\n",
        "  signal clki_div     : std_logic := '0';              -- Input clock divided by 2\n",
        "video_out_clock clki_div init",
    )
    vclk = replace_once(
        vclk,
        "    lock_wait                                          -- wait for reconfig to complete\n"
        "  );\n"
        "  signal cfg_state    : cfg_state_t;\n"
        "  signal clk_mux      : std_logic;\n",
        "    lock_wait,                                         -- wait for reconfig to complete\n"
        "    mux_wait                                           -- wait for BUFGMUX switch before releasing OSERDES reset\n"
        "  );\n"
        "  signal cfg_state    : cfg_state_t := idle;\n"
        "  signal clk_mux      : std_logic := '0';\n",
        "video_out_clock mux_wait state",
    )
    vclk = replace_once(
        vclk,
        "            clk_mux   <= '0';                              -- Switch to alternate clock\n"
        "            cfg_cnt   <= \"11\";\n"
        "            cfg_state <= RESET_WAIT;\n"
        "          end if;\n"
        "        when RESET_WAIT =>                                 -- Wait for clock switching to take effect\n"
        "          if cfg_cnt /= \"00\" then\n"
        "            cfg_cnt <= std_logic_vector(unsigned(cfg_cnt) - 1);\n"
        "          else\n"
        "            rsto_req  <= '1';\n"
        "            cfg_rst   <= '1';\n"
        "            cfg_state <= RESET;\n"
        "          end if;\n",
        "            rsto_req  <= '1';                              -- Hold OSERDESE2 in reset before switching clock mux\n"
        "            cfg_cnt   <= \"11\";\n"
        "            cfg_state <= RESET_WAIT;\n"
        "          end if;\n"
        "        when RESET_WAIT =>                                 -- Wait for OSERDES reset before switching clock mux\n"
        "          if cfg_cnt /= \"00\" then\n"
        "            cfg_cnt <= std_logic_vector(unsigned(cfg_cnt) - 1);\n"
        "          else\n"
        "            clk_mux   <= '0';                              -- Switch to alternate clock\n"
        "            cfg_rst   <= '1';\n"
        "            cfg_state <= RESET;\n"
        "          end if;\n",
        "video_out_clock rsto_req before clk_mux",
    )
    vclk = replace_once(
        vclk,
        "        when LOCK_WAIT =>                                  -- wait for MMCM to lock\n"
        "          cfg_rst <= '0';\n"
        "          if locked_s = '1' then                           -- all done\n"
        "            cfg_state <= IDLE;\n"
        "            rsto_req  <= '0';\n"
        "            clk_mux   <= '1';                              -- Switch to new clock\n"
        "          end if;\n",
        "        when LOCK_WAIT =>                                  -- wait for MMCM to lock\n"
        "          cfg_rst <= '0';\n"
        "          if locked_s = '1' then                           -- switch clock mux while OSERDES remains in reset\n"
        "            clk_mux   <= '1';\n"
        "            cfg_cnt   <= \"11\";\n"
        "            cfg_state <= MUX_WAIT;\n"
        "          end if;\n"
        "        when MUX_WAIT =>                                   -- wait for clock switch before releasing OSERDES reset\n"
        "          if cfg_cnt /= \"00\" then\n"
        "            cfg_cnt <= std_logic_vector(unsigned(cfg_cnt) - 1);\n"
        "          else\n"
        "            rsto_req  <= '0';\n"
        "            cfg_state <= IDLE;\n"
        "          end if;\n",
        "video_out_clock mux_wait before rsto_req release",
    )
    vclk = replace_once(
        vclk,
        "      if rsti = '1' then                                   -- full reset\n\n"
        "        sel_prev  <= (others => '1');                      -- force reconfig\n",
        "      if rsti = '1' then                                   -- full reset\n\n"
        "        clk_mux   <= '0';                                  -- return mux to backup clock safely\n"
        "        sel_prev  <= (others => '1');                      -- force reconfig\n",
        "video_out_clock rsti clk_mux",
    )
    vclk = replace_once(
        vclk,
        "  U_BUFG_0: component bufg\n"
        "    port map (\n"
        "      i => clko_u_x5,\n"
        "      o => clko_x5\n"
        "    );\n",
        "  U_BUFG_0: component bufgmux_ctrl\n"
        "    port map (\n"
        "      s  => clk_mux,\n"
        "      i0 => clki_div,\n"
        "      i1 => clko_u_x5,\n"
        "      o  => clko_x5\n"
        "    );\n",
        "video_out_clock U_BUFG_0 bufgmux_ctrl",
    )
    vclk_p.write_text(vclk)

    sdmux_p = m2m_root / "vhdl" / "QNICE" / "sdmux.vhd"
    sdmux = sdmux_p.read_text()
    sdmux = replace_once(
        sdmux,
        "signal fsm_current_mode : std_logic;\n",
        "signal fsm_current_mode : std_logic;\n"
        "attribute ASYNC_REG     : string;\n"
        "signal sd_tray_det_s1   : std_logic := '1';\n"
        "signal sd_tray_det_s2   : std_logic := '1';\n"
        "signal sd_back_det_s1   : std_logic := '1';\n"
        "signal sd_back_det_s2   : std_logic := '1';\n"
        'attribute ASYNC_REG of sd_tray_det_s1 : signal is "TRUE";\n'
        'attribute ASYNC_REG of sd_tray_det_s2 : signal is "TRUE";\n'
        'attribute ASYNC_REG of sd_back_det_s1 : signal is "TRUE";\n'
        'attribute ASYNC_REG of sd_back_det_s2 : signal is "TRUE";\n',
        "sdmux 2-ff detect decl",
    )
    sdmux = replace_once(
        sdmux,
        "   detected_int_o    <= not sd_tray_detect_i;\n"
        "   detected_ext_o    <= not sd_back_detect_i;\n",
        "   detected_int_o    <= not sd_tray_det_s2;\n"
        "   detected_ext_o    <= not sd_back_det_s2;\n",
        "sdmux synced detect outputs",
    )
    sdmux = replace_once(
        sdmux,
        "         if sysreset_i = '1' then\n"
        "            mux_state      <= s_reset;\n"
        "            active         <= '0';           -- default: internal card (bottom tray)\n"
        "            counter        <= RESET_MAX_CNT;\n"
        "            current_mode   <= '0';\n"
        "         else\n"
        "            mux_state      <= fsm_nextstate;\n"
        "            active         <= fsm_active;\n"
        "            counter        <= fsm_counter;\n"
        "            current_mode   <= fsm_current_mode;\n"
        "         end if;\n",
        "         if sysreset_i = '1' then\n"
        "            mux_state      <= s_reset;\n"
        "            active         <= '0';           -- default: internal card (bottom tray)\n"
        "            counter        <= 3;\n"
        "            current_mode   <= '0';\n"
        "            sd_tray_det_s1 <= '1';\n"
        "            sd_tray_det_s2 <= '1';\n"
        "            sd_back_det_s1 <= '1';\n"
        "            sd_back_det_s2 <= '1';\n"
        "         else\n"
        "            mux_state      <= fsm_nextstate;\n"
        "            active         <= fsm_active;\n"
        "            counter        <= fsm_counter;\n"
        "            current_mode   <= fsm_current_mode;\n"
        "            sd_tray_det_s1 <= sd_tray_detect_i;\n"
        "            sd_tray_det_s2 <= sd_tray_det_s1;\n"
        "            sd_back_det_s1 <= sd_back_detect_i;\n"
        "            sd_back_det_s2 <= sd_back_det_s1;\n"
        "         end if;\n",
        "sdmux 2-ff detect sync process",
    )
    sdmux = replace_once(
        sdmux,
        "         when s_reset =>\n"
        "            fsm_nextstate     <= s_select_card;     \n\n"
        "            fsm_active        <= '0';\n"
        "            fsm_counter       <= RESET_MAX_CNT;\n"
        "            fsm_current_mode  <= mode_i;\n",
        "         when s_reset =>\n"
        "            fsm_active        <= '0';\n"
        "            fsm_current_mode  <= mode_i;\n"
        "            if counter = 0 then\n"
        "               fsm_nextstate  <= s_select_card;\n"
        "               fsm_counter    <= RESET_MAX_CNT;\n"
        "            else\n"
        "               fsm_nextstate  <= s_reset;\n"
        "               fsm_counter    <= counter - 1;\n"
        "            end if;\n",
        "sdmux wait 2-ff detect settle in s_reset",
    )
    sdmux = replace_once(
        sdmux,
        "         when s_reset_controller =>\n"
        "            fsm_nextstate  <= s_idle;\n"
        "            if counter = 0 then\n",
        "         when s_reset_controller =>\n"
        "            if counter = 0 then\n",
        "sdmux keep 100ms controller reset counter",
    )
    sdmux_p.write_text(sdmux)

    fat_p = m2m_root / "QNICE" / "monitor" / "fat32_library.asm"
    fat = fat_p.read_text()
    fat = replace_once(
        fat,
        "FAT32$FLUSH     INCRB\n\n"
        "                ; Due the FAT32$DEV_BUFFERED_FDH system, there are situations\n"
        "                ; where FLUSH is called with R8 = 0. Do nothing in this case.\n"
        "                CMP     0, R8\n"
        "                RBRA    _FAT32$FLUSH_Z, Z\n",
        "FAT32$FLUSH     INCRB\n\n"
        "                ; Due the FAT32$DEV_BUFFERED_FDH system, there are situations\n"
        "                ; where FLUSH is called with R8 = 0. Return R9=0 (OK).\n"
        "                XOR     R9, R9\n"
        "                CMP     0, R8\n"
        "                RBRA    _FAT32$FLUSH_Z, Z\n",
        "fat32_library FAT32$FLUSH R9=0 on R8=0",
    )
    fat_p.write_text(fat)


def patch_interlace_video(m2m_root: Path) -> None:
    """Wire PSX interlace field polarity through crop -> digital_pipeline -> ascal (INTER=true)."""
    crop_p = m2m_root / "vhdl" / "av_pipeline" / "crop.vhd"
    crop = crop_p.read_text()
    crop = replace_once(
        crop,
        "      video_ce_i        : in  std_logic;\n",
        "      video_ce_i        : in  std_logic;\n      video_field_i     : in  std_logic;\n",
        "crop field in",
    )
    crop = replace_once(
        crop,
        "      video_ce_o        : out std_logic;\n",
        "      video_ce_o        : out std_logic;\n      video_field_o     : out std_logic;\n",
        "crop field out",
    )
    crop = replace_once(
        crop,
        "         video_ce_o    <= video_ce_i;\n",
        "         video_ce_o    <= video_ce_i;\n         video_field_o <= video_field_i;\n",
        "crop field reg",
    )
    # The C64 constants would cut 30 lines at the top, 2 at the bottom and only the left edge of a PSX picture.
    const_start = crop.index("   -- These constants are properties of the input stream\n")
    const_end = crop.index("   signal video_hblank_d : std_logic;\n")
    if "constant Y_MAX" not in crop[const_start:const_end]:
        raise ValueError("crop.vhd: C64 constant block not found")
    crop = (
        crop[:const_start]
        + "   -- PSX modes differ in size: measure the picture and trim 1/16 on each side (keeps the aspect ratio)\n"
        + "   signal x_total : natural range 0 to 2047 := 0;\n"
        + "   signal y_total : natural range 0 to 1023 := 0;\n"
        + "   signal x_min   : natural range 0 to 2047 := 0;\n"
        + "   signal x_end   : natural range 0 to 2047 := 2047;\n"
        + "   signal y_min   : natural range 0 to 1023 := 0;\n"
        + "   signal y_end   : natural range 0 to 1023 := 1023;\n\n"
        + crop[const_end:]
    )
    crop = replace_once(
        crop,
        "   signal x_count : natural range 0 to 2047;\n   signal y_count : natural range 0 to 1023;\n",
        "   signal x_count : natural range 0 to 2047 := 0;\n   signal y_count : natural range 0 to 1023 := 0;\n",
        "crop counter init",
    )
    crop = replace_once(
        crop,
        "            x_count <= x_count + 1;\n"
        "            if video_hblank_d = '1' and video_hblank_i = '0' then\n"
        "               x_count <= 0;\n"
        "               y_count <= y_count + 1;\n"
        "            end if;\n"
        "\n"
        "            if video_vblank_d = '1' and video_vblank_i = '0' then\n"
        "               y_count <= 0;\n"
        "            end if;\n",
        "            -- x_count/y_count index the pixel held in video_*_d\n"
        "            if video_hblank_d = '1' and video_hblank_i = '0' then\n"
        "               x_count <= 0;\n"
        "            elsif x_count < 2047 then\n"
        "               x_count <= x_count + 1;\n"
        "            end if;\n"
        "\n"
        "            if video_hblank_d = '0' and video_hblank_i = '1' and video_vblank_d = '0' then\n"
        "               x_total <= x_count + 1;\n"
        "               if y_count < 1023 then\n"
        "                  y_count <= y_count + 1;\n"
        "               end if;\n"
        "            elsif video_vblank_i = '1' and y_count /= 0 then\n"
        "               y_total <= y_count;\n"
        "               y_count <= 0;\n"
        "            end if;\n"
        "\n"
        "            if x_total /= 0 and y_total /= 0 then\n"
        "               x_min <= x_total / 16;\n"
        "               x_end <= x_total - x_total / 16;\n"
        "               y_min <= y_total / 16;\n"
        "               y_end <= y_total - y_total / 16;\n"
        "            end if;\n",
        "crop measured counters",
    )
    crop = replace_once(
        crop,
        "   crop_active <= video_crop_mode_i when x_count < X_MIN or x_count > X_MAX or\n"
        "                                         y_count < Y_MIN or y_count > Y_MAX else '0';\n",
        "   crop_active <= video_crop_mode_i when x_count < x_min or x_count >= x_end or\n"
        "                                         y_count < y_min or y_count >= y_end else '0';\n",
        "crop measured window",
    )
    crop_p.write_text(crop)

    dig_p = m2m_root / "vhdl" / "av_pipeline" / "digital_pipeline.vhd"
    dig = dig_p.read_text()
    dig = replace_once(
        dig,
        "      video_ce_i               : in  std_logic;\n",
        "      video_ce_i               : in  std_logic;\n      video_field_i            : in  std_logic;\n",
        "digital_pipeline field port",
    )
    dig = replace_once(
        dig,
        "         INTER     => false,        -- Not needed: Progressive input only\n",
        "         INTER     => true,         -- PSX 480i/576i interlaced field reconstruction\n",
        "digital_pipeline ascal INTER",
    )
    dig = replace_once(
        dig,
        "         RAMSIZE   => to_unsigned(2**f_log2(G_VGA_DX * G_VGA_DY * 3), 32),\n",
        "         RAMSIZE   => to_unsigned(2**21, 32),\n",
        "digital_pipeline ascal RAMSIZE 2 MiB",
    )
    dig = replace_once(
        dig,
        "         i_fl              => '0',                          -- input\n",
        "         i_fl              => video_field_i,                -- input\n",
        "digital_pipeline ascal i_fl",
    )
    dig_p.write_text(dig)

    av_p = m2m_root / "vhdl" / "av_pipeline" / "av_pipeline.vhd"
    av = av_p.read_text()
    av = replace_once(
        av,
        "      video_ce_i              : in  std_logic;\n",
        "      video_ce_i              : in  std_logic;\n      video_field_i           : in  std_logic;\n",
        "av_pipeline field port",
    )
    av = replace_once(
        av,
        "signal video_crop_ce          : std_logic;\n",
        "signal video_crop_ce          : std_logic;\nsignal video_crop_field       : std_logic;\n",
        "av_pipeline crop_field signal",
    )
    av = replace_once(
        av,
        "         video_ce_i        => video_ce_i,\n"
        "         video_red_i       => video_red_i,\n",
        "         video_ce_i        => video_ce_i,\n"
        "         video_field_i     => video_field_i,\n"
        "         video_red_i       => video_red_i,\n",
        "av_pipeline crop field in",
    )
    av = replace_once(
        av,
        "         video_ce_o        => video_crop_ce,\n"
        "         video_red_o       => video_crop_red,\n",
        "         video_ce_o        => video_crop_ce,\n"
        "         video_field_o     => video_crop_field,\n"
        "         video_red_o       => video_crop_red,\n",
        "av_pipeline crop field out",
    )
    av = replace_once(
        av,
        "         video_ce_i               => video_crop_ce,\n"
        "         video_red_i              => video_crop_red,\n",
        "         video_ce_i               => video_crop_ce,\n"
        "         video_field_i            => video_crop_field,\n"
        "         video_red_i              => video_crop_red,\n",
        "av_pipeline digital_pipeline field",
    )
    av_p.write_text(av)

    fw_p = m2m_root / "vhdl" / "framework.vhd"
    fw = fw_p.read_text()
    fw = replace_once(
        fw,
        "   video_ce_i              : in    std_logic;\n",
        "   video_ce_i              : in    std_logic;\n   video_field_i           : in    std_logic := '0';\n",
        "framework field port",
    )
    fw = replace_once(
        fw,
        "         video_ce_i              => video_ce_i,\n"
        "         video_ce_ovl_i          => video_ce_ovl_i,\n",
        "         video_ce_i              => video_ce_i,\n"
        "         video_field_i           => video_field_i,\n"
        "         video_ce_ovl_i          => video_ce_ovl_i,\n",
        "framework av_pipeline field",
    )
    fw_p.write_text(fw)

    top_p = m2m_root / "vhdl" / "top_mega65-r6.vhd"
    top = top_p.read_text()
    top = replace_once(
        top,
        "   signal video_ce               : std_logic;\n",
        "   signal video_ce               : std_logic;\n   signal video_field            : std_logic;\n",
        "top_r6 video_field signal",
    )
    top = replace_once(
        top,
        "      video_ce_i              => video_ce,\n"
        "      video_ce_ovl_i          => video_ce_ovl,\n",
        "      video_ce_i              => video_ce,\n"
        "      video_field_i           => video_field,\n"
        "      video_ce_ovl_i          => video_ce_ovl,\n",
        "top_r6 framework video_field",
    )
    top_p.write_text(top)


def patch_vga_scandoubler(m2m_root: Path) -> None:
    """Eliminate 1-pixel even/odd VGA scanline jitter on odd-length inputs (htotal=3413)."""
    sd_p = m2m_root / "vhdl" / "controllers" / "MiSTer" / "scandoubler.v"
    sd = sd_p.read_text()
    sd = replace_once(
        sd,
        "reg ce_x4o, ce_x2o;\nreg [1:0] sd_line;\n",
        "reg ce_x4o, ce_x2o;\nreg [1:0] sd_line;\nreg [8:0] hbo;\n",
        "scandoubler move hbo decl",
    )
    sd = replace_once(
        sd,
        "reg  [7:0] pix_out_cnt = 0;\n"
        "wire [7:0] pc_out = pix_out_cnt + 1'b1;\n\n"
        "always @(posedge clk_vid) begin\n"
        "\treg hs;\n\n"
        "\tif(~&pix_out_cnt) pix_out_cnt <= pc_out;\n\n"
        "\tce_x4o <= 0;\n"
        "\tce_x2o <= 0;\n\n"
        "\t// use such odd comparison to place ce_x4 evenly if master clock isn't multiple of 4.\n"
        "\tif((pc_out == pixsz4) || (pc_out == pixsz2) || (pc_out == (pixsz2+pixsz4))) ce_x4o <= 1;\n"
        "\tif( pc_out == pixsz2) ce_x2o <= 1;\n\n"
        "\ths <= hs_out;\n"
        "\tif((~hs & hs_out) || (pc_out >= pixsz)) begin\n"
        "\t\tce_x2o <= 1;\n"
        "\t\tce_x4o <= 1;\n"
        "\t\tpix_out_cnt <= 0;\n"
        "\tend\n"
        "end\n\n"
        "reg [3:0] vbo;\nreg [3:0] vso;\nreg [8:0] hbo;\n"
        "always @(posedge clk_vid) begin\n\n"
        "\treg [31:0] hcnt;\n"
        "\treg [30:0] sd_hcnt;\n"
        "\treg [30:0] hs_start, hs_end;\n"
        "\treg [30:0] hde_start, hde_end;\n",
        "reg  [7:0] pix_out_cnt = 0;\n"
        "wire [7:0] pc_out = pix_out_cnt + 1'b1;\n"
        "reg [30:0] sd_hcnt = 0;\n"
        "reg [30:0] hs_start = 0, hs_end = 0;\n"
        "reg hodd = 1'b0;\n"
        "reg sd_first = 1'b0;\n"
        "wire [30:0] hs_shift = (sd_first && hodd) ? 31'd1 : 31'd0;\n\n"
        "always @(posedge clk_vid) begin\n"
        "\tif(~&pix_out_cnt) pix_out_cnt <= pc_out;\n\n"
        "\tce_x4o <= 0;\n"
        "\tce_x2o <= 0;\n\n"
        "\t// use such odd comparison to place ce_x4 evenly if master clock isn't multiple of 4.\n"
        "\tif((pc_out == pixsz4) || (pc_out == pixsz2) || (pc_out == (pixsz2+pixsz4))) ce_x4o <= 1;\n"
        "\tif( pc_out == pixsz2) ce_x2o <= 1;\n\n"
        "\tif((sd_hcnt == (hs_start + hs_shift)) || (pc_out >= pixsz)) begin\n"
        "\t\tce_x2o <= 1;\n"
        "\t\tce_x4o <= 1;\n"
        "\t\tpix_out_cnt <= 0;\n"
        "\tend\n"
        "end\n\n"
        "reg [3:0] vbo;\nreg [3:0] vso;\n"
        "always @(posedge clk_vid) begin\n\n"
        "\treg [31:0] hcnt;\n"
        "\treg [30:0] hde_start, hde_end;\n",
        "scandoubler sync ce_out to hs_start",
    )
    sd = replace_once(
        sd,
        "\tif(sd_hcnt == hde_start) begin\n"
        "\t\tsd_hcnt <= 0;\n"
        "\t\tvbo[3:1] <= vbo[2:0];\n"
        "\tend\n\n"
        "\tif(sd_hcnt == hs_end) begin\n"
        "\t\tsd_line <= sd_line + 1'd1;\n"
        "\t\tif(&vbo[3:2]) sd_line <= 1;\n"
        "\t\tvso[3:1] <= vso[2:0];\n"
        "\tend\n\n"
        "\tif(sd_hcnt == hde_start)hbo[0] <= 0;\n"
        "\tif(sd_hcnt == hde_end)  hbo[0] <= 1;\n\n"
        "\t// replicate horizontal sync at twice the speed\n"
        "\tif(sd_hcnt == hs_end)   hs_out <= 0;\n"
        "\tif(sd_hcnt == hs_start) hs_out <= 1;\n\n"
        "\ths <= hs_in;\n"
        "\thb <= hb_in;\n\n"
        "\thcnt <= hcnt + 1'd1;\n"
        "\tif(hb && !hb_in) begin\n"
        "\t\thde_start <= hcnt[31:1];\n"
        "\t\thbo[0] <= 0;\n"
        "\t\thcnt <= 0;\n"
        "\t\tsd_hcnt <= 0;\n"
        "\t\tvbo <= {vbo[2:0],vb_in};\n"
        "\tend\n",
        "\tif(sd_hcnt == hde_start) begin\n"
        "\t\tsd_hcnt  <= 0;\n"
        "\t\tsd_first <= 1'b0;\n"
        "\t\tvbo[3:1] <= vbo[2:0];\n"
        "\tend\n\n"
        "\tif(sd_hcnt == (hs_end + hs_shift)) begin\n"
        "\t\tsd_line <= sd_line + 1'd1;\n"
        "\t\tif(&vbo[3:2]) sd_line <= 1;\n"
        "\t\tvso[3:1] <= vso[2:0];\n"
        "\tend\n\n"
        "\tif(sd_hcnt == hde_start)hbo[0] <= 0;\n"
        "\tif(sd_hcnt == hde_end)  hbo[0] <= 1;\n\n"
        "\t// replicate horizontal sync at twice the speed (equalize back-porch on odd htotal)\n"
        "\tif(sd_hcnt == (hs_end + hs_shift))   hs_out <= 0;\n"
        "\tif(sd_hcnt == (hs_start + hs_shift)) hs_out <= 1;\n\n"
        "\ths <= hs_in;\n"
        "\thb <= hb_in;\n\n"
        "\thcnt <= hcnt + 1'd1;\n"
        "\tif(hb && !hb_in) begin\n"
        "\t\thde_start <= hcnt[31:1];\n"
        "\t\thodd      <= ~hcnt[0];\n"
        "\t\tsd_first  <= 1'b1;\n"
        "\t\thbo[0] <= 0;\n"
        "\t\thcnt <= 0;\n"
        "\t\tsd_hcnt <= 0;\n"
        "\t\tvbo <= {vbo[2:0],vb_in};\n"
        "\tend\n",
        "scandoubler hs_shift logic",
    )
    sd_p.write_text(sd)

    ap_p = m2m_root / "vhdl" / "av_pipeline" / "analog_pipeline.vhd"
    ap = ap_p.read_text()
    ap = replace_once(
        ap,
        "   signal vga_hs             : std_logic;\n"
        "   signal vga_vs             : std_logic;\n",
        "   signal vga_hs             : std_logic;\n"
        "   signal vga_vs             : std_logic;\n"
        "   signal vga_hs_prev        : std_logic := '0';\n"
        "   signal vga_ovl_ce         : std_logic := '0';\n"
        "   signal vga_ce_ovl_eff     : std_logic;\n",
        "analog_pipeline ovl ce signals",
    )
    ap = replace_once(
        ap,
        "   i_video_overlay : entity work.video_overlay\n"
        "      generic  map (\n"
        "         G_VGA_DX          => G_VGA_DX,\n"
        "         G_VGA_DY          => G_VGA_DY,\n"
        "         G_FONT_FILE       => G_FONT_FILE,\n"
        "         G_FONT_DX         => G_FONT_DX,\n"
        "         G_FONT_DY         => G_FONT_DY\n"
        "      )\n"
        "      port map (\n"
        "         vga_clk_i         => video_clk_i,\n"
        "         vga_ce_i          => video_ce_ovl_i,\n",
        "   -- Lock overlay /2 sampling phase to VGA HSync rising edge in scandoubler mode so odd input\n"
        "   -- line lengths (e.g. 3413 clocks -> 1707/1706) never cause 1-pixel even/odd jitter.\n"
        "   p_vga_ovl_ce : process (video_clk_i)\n"
        "   begin\n"
        "      if rising_edge(video_clk_i) then\n"
        "         if video_rst_i = '1' then\n"
        "            vga_hs_prev <= '0';\n"
        "            vga_ovl_ce  <= '0';\n"
        "         else\n"
        "            vga_hs_prev <= vga_hs;\n"
        "            if vga_hs_prev = '0' and vga_hs = '1' then\n"
        "               vga_ovl_ce <= '0';\n"
        "            else\n"
        "               vga_ovl_ce <= not vga_ovl_ce;\n"
        "            end if;\n"
        "         end if;\n"
        "      end if;\n"
        "   end process p_vga_ovl_ce;\n\n"
        "   vga_ce_ovl_eff <= '1' when (video_scandoubler_i = '1' and vga_hs_prev = '0' and vga_hs = '1') else\n"
        "                     vga_ovl_ce when video_scandoubler_i = '1' else\n"
        "                     video_ce_ovl_i;\n\n"
        "   i_video_overlay : entity work.video_overlay\n"
        "      generic  map (\n"
        "         G_VGA_DX          => G_VGA_DX,\n"
        "         G_VGA_DY          => G_VGA_DY,\n"
        "         G_FONT_FILE       => G_FONT_FILE,\n"
        "         G_FONT_DX         => G_FONT_DX,\n"
        "         G_FONT_DY         => G_FONT_DY\n"
        "      )\n"
        "      port map (\n"
        "         vga_clk_i         => video_clk_i,\n"
        "         vga_ce_i          => vga_ce_ovl_eff,\n",
        "analog_pipeline ovl ce process",
    )
    ap_p.write_text(ap)

    ovl_p = m2m_root / "vhdl" / "av_pipeline" / "video_overlay.vhd"
    ovl = ovl_p.read_text()
    ovl = replace_once(
        ovl,
        "         if stage8_vga_osm_on = '1' then\n",
        "         if stage8_vga_osm_on = '1' and stage8.vga_de = '1' then\n",
        "video_overlay gate osm with vga_de",
    )
    ovl_p.write_text(ovl)


def patch_m2m_rom_sources(m2m_stage: Path) -> None:
    """Install PSX QNICE host firmware and patch M2M ROM system hooks cleanly."""
    rom_src = ROOT / "phase-e" / "m2m" / "m2m-rom"
    rom_dst = m2m_stage / "CORE" / "m2m-rom"
    for name in ("m2m-rom.asm", "psx_firmware.asm"):
        shutil.copyfile(rom_src / name, rom_dst / name)

    # Fix R3 in M2M/rom/gencfg.asm: initialize R7 to M2M$CSR before @R7 bitops in RP_SYSTEM_START
    gencfg_p = m2m_stage / "M2M" / "rom" / "gencfg.asm"
    gencfg = replace_once(
        gencfg_p.read_text(),
        "                ; handle keyboard and joystick settings\n"
        "                MOVE    M2M$CFG_RP_KB_RST, R1\n",
        "                ; handle keyboard and joystick settings\n"
        "                MOVE    M2M$CSR, R7\n"
        "                MOVE    M2M$CFG_RP_KB_RST, R1\n",
        "gencfg RP_SYSTEM_START R7 init",
    )
    gencfg_p.write_text(gencfg)

    # Hook PSX_SERVICE_TICK into M2M/rom/shell.asm HANDLE_IO even when VDRIVES_NUM == 0
    shell_p = m2m_stage / "M2M" / "rom" / "shell.asm"
    shell = shell_p.read_text()
    shell = replace_once(
        shell,
        "_HANDLE_IO_0    XOR     R0, R0                  ; R0: number of virtual drive\n"
        "                MOVE    VDRIVES_NUM, R1\n"
        "                MOVE    @R1, R1                 ; R1: amount of vdrives\n"
        "                RBRA    _HANDLE_IO_RET, Z       ; skip, if no VDRIVES\n",
        "_HANDLE_IO_0    XOR     R0, R0                  ; R0: number of virtual drive\n"
        "                MOVE    VDRIVES_NUM, R1\n"
        "                MOVE    @R1, R1                 ; R1: amount of vdrives\n"
        "                RBRA    _HANDLE_IO_PSX, Z       ; still run PSX background service\n",
        "shell HANDLE_IO vdrives skip to PSX tick",
    )
    shell = replace_once(
        shell,
        "_HANDLE_IO_RET  SYSCALL(leave, 1)\n",
        "_HANDLE_IO_PSX  RSUB    PSX_SERVICE_TICK, 1\n"
        "_HANDLE_IO_RET  SYSCALL(leave, 1)\n",
        "shell HANDLE_IO PSX_SERVICE_TICK call",
    )
    shell_p.write_text(shell)

    # Closing the menu must not stop CD streaming for a third of a second
    options_p = m2m_stage / "M2M" / "rom" / "options.asm"
    options = replace_once(
        options_p.read_text(),
        "_HLP_RET        RSUB    WAIT333MS, 1\n",
        "_HLP_RET        RSUB    PSX_SETTLE, 1\n",
        "options menu close non-blocking wait",
    )
    options_p.write_text(options)

    # Fast simulation bypass in M2M/rom/tools.asm when M2M$GENERAL bit 0 == 1
    tools_p = m2m_stage / "M2M" / "rom" / "tools.asm"
    tools = tools_p.read_text()
    tools = replace_once(
        tools,
        "WAIT333MS       INCRB\n"
        "                MOVE    0x0020, R0\n"
        "_W333MS_L1      MOVE    0xFFFF, R1\n"
        "_W333MS_L2      SUB     1, R1\n"
        "                RBRA    _W333MS_L2, !Z\n"
        "                SUB     1, R0\n"
        "                RBRA    _W333MS_L1, !Z\n"
        "                DECRB\n"
        "                RET\n",
        "WAIT333MS       INCRB\n"
        "                MOVE    M2M$GENERAL, R0\n"
        "                MOVE    @R0, R0\n"
        "                AND     1, R0\n"
        "                RBRA    _W333MS_END, !Z\n"
        "                MOVE    0x0020, R0\n"
        "_W333MS_L1      MOVE    0xFFFF, R1\n"
        "_W333MS_L2      SUB     1, R1\n"
        "                RBRA    _W333MS_L2, !Z\n"
        "                SUB     1, R0\n"
        "                RBRA    _W333MS_L1, !Z\n"
        "_W333MS_END     DECRB\n"
        "                RET\n",
        "tools WAIT333MS sim fastpath",
    )
    tools = replace_once(
        tools,
        "WAIT_FOR_SD     SYSCALL(enter, 1)\n\n"
        "                MOVE    SD_WAIT_DONE, R8        ; successfully waited before?\n",
        "WAIT_FOR_SD     SYSCALL(enter, 1)\n\n"
        "                MOVE    M2M$GENERAL, R8\n"
        "                MOVE    @R8, R8\n"
        "                AND     1, R8\n"
        "                RBRA    _WAITFSD_RET, !Z\n"
        "                MOVE    SD_WAIT_DONE, R8        ; successfully waited before?\n",
        "tools WAIT_FOR_SD sim fastpath",
    )
    tools_p.write_text(tools)


def _parse_optm_items_len(cfg_txt: str) -> int:
    """Measure concatenated VHDL OPTM_ITEMS string length without tripping on semicolons inside quotes."""
    m_it = re.search(
        r'\bOPTM_ITEMS\s*:\s*string\s*:=\s*((?:"(?:""|[^"])*"|--[^\n]*|[^";])*);',
        cfg_txt,
    )
    if not m_it:
        raise RuntimeError("Failed to parse OPTM_ITEMS in config.vhd")
    items_str = "".join(
        m.group(1).replace('""', '"')
        for m in re.finditer(r'--[^\n]*|"((?:""|[^"])*)"', m_it.group(1))
        if m.group(1) is not None
    )
    return len(items_str)


def rebuild_m2m_rom(rom_dir: Path) -> str:
    env = dict(os.environ)
    env["LC_ALL"] = "C"
    # Strip empty-font/demo lines? make_rom.sh reads ../vhdl/globals.vhd cleanly and invokes ../../M2M/QNICE/assembler/asm
    res = subprocess.run(
        ["bash", "./make_rom.sh"],
        cwd=rom_dir,
        env=env,
        capture_output=True,
        text=True,
        check=True,
    )
    rom_path = rom_dir / "m2m-rom.rom"
    lis_path = rom_dir / "m2m-rom.lis"
    if not rom_path.is_file() or rom_path.stat().st_size < 1024 or not lis_path.is_file():
        raise RuntimeError(f"m2m-rom.rom build failed/empty:\n{res.stdout}\n{res.stderr}")
    lis_txt = lis_path.read_text()
    m_eor = re.search(r"END_OF_ROM\s*:\s*0x([0-9A-Fa-f]+)", lis_txt)
    m_heap = re.search(r"\bHEAP\s*:\s*0x([0-9A-Fa-f]+)", lis_txt)
    if not m_eor or not m_heap:
        raise RuntimeError("Missing END_OF_ROM or HEAP symbol in m2m-rom.lis")
    eor_addr = int(m_eor.group(1), 16)
    heap_addr = int(m_heap.group(1), 16)
    if eor_addr >= 0x7000:
        raise RuntimeError(f"QNICE ROM overflow: END_OF_ROM=0x{eor_addr:04X} >= 0x7000")
    def _sym_int(name: str) -> int:
        m = re.search(rf"\b{name}\s*:\s*0x([0-9A-Fa-f]+)", lis_txt)
        if not m:
            raise RuntimeError(f"Missing required symbol {name} in m2m-rom.lis")
        return int(m.group(1), 16)

    menu_heap_sz = _sym_int("MENU_HEAP_SIZE")
    heap_sz = _sym_int("HEAP_SIZE")
    stack_sz = _sym_int("STACK_SIZE")
    ram_top = heap_addr + menu_heap_sz + heap_sz + stack_sz
    if ram_top > 0xFEE0:
        raise RuntimeError(
            f"QNICE RAM overflow: HEAP(0x{heap_addr:04X})+MENU({menu_heap_sz})+HEAP({heap_sz})+STACK({stack_sz}) = 0x{ram_top:04X} > 0xFEE0"
        )

    # Verify M2M options.asm MENU_HEAP_SIZE budget (OPTM_STRUCTSIZE=19 + OPTM_ITEMS + 3*OPTM_SIZE + 1 + OPTM_HEAP)
    cfg_path = rom_dir.parent / "vhdl" / "config.vhd"
    if not cfg_path.is_file():
        raise RuntimeError(f"Missing staged config.vhd at {cfg_path}")
    cfg_txt = cfg_path.read_text()
    m_sz = re.search(r"\bOPTM_SIZE\s*:\s*natural\s*:=\s*(\d+)", cfg_txt)
    m_dx = re.search(r"\bOPTM_DX\s*:\s*natural\s*:=\s*(\d+)", cfg_txt)
    m_gr = re.search(r"\bOPTM_GROUPS\s*:\s*OPTM_GTYPE\s*:=\s*\((.*?)\);", cfg_txt, re.S)
    if not (m_sz and m_dx and m_gr):
        raise RuntimeError(f"Failed to parse OPTM_* constants in {cfg_path}")
    optm_size = int(m_sz.group(1))
    optm_dx = int(m_dx.group(1))
    items_len = _parse_optm_items_len(cfg_txt)
    used_heap = 19 + (items_len + 1) + (3 * optm_size) + 1
    if used_heap > menu_heap_sz:
        raise RuntimeError(
            f"MENU_HEAP_SIZE overflow (HEAP1): used={used_heap} > MENU_HEAP_SIZE={menu_heap_sz}"
        )
    num_submenus = sum(
        1
        for ln in m_gr.group(1).splitlines()
        if "OPTM_G_SUBMENU" in ln and "OPTM_G_CLOSE" not in ln
    )
    optm_heap_need = (num_submenus + 1) * (optm_dx + 2)
    optm_heap_free = menu_heap_sz - used_heap
    if optm_heap_need > optm_heap_free:
        raise RuntimeError(
            f"MENU_HEAP_SIZE overflow (HEAP2): OPTM_HEAP need={optm_heap_need} > free={optm_heap_free} "
            f"(used={used_heap}, MENU_HEAP_SIZE={menu_heap_sz})"
        )
    return digest(rom_path)


def emit_sources_tcl(xpr_path: Path, out_tcl: Path) -> dict:
    tree = ET.parse(xpr_path)
    ppr_dir = xpr_path.parent
    skip_suffixes = (
        "CORE/vhdl/clk.vhd",
        "CORE/vhdl/main.vhd",
        "CORE/vhdl/keyboard.vhd",
    )
    lines = ["# Autogenerated by phase-e/flow/stage_m2m.py — M2M + CORE sources for mega65_r6\n"]
    m2m_count = 0
    for f in tree.findall('.//FileSet[@Name="sources_1"]/File'):
        raw_path = f.attrib["Path"]
        resolved = Path(raw_path.replace("$PPRDIR", str(ppr_dir))).resolve()
        rel_posix = resolved.relative_to(M2M_STAGE).as_posix()
        if rel_posix in skip_suffixes or "/democore/" in rel_posix:
            continue
        fi = f.find("FileInfo")
        sftype = fi.attrib.get("SFType", "") if fi is not None else ""
        if resolved.suffix == ".vhd" or resolved.suffix == ".vhdl":
            flag = "-vhdl2008 " if sftype == "VHDL2008" or resolved.suffix == ".vhd" else ""
            lines.append(f"read_vhdl {flag}{{{resolved}}}\n")
        elif resolved.suffix == ".sv" or sftype == "SVerilog":
            lines.append(f"read_verilog -sv {{{resolved}}}\n")
        elif resolved.suffix == ".v":
            lines.append(f"read_verilog {{{resolved}}}\n")
        else:
            raise ValueError(f"Unhandled M2M source type: {resolved}")
        m2m_count += 1

    # Add Phase E M2M CORE VHDL overrides/units? Already replaced in m2m-stage/CORE/vhdl/!
    # Check constraints: include MEGA65-R6.xdc and common.xdc (exclude CORE.xdc -> replaced by e_r6.xdc)
    constrs = []
    for f in tree.findall('.//FileSet[@Name="constrs_1"]/File'):
        raw_path = f.attrib["Path"]
        resolved = Path(raw_path.replace("$PPRDIR", str(ppr_dir))).resolve()
        if resolved.name == "CORE.xdc":
            continue
        constrs.append(resolved)
        lines.append(f"read_xdc {{{resolved}}}\n")

    out_tcl.write_text("".join(lines))
    return {"m2m_source_files": m2m_count, "m2m_xdc_files": [c.name for c in constrs]}


def patch_mouse_debounce(m2m_root: Path) -> None:
    """Allow 15 us fast debounce on directional pins when Amiga quadrature mouse is active."""
    db_p = m2m_root / "vhdl" / "debounce.vhd"
    db = db_p.read_text().replace("\r\n", "\n")
    db = replace_once(
        db,
        "    button  : IN  STD_LOGIC;  --input signal to be debounced\n"
        "    result  : OUT STD_LOGIC); --debounced signal\n",
        "    fast_i  : IN  STD_LOGIC := '0'; -- 15 us fast bypass for quadrature mice\n"
        "    button  : IN  STD_LOGIC;  --input signal to be debounced\n"
        "    result  : OUT STD_LOGIC); --debounced signal\n",
        "debounce fast_i port",
    )
    db = replace_once(
        db,
        "  PROCESS(clk, reset_n)\n"
        "    VARIABLE count :  INTEGER RANGE 0 TO clk_freq*stable_time/1000;  --counter for timing\n"
        "  BEGIN\n",
        "  PROCESS(clk, reset_n)\n"
        "    CONSTANT max_cnt : INTEGER := clk_freq*stable_time/1000;\n"
        "    VARIABLE count   : INTEGER RANGE 0 TO max_cnt;\n"
        "    VARIABLE limit   : INTEGER RANGE 0 TO max_cnt;\n"
        "  BEGIN\n",
        "debounce limit var",
    )
    db = replace_once(
        db,
        "      ELSIF(count < clk_freq*stable_time/1000) THEN  --stable input time is not yet met\n",
        "      ELSIF(count < limit) THEN  --stable input time is not yet met\n",
        "debounce count limit check",
    )
    db = replace_once(
        db,
        "    ELSIF(clk'EVENT and clk = '1') THEN           --rising clock edge\n",
        "    ELSIF(clk'EVENT and clk = '1') THEN           --rising clock edge\n"
        "      IF (fast_i = '1' AND 512 < max_cnt) THEN\n"
        "        limit := 512;\n"
        "      ELSE\n"
        "        limit := max_cnt;\n"
        "      END IF;\n",
        "debounce fast_i threshold",
    )
    db_p.write_text(db)

    dbr_p = m2m_root / "vhdl" / "debouncer.vhd"
    dbr = dbr_p.read_text()
    dbr = replace_once(
        dbr,
        "   flip_joys_i        : in std_logic;\n"
        "   joy_1_on           : in std_logic;\n",
        "   flip_joys_i        : in std_logic;\n"
        "   fast_joy1_i        : in std_logic := '0';\n"
        "   fast_joy2_i        : in std_logic := '0';\n"
        "   joy_1_on           : in std_logic;\n",
        "debouncer fast ports",
    )
    for axis in ("up", "down", "left", "right"):
        dbr = replace_once(
            dbr,
            f"   do_dbnce_joy1_{axis} : entity work.debounce\n"
            "      generic map(initial => '1', clk_freq => CLK_FREQ, stable_time => 1)\n"
            f"      port map (clk => clk, reset_n => reset_n, button => joy_1_{axis}_n, result => j1_{axis[0]});",
            f"   do_dbnce_joy1_{axis} : entity work.debounce\n"
            "      generic map(initial => '1', clk_freq => CLK_FREQ, stable_time => 1)\n"
            f"      port map (clk => clk, reset_n => reset_n, fast_i => fast_joy1_i, button => joy_1_{axis}_n, result => j1_{axis[0]});",
            f"debouncer joy1 {axis}",
        )
        dbr = replace_once(
            dbr,
            f"   do_dbnce_joy2_{axis} : entity work.debounce\n"
            "      generic map(initial => '1', clk_freq => CLK_FREQ, stable_time => 1)\n"
            f"      port map (clk => clk, reset_n => reset_n, button => joy_2_{axis}_n, result => j2_{axis[0]});",
            f"   do_dbnce_joy2_{axis} : entity work.debounce\n"
            "      generic map(initial => '1', clk_freq => CLK_FREQ, stable_time => 1)\n"
            f"      port map (clk => clk, reset_n => reset_n, fast_i => fast_joy2_i, button => joy_2_{axis}_n, result => j2_{axis[0]});",
            f"debouncer joy2 {axis}",
        )
    dbr_p.write_text(dbr)


def stage_m2m() -> None:
    if not M2M_SRC.is_dir():
        raise FileNotFoundError(f"Missing archived M2M demo tree at {M2M_SRC}")

    m2m_digest = m2m_source_digest(M2M_SRC)
    expected = M2M_DIGEST_FILE.read_text().split()[0]
    if m2m_digest != expected:
        raise RuntimeError(
            f"M2M source tree {M2M_SRC} does not match {M2M_DIGEST_FILE.name}: {m2m_digest} != {expected}"
        )

    psx_info = stage_psx_core()

    if M2M_STAGE.exists():
        shutil.rmtree(M2M_STAGE)
    shutil.copytree(
        M2M_SRC,
        M2M_STAGE,
        ignore=shutil.ignore_patterns("*.runs", "*.cache", "*.ip_user_files", "*.sim", "*.hw"),
    )

    # Copy our clean Phase E M2M CORE VHDL overrides
    for name in ("globals.vhd", "config.vhd", "mega65.vhd"):
        shutil.copyfile(ROOT / "phase-e" / "m2m" / name, M2M_STAGE / "CORE" / "vhdl" / name)

    # Patch staged M2M framework & top_mega65-r6 & 480i interlace path & fast mouse debounce
    patch_framework(M2M_STAGE / "M2M" / "vhdl" / "framework.vhd")
    patch_mouse_debounce(M2M_STAGE / "M2M")
    patch_top_r6(M2M_STAGE / "M2M" / "vhdl" / "top_mega65-r6.vhd")
    patch_interlace_video(M2M_STAGE / "M2M")
    patch_ascal_and_hdmi_and_xdc(M2M_STAGE / "M2M")
    patch_vga_scandoubler(M2M_STAGE / "M2M")

    # Install PSX QNICE host firmware and patch M2M ROM hooks, then assemble ROM
    patch_m2m_rom_sources(M2M_STAGE)
    rom_sha256 = rebuild_m2m_rom(M2M_STAGE / "CORE" / "m2m-rom")
    rom_size = (M2M_STAGE / "CORE" / "m2m-rom" / "m2m-rom.rom").stat().st_size

    # Emit ordered Tcl source loader
    tcl_info = emit_sources_tcl(
        M2M_STAGE / "CORE" / "CORE-R6.xpr",
        STAGE_ROOT / "m2m_sources.tcl",
    )

    manifest = {
        "phase": "phase-e",
        "revision": REV,
        "psx": psx_info,
        "m2m_source_sha256": m2m_digest,
        "m2m_rom_sha256": rom_sha256,
        "m2m_rom_bytes": rom_size,
        **tcl_info,
    }
    (STAGE_ROOT / "stage_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(
        f"Staged Phase E cleanly: psx={psx_info['psx_files']} files, "
        f"m2m={tcl_info['m2m_source_files']} files, rom={rom_size} bytes (sha256={rom_sha256[:12]})"
    )


if __name__ == "__main__":
    stage_m2m()
