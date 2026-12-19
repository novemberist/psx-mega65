"""Independent regression checks for Phase C RTL/flow safety, C2 bridge, XSim cold-boot, Vivado closure, and CDC audit."""
import csv
import json
from pathlib import Path
import re
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-c"
RES = ROOT / "results" / "phase-c"
SIM = RES / "sim"
VDIR = RES / "vivado" / "c_sdr110_bm3"


def read_tsv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


class PhaseCFlowAndSafetyTest(unittest.TestCase):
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

    def test_mini_bios_assembler_self_test(self):
        proc = subprocess.run(
            [sys.executable, str(PHASE / "sim" / "gen_mini_bios.py"), "--self-test"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertIn("SELFTEST_OK words=512", proc.stdout)


class PhaseCSimulationLogsTest(unittest.TestCase):
    def test_c2_cpu_bridge_log(self):
        txt = (SIM / "c2_bridge.log").read_text()
        self.assertRegex(txt, r"(?m)^PASS cpu_bridge_tb mhz=110 bank_mode=3 vram_checks=\d+ idle=1$")
        self.assertIn("PASS negative control caught injected mismatch", txt)
        self.assertIn("ALL_C2_BRIDGE_PASSED", txt)

    def test_c4_coldboot_xsim_log(self):
        txt = (SIM / "coldboot.log").read_text()
        self.assertEqual(re.findall(r"(?m)^Error:", txt), [])
        m = re.search(r"(?m)^PASS_COLDBOOT,(.*)$", txt)
        self.assertIsNotNone(m, "Missing PASS_COLDBOOT summary line")
        kv = dict(item.split("=", 1) for item in m.group(1).split(","))
        self.assertEqual(kv["magic"], "c01db007")
        self.assertEqual(kv["flags"], "7f")
        self.assertEqual(kv["pad"], "bfd7")
        self.assertEqual(kv["gte"], "1400")
        self.assertGreaterEqual(int(kv["icache"]), 1)
        self.assertGreaterEqual(int(kv["spu_wr"]), 8)
        self.assertGreaterEqual(int(kv["spu_rd"]), 8)
        self.assertGreaterEqual(int(kv["dma_wr"]), 1)
        self.assertGreaterEqual(int(kv["dma_rd"]), 1)
        self.assertEqual(kv["px"], "76800")
        self.assertEqual(kv["lines"], "240")
        self.assertEqual(kv["nonblack"], "76800")
        self.assertEqual(kv["crc"], "010bbc33")
        self.assertEqual(kv["bg"], "102131")
        self.assertEqual(kv["red"], "ff0000")
        self.assertEqual(kv["grn"], "00ff00")
        self.assertEqual(kv["blu"], "0000ff")
        self.assertEqual(kv["yel"], "ffff00")
        self.assertEqual(kv["tri"], "525252")
        self.assertLessEqual(int(kv["max_gap"]), 858)
        self.assertIn("Exiting xsim", txt)


class PhaseCVivadoAndAuditTest(unittest.TestCase):
    def test_vivado_ooc_closure_and_cdc(self):
        self.assertEqual((VDIR / "done.txt").read_text().strip(), "c_subsystem mhz=110 bank_mode=3 part=xc7a200tfbg484-2")
        self.assertIn("No ignored timing exceptions found.", (VDIR / "ignored.rpt").read_text())

        skew_txt = (VDIR / "skew.rpt").read_text()
        self.assertNotIn("VIOLATED", skew_txt)
        self.assertEqual(len(re.findall(r"Slack \(MET\)", skew_txt)), 12)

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
        self.assertAlmostEqual(headroom["bram_tiles_free"], util["bram_tiles"]["avail"] - util["bram_tiles"]["used"], places=2)
        self.assertTrue(headroom["usable_psx_core_realistic"])


if __name__ == "__main__":
    unittest.main()
