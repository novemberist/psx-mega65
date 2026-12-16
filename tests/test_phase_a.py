"""Independent checks for the R6 build manifests, counters and UART transport."""

import csv
import io
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET
from zipfile import ZipFile
import zlib

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-a"
RESULTS = ROOT / "results/phase-a"
sys.path.insert(0, str(PHASE))
import hardware
import io_review
import evidence
import measure
import overlay
import pinmap
import plot
import prepare
import status


def capture(mode="M", mhz=100):
    return (RESULTS / f"uart/{mhz}-{mode}.frame").read_bytes()


def update(packet, changes):
    raw = bytearray(packet)
    for i, value in changes.items():
        struct.pack_into("<Q", raw, 8*i, value)
    struct.pack_into("<I", raw, len(raw)-4, zlib.crc32(raw[:-4]))
    return raw


def synthetic_frame(sequence, mode="M", mhz=100, steps=0):
    """Emulate the board wrapper for host tests. Never persist as a measurement."""
    data = (RESULTS / f"full/raw/q5-{mhz}-{mode}.bin").read_bytes()
    return update(data + struct.pack("<II", sequence, 0), {
        1: (mhz * 10000 << 32) | mhz, 16: ((steps & 0xFFFFFFFF) << 32) | measure.SEED,
    })


class SerialBuffer(io.BytesIO):
    @property
    def in_waiting(self):
        return min(113, self.getbuffer().nbytes - self.tell())


