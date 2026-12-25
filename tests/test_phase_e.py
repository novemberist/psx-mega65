"""Independent regression checks for Phase E RTL/flow safety, E1/E2 simulations, Vivado full-chip closure, and CDC audit."""
import ast
import csv
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-e"
RES = ROOT / "results" / "phase-e"
SIM = RES / "sim"
VDIR = RES / "vivado" / "e_r6_sdr110_bm3"


def read_tsv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def parse_kv_line(txt: str, prefix: str) -> dict[str, str]:
    m = re.search(rf"(?m)^{re.escape(prefix)},(.*)$", txt)
    assert m is not None, f"Missing {prefix} line"
    return dict(item.split("=", 1) for item in m.group(1).split(","))


class PhaseEFlowAndHygieneTest(unittest.TestCase):
    def test_no_bitstream_or_hardware_commands_in_phase_e(self):
        scripts = [*PHASE.rglob("*.tcl"), *PHASE.rglob("*.sh"), *PHASE.rglob("*.py")]
        self.assertGreaterEqual(len(scripts), 8)
        forbidden_re = (
            r"\b("
            + "|".join(
                [
                    "write_" + "bitstream",
                    "connect_" + "hw_server",
                    "program_" + "hw_devices",
                    "open_" + "hw_target",
                    "create_" + "hw_cfgmem",
                ]
            )
            + r")\b"
        )
        for path in scripts:
            text = path.read_text()
            self.assertNotRegex(text, forbidden_re, msg=f"Disallowed hardware command in {path}")

    def test_no_local_fixture_strings_in_phase_e(self):
        forbidden = ("test" + "data", "sc" + "ph5502", "bapho" + "met")
        targets = [
            p
            for base in (PHASE, RES)
            for p in base.rglob("*")
            if p.is_file()
        ]
        targets.append(Path(__file__))
        self.assertGreater(len(targets), 15)
        for path in targets:
            lower = path.read_text(errors="ignore").lower()
            for tok in forbidden:
                self.assertNotIn(tok, lower, msg=f"Forbidden fixture token {tok!r} in {path}")
        for doc in (ROOT / "README.md", RES / "README.md", RES / "summary.json"):
            self.assertNotIn("/home/", doc.read_text(), msg=f"Hardcoded host path in {doc}")

    def test_flow_hardening_guards(self):
        rev_txt = (PHASE / "flow" / "review.tcl").read_text()
        self.assertIn("reg_violation", rev_txt)
        self.assertIn("u44_io_violation", rev_txt)
        self.assertIn("error \"Timing violation", rev_txt)

        run_txt = (PHASE / "flow" / "run_r6_build.sh").read_text()
        self.assertIn("d_psx_core_ooc.sha256", run_txt)
        self.assertIn("CUR_OOC_HASH", run_txt)
        self.assertIn("flock -n", run_txt)
        self.assertIn("mega65_r6_routed.previous.dcp", run_txt)
        # done.txt may only appear after the review and the source re-check
        self.assertLess(run_txt.index("review.tcl"), run_txt.index("sources changed while the build"))
        self.assertLess(run_txt.index("sources changed while the build"), run_txt.index('"$REPORTS_DIR/done.txt"\n\necho'))
        for gate in ("report_route_status", "report_drc", "report_bus_skew", "check_core_cdc", "Missing clock"):
            self.assertIn(gate, rev_txt)
        self.assertIn("report_cdc -details", (PHASE / "flow" / "cdc_gate.tcl").read_text())

        bld_txt = (PHASE / "flow" / "build_r6.tcl").read_text()
        # Critical CDC paths have to stop the build before place & route
        self.assertLess(bld_txt.index("crossings.tcl"), bld_txt.index("check_core_cdc"))
        self.assertLess(bld_txt.index("check_core_cdc"), bld_txt.index("place_design"))
        self.assertIn("Post-route timing summary failed", bld_txt)
        self.assertIn("tns_fail != 0", bld_txt)
        self.assertIn("file delete -force [file join $reports_dir done.txt] [file join $reports_dir endpoints.tsv]", bld_txt)

        st_txt = (PHASE / "flow" / "stage_m2m.py").read_text()
        self.assertIn("joystick_5v_disable_o <= core_db9_5v_disable", st_txt)

        tree = ast.parse(st_txt)
        fn_node = next(
            n for n in tree.body
            if isinstance(n, ast.FunctionDef) and n.name == "_parse_optm_items_len"
        )
        ns = {"re": re}
        exec(compile(ast.Module(body=[fn_node], type_ignores=[]), str(PHASE / "flow" / "stage_m2m.py"), "exec"), ns)
        sample_cfg = (
            'constant OPTM_ITEMS : string := -- lead;comment "x;y"\n'
            '  "a;b" & -- "skip;me"\n'
            '  "c""d;e";\n'
        )
        self.assertEqual(ns["_parse_optm_items_len"](sample_cfg), len('a;bc"d;e'))

    def test_spu_irq_trigger_debug_input_is_off(self):
        # MiSTer debug button: a constant '1' would keep forcing the SPU IRQ flag
        for path in (ROOT / "phase-c/rtl/c_psx_core.vhd", ROOT / "phase-d/rtl/d_psx_core.vhd"):
            self.assertRegex(path.read_text(), r"(?i)SPUIRQTrigger\s*=>\s*'0'", msg=path.name)


