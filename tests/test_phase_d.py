"""Independent regression checks for Phase D RTL/flow safety, D1 audio, D2 CD ring/cd_top, D3 memcard, D4 full-system & real-BIOS logs, Vivado closure, and CDC audit."""
import csv
import json
from pathlib import Path
import re
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-d"
RES = ROOT / "results" / "phase-d"
SIM = RES / "sim"
VDIR = RES / "vivado" / "d_sdr110_bm3"


def read_tsv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def parse_kv_line(txt: str, prefix: str) -> dict[str, str]:
    m = re.search(rf"(?m)^{re.escape(prefix)},(.*)$", txt)
    assert m is not None, f"Missing {prefix} line"
    return dict(item.split("=", 1) for item in m.group(1).split(","))


class PhaseDFlowAndAssetsTest(unittest.TestCase):
    def test_no_board_or_bitstream_commands_and_explicit_cdc(self):
        scripts = [*PHASE.rglob("*.sh"), *PHASE.rglob("*.tcl")]
        self.assertGreaterEqual(len(scripts), 10)
        for path in scripts:
            text = path.read_text()
            self.assertNotRegex(
                text,
                r"\b(write_bitstream|connect_hw_server|program_hw_devices|open_hw_target|create_hw_cfgmem)\b",
                msg=f"Disallowed hardware command in {path}",
            )

        crossings = (PHASE / "flow" / "crossings.tcl").read_text()
        self.assertNotRegex(crossings, r"(?m)^\s*(set_clock_groups|set_multicycle_path)\b")
        false_paths = re.findall(r"(?m)^\s*set_false_path\s*(.*)$", crossings)
        self.assertEqual(false_paths, ["-to $all_aclr"])
        self.assertIn("set_max_delay -datapath_only", crossings)
        self.assertIn("set_bus_skew", crossings)

    def test_audio_coeff_hex_and_bios_assembler(self):
        coeff_path = PHASE / "rtl" / "audio_coeff_112.hex"
        lines = coeff_path.read_text().splitlines()
        self.assertEqual(len(lines), 17920)
        self.assertTrue(all(re.fullmatch(r"[0-9a-f]{5}", ln) for ln in lines))

        proc = subprocess.run(
            [sys.executable, str(PHASE / "sim" / "gen_d_bios.py"), "--self-test"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertIn("SELFTEST_OK words=1024", proc.stdout)

    def test_no_local_fixture_strings_in_results_or_phase_d(self):
        forbidden = ("test" + "data", "sc" + "ph5502", "bapho" + "met", ".bin", ".cue")
        for path in [*SIM.glob("*.log"), RES / "summary.json"]:
            lower = path.read_text().lower()
            for tok in forbidden:
                self.assertNotIn(tok, lower, msg=f"Unexpected local asset token {tok!r} in {path}")


class PhaseDSimulationLogsTest(unittest.TestCase):
    def test_d1_audio_log(self):
        txt = (SIM / "d1_audio.log").read_text()
        m = re.search(r"(?m)^PASS d1_audio (.*)$", txt)
        self.assertIsNotNone(m)
        kv = dict(item.split("=", 1) for item in m.group(1).split())
        self.assertEqual(kv["fir_samples"], "4800")
        self.assertEqual(kv["fir_crc"], "89e3dd6d")
        self.assertEqual(kv["nom_under"], "0")
        self.assertEqual(kv["nom_over"], "0")
        self.assertGreaterEqual(int(kv["valid_nom"]), 2300)
        self.assertGreaterEqual(int(kv["valid_resume"]), 600)
        self.assertIn("PASS negative control caught injected mismatch", txt)
        self.assertIn("ALL_D1_AUDIO_PASSED", txt)

    def test_d2_cd_ring_and_cd_top_logs(self):
        ring_txt = (SIM / "d2_cd_ring.log").read_text()
        m = re.search(r"(?m)^PASS d2_cd_ring (.*)$", ring_txt)
        self.assertIsNotNone(m)
        rkv = dict(item.split("=", 1) for item in m.group(1).split())
        self.assertEqual(rkv["toc"], "400")
        self.assertEqual(rkv["seq"], "48")
        self.assertEqual(rkv["miss_seek"], "1")
        self.assertEqual(rkv["gen_inval"], "1")
        self.assertIn("PASS negative control caught injected mismatch", ring_txt)
        self.assertIn("ALL_D2_CD_RING_PASSED", ring_txt)

        top_txt = (SIM / "d2_cd_top.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", top_txt), [])
        tkv = parse_kv_line(top_txt, "PASS_D2_CD_TOP")
        self.assertEqual(tkv["toc"], "400")
        self.assertEqual(tkv["region"], "EU")
        self.assertEqual(tkv["sectors"], "21")
        self.assertEqual(tkv["bytes"], "43008")
        self.assertEqual(tkv["errors"], "0")
        self.assertEqual(tkv["slow"], "0")
        self.assertIn("ALL_D2_CD_TOP_PASSED", top_txt)

    def test_d3_memcard_log(self):
        txt = (SIM / "d3_memcard.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_D3_MEMCARD")
        self.assertEqual(kv["loads"], "128")
        self.assertEqual(kv["saves"], "128")
        self.assertEqual(kv["copy"], "1")
        self.assertEqual(kv["gen"], "1")
        self.assertEqual(kv["crc"], "563088c1")
        self.assertEqual(kv["dirty"], "0")
        self.assertIn("ALL_D3_MEMCARD_PASSED", txt)

    def test_d4_full_system_log(self):
        txt = (SIM / "d_system.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_D_SYSTEM")
        self.assertEqual(kv["magic"], "d4505001")
        self.assertEqual(kv["flags"], "ff")
        self.assertEqual(kv["pad"], "bfd7")
        self.assertEqual(kv["gte"], "1400")
        self.assertEqual(kv["cd"], "30444301")
        self.assertEqual(kv["mc"], "a6a7a4a5")
        self.assertGreaterEqual(int(kv["aud_valid"]), 300)
        self.assertGreaterEqual(int(kv["aud_nz"]), 50)
        self.assertEqual(kv["aud_under"], "0")
        self.assertEqual(kv["mc_gen"], "1")
        self.assertEqual(kv["px"], "76800")
        self.assertEqual(kv["lines"], "240")
        self.assertEqual(kv["crc"], "010bbc33")
        self.assertLessEqual(int(kv["max_gap"]), 858)
        self.assertIn("ALL_D4_SYSTEM_PASSED", txt)

    def test_d4_real_bios_probe_log(self):
        txt = (SIM / "real_bios_probe.log").read_text()
        self.assertEqual(re.findall(r"(?m)^(ERROR:|Fatal:)", txt), [])
        kv = parse_kv_line(txt, "PASS_REAL_BIOS_PROBE")
        self.assertEqual(kv["cyc"], "1200000")
        self.assertGreaterEqual(int(kv["bios_f"]), 20000)
        self.assertGreaterEqual(int(kv["ram_w"]), 4000)
        self.assertGreaterEqual(int(kv["ram_r"]), 16)
        self.assertEqual(kv["reg"], "3")
        self.assertGreaterEqual(int(kv["aud"]), 1000)
        self.assertLessEqual(int(kv["max_gap"]), 858)
        self.assertIn("ALL_D4_REAL_BIOS_PASSED", txt)


class PhaseDVivadoAndAuditTest(unittest.TestCase):
    def test_vivado_ooc_closure_and_cdc(self):
        self.assertEqual(
            (VDIR / "done.txt").read_text().strip(),
            "d_subsystem mhz=110 bank_mode=3 part=xc7a200tfbg484-2",
        )
        self.assertIn("No ignored timing exceptions found.", (VDIR / "ignored.rpt").read_text())

        skew_txt = (VDIR / "skew.rpt").read_text()
        self.assertNotIn("VIOLATED", skew_txt)
        self.assertEqual(len(re.findall(r"Slack \(MET\)", skew_txt)), 18)

        check_txt = (VDIR / "check.rpt").read_text()
        for item in (
            "checking no_clock (0)",
            "checking constant_clock (0)",
            "checking unconstrained_internal_endpoints (0)",
            "checking loops (0)",
            "checking latch_loops (0)",
            "checking no_output_delay (0)",
        ):
            self.assertIn(item, check_txt, f"Missing {item} in check.rpt")

        route_txt = (VDIR / "route.rpt").read_text()
        self.assertRegex(route_txt, r"# of nets with routing errors\.+\s*:\s*0\b")

        ep = read_tsv(VDIR / "endpoints.tsv")
        self.assertEqual([r for r in ep if r["group"] == "reg_violation"], [])
        ep_map = {(r["group"], r["mode"]): float(r["SLACK"]) for r in ep if r["SLACK"]}
        for domain in (
            "reg_reference",
            "reg_psx1",
            "reg_psx2",
            "reg_psx3",
            "reg_pixel",
            "reg_sdr",
            "reg_hr_clk",
            "reg_hdmi_clk",
            "reg_aud_clk",
            "reg_dma_clk",
        ):
            self.assertGreater(ep_map[(domain, "max")], 0.0, f"{domain} setup <= 0")
            self.assertGreater(ep_map[(domain, "min")], 0.0, f"{domain} hold <= 0")

        for pair in (
            "reg_psx1_psx2",
            "reg_psx2_psx1",
            "reg_psx1_psx3",
            "reg_psx3_psx1",
            "reg_psx3_psx2",
            "reg_psx2_sdr",
            "reg_sdr_psx2",
            "reg_psx3_sdr",
            "reg_sdr_psx3",
            "reg_pixel_hr_clk",
            "reg_hr_clk_pixel",
            "reg_pixel_hdmi_clk",
            "reg_hdmi_clk_pixel",
            "reg_hr_clk_hdmi_clk",
            "reg_hdmi_clk_hr_clk",
            "reg_psx1_aud_clk",
            "reg_aud_clk_psx1",
            "reg_psx1_dma_clk",
            "reg_dma_clk_psx1",
        ):
            self.assertGreater(ep_map[(pair, "max")], 0.0, f"{pair} setup <= 0")

        summary = json.loads((RES / "summary.json").read_text())
        self.assertEqual(summary["part"], "xc7a200tfbg484-2")
        self.assertEqual(summary["vivado"]["reg_violations"], 0)
        cdc = summary["vivado"]["cdc"]
        for bad_rule in ("CDC-11", "CDC-10", "CDC-4"):
            self.assertNotIn(bad_rule, cdc["by_rule"])
        self.assertEqual(len(cdc["critical_rows"]), 8)
        for row in cdc["critical_rows"]:
            self.assertTrue(
                row["to"].startswith("u_scaler/i_ascal/"),
                f"Unexpected Critical CDC outside u_scaler/i_ascal/: {row}",
            )

        util = summary["vivado"]["utilization"]
        headroom = summary["xc7a200t_headroom"]
        self.assertEqual(headroom["luts_free"], util["slice_luts"]["avail"] - util["slice_luts"]["used"])
        self.assertAlmostEqual(
            headroom["bram_tiles_free"],
            util["bram_tiles"]["avail"] - util["bram_tiles"]["used"],
            places=2,
        )
        self.assertTrue(headroom["usable_psx_core_realistic"])


if __name__ == "__main__":
    unittest.main()
