"""Audit hardware claims using only the portable evidence and standard library."""
from collections import Counter
import csv
from datetime import datetime
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-a"
RESULTS = ROOT / "results/phase-a"
VIVADO = RESULTS / "vivado"
POINT = VIVADO / "100"
SHORT = POINT / "20261216T042644Z"
LONG = POINT / "20261216T042720Z"
sys.path.insert(0, str(PHASE))
sys.path.insert(0, str(PHASE / "sim"))
import campaign
import figures
import io_review
import measure
import overlay
import prepare
import schedule
import status


def rows(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def read(path):
    return json.loads(path.read_text())


class R6Tests(unittest.TestCase):
    def test_active_hardware_uses_current_rtl(self):
        manifest = read(POINT / "manifest.json")
        self.assertEqual(manifest["clock"], overlay.clock_plan(100, 13))
        self.assertTrue(manifest["audio_muted"])
        for src in [*(PHASE / "rtl").glob("*.sv*"), PHASE / "board/u44.xdc", PHASE / "board/u44_meter.sv"]:
            self.assertEqual(manifest["probe_files"][src.name], prepare.digest(src))
        self.assertEqual(manifest["build_tcl_sha256"], prepare.digest(PHASE / "board/build.tcl"))
        source = (PHASE / "board/u44_r6.sv.in").read_text()
        for key, value in manifest["clock"].items():
            source = source.replace(f"@{key.upper()}@", str(value))
        with tempfile.TemporaryDirectory() as work:
            wrapper = Path(work) / "u44_r6.sv"
            wrapper.write_text(source)
            self.assertEqual(manifest["probe_files"][wrapper.name], prepare.digest(wrapper))

    def test_routing_and_both_data_directions(self):
        summary = campaign.compare_design(POINT, VIVADO / "demo")
        self.assertEqual(summary["routed"]["i_probe"]["dsp"], 0)
        self.assertEqual(summary["routing"]["nets_with_routing_errors"], 0)
        self.assertEqual(summary["timing_ns"], status.read_timing(POINT))
        checks = read(POINT / "io-review.json")
        self.assertEqual(checks["issues"], [])
        self.assertEqual(checks["paths"], 108)
        self.assertGreater(min(checks["bus_skew_slacks_ns"]), 0)
        self.assertEqual(checks["linear_estimate"], io_review.window(checks["worst_slack_ns"]))
        self.assertEqual(checks["wpws_ns"], 0.264)
        mapping = rows(POINT / "drive-paths.csv")
        lane_info = read(POINT / "lanes.json")
        self.assertEqual(lane_info["script_sha256"], prepare.digest(PHASE / "board/lanes.tcl"))
        self.assertEqual(lane_info["checkpoint"]["timing.tsv"], prepare.digest(POINT / "timing.tsv"))
        for stage in ("dq_out", "tristate"):
            for side in ("min", "max"):
                paths = [p for p in mapping if p["register_type"] == stage and p["corner"] == side]
                self.assertEqual({p["pin"] for p in paths}, {f"sdram_dq_io[{n}]" for n in range(16)})
                worst = min(float(p["slack_ns"]) for p in paths)
                self.assertEqual(worst, lane_info["worst_slack_ns"][stage+"-"+side])
                self.assertGreater(worst, 0)
        self.assertEqual(len(mapping), 64)

    def test_short_board_protocol(self):
        series = [status.archived(file) for file in sorted(SHORT.glob("*.frame"))]
        self.assertEqual([r["sequence"] for r, _, _ in series], list(range(1,6)))
        self.assertEqual([r["profile"] for r, _, _ in series], list("IFIMS"))
        self.assertEqual([r["data_errors"] for r, _, _ in series], [0,1,0,0,0])
        self.assertEqual(len({sha for _, _, sha in series}), 1)
        for r, _, _ in series:
            self.assertEqual(r["bist_reads"], 25_166_849)
            self.assertFalse(r["fast"])
            self.assertEqual(r["measured_mhz"], 100)
            self.assertLessEqual(r["max_refresh_gap"], 781)
        mixed, stress = series[3][0], series[4][0]
        self.assertEqual((mixed["useful_bytes"], mixed["workload_physical_bytes"]), (989440,1149440))
        self.assertEqual(mixed["masked_write_bytes"], 80000)
        self.assertEqual(mixed["mean_ns"], 178.8625)
        self.assertEqual(mixed["missed_targets"], [])
        self.assertLess(mixed["mean_gpu_cycles"], 16)
        self.assertGreater(mixed["p99_ns"], 16e9/measure.GPU_HZ)
        self.assertTrue(all(c["peak_at_ms_end"] == 0 for c in mixed["classes"].values()))
        self.assertEqual(stress["drain_ticks"], 457185)
        self.assertEqual(stress["useful_MBps"], 107.0708)
        self.assertIn("drain_over_1ms", stress["missed_targets"])
        self.assertTrue(all(c["drained"] == c["offered"] for c in stress["classes"].values()))

    def test_measured_capture_is_bound_to_export(self):
        with tempfile.TemporaryDirectory() as work:
            dest = Path(work) / SHORT.name
            shutil.copytree(SHORT, dest)
            valid = dest / "03-M.frame"
            status.archived(valid)
            meta = read(dest / "run.json")
            meta["frame_sha256"][valid.name] = "0"*64
            (dest / "run.json").write_text(json.dumps(meta))
            with self.assertRaises(ValueError):
                status.archived(valid)

    def test_isolated_paths_cover_all_ports_with_original_constraints(self):
        folder = RESULTS / "pads"
        cases = read(folder / "sources.json")
        self.assertEqual(cases["script_sha256"], prepare.digest(PHASE / "board/screen.tcl"))
        data = rows(folder / "paths.csv")
        summaries = rows(folder / "summary.csv")
        self.assertEqual(len(data), 108*6)
        self.assertEqual(Counter(row["fixture"] for row in data),
                         Counter({k:108 for k in cases["variants"]}))
        for summary in summaries:
            key = summary["fixture"]
            project = cases["variants"][key]
            self.assertEqual(project["inputs"]["u44_controller.sv"],
                             prepare.digest(PHASE / "rtl/u44_controller.sv"))
            group = [p for p in data if p["fixture"] == key]
            slack = {}
            for side in ("input", "output"):
                for corner in ("max", "min"):
                    paths = [p for p in group if p["side"] == side and p["corner"] == corner]
                    self.assertEqual(len(set(p["pin"] for p in paths)), 16 if side == "input" else 38)
                    slack[side+"-"+corner] = min(float(p["slack_ns"]) for p in paths)
            self.assertEqual(float(summary["width_ns"]), io_review.window(slack)["width_ns"])
            good = int(summary["mhz"]) in (100,110)
            self.assertEqual(summary["all_io_met"], str(good))
            self.assertEqual(good, float(summary["width_ns"]) > 0)

    def test_110_diagnostics(self):
        self.assertEqual(overlay.clock_plan(110,14)["phase"], 243)
        cs, = rows(RESULTS / "controller-110.csv")
        self.assertEqual(cs["requests"], "32112")
        self.assertLessEqual(int(cs["max_refresh_gap"]), 859)
        sweep = rows(RESULTS / "aperture-110.csv")
        self.assertEqual(Counter(x["mismatches"] for x in sweep), {"0":9,"4":6})
        for mode in "IFMS":
            r = measure.analyze((RESULTS / "uart-110" / f"{mode}.frame").read_bytes())
            self.assertEqual(r["errors"], [])
            self.assertEqual(r["profile"], mode)
            self.assertEqual(r["mhz"], 110)
            self.assertTrue(r["fast"])

    def test_alignment_figure(self):
        self.assertEqual((ROOT / "assets/phase-a-alignment.svg").read_text(), figures.alignment())


if __name__ == "__main__":
    unittest.main()
