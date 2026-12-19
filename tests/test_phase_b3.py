"""Independent regression checks for Phase B3 RTL/flow safety, RGB & scaler simulations, Vivado closure, and CDC audit."""
import csv
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-b3"
RES = ROOT / "results" / "phase-b3"
SIM = RES / "sim"


def read_csv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f))


def read_tsv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


class PhaseB3FlowAndSafetyTest(unittest.TestCase):
    def test_no_board_or_bitstream_commands_and_explicit_cdc(self):
        scripts = [*PHASE.rglob("*.sh"), *PHASE.rglob("*.tcl")]
        self.assertGreaterEqual(len(scripts), 6)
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


class PhaseB3SimulationLogsTest(unittest.TestCase):
    def test_native_rgb_cosim_results(self):
        rows = read_csv(RES / "rgb_sim.csv")
        self.assertEqual(len(rows), 5)
        by_case = {r["case"]: r for r in rows}

        self.assertEqual(by_case["sdram_240p"]["crc"], by_case["golden_240p"]["crc"])
        self.assertEqual(by_case["sdram_240p"]["crc"], "373b6b2d")
        self.assertGreaterEqual(float(by_case["sdram_240p"]["cpu_MB_s"]), 31.68)

        self.assertEqual(by_case["sdram_480i"]["crc_even"], by_case["golden_480i"]["crc_even"])
        self.assertEqual(by_case["sdram_480i"]["crc_odd"], by_case["golden_480i"]["crc_odd"])
        self.assertEqual(by_case["sdram_480i"]["crc_even"], "1a5ffebc")
        self.assertEqual(by_case["sdram_480i"]["crc_odd"], "1ee2271d")
        self.assertGreaterEqual(float(by_case["sdram_480i"]["cpu_MB_s"]), 47.52)

        self.assertEqual(by_case["sdram_switch"]["crc"], "373b6b2d")
        self.assertGreaterEqual(float(by_case["sdram_switch"]["cpu_MB_s"]), 47.52)

        for r in rows:
            log_text = (SIM / f"rgb_{r['case']}.log").read_text()
            self.assertIn("PASS_RGB,", log_text)
            self.assertLess(float(r["max_scanout_us"]), 63.555)
            self.assertLessEqual(int(r["peak_debt"]), 8)

    def test_scaler_and_hyperram_results(self):
        rows = read_csv(RES / "scaler_sim.csv")
        self.assertEqual(len(rows), 4)
        by_case = {r["case"]: r for r in rows}

        expected_inter = {
            "scaler_240p_24bpp": "0",
            "scaler_480i_24bpp": "1",
            "scaler_480i_16bpp": "1",
            "scaler_switch_24bpp": "0",
        }
        for name, exp_i in expected_inter.items():
            r = by_case[name]
            log_text = (SIM / f"{name}.log").read_text()
            self.assertIn("PASS_SCALER,", log_text)
            self.assertEqual(r["act_px"], "921600")
            self.assertEqual(r["lines"], "720")
            self.assertEqual(r["nonblack"], "691200")
            self.assertEqual(r["i_inter"], exp_i)
            self.assertEqual(r["max_burst"], "64")
            self.assertLess(float(r["hr_tot_MB_s"]), 140.0)


class PhaseB3VivadoAndAuditTest(unittest.TestCase):
    def test_vivado_ooc_closure_and_full_system_budget(self):
        summary = json.loads((RES / "summary.json").read_text())
        self.assertEqual(summary["part"], "xc7a200tfbg484-2")
        self.assertEqual(len(summary["rgb_sim"]), 5)
        self.assertEqual(len(summary["scaler_sim"]), 4)

        vdir = RES / "vivado" / "b3_sdr110_bm3"
        self.assertIn("xc7a200tfbg484-2", (vdir / "done.txt").read_text())
        self.assertIn("No ignored timing exceptions found.", (vdir / "ignored.rpt").read_text())

        skew_txt = (vdir / "skew.rpt").read_text()
        self.assertNotIn("VIOLATED", skew_txt)
        self.assertEqual(len(re.findall(r"Slack \(MET\)", skew_txt)), 6)

        check_txt = (vdir / "check.rpt").read_text()
        for item in (
            "checking no_clock (0)",
            "checking constant_clock (0)",
            "checking unconstrained_internal_endpoints (0)",
            "checking loops (0)",
            "checking latch_loops (0)",
        ):
            self.assertIn(item, check_txt, f"Missing {item} in check.rpt")

        ep = read_tsv(vdir / "endpoints.tsv")
        self.assertEqual([r for r in ep if r["group"] == "reg_violation"], [])
        ep_map = {(r["group"], r["mode"]): float(r["SLACK"]) for r in ep if r["SLACK"]}
        for domain in (
            "reg_reference",
            "reg_psx1",
            "reg_psx2",
            "reg_pixel",
            "reg_sdr",
            "reg_hr_clk",
            "reg_hdmi_clk",
        ):
            self.assertGreater(ep_map[(domain, "max")], 0.0, f"{domain} setup <= 0")
            self.assertGreater(ep_map[(domain, "min")], 0.0, f"{domain} hold <= 0")
        for pair in ("reg_psx2_sdr", "reg_sdr_psx2", "reg_pixel_hr_clk", "reg_hr_clk_pixel", "reg_pixel_hdmi_clk", "reg_hdmi_clk_pixel", "reg_hr_clk_hdmi_clk", "reg_hdmi_clk_hr_clk"):
            self.assertGreater(ep_map[(pair, "max")], 0.0, f"{pair} setup <= 0")
        self.assertGreater(ep_map[("launch_cpu", "max")], 0.0)
        self.assertGreater(ep_map[("capture_cpu", "max")], 0.0)

        cdc = summary["vivado"]["cdc"]
        self.assertNotIn("CDC-11", cdc["by_rule"])
        self.assertEqual(len(cdc["critical_rows"]), 8)
        for row in cdc["critical_rows"]:
            self.assertTrue(
                row["to"].startswith("u_scaler/i_ascal/"),
                f"Unexpected Critical CDC destination outside ascal: {row}",
            )

        budget = summary["full_system_budget"]
        self.assertLess(budget["b3_ooc_slice_luts_used"] / budget["b3_ooc_slice_luts_avail"], 0.20)
        self.assertLess(budget["b3_ooc_bram_tiles_used"] / budget["b3_ooc_bram_tiles_avail"], 0.15)
        cmt = budget["clock_management_tiles"]
        self.assertLessEqual(cmt["total_mmcme2_planned"], cmt["total_mmcme2_avail"])
        self.assertLessEqual(cmt["total_plle2_planned"], cmt["total_plle2_avail"])

        audit = summary["cdc_audit"]
        self.assertTrue(audit["ascal_crossings"]["all_criticals_inside_m2m_ascal"])
        self.assertEqual(audit["hdmi_reqp_1580"]["count_in_m2m_demo"], 8)
        self.assertEqual(audit["hyperram_rx_rwds"]["idelaye2_value"], 20)


if __name__ == "__main__":
    unittest.main()
