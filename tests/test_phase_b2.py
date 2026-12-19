"""Independent regression checks for Phase B2 RTL/flow safety, simulations, deadlines, and Vivado closure."""
import csv
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-b2"
RES = ROOT / "results" / "phase-b2"
SIM = RES / "sim"
MODE11_VALID_CRCS = {"e2fd2162", "0e3c982d"}


def read_csv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f))


def read_tsv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


class PhaseB2FlowAndSafetyTest(unittest.TestCase):
    def test_no_board_or_bitstream_commands_and_explicit_cdc(self):
        scripts = [*PHASE.rglob("*.sh"), *PHASE.rglob("*.tcl")]
        self.assertGreaterEqual(len(scripts), 5)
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
        self.assertEqual(false_paths, ["-to $aclr"])
        self.assertIn("set_max_delay -datapath_only", crossings)
        self.assertIn("set_bus_skew", crossings)


class PhaseB2SimulationLogsTest(unittest.TestCase):
    def test_verilator_bridge_suite(self):
        log = (SIM / "verilator_bridge.log").read_text()
        passes = re.findall(r"^PASS bridge_tb\s+(.*)$", log, re.M)
        self.assertEqual(len(passes), 8)
        for line in passes:
            m = re.search(r"cpu_MB_s=([0-9.]+)", line)
            self.assertIsNotNone(m)
            self.assertGreaterEqual(float(m.group(1)), 47.52)
        self.assertIn("PASS negative control caught injected mismatch", log)
        self.assertNotRegex(log, r"(?m)^%Warning")

    def test_xsim_mode0_cosim(self):
        log = (SIM / "cosim_mode0.log").read_text()
        self.assertIn("ALL_COSIM_MODE0_PASSED", log)
        pass_lines = re.findall(r"^PASS,(?:golden|sdram),.*$", log, re.M)
        self.assertEqual(len(pass_lines), 5)
        for line in pass_lines:
            self.assertIn("crc=c1e6f89e", line)
            self.assertIn("w0=0a020a02", line)
            self.assertIn("w1=0a020a02", line)
            self.assertIn("w2=0a020a02", line)
            if ",sdram," in line:
                m = re.search(r"cpu_MB_s=([0-9.]+)", line)
                self.assertIsNotNone(m)
                self.assertGreaterEqual(float(m.group(1)), 47.52)

    def test_postsynth_110_bm3(self):
        log = (SIM / "postsynth_110_bm3.log").read_text()
        self.assertIn("Exiting xsim", log)
        m = re.search(r"^PASS,postsynth,(.*)$", log, re.M)
        self.assertIsNotNone(m)
        line = m.group(0)
        self.assertIn("mhz=110", line)
        self.assertIn("bank_mode=3", line)
        self.assertIn("crc=c1e6f89e", line)
        self.assertIn("w0=0a020a02", line)
        self.assertIn("w1=0a020a02", line)
        self.assertIn("w2=0a020a02", line)
        cpu = float(re.search(r"cpu_MB_s=([0-9.]+)", line).group(1))
        debt = int(re.search(r"peak_debt=(\d+)", line).group(1))
        self.assertGreaterEqual(cpu, 47.52)
        self.assertLessEqual(debt, 8)