class PhaseESimulationLogsTest(unittest.TestCase):
    def test_rtl_fixes_log(self):
        txt = (SIM / "rtl_fixes.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(FAIL:|ERROR:|Fatal:)", txt), [])
        for tag in ("T1a", "T1b/T1d", "T1c", "T2", "T3", "T3b", "T4", "T5", "T6a", "T6b", "T6c", "T6d", "T6e"):
            self.assertRegex(txt, rf"(?m)^PASS {re.escape(tag)}:")
        self.assertIn("ALL_RTL_FIXES_PASSED", txt)

    def test_e1_pad_log(self):
        txt = (SIM / "e1_pad.log").read_text()
        m = re.search(r"(?m)^PASS e1_pad (.*)$", txt)
        self.assertIsNotNone(m)
        kv = dict(item.split("=", 1) for item in m.group(1).split())
        self.assertEqual(kv["keys"], "25")
        self.assertEqual(kv["joy1"], "ok")
        self.assertEqual(kv["osd_lock"], "ok")
        self.assertEqual(kv["combo"], "4028")
        self.assertEqual(kv["remap"], "ok")
        self.assertEqual(kv["lock_keys"], "ok")
        self.assertIn("ALL_E1_PAD_PASSED", txt)

    def test_e1_mouse_log_and_source(self):
        self.assertTrue((PHASE / "rtl" / "e1_mouse_decoder.sv").is_file())
        txt = (SIM / "e1_mouse.log").read_text()
        m = re.search(r"(?m)^PASS e1_mouse (.*)$", txt)
        self.assertIsNotNone(m)
        kv = dict(item.split("=", 1) for item in m.group(1).split())
        self.assertEqual(kv["pot1351"], "ok")
        self.assertEqual(kv["amiga_quad"], "ok")
        self.assertEqual(kv["lock"], "ok")
        self.assertEqual(kv["wdt"], "ok")
        self.assertEqual(kv["speed"], "ok")
        self.assertIn("ALL_E1_MOUSE_PASSED", txt)
        summary = json.loads((RES / "summary.json").read_text())
        self.assertTrue(summary["e1_mouse"]["all_passed"])

    def test_e1_vram_bridge_log(self):
        txt = (SIM / "e1_vram_bridge.log").read_text()
        rows = re.findall(r"(?m)^PASS bridge_tb (.*)$", txt)
        self.assertEqual(len(rows), 2)
        seen_modes = set()
        for row in rows:
            kv = dict(item.split("=", 1) for item in row.split())
            self.assertEqual(kv["mhz"], "110")
            self.assertEqual(kv["writes"], "1675")
            self.assertEqual(kv["reads"], "11169")
            self.assertGreater(float(kv["cpu_MB_s"]), 45.0)
            seen_modes.add(kv["bank_mode"])
        self.assertEqual(seen_modes, {"0", "3"})
        self.assertIn("PASS negative control caught injected mismatch", txt)
        self.assertIn("ALL_E1_VRAM_BRIDGE_PASSED", txt)

    def test_e2_qnice_log(self):
        txt = (SIM / "e2_qnice.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_E2_QNICE")
        self.assertEqual(kv["bios_crc"], "53954734")
        self.assertEqual(kv["neg_crc"], "d711fbf2")
        self.assertEqual(kv["magic"], "d4505001")
        self.assertEqual(kv["flags"], "ff")
        self.assertEqual(kv["pad"], "bfd7")
        self.assertEqual(kv["gte"], "1400")
        self.assertEqual(kv["cd"], "30444301")
        self.assertEqual(kv["mc"], "a6a7a4a5")
        self.assertEqual(kv["cd_misses"], "0")
        self.assertGreaterEqual(int(kv["aud_valid"]), 300)
        self.assertGreaterEqual(int(kv["aud_nz"]), 50)
        self.assertEqual(kv["aud_under"], "0")
        self.assertEqual(kv["mc_gen"], "1")
        self.assertEqual(kv["mc_crc"], "a17230d7")
        self.assertEqual(kv["px"], "76800")
        self.assertEqual(kv["lines"], "240")
        self.assertEqual(kv["tap_crc"], "010bbc33")
        self.assertIn("ALL_E2_QNICE_PASSED", txt)

    def test_e3_firmware_log_and_sources(self):
        cfg_txt = (PHASE / "m2m" / "config.vhd").read_text()
        self.assertIn("OPTM_SIZE         : natural := 59;", cfg_txt)
        self.assertIn("WELCOME_ACTIVE    : boolean := false;", cfg_txt)
        self.assertIn("HDMI: Sharp Scaling", cfg_txt)
        self.assertIn("Mouse Speed: 1.5x", cfg_txt)
        mega_txt = (PHASE / "m2m" / "mega65.vhd").read_text()
        self.assertIn("mouse_speed_i", mega_txt)
        m2m_rom_txt = (PHASE / "m2m" / "m2m-rom" / "m2m-rom.asm").read_text()
        self.assertIn("PSX_PREP_START", m2m_rom_txt)
        self.assertIn("PSX_OSM_SEL_POST", m2m_rom_txt)
        fw_txt = (PHASE / "m2m" / "m2m-rom" / "psx_firmware.asm").read_text()
        for sym in (
            "PSX_F32_RD_BLK", "PSX_F32_WR_BLK", "PSX_LOAD_BIOS", "PSX_INIT_MC",
            "PSX_FLUSH_MC", "PSX_OPEN_CD", "PSX_SERVICE_TICK",
            "PSX_SYNC_MOUSE", "PSX_REMAP_UI", "PSX_RM_STATUS",
            "PSX_LOAD_KEYS", "PSX_SAVE_KEYS", "_PSX_PS_WARM", "PSX_VERBOSE_CD",
        ):
            self.assertIn(sym, fw_txt)

        txt = (SIM / "e3_firmware.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_E3_FIRMWARE")
        self.assertEqual(kv["bios_crc"], "53954734")
        self.assertEqual(kv["toc"], "499")
        self.assertEqual(kv["lba180_crc"], "bf5a27e7")
        self.assertEqual(kv["mc_gen"], "1")
        self.assertEqual(kv["mc_crc"], "585764d6")
        self.assertIn("E3_SD_WRITE lba=1067", txt)
        self.assertIn("E3_SD_WRITE_CRC wr_cnt=256 lba=1067 crc=585764d6", txt)
        self.assertIn("Missing /psx/bios.bin", txt)
        self.assertIn("E101", txt)
        self.assertIn("PASS_E3_NEG_NO_BIOS,reset_kept=1,uart_err=1", txt)
        self.assertIn("[E3_TB] HELP menu opened and closed cleanly", txt)
        self.assertIn("ALL_E3_FIRMWARE_PASSED", txt)
        fault_txt = (SIM / "e3_sd_fault.log").read_text()
        self.assertIn("E3_SD_FAULT read_lba=", fault_txt)
        self.assertIn("E3_SD_FAULT write=", fault_txt)
        self.assertIn("E3_SD_RECOVERED", fault_txt)

        for tb_name in ("e3_firmware_tb.sv", "e4_boot_tb.sv"):
            tb_txt = (PHASE / "sim" / tb_name).read_text()
            self.assertNotIn("/home/", tb_txt, msg=f"Hardcoded host path in {tb_name}")

        summary = json.loads((RES / "summary.json").read_text())
        self.assertTrue(summary["e3_firmware"]["all_passed"])
        self.assertEqual(summary["stage"]["m2m_rom_bytes"], summary["e3_firmware"]["rom_bytes"])
        self.assertEqual(summary["stage"]["m2m_rom_sha256"], summary["e3_firmware"]["rom_sha256"])
        self.assertEqual(summary["e3_firmware"]["bios_crc"], kv["bios_crc"])
        self.assertEqual(summary["e3_firmware"]["lba180_crc"], kv["lba180_crc"])
        self.assertEqual(summary["e3_firmware"]["mc_crc"], kv["mc_crc"])

    def test_e4_joint_boot_log_and_summary(self):
        txt = (SIM / "e4_boot.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_E4_JOINT_BOOT")
        self.assertEqual(kv["bios_crc"], "53954734")
        self.assertEqual(kv["flags"], "ff")
        self.assertEqual(kv["cd"], "30444301")
        self.assertEqual(kv["mc"], "a6a7a4a5")
        self.assertGreaterEqual(int(kv["cd_misses"]), 1)
        self.assertEqual(kv["mc_gen"], "1")
        self.assertEqual(kv["mc_crc"], "a17230d7")
        self.assertIn("E3_SD_WRITE_CRC wr_cnt=256 lba=1067 crc=a17230d7", txt)
        self.assertIn("ALL_E4_JOINT_BOOT_PASSED", txt)

        summary = json.loads((RES / "summary.json").read_text())
        self.assertTrue(summary["e4_joint_boot"]["all_passed"])
        self.assertEqual(summary["e4_joint_boot"]["bios_crc"], kv["bios_crc"])
        self.assertEqual(summary["e4_joint_boot"]["flags"], kv["flags"])
        self.assertEqual(summary["e4_joint_boot"]["mc_crc"], kv["mc_crc"])
        self.assertGreaterEqual(summary["e4_joint_boot"]["cd_misses"], 1)