class StageTests(unittest.TestCase):
    def test_pinned_inputs(self):
        info = json.loads((RESULTS / "demo-manifest.json").read_text())
        self.assertEqual((info["m2m"], info["qnice"]), (prepare.M2M, prepare.QNICE))
        self.assertEqual(info["project_top_sha256"], prepare.EXPECTED[prepare.VHD])
        self.assertEqual(info["filesets"]["sources_1"], 97)
        self.assertEqual(info["filesets"]["constrs_1"], 3)
        self.assertEqual(info["roms"]["CORE/m2m-rom/m2m-rom.rom"]["words"], 22911)
        self.assertEqual(len(set(info["u44_pins"].values())), 39)
        self.assertEqual(info["u44_pins"]["sdram_clk_o"], "V8")
        self.assertFalse(info["board_test"])

    def test_reference_rom_checks(self):
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp) / "rom"
            for damaged in (b"", b"0000\n", b"2" * 16 + b"\n", b"0" * 16 + b"\n"):
                file.write_bytes(damaged)
                with self.assertRaises(ValueError):
                    prepare.verify_rom(file, 1, "wrong")

    def test_clock_sweep(self):
        for mhz in (100, 110, 133, 162):
            limit = {100: 32, 110: 40}.get(mhz, 20)
            for steps in range(1 - limit, limit):
                plan = overlay.clock_plan(mhz, steps)
                self.assertEqual(100 * plan["mult"] / plan["div"] / plan["out"], mhz)
                self.assertEqual((plan["phase"] - 180) * plan["out"], 45 * steps)
                self.assertTrue(0 < plan["phase"] < 360)
            for steps in (-limit, limit):
                with self.assertRaises(ValueError):
                    overlay.clock_plan(mhz, steps)

    def test_current_probe_sources(self):
        for mhz in (100, 133, 162):
            manifest = json.loads((RESULTS / f"probe-{mhz}-manifest.json").read_text())
            self.assertEqual(manifest["clock"], overlay.clock_plan(mhz, 0))
            self.assertIs(manifest["audio_muted"], True)
            self.assertEqual(manifest["build_tcl_sha256"], prepare.digest(PHASE / "board/build.tcl"))
            for path in [*sorted((PHASE / "rtl").glob("*.sv*")), PHASE / "board/u44.xdc",
                         PHASE / "board/u44_meter.sv"]:
                self.assertEqual(manifest["probe_files"][path.name], prepare.digest(path))

    def test_schematic_against_xdc(self):
        manifest = json.loads((RESULTS / "probe-100-manifest.json").read_text())
        with (RESULTS / "r6-u44.csv").open() as stream:
            data = list(csv.DictReader(stream))
        self.assertEqual(len(data), 39)
        pins = {chip: {row["net"]: row[chip + "_ball"] for row in data} for chip in ("fpga", "u44")}
        for chip in pins.values():
            self.assertEqual(len(set(chip.values())), 39)
        self.assertEqual(pinmap.compare(pins, manifest), [tuple(r.values()) for r in data])
        self.assertEqual(pins["u44"]["SDRAM_CLK"], "F2")
        pins["fpga"]["SDRAM_CLK"] = "G3"
        with self.assertRaises(ValueError):
            pinmap.compare(pins, manifest)

    def test_require_silent_isolated_probe(self):
        source = """main_audio_l_i => (others => '0'),
        main_audio_r_i => (others => '0'), qnice_audio_mute_i => '1',"""
        for port in ("sd", "sd2"):
            source += f"""{port}_reset_o <= '1'; {port}_mosi_o <= '1'; {port}_clk_o <= '0';
                {port}_reset_o => open, {port}_mosi_o => open, {port}_clk_o => open,
                {port}_cd_i => '1', {port}_miso_i => '1',"""
        hardware.check_probe_top(source)
        for signal in ("main_audio_l_i", "main_audio_r_i", "qnice_audio_mute_i",
                       "sd2_clk_o", "sd_mosi_o", "sd_cd_i", "sd2_reset_o", "sd_miso_i"):
            with self.assertRaises(ValueError):
                hardware.check_probe_top(source.replace(signal, "unconnected"))

    def test_first_route_exposes_hold_and_competing_captures(self):
        source = RESULTS / "vivado/100-first"
        info = json.loads((source / "summary.json").read_text())
        self.assertIsNone(info["bitstream_sha256"])
        self.assertLess(info["timing_ns"]["WHS"], 0)
        self.assertEqual(info["drc"]["AVAL-250"]["count"], 16)
        report = json.loads((source / "io-review.json").read_text())
        self.assertTrue(report["issues"])
        with (source / "io-paths.csv").open() as stream:
            data = list(csv.DictReader(stream))
        groups = {}
        for r in data:
            groups.setdefault(r["side"] + "-" + r["corner"], []).append(float(r["slack_ns"]))
        self.assertEqual(len(data), 140)
        self.assertEqual(sum(v < 0 for v in groups["input-min"]), 16)
        slacks = {k: min(v) for k, v in groups.items()}
        self.assertEqual(slacks, report["worst_slack_ns"])
        self.assertEqual(io_review.window(slacks), report["linear_estimate"])
        self.assertLess(report["linear_estimate"]["width_ns"], 0)

    def test_cl3_hold_follows_the_setup_shift(self):
        report = """Slack (MET) : 0.804ns
  Source: sdram_dq_io[3]
  Destination: i_probe/engine/controller/sample_reg[3]/D
  Requirement: 2.656ns (u44_logic rise@10.000ns - u44_ck rise@7.344ns)
  Data Path Delay: 0.253ns
  Input Delay: 2.500ns
  Clock Uncertainty: 0.200ns
  Timing Exception: MultiCycle Path Setup -end 2
"""
        clock = overlay.clock_plan(100, 15)
        one, = io_review.paths(report, "input", "min", clock)
        self.assertEqual(one["pin"], "sdram_dq_io[3]")
        for changed in (report.replace("2.656ns", "-7.344ns"), report.replace("2.500ns", "3.500ns"),
                        report.replace("end 2", "end 1"), report.replace("u44_ck", "clk")):
            with self.assertRaises(ValueError):
                list(io_review.paths(changed, "input", "min", clock))

    def test_clock_pulse_width_and_fifo_skew(self):
        timing = ("  WNS(ns)   WPWS(ns)  TPWS(ns)  ...\n  -------  --------  --------\n"
                  "  0.123  0  0  48  0.001  0  0  43  0.264  0.000  0  100\n")
        one = "Slack (MET) :             9.447ns  (requirement - actual skew)\n"
        checks = io_review.extra_checks(timing, one * 4)
        self.assertEqual(checks["wpws_ns"], 0.264)
        self.assertTrue(checks["bus_skew_passed"])
        self.assertFalse(io_review.extra_checks(timing, one * 3 + one.replace("MET", "VIOLATED")
                                                 .replace("9.447", "-0.013"))["bus_skew_passed"])
        for invalid, skew in ((timing, one * 3), ("", one * 4),
                              (timing.replace("0.264", "NaN"), one * 4)):
            with self.assertRaises(ValueError):
                io_review.extra_checks(invalid, skew)

    def test_packed_registers_are_not_sufficient_for_board_use(self):
        source = RESULTS / "vivado/100-reset"
        summary = json.loads((source / "summary.json").read_text())
        self.assertEqual(summary["drc"]["REQP-1839"]["count"], 16)
        self.assertNotIn("AVAL-250", summary["drc"])
        self.assertEqual(summary["cdc_critical_touching_probe"], 0)
        self.assertFalse(list(source.glob("*/run.json")))
        for name in ("manifest.json", "dq-registers.tsv", "timing.tsv"):
            key = name if name == "manifest.json" else "reports/" + name
            self.assertEqual(prepare.digest(source / name), summary["source_sha256"][key])
        report = json.loads((source / "io-review.json").read_text())
        self.assertEqual(report["issues"], ["DRC entry in the diagnostic module"])
        self.assertEqual(report["paths"], 108)
        self.assertEqual(report["pins"], 39)
        self.assertGreater(min(report["worst_slack_ns"].values()), 0)
        self.assertEqual(hardware.read_timing(source), summary["timing_ns"])
        # Select the nearest available phase to the midpoint of the joint window.
        predicted = report["linear_estimate"]
        delta = (predicted["min_shift_ns"] + predicted["max_shift_ns"]) / 2
        self.assertEqual(report["clock"]["steps"] + round(delta / 0.15625), 13)

    def test_bad_first_alignment_is_preserved_and_excluded(self):
        source = RESULTS / "vivado/100-alignment"
        summary = json.loads((source / "summary.json").read_text())
        self.assertGreater(min(summary["timing_ns"][name] for name in ("WNS", "WHS")), 0)
        self.assertFalse(json.loads((source / "io-review.json").read_text())["issues"])
        frame, = source.glob("*/00-initial.frame")
        observed = measure.analyze(frame.read_bytes(), origin="board")
        self.assertEqual(observed["errors"], ["data_mismatch"])
        self.assertEqual(observed["bist_reads"], 25_166_849)
        self.assertEqual(observed["data_errors"], observed["bist_reads"])
        self.assertEqual(observed["first_error"]["expected"], "0x0123456789abcdef")
        self.assertEqual(observed["first_error"]["actual"], "0x01230123456789ab")
        with self.assertRaises(ValueError):
            status.archived(frame)
        with (RESULTS / "alignment.csv").open() as stream:
            data = list(csv.DictReader(stream))
        self.assertEqual([x["word_hex"] for x in data],
                         ["0123456789abcdef"] * 2 + ["zzzz0123456789ab", "01230123456789ab"])
        self.assertEqual({x["completion_clocks"] for x in data}, {"9"})

    def test_missing_external_delays_are_listed_by_severity(self):
        base = json.loads((RESULTS / "vivado/demo/summary.json").read_text())
        r6 = json.loads((RESULTS / "vivado/100-alignment/summary.json").read_text())
        pins = r6["ports_without_delay"]
        for side in pins:
            self.assertLessEqual(set(pins[side]["HIGH"]), set(base["ports_without_delay"][side]["HIGH"]))
            self.assertEqual(sum(map(len, pins[side].values())), r6["check_timing"][f"no_{side}_delay"])
        self.assertEqual(pins["input"]["MEDIUM"], ["reset_button_i", "uart_rxd_i"])
        self.assertEqual(pins["output"]["MEDIUM"], ["uart_txd_o"])
        self.assertEqual(pins["output"]["LOW"], ["hr_clk_p_o", "sdram_clk_o"])
        with self.assertRaises(ValueError):
            evidence.delay_inventory("", r6["check_timing"])

    def test_a5_needs_one_reviewed_bitstream_and_every_profile(self):
        sha = "b" * 64
        def capture_row(mode):
            return (None, dict(profile=mode, classes={"cpu": {"peak_at_ms_end": 0}},
                               missed_targets=[], long_run_candidate=mode == "D"), None, sha)
        measurements = [capture_row(mode) for mode in "IFMSD"]
        self.assertEqual(status.select_point(measurements, [sha], sha)["profile"], "D")
        for index in range(len(measurements)):
            with self.assertRaises(ValueError):
                status.select_point(measurements[:index] + measurements[index+1:], [sha], sha)
        with self.assertRaises(ValueError):
            status.select_point(measurements, [], sha)
        measurements[-1][1]["classes"]["cpu"]["peak_at_ms_end"] = 1
        with self.assertRaises(ValueError):
            status.select_point(measurements, [sha], sha)

    def test_synthesis_matches_staged_hardware(self):
        for mhz in (100, 133, 162):
            manifest = RESULTS / f"probe-{mhz}-manifest.json"
            mapping = json.loads((RESULTS / f"probe-{mhz}-xc7.json").read_text())
            self.assertEqual(mapping["manifest_sha256"], prepare.digest(manifest))
            c = mapping["counts"]
            self.assertEqual((c["IOBUF"], c["ODDR"], c["MMCME2_BASE"]), (16, 1, 1))

    def test_event_driven_aperture(self):
        counts = [0, 0]
        with (RESULTS / "aperture.csv").open() as stream:
            for raw in csv.DictReader(stream):
                row = {k: int(v) for k, v in raw.items()}
                period = round(1_000_000 / row["mhz"])
                sample = 2 * period - row["phase_ps"] - row["path_ps"]
                good = 5400 < sample < period + 2500
                self.assertEqual(row["mismatches"], 0 if good else 4)
                self.assertEqual(row["reads"], 4)
                counts[good] += 1
        self.assertEqual(counts, [17, 27])

    def test_controller_crosscheck(self):
        with (RESULTS / "controller.csv").open() as stream:
            rows = [{k: int(v) for k, v in row.items()} for row in csv.DictReader(stream)]
        self.assertEqual([row["mhz"] for row in rows], [100, 133, 162])
        for r in rows:
            self.assertEqual(r["requests"], r["reads"] + r["writes"])
            self.assertEqual(r["masked_bytes"], 4 * 256 * 4)
            self.assertLessEqual(r["max_refresh_gap"] * 128, r["mhz"] * 1000)
            self.assertEqual(r["max_inflight"], 3)

    def test_detect_single_expected_fpga(self):
        good = "index 0:\nidcode 0x3636093\n"
        with patch.object(hardware, "loader", return_value=good):
            self.assertEqual(hardware.detect("3:3"), good)
        for log in ("", "idcode 0x123456", good + good):
            with patch.object(hardware, "loader", return_value=log), self.assertRaises(ValueError):
                hardware.detect("3:3")

    def test_require_complete_demo_identity(self):
        fw = b"MiSTer2MEGA65 Firmware and Shell, "
        name = b"M2M DEMO CORE V1.0"
        hardware.check_demo(b"\n" + fw + b"\r\n" + name + b"\r\n")
        for data in (fw, name, b"\xff", fw + b"other core"):
            with self.assertRaises(ValueError):
                hardware.check_demo(data)
        with self.assertRaises(TimeoutError):
            hardware.check_demo(b"")

    def test_r6_demo_provenance(self):
        baseline = RESULTS / "vivado/demo"
        summary = json.loads((baseline / "summary.json").read_text())
        self.assertEqual(summary["origin"], "Vivado")
        self.assertEqual(summary["part"], prepare.PART)
        self.assertEqual(summary["source_sha256"]["manifest.json"],
                         prepare.digest(RESULTS / "demo-manifest.json"))
        route = summary["routing"]
        self.assertEqual(route["fully_routed_nets"], route["routable_nets"])
        self.assertEqual(route["nets_with_routing_errors"], 0)
        self.assertEqual(summary["cdc_critical_touching_probe"], 0)
        with (baseline / "critical.csv").open() as stream:
            paths = list(csv.DictReader(stream))
        self.assertEqual(len(paths), sum(summary["cdc_critical_by_rule"].values()))
        self.assertEqual(len(paths), 86)
        self.assertTrue(all(p["destination"].startswith("i_framework/") for p in paths))
        demo, = [p.parent for p in baseline.glob("*/run.json")]
        record = json.loads((demo / "run.json").read_text())
        self.assertEqual(record["display_confirmation"], "VGA")
        self.assertTrue(record["programmed_this_session"])
        self.assertNotIn("--write-flash", record["commands"])
        self.assertEqual(record["original_uart_bytes"], 397)
        hardware.check_demo((demo / "demo.uart").read_bytes())
        manifest, metrics, sha = status.provenance(demo, "demo")
        self.assertEqual(manifest["project_top_sha256"], prepare.EXPECTED[prepare.VHD])
        self.assertEqual(sha, summary["bitstream_sha256"])
        self.assertEqual(metrics, summary["timing_ns"])

    def test_critical_clock_paths_cannot_disappear_in_export(self):
        test = ("CDC-1 Critical 1 description\nSource Clock: clk_a\nDestination Clock: clk_b\n"
                " 1 CDC-1 Critical unknown 0 False Path src/A i_probe/ff/D\n")
        self.assertEqual(evidence.critical_paths(test),
                         [("CDC-1", "clk_a", "clk_b", "src/A", "i_probe/ff/D")])
        with self.assertRaises(ValueError):
            evidence.critical_paths(test.replace("Critical 1", "Critical 2"))

    def test_reject_incomplete_timing_before_device_access(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work)
            table = path / "timing.tsv"
            example = "metric\tvalue_ns\nWNS\t0.251\nWHS\t0.012\nTNS\t0\nTHS\t0\n"
            table.write_text(example)
            self.assertEqual(hardware.read_timing(path)["WHS"], 0.012)
            for bad in (example.replace("0.251", "-0.001"), example.replace("0.012", "nan"),
                        example.replace("0.251", "inf"), example.replace("TNS\t0", "TNS\t1"),
                        example.replace("THS\t0\n", ""), example + "WNS\t2.1\n"):
                table.write_text(bad)
                with self.assertRaises(ValueError):
                    hardware.read_timing(path)

    def test_measured_figure_is_reproducible(self):
        svg = plot.plot(RESULTS / "full/raw")
        ET.fromstring(svg)
        self.assertEqual(svg, (ROOT / "assets/phase-a-simulation.svg").read_text())

    def test_status_copy_preserves_formulas_and_empty_measurements(self):
        ns = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "status.xlsx"
            status.export(path)
            with ZipFile(path) as workbook, ZipFile(ROOT / "work-plan.xlsx") as template:
                self.assertEqual(workbook.namelist(), template.namelist())
                for num in range(1, 6):
                    sheet = f"xl/worksheets/sheet{num}.xml"
                    if num == 3:
                        self.assertEqual(workbook.read(sheet), template.read(sheet))
                    a = ET.fromstring(workbook.read(sheet))
                    b = ET.fromstring(template.read(sheet))
                    self.assertEqual([x.text for x in a.iter(ns+"f")], [x.text for x in b.iter(ns+"f")])
                    self.assertEqual(len(list(a.iter(ns+"c"))), len(list(b.iter(ns+"c"))))
            with self.assertRaises(FileExistsError):
                status.export(path)
            with self.assertRaises(ValueError):
                status.export(Path(work) / "blank.xlsx", screen=True)
            with self.assertRaises(ValueError):
                status.export(Path(work) / "blank.xlsx", reviewed=["a" * 64])

    def test_status_separates_queue_growth_and_timing_review(self):
        def fake_record(path):
            r = measure.analyze(synthetic_frame("IMS".index(path.stem) + 1, path.stem), origin="board")
            return r, {"WNS": 0.3, "WHS": 0.2}, "a" * 64

        with tempfile.TemporaryDirectory() as work, patch.object(status, "archived", side_effect=fake_record):
            path = Path(work) / "example.xlsx"
            sources = [ROOT / f"{mode}.frame" for mode in "SMI"]
            status.export(path, captures=sources, reviewed=["a" * 64])
            with ZipFile(path) as workbook:
                sheet = ET.fromstring(workbook.read("xl/worksheets/sheet3.xml"))
                def field(address, child="{*}is/{*}t"):
                    return sheet.findtext(f'.//{{*}}c[@r="{address}"]/' + child)
                self.assertEqual(field("C24"), "Ja")
                self.assertIsNone(field("D24"))
                self.assertEqual(field("C25"), "Ja")
                self.assertEqual(field("D25"), "Ja")
                self.assertEqual(field("C28", "{*}v"), "Kurztest OK")
                self.assertEqual(field("D28", "{*}v"), "Offen")
            with self.assertRaises(ValueError):
                status.export(Path(work) / "missing.xlsx", captures=sources[:2], reviewed=["a" * 64])