class PhaseB2PerformanceMatricesTest(unittest.TestCase):
    def test_matrices_integrity_and_budgets(self):
        baseline = read_csv(RES / "perf_baseline.csv")
        sweep = read_csv(RES / "perf_bank_sweep.csv")
        final = read_csv(RES / "perf_final_bm3.csv")

        self.assertEqual(len(baseline), 32)
        self.assertEqual(len(sweep), 28)
        self.assertEqual(len(final), 12)

        for name, table, strict_m11 in (
            ("baseline", baseline, False),
            ("sweep", sweep, True),
            ("final", final, True),
        ):
            golden = {}
            for r in table:
                self.assertEqual(r["tag"], "PASS_PERF", f"{name} row failed: {r}")
                self.assertEqual(r["scanout_ok"], "1", f"{name} scanout failed: {r}")
                if int(r["scanout_lines"]) > 0:
                    self.assertLess(float(r["max_scanout_us"]), 63.555)
                target = float(r["target_MB_s"])
                if target > 0.0:
                    self.assertGreaterEqual(float(r["cpu_MB_s"]), 0.99 * target)

                mode = int(r["mode"])
                if r["ideal"] == "1":
                    golden[mode] = r["crc"]
                elif strict_m11 and mode == 11:
                    self.assertIn(r["crc"], MODE11_VALID_CRCS, f"{name} bad M11 CRC: {r}")
                elif mode != 11 or int(r["fields"]) == 0:
                    self.assertEqual(r["crc"], golden[mode], f"{name} CRC mismatch: {r}")

        # Verify final BANK_MODE=3 deadlines and gains over baseline.
        by_key_base = {(int(r["ideal"]), int(r["mode"]), int(r["mhz"]), int(r["bank_mode"])): r for r in baseline}
        by_key_final = {(int(r["ideal"]), int(r["mode"]), int(r["mhz"]), int(r["bank_mode"])): r for r in final}

        m7_110 = by_key_final[(0, 7, 110, 3)]
        m10_110 = by_key_final[(0, 10, 110, 3)]
        m11_110 = by_key_final[(0, 11, 110, 3)]
        m13_100 = by_key_final[(0, 13, 100, 3)]
        m13_110 = by_key_final[(0, 13, 110, 3)]

        self.assertLess(float(m7_110["draw_ms"]), 6.80)
        self.assertEqual(int(m7_110["fields"]), 0)
        self.assertLess(float(m10_110["draw_ms"]), 12.0)
        self.assertEqual(int(m10_110["fields"]), 0)
        self.assertLess(float(m11_110["draw_ms"]), 16.72)
        self.assertEqual(int(m11_110["fields"]), 0)
        self.assertLessEqual(int(m11_110["peak_debt"]), 8)

        # Major improvement vs baseline 100 MHz bm=0 on high-load modes 11 and 13
        base_m11_100 = by_key_base[(0, 11, 100, 0)]
        base_m13_100 = by_key_base[(0, 13, 100, 0)]
        self.assertLess(float(m11_110["draw_ms"]), float(base_m11_100["draw_ms"]))
        self.assertLess(float(m13_100["draw_ms"]), float(base_m13_100["draw_ms"]))
        self.assertLess(float(m13_110["draw_ms"]), float(base_m13_100["draw_ms"]))
        self.assertLess(int(m13_100["peak_debt"]), int(base_m13_100["peak_debt"]))


class PhaseB2VivadoClosureTest(unittest.TestCase):
    def test_vivado_reports_100_and_110(self):
        summary = json.loads((RES / "summary.json").read_text())
        self.assertEqual(summary["perf_baseline_rows"], 32)
        self.assertEqual(summary["perf_bank_sweep_rows"], 28)
        self.assertEqual(len(summary["perf_final_bm3"]), 12)
        self.assertTrue(summary["cosim_mode0"]["passed"])
        self.assertTrue(summary["verilator_bridge"]["negative_control"])

        for tag in ("sdr100_bm3", "sdr110_bm3"):
            vdir = RES / "vivado" / tag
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
                self.assertIn(item, check_txt, f"{tag} check_timing mismatch: {item}")

            cdc_txt = (vdir / "cdc.rpt").read_text()
            self.assertNotIn("Critical", cdc_txt, f"{tag} has Critical CDC entry")

            ep = read_tsv(vdir / "endpoints.tsv")
            self.assertEqual([r for r in ep if r["group"] == "reg_violation"], [])
            ep_map = {(r["group"], r["mode"]): float(r["SLACK"]) for r in ep if r["SLACK"]}
            for domain in ("reg_reference", "reg_psx1", "reg_psx2", "reg_pixel", "reg_sdr"):
                self.assertGreater(ep_map[(domain, "max")], 0.0, f"{tag} {domain} setup <= 0")
                self.assertGreater(ep_map[(domain, "min")], 0.0, f"{tag} {domain} hold <= 0")
            self.assertGreater(ep_map[("reg_psx2_sdr", "max")], 0.0)
            self.assertGreater(ep_map[("reg_sdr_psx2", "max")], 0.0)

            sv = summary["vivado"][tag]
            self.assertLess(sv["utilization"]["slice_luts"]["pct"], 15.0)
            self.assertEqual(sv["utilization"]["bram_tiles"]["used"], 12.5)
            for mod in ("u_bridge", "u_arbiter", "u_ctrl"):
                self.assertEqual(sv["hierarchy"][mod]["ramb36"], 0)
                self.assertEqual(sv["hierarchy"][mod]["ramb18"], 0)
                self.assertEqual(sv["hierarchy"][mod]["dsp48"], 0)


if __name__ == "__main__":
    unittest.main()
