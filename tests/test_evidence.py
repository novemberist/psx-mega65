"""Independent arithmetic and consistency checks for the reported measurements."""

import csv
import json
from fractions import Fraction
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from tools import bandwidth
from tools import draw_comparison

RESULTS = Path(__file__).resolve().parents[1] / "results"


def read_rows(name):
    with (RESULTS / name).open() as stream:
        return list(csv.DictReader(stream))


class EvidenceTest(unittest.TestCase):
    def test_trace_extraction(self):
        source = RESULTS / "gpu-traces"
        self.assertEqual(len(list(source.glob("*.log"))), 40)
        with tempfile.TemporaryDirectory() as work:
            copy = Path(work) / "traces"
            shutil.copytree(source, copy)
            for extractor in ("run_gpu.py", "run_sdr.py"):
                subprocess.run(
                    [
                        sys.executable,
                        "-B",
                        RESULTS.parent / "experiments" / extractor,
                        copy,
                        "--collect",
                    ],
                    check=True,
                    capture_output=True,
                )
            for name in ("gpu-probe.csv", "gpu-latency.csv", "sdr-probe.csv"):
                self.assertEqual((copy / name).read_bytes(), (RESULTS / name).read_bytes())

    def test_input_traces(self):
        traces = {
            "card": [
                "verified 16384 writes",
                "sectors 0 and 1023",
                "changePending cleared before the first host block",
                "Compared all 131072 exported bytes",
                "did not trigger a second save",
            ],
            "pad": [
                "Digital ports passed",
                "RX/RY/LX/LY = 00 FF 38 A4",
                "Configuration F3, analog lock and rumble B0FF to 0000 passed",
            ],
        }
        for name, markers in traces.items():
            with self.subTest(trace=name):
                trace = (RESULTS / f"{name}-probe.log").read_text()
                for marker in markers + ["simulation finished"]:
                    self.assertIn(marker, trace)
                self.assertNotIn("assertion failure", trace)

    def test_cells(self):
        for name, expected in [
            ("xc7-full", (52146, 31734, 124, 117.5)),
            ("xc7-profile", (44559, 26789, 110, 73.5)),
            ("spu_local", (70, 4, 0, 112)),
            ("cd_local", (278, 54, 1, 19)),
            ("xc7-buffers", (44656, 26803, 110, 204.5)),
            ("audio-fir-64", (272, 201, 1, 5)),
            ("audio-fir-112", (330, 174, 1, 9.5)),
        ]:
            with self.subTest(netlist=name):
                design = json.loads((RESULTS / f"{name}.json").read_text())["design"]
                counts = design["num_cells_by_type"]
                self.assertEqual(design["num_memories"], 0)
                self.assertEqual(design["num_processes"], 0)
                lut = sum(counts.get(f"LUT{i}", 0) for i in range(1, 7))
                ff = sum(n for kind, n in counts.items() if kind.startswith("FD"))
                dsp = counts.get("DSP48E1", 0)
                bram = counts.get("RAMB36E1", 0) + counts.get("RAMB18E1", 0) / 2
                self.assertEqual((lut, ff, dsp, bram), expected)

    def test_quartus(self):
        rows = read_rows("quartus-entities.csv")
        for index, key in [(0, "sys_top"), (2, "psx_mister:psx")]:
            self.assertTrue(rows[index]["path"].endswith(key))
        total, core = rows[0], rows[2]
        self.assertEqual(int(total["io_regs"]) + int(total["logic_regs"]), 43833)
        self.assertEqual(
            [int(total[n]) for n in ("m10k", "dsp", "block_memory_bits")], [406, 112, 2535807]
        )
        self.assertEqual(
            [float(core[n]) for n in ("alm_needed", "logic_regs", "m10k", "dsp")],
            [30900.5, 30035, 343, 83],
        )
        fit = (RESULTS / "quartus-fit.txt").read_text()
        self.assertIn("40,994 / 41,910", fit)
        timing = (RESULTS / "quartus-timing.txt").read_text()
        self.assertEqual(
            [float(s.split(":")[1]) for s in timing.splitlines() if s.startswith("Slack : -")],
            [-0.077, -0.300],
        )

    def test_audio_and_clocks(self):
        ref = Fraction(100_000_000)
        intermediate = ref * 63 / 5 / Fraction("15.625")
        vco = intermediate * 63 / 5
        self.assertEqual([vco / o for o in (30, 15, 10)], [33868800, 67737600, 101606400])
        nominal = vco / 30 / 768
        self.assertEqual(nominal * 160 / 147, 48000)
        self.assertEqual(ref * 48 / 5 / Fraction("78.125"), 48000 * 256)
        delta = ref * Fraction("54.875") / 9 / 18 / 768 - nominal
        self.assertAlmostEqual(float(delta), 6.063529, places=5)
        self.assertEqual(round(delta * 1800), 10914)
        for taps, checksum in ((64, "eafe70cc"), (112, "89e3dd6d")):
            log = (RESULTS / f"audio-{taps}.log").read_text()
            self.assertIn("4410 input pairs, 4800 bit-exact output pairs", log)
            self.assertIn(checksum, log)
            self.assertIn(f"latency {2*taps+2} clocks", log)
            self.assertLess(2 * taps + 2, 256)

    def test_vga_cd_and_ram(self):
        vga = read_rows("vga-probe.csv")
        self.assertEqual(len(vga), 10)
        self.assertEqual(sum(int(r["output_lines"]) for r in vga), 165)
        for r in vga:
            self.assertEqual(int(r["output_lines"]), 22 if int(r["doubled"]) else 11)
            self.assertEqual(int(r["bad_lines"]), 0)
            self.assertEqual(
                int(r["divider"]), {256: 10, 320: 8, 368: 7, 512: 5, 640: 4}[int(r["width"])]
            )
        ram = (RESULTS / "ram-probe.log").read_text()
        self.assertEqual(ram.count("PASS,"), 8)
        cd = (RESULTS / "cd-probe.log").read_text()
        self.assertIn("PASS,Play,1176 stereo samples", cd)
        self.assertIn("PASS,ReadN,4096 bytes", cd)
        requests = [
            list(map(int, s.split("REQUEST,")[1].split(",")))
            for s in cd.splitlines()
            if "REQUEST," in s
        ]
        self.assertEqual([n for n, _ in requests], [150, 151, 152, 308, 309, 310])
        self.assertEqual(requests[2][1] - requests[1][1], 33868800 // 150)
        self.assertEqual(requests[5][1] - requests[4][1], 33868800 // 75)

    def test_gpu_transactions(self):
        probes = read_rows("gpu-probe.csv")
        self.assertEqual(len(probes), 24)
        for row in probes:
            self.assertEqual(
                int(row["bus_bytes"]), 8 * (int(row["read_words"]) + int(row["write_words"]))
            )
            self.assertAlmostEqual(
                float(row["nominal_us"]), int(row["cycles"]) / 67.7376, delta=0.00051
            )
            if row["name"] == "fill":
                self.assertEqual(int(row["write_span"]), 1 + 19199 * int(row["write_interval"]))
            elif row["name"] == "texture15":
                self.assertEqual((row["requests"], row["max_burst"]), ("19200", "1"))
            elif row["name"] == "copy":
                self.assertEqual((row["requests"], row["max_burst"]), ("240", "80"))
            elif row["name"].startswith("scan"):
                width, size = {"scan320": (320, 2), "scan640i": (640, 2), "scan640i24": (640, 3)}[
                    row["name"]
                ]
                self.assertEqual(int(row["bus_bytes"]), width * 240 * size)
        latency = read_rows("gpu-latency.csv")
        self.assertEqual([int(row["read_latency"]) for row in latency], [4, 8, 16, 24])
        for prev, cur in zip(latency, latency[1:]):
            self.assertEqual(
                int(cur["cycles"]) - int(prev["cycles"]),
                19200 * (int(cur["read_latency"]) - int(prev["read_latency"])),
            )

    def test_hyperram_probe(self):
        rows = read_rows("hyperram-probe.csv")
        self.assertEqual(len(rows), 108)
        for row in rows:
            n = int(row["words16"])
            extra = int(row["long_latency"]) * 4
            if row["write"] == "1":
                cycles = max(2, n) + 10 + extra
                first = 0
            else:
                first = 7 + extra + int(row["rx_delay_cycles"])
                cycles = n + first + 2
            self.assertEqual(int(row["first_read_cycles"]), first)
            self.assertEqual(int(row["transaction_cycles"]), cycles)
            self.assertAlmostEqual(float(row["MB_s"]), 200 * n / cycles, delta=0.00051)

    def test_sdram_probe(self):
        rows = read_rows("sdr-probe.csv")
        self.assertEqual(len(rows), 13)
        paired = {}
        for r in rows:
            mhz = int(r["mhz"])
            ticks = int(r["sdr_ticks"])
            cycles = int(r["core_cycles"])
            duration = ticks / mhz
            self.assertLess(abs(ticks - cycles * mhz / 67.7376), 1)
            self.assertAlmostEqual(
                float(r["draw_ms"]), int(r["draw_cycles"]) / 67737.6, delta=0.000051
            )
            self.assertAlmostEqual(
                float(r["busy_pct"]), 100 * int(r["occupied_ticks"]) / ticks, delta=0.000051
            )
            self.assertLessEqual(int(r["occupied_ticks"]), ticks)
            self.assertLessEqual(int(r["peak_write_queue"]), 32)
            self.assertAlmostEqual(
                int(r["cpu_bytes"]) / duration, float(r["target_MB_s"]), delta=0.02
            )
            self.assertGreater(int(r["refreshes"]), duration / 7.8125 - 1)
            if r["layout"] == "shared":
                rate = 29.4912 if r["name"] == "mixed" else 55.296
                self.assertAlmostEqual(int(r["scaler_bytes"]) / duration, rate, delta=0.02)
                self.assertAlmostEqual(int(r["spu_bytes"]) / duration, 6.0, delta=0.02)
            else:
                self.assertEqual((r["scaler_bytes"], r["spu_bytes"]), ("0", "0"))
            if r["name"] == "texture15":
                self.assertEqual((r["single_word_reads"], r["gpu_write_words"]), ("19200", "19200"))
                self.assertEqual(int(r["completed_line_fetches"]), 0)
                continue
            if mhz == 162:
                paired[r["name"], r["layout"]] = r
            self.assertGreaterEqual(int(r["completed_line_fetches"]), 240)
            self.assertLess(float(r["max_fetch_us"]), 63.6)
            if not int(r["fields_crossed"]):
                self.assertEqual(int(r["completed_line_fetches"]), 240)
        for name, (reads, writes) in {
            "mixed": (24000, 77040),
            "interlace_skip": (21600, 57600),
            "stress": (43200, 96000),
        }.items():
            fast, slow = paired[name, "split"], paired[name, "shared"]
            for case in (fast, slow):
                self.assertEqual(
                    (int(case["single_word_reads"]), int(case["gpu_write_words"])), (reads, writes)
                )
            self.assertLess(float(fast["draw_ms"]), float(slow["draw_ms"]))
        self.assertEqual(paired["interlace_skip", "split"]["fields_crossed"], "0")
        self.assertEqual(paired["interlace_skip", "shared"]["fields_crossed"], "1")
        self.assertEqual(
            draw_comparison.draw(rows), (RESULTS.parent / "assets/sdram-comparison.svg").read_text()
        )

    def test_bandwidth(self):
        gpu, hr = bandwidth.load_data()
        self.assertEqual(len(hr), 108)
        for filename, rows in [
            ("bandwidth.csv", bandwidth.model(gpu, hr)),
            ("bus-service.csv", bandwidth.service(gpu, hr)),
            ("capacity.csv", bandwidth.capacity()),
        ]:
            for actual, expected in zip(read_rows(filename), rows, strict=True):
                self.assertEqual(set(actual), set(expected))
                for name, value in expected.items():
                    if isinstance(value, str):
                        self.assertEqual(actual[name], value)
                    else:
                        self.assertAlmostEqual(float(actual[name]), value, delta=0.000051)
        stress = list(bandwidth.model(gpu, hr))[-1]
        self.assertAlmostEqual(stress["gpu"], (153600 + 192032 + 2 * 460800 + 307200) * 60 / 1e6)
        self.assertAlmostEqual(stress["all_MB_s"], 231.40992)
        self.assertAlmostEqual(stress["split_sdram_MB_s"], 170.11392)
        self.assertAlmostEqual(stress["split_hr_MB_s"], 55.296)
        self.assertAlmostEqual(stress["all_min_eff_162_pct"], 71.42281, places=4)
        self.assertTrue(stress["draw_only_ms_i3"] < 1000 / 60 < stress["draw_only_ms_i5"])


if __name__ == "__main__":
    unittest.main()