class TransportTests(unittest.TestCase):
    def test_host_discards_repeats_and_handles_wrap(self):
        config = json.loads((RESULTS / "probe-100-manifest.json").read_text())
        last, current = synthetic_frame(0xFFFFFFFF, "I"), synthetic_frame(0)
        stream = SerialBuffer(last[80:] + last + current)
        with tempfile.TemporaryDirectory() as work, patch("builtins.print"):
            base = Path(work) / "emulated"
            r = hardware.receive(stream, config, base, 1, previous=0xFFFFFFFF, expected_mode="M")
            self.assertEqual(base.with_suffix(".frame").read_bytes(), current)
            self.assertEqual((r["sequence"], r["corrupt_frames"], r["errors"]), (0, 0, []))
            self.assertFalse(r["long_run_candidate"])

    def test_host_stops_on_corruption_or_wrong_run(self):
        config = json.loads((RESULTS / "probe-100-manifest.json").read_text())
        frame = synthetic_frame(2)
        for incoming, reason in (
                (frame[:99] + b"bad!" + frame[103:] + frame, "uart_crc"),
                (synthetic_frame(3), "unexpected_run_id"),
                (synthetic_frame(2, "S"), "unexpected_mode"),
                (synthetic_frame(2, mhz=133), "wrong_clock"),
                (synthetic_frame(2, steps=-1), "wrong_clock"),
                (update(frame, {1: 100}), "clock_ratio")):
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as work, patch("builtins.print"):
                base = Path(work) / "emulated"
                with self.assertRaisesRegex(ValueError, reason):
                    hardware.receive(SerialBuffer(incoming), config, base, 1, previous=1, expected_mode="M")
                saved = json.loads(base.with_suffix(".json").read_text())
                self.assertIn(reason, saved["errors"])
                self.assertFalse(saved["long_run_candidate"])

    def test_framing_bad_crc(self):
        original = capture()
        broken = bytearray(original)
        broken[456] ^= 0x80
        for invalid in (b"", original[1:], original[:2560], broken, original + b"bad"):
            with self.assertRaises(ValueError):
                measure.decode(invalid)
        with self.assertRaises(ValueError):
            measure.decode(update(original, {1: 101}))
        with self.assertRaises(ValueError):
            measure.decode(update(original, {2: 5}))

    def test_resynchronization(self):
        good = capture()
        bad = good[:101] + b"oops" + good[105:]
        stream = good[987:] + bad + good + capture("S")
        for size in (1, 7, 23, 512, len(stream)):
            framer = measure.Framer()
            recovered = []
            for start in range(0, len(stream), size):
                recovered += framer.feed(stream[start:start + size])
            self.assertEqual(recovered, [good, capture("S")])
            self.assertEqual(framer.bad_frames, 1)

    def test_reject_simulated_board_data(self):
        with self.assertRaises(ValueError):
            measure.analyze(capture(), origin="board")
        with self.assertRaises(ValueError):
            measure.analyze(capture()[:2560], framed=False, origin="board")
        for mode in "IFMS":
            self.assertFalse(measure.analyze(capture(mode))["long_run_candidate"])

    def test_uart_sequence(self):
        for mhz in (100, 133, 162):
            for seq, mode in enumerate("IFMS", start=1):
                packet = capture(mode, mhz)
                self.assertEqual(packet[:8], b"R6U44A_1")
                self.assertEqual(len(packet), 2568)
                self.assertEqual(zlib.crc32(packet[:-4]), int.from_bytes(packet[-4:], "little"))
                r = measure.analyze(packet)
                self.assertEqual(r["sequence"], seq)
                self.assertEqual(r["profile"], mode)
                self.assertEqual(r["errors"], [])
                self.assertTrue(r["fast"])
                self.assertEqual(r["data_errors"], int(mode == "F"))
                if mode == "F":
                    self.assertEqual(r["first_error"]["address"], "0x001ffff8")

    def test_simulated_board_wrapper_full_boot(self):
        boot = measure.analyze((RESULTS / "uart/simulated-boot.frame").read_bytes(), origin="simulation")
        counters = measure.analyze((RESULTS / "full/raw/q5-100-I.bin").read_bytes(), framed=False)
        self.assertEqual(boot["errors"], [])
        self.assertFalse(boot["fast"])
        self.assertEqual((boot["sequence"], boot["measured_mhz"], boot["profile"]), (1, 100, "I"))
        for key in counters:
            if key not in ("sequence", "measured_mhz", "cycles"):
                self.assertEqual(boot[key], counters[key], key)
        # The automatic reset sequence starts the counters one clock after
        # the controller. The standalone harness starts both on the same edge.
        self.assertEqual(boot["cycles"] + 1, counters["cycles"])

    def test_mixed_and_stress(self):
        for mhz in (100, 133, 162):
            r = measure.analyze(capture("M", mhz))
            self.assertEqual(r["useful_bytes"], 989440)
            self.assertEqual(r["target_MBps"], 98.944)
            self.assertEqual(r["workload_physical_bytes"], 1149440)
            self.assertEqual(r["masked_write_bytes"], 80000)
            self.assertEqual(r["short_reads"], 14400)
            self.assertEqual(r["missed_targets"], [])
            self.assertEqual(r["audit_reads"], 40960)
            self.assertLess(r["mean_gpu_cycles"], 16)
            s = measure.analyze(capture("S", mhz))
            self.assertEqual(s["target_MBps"], 170.112)
            self.assertEqual(s["short_reads"], 25920)
            self.assertEqual("drain_over_1ms" in s["missed_targets"], mhz < 162)

    def test_counter_corruption_even_with_recomputed_crc(self):
        for offset in (3, 4, 5, 6, 11, 12, 13, 17, 18, 20, 21, 22, 23, 24, 25, 30, 31,
                       32, 33, 34, 36, 37, 38, 40, 42, 48, 50, 56, 58, 64):
            packet = update(capture(), {offset: 127 if offset == 3 else 123})
            with self.subTest(offset=offset):
                self.assertTrue(measure.analyze(packet)["errors"])

    def test_negative_control_must_fail_at_known_address(self):
        altered = update(capture("F"), {7: 0})
        self.assertIn("fault_injection_not_detected", measure.analyze(altered)["errors"])

    def test_frequency_ratio_uses_high_halfword(self):
        for mhz in (100, 133, 162):
            for delta in (-1, 0, 1, 2, 20):
                mark = mhz * 10000 + delta
                raw = update(capture("M", mhz), {1: (mark << 32) | mhz})
                measurement = measure.analyze(raw)
                self.assertEqual(measurement["measured_mhz"], mark / 10000)
                self.assertEqual("clock_ratio" in measurement["errors"], abs(delta) > 1)
            raw = update(capture("M", mhz), {1: (1 << 63) | (mhz * 10000 << 32) | mhz})
            self.assertIn("clock_ratio", measure.analyze(raw)["errors"])

    def test_percentile_clipping(self):
        hist = [0] * 256
        hist[10], hist[14], hist[255] = 50, 48, 2
        self.assertEqual(measure.percentile(hist, 50), 10)
        self.assertEqual(measure.percentile(hist, 99, 1), 255)
        self.assertIsNone(measure.percentile(hist, 99, 2))
        self.assertIsNone(measure.percentile([0]*256, 50))

    def test_full_mixed_run(self):
        for mhz in (100, 133, 162):
            payload = (RESULTS / f"full/raw/q5-{mhz}-M.bin").read_bytes()
            r = measure.analyze(payload, framed=False)
            self.assertFalse(r["fast"])
            self.assertEqual(r["errors"], [])
            self.assertEqual(r["missed_targets"], [])
            self.assertEqual(r["commands"], 50519362)
            self.assertEqual(r["bist_reads"], 3 * 8388608 + 1025)
            self.assertEqual(r["classes"]["cpu"]["offered"], 50000)
            self.assertEqual(r["drain_ticks"], 0)
            self.assertFalse(r["long_run_candidate"])

    def test_campaign_recollection_and_source_provenance(self):
        source = RESULTS / "full"
        manifest = json.loads((source / "manifest.json").read_text())
        self.assertEqual(manifest["origin"], "simulation")
        self.assertFalse(manifest["fast"])
        self.assertEqual(len(manifest["captures"]), 17)
        for path, sha in manifest["sources"].items():
            self.assertEqual(prepare.digest(ROOT / path), sha, path)
        with tempfile.TemporaryDirectory() as work:
            dest = Path(work)
            shutil.copyfile(source / "manifest.json", dest / "manifest.json")
            shutil.copytree(source / "raw", dest / "raw")
            command = [sys.executable, "-B", PHASE / "sim/record.py", dest, "--collect"]
            subprocess.run(command, check=True)
            for name in ("summary.csv", "metrics.json"):
                self.assertEqual((source / name).read_bytes(), (dest / name).read_bytes())
            metrics = json.loads((dest / "metrics.json").read_text())
            alias = metrics["q5-100-X"]
            self.assertEqual(alias["errors"], ["data_mismatch"])
            self.assertEqual(alias["first_error"]["address"], "0x00000000")
            self.assertEqual(alias["data_errors"], 3 * 8388608 // 2)
            self.assertEqual(metrics["q5-100-F"]["data_errors"], 1)
            for name, result in metrics.items():
                if name[-1] in "IMS":
                    self.assertEqual(result["data_errors"], 0)
                    self.assertEqual(result["errors"], [])
                self.assertFalse(result["long_run_candidate"])
            (dest / "raw/q5-100-I.bin").write_bytes(b"damaged file")
            failure = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(failure.returncode, 0)
            self.assertIn("hash mismatch", failure.stderr)

    def test_large_counter_arithmetic_never_promotes_simulation(self):
        # Scale the successful ten-ms sample in memory to exercise host
        # integer widths. This is an arithmetic test, not a long measurement.
        original = (RESULTS / "full/raw/q5-100-M.bin").read_bytes()
        b, _ = measure.decode(original, framed=False)
        b = list(b)
        factor = 180000
        for index in [12, 14, 15, 17, 18, 19, 20, 21, 23, 24, 25, 26, 27, 28, 29]:
            b[index] *= factor
        for name in range(4):
            for offset in (0, 1, 2, 5, 6):
                b[32 + name * 8 + offset] *= factor
        for i in range(64, 320):
            b[i] *= factor
        b[4] = b[5] = 50334722 + 40960 + 14368 * 1800000
        b[2] = 3
        r = measure.analyze(struct.pack("<320Q", *b), framed=False)
        self.assertEqual(r["classes"]["cpu"]["offered"], 9000000000)
        self.assertEqual(r["errors"], [])
        self.assertEqual(r["window_ms"], 1800000)
        self.assertFalse(r["long_run_candidate"])


if __name__ == "__main__":
    unittest.main()