class PhaseEVivadoClosureTest(unittest.TestCase):
    def test_full_chip_closure_and_summary_match(self):
        done = (VDIR / "done.txt").read_text().strip()
        self.assertEqual(done, "mega65_r6 mhz=110 bank_mode=3 part=xc7a200tfbg484-2 io_valid=1")

        # Setup / Hold / Pulse-Width summary from timing.rpt & timing_min.rpt
        t_txt = (VDIR / "timing.rpt").read_text()
        m_sum = re.search(
            r"^\s*([-\d.]+)\s+([-\d.]+)\s+(\d+)\s+(\d+)\s+([-\d.]+)\s+([-\d.]+)\s+(\d+)\s+(\d+)\s+([-\d.]+)\s+([-\d.]+)\s+(\d+)\s+(\d+)\s*$",
            t_txt,
            re.M,
        )
        self.assertIsNotNone(m_sum, "Could not parse Design Timing Summary in timing.rpt")
        wns, tns, tns_fail, tns_tot = float(m_sum.group(1)), float(m_sum.group(2)), int(m_sum.group(3)), int(m_sum.group(4))
        whs, ths, ths_fail, ths_tot = float(m_sum.group(5)), float(m_sum.group(6)), int(m_sum.group(7)), int(m_sum.group(8))
        wpws, tpws, tpws_fail, tpws_tot = float(m_sum.group(9)), float(m_sum.group(10)), int(m_sum.group(11)), int(m_sum.group(12))
        self.assertGreaterEqual(wns, 0.0)
        self.assertGreaterEqual(whs, 0.0)
        self.assertGreaterEqual(wpws, 0.0)
        self.assertEqual(tns_fail, 0)
        self.assertEqual(ths_fail, 0)
        self.assertEqual(tpws_fail, 0)

        # Endpoints TSV
        ep = read_tsv(VDIR / "endpoints.tsv")
        self.assertEqual([r for r in ep if r["group"] in {"reg_violation", "u44_io_violation"}], [])
        ep_map = {(r["group"], r["mode"]): float(r["SLACK"]) for r in ep if r["SLACK"]}
        for io_grp in ("u44_in", "u44_out"):
            self.assertGreater(ep_map[(io_grp, "max")], 0.0)
            self.assertGreater(ep_map[(io_grp, "min")], 0.0)
        for dom in ("clk", "qnice_clk", "hr_clk", "audio_clk", "hdmi_clk", "psx1", "psx2", "psx3", "pixel", "u44_logic"):
            self.assertGreater(ep_map[(f"reg_{dom}", "max")], 0.0)
            self.assertGreater(ep_map[(f"reg_{dom}", "min")], 0.0)
        self.assertGreaterEqual(ep_map[("reg_u44_logic", "max")], 0.200)

        # Route status
        route_txt = (VDIR / "route_status.rpt").read_text()
        self.assertRegex(route_txt, r"# of nets with routing errors\.+\s*:\s*0\b")
        m_routable = re.search(r"# of routable nets\.+\s*:\s*(\d+)", route_txt)
        m_routed = re.search(r"# of fully routed nets\.+\s*:\s*(\d+)", route_txt)
        self.assertIsNotNone(m_routable)
        self.assertIsNotNone(m_routed)
        self.assertEqual(m_routable.group(1), m_routed.group(1))

        # Bus skew
        skew_txt = (VDIR / "bus-skew.rpt").read_text()
        self.assertNotIn("VIOLATED", skew_txt)
        skew_met = len(re.findall(r"Slack \(MET\)", skew_txt))
        self.assertGreater(skew_met, 0)

        # 48/48 DQ IOB packing
        dq_rows = read_tsv(VDIR / "dq-registers.tsv")
        self.assertEqual(len(dq_rows), 48)
        self.assertEqual(sum(1 for r in dq_rows if r["bel"] == "ILOGICE2.IFF"), 16)
        self.assertEqual(sum(1 for r in dq_rows if r["bel"] == "OLOGICE2.OUTFF"), 16)
        self.assertEqual(sum(1 for r in dq_rows if r["bel"] == "OLOGICE2.TFF"), 16)

        # Ignored exceptions (0 inside CORE/ or phase-e; skip Vivado Command header line)
        exc_rows = [
            ln for ln in (VDIR / "exceptions.rpt").read_text().splitlines()
            if re.match(r"^\d+\s+", ln)
        ]
        self.assertEqual(len(exc_rows), 3)
        for row in exc_rows:
            self.assertNotIn("CORE/", row)
            self.assertNotIn("phase-e", row)
            self.assertIn("src_arst", row)

        # DRC check: 0 Errors / Critical Warnings, and 0 REQP-1580 / REQP-1839 / REQP-1840
        drc_txt = (VDIR / "drc.rpt").read_text()
        self.assertEqual(re.findall(r"^\|\s*[A-Z0-9-]+\s*\|\s*(?:Error|Critical Warning)\b", drc_txt, re.M), [])
        for code in ("REQP-1580", "REQP-1839", "REQP-1840"):
            self.assertNotIn(code, drc_txt)

        # CDC audit: 0 Critical inside CORE/, 0 boundary criticals, 0 CDC-7 touching CORE/, 0 sd_cd_i CDC-1
        cdc_lines = (VDIR / "cdc.rpt").read_text().splitlines()
        crit_rows = [ln for ln in cdc_lines if re.match(r"^\s*\d+\s+CDC-\d+\s+Critical\b", ln)]
        self.assertEqual([ln for ln in crit_rows if ln.count("CORE/") >= 2], [])
        boundary_rows = [ln for ln in crit_rows if ln.count("CORE/") == 1]
        self.assertEqual(boundary_rows, [])
        self.assertEqual([ln for ln in crit_rows if "CDC-7" in ln and "CORE/" in ln], [])
        self.assertEqual([ln for ln in crit_rows if "sd_cd_i" in ln or "sd2_cd_i" in ln], [])
        self.assertEqual([ln for ln in crit_rows if "rst_pipe_reg" in ln], [])

        # Methodology audit: 0 LUTAR-1 involving i_ascal / reset_na
        meth_txt = (VDIR / "route" / "methodology.rpt").read_text()
        self.assertIsNone(re.search(r"LUTAR-1[^\n]*\n(?:.*\n){0,4}.*(?:ascal|reset_na)", meth_txt))

        # SD-SPI I/O timing: all 10 SD ports absent from HIGH no_input_delay / no_output_delay
        ct_txt = (VDIR / "check-timing.rpt").read_text()
        sd_ports = {
            "sd_clk_o", "sd_mosi_o", "sd_reset_o", "sd_miso_i", "sd_cd_i",
            "sd2_clk_o", "sd2_mosi_o", "sd2_reset_o", "sd2_miso_i", "sd2_cd_i",
        }
        m_high_in = re.search(r"There are \d+ input ports with no input delay specified\. \(HIGH\)(.*?)(?=There are |\Z)", ct_txt, re.S)
        m_high_out = re.search(r"There are \d+ ports with no output delay specified\. \(HIGH\)(.*?)(?=There are |\Z)", ct_txt, re.S)
        self.assertIsNotNone(m_high_in)
        self.assertIsNotNone(m_high_out)
        high_ports = set(m_high_in.group(1).split()) | set(m_high_out.group(1).split())
        self.assertEqual(sd_ports & high_ports, set())

        # Utilization
        util_txt = (VDIR / "route" / "utilization.rpt").read_text()
        m_lut = re.search(r"\|\s*Slice LUTs\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|", util_txt)
        m_ff = re.search(r"\|\s*Slice Registers\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|", util_txt)
        m_bram = re.search(r"\|\s*Block RAM Tile\s*\|\s*([\d.]+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|", util_txt)
        m_dsp = re.search(r"\|\s*DSPs\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|", util_txt)
        self.assertTrue(all((m_lut, m_ff, m_bram, m_dsp)))
        self.assertLessEqual(float(m_bram.group(1)), float(m_bram.group(2)))

        # Compare summary.json against raw reports
        summary = json.loads((RES / "summary.json").read_text())
        self.assertTrue(summary["rtl_fixes"]["all_passed"])
        self.assertEqual(summary["vivado"]["drc"], {"errors": 0, "critical_warnings": 0})
        self.assertEqual(summary["vivado"]["p1_hardening"]["reqp_1580"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["reqp_1839"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["reqp_1840"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["vivado_12_4739"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["sd_ports_unconstrained_high"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["sd_cd_cdc1"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["ascal_lutar1"], 0)
        self.assertEqual(summary["vivado"]["p1_hardening"]["core_boundary_cdc7"], 0)
        self.assertAlmostEqual(summary["vivado"]["p1_hardening"]["u44_logic_wns_ns"], ep_map[("reg_u44_logic", "max")], places=3)
        self.assertEqual(summary["vivado"]["done"], done)
        self.assertFalse(summary["vivado"]["bitstream_generated"])
        self.assertAlmostEqual(summary["vivado"]["timing"]["wns_ns"], wns, places=3)
        self.assertAlmostEqual(summary["vivado"]["timing"]["whs_ns"], whs, places=3)
        self.assertAlmostEqual(summary["vivado"]["timing"]["wpws_ns"], wpws, places=3)
        self.assertEqual(summary["vivado"]["timing"]["tns_total_endpoints"], tns_tot)
        self.assertEqual(summary["vivado"]["timing"]["ths_total_endpoints"], ths_tot)
        self.assertEqual(summary["vivado"]["timing"]["tpws_total_endpoints"], tpws_tot)
        self.assertAlmostEqual(summary["vivado"]["endpoints"]["u44_in_max_ns"], ep_map[("u44_in", "max")], places=3)
        self.assertAlmostEqual(summary["vivado"]["endpoints"]["u44_in_min_ns"], ep_map[("u44_in", "min")], places=3)
        self.assertAlmostEqual(summary["vivado"]["endpoints"]["u44_out_max_ns"], ep_map[("u44_out", "max")], places=3)
        self.assertAlmostEqual(summary["vivado"]["endpoints"]["u44_out_min_ns"], ep_map[("u44_out", "min")], places=3)
        self.assertEqual(summary["vivado"]["routing"]["routable_nets"], int(m_routable.group(1)))
        self.assertEqual(summary["vivado"]["routing"]["routing_errors"], 0)
        self.assertEqual(summary["vivado"]["bus_skew"]["met"], skew_met)
        self.assertEqual(summary["vivado"]["bus_skew"]["violated"], 0)
        self.assertEqual(summary["vivado"]["dq_iob"]["total"], 48)
        self.assertEqual(summary["vivado"]["cdc"]["total_critical_rows"], len(crit_rows))
        self.assertEqual(summary["vivado"]["cdc"]["intra_core_critical"], 0)
        self.assertEqual(summary["vivado"]["cdc"]["core_boundary_critical"], len(boundary_rows))
        self.assertEqual(summary["vivado"]["utilization"]["slice_luts"]["used"], int(m_lut.group(1)))
        self.assertEqual(summary["vivado"]["utilization"]["slice_registers"]["used"], int(m_ff.group(1)))
        self.assertAlmostEqual(summary["vivado"]["utilization"]["bram_tiles"]["used"], float(m_bram.group(1)), places=1)
        self.assertEqual(summary["vivado"]["utilization"]["dsps"]["used"], int(m_dsp.group(1)))
        self.assertTrue(summary["xc7a200t_headroom"]["full_chip_closed"])


if __name__ == "__main__":
    unittest.main()
