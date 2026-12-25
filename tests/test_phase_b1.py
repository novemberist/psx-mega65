"""Independent checks for archived B1 synthesis, traces, clock ratios and planning arithmetic."""
from collections import Counter
import csv
from fractions import Fraction
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from xml.etree import ElementTree as ET
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-b1"
BASE = ROOT / "results/phase-b1"
SIM = BASE / "sim"
REV = "94c0dec69e6c062b0790851d1ea0e68974f80726"
DESIGNS = ("baseline", "gpu", "fixture", "pal", "profile", "buffers", "memory")


def load(path):
    return json.loads(path.read_text())


def sha(path):
    return sha256(path.read_bytes()).hexdigest()


def trace(rows):
    return sha256("\n".join(rows).encode()).hexdigest()


def rows(path, delimiter=","):
    with path.open(newline="") as stream:
        return list(csv.DictReader(stream, delimiter=delimiter))


def command(*args, succeeds=True):
    run = subprocess.run([sys.executable, "-B", *args], cwd=ROOT, capture_output=True, text=True)
    if (run.returncode == 0) != succeeds:
        raise AssertionError(f"{args} returned {run.returncode}\n{run.stdout}\n{run.stderr}")
    return run


class StageTest(unittest.TestCase):
    def test_driver_guard_and_no_board_commands(self):
        self.assertEqual(command("phase-b1/prepare.py", "--revision").stdout.strip(), REV)
        scripts = [*PHASE.rglob("*.sh"), *PHASE.rglob("*.tcl")]
        for path in scripts:
            self.assertNotRegex(path.read_text(), r"\b(write_bitstream|connect_hw_server|program_hw_devices|open_hw_target)\b")
        flow = (PHASE / "flow/crossings.tcl").read_text()
        self.assertNotRegex(flow, r"(?m)^\s*(set_clock_groups|set_multicycle_path)\b")
        cuts = re.findall(r"(?m)^\s*set_false_path\s*(.*)$", flow)
        self.assertEqual(cuts, ["-to $aclr"])
        self.assertIn("set_max_delay -datapath_only", flow)
        self.assertIn("set_bus_skew", flow)

    def test_modified_input_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / "inputs").mkdir()
            (folder / "inputs/local").write_text("one")
            meta = dict(part="xc7a200tfbg484-2", revision=REV, target="gpu", standard="ntsc",
                        inputs={"local": sha(folder / "inputs/local")})
            (folder / "manifest.json").write_text(json.dumps(meta))
            command(PHASE / "prepare.py", "--check", folder)
            (folder / "inputs/local").write_text("two")
            check = command(PHASE / "prepare.py", "--check", folder, succeeds=False)
            self.assertIn("Staged sources have changed", check.stderr)

    def test_archive_hashes_and_consistent_synthesis(self):
        for name in DESIGNS:
            folder = BASE / name
            manifest = load(folder / "manifest.json")
            summary = load(folder / "summary.json")
            self.assertEqual(summary["revision"], REV)
            self.assertEqual(summary["part"], "xc7a200tfbg484-2")
            self.assertEqual(summary["hashes"]["manifest.json"], sha(folder / "manifest.json"))
            for key, value in summary["portable"].items():
                self.assertEqual(sha(folder / key), value, (name, key))
            for key in ("rtl/memories.vhd", "rtl/fifos.vhd"):
                self.assertEqual(manifest["inputs"][key], sha(PHASE / key))
            if name in ("gpu", "fixture", "pal"):
                self.assertFalse(summary["baseline"])
                self.assertEqual(manifest["changes"]["span_register"], "SORTVERTICES")
                self.assertEqual(manifest["changes"]["secondary_framebuffer"], "off")
                for guard_key in ("line_read_enable", "texture_read_enable", "display_dither"):
                    self.assertIn(guard_key, manifest["changes"], (name, guard_key))
                for key in ("rtl/clocks.sv", "rtl/graphics.vhd", "flow/gpu.xdc", "flow/crossings.tcl"):
                    self.assertEqual(sha(PHASE / key), manifest["inputs"][key])
            elif name == "baseline":
                self.assertTrue(summary["baseline"])
                self.assertNotIn("span_register", manifest["changes"])
            for step in (k for k in ("synth", "route") if k in summary):
                r = summary[step]["resources"]
                self.assertEqual(r["latch"], 0)
                self.assertEqual(r["bram36_equivalent"], r["ramb36"] + r["ramb18"]/2)
                self.assertEqual(r["lut"], r["logic_lut"]+r["lutram"]+r["srl"])
                report = folder if name == "memory" else folder / step
                table = (report / "utilization.rpt").read_text()
                for label, key in (("Slice LUTs","lut"), ("Slice Registers","ff"), ("DSPs","dsp"),
                                   ("Block RAM Tile","bram36_equivalent"), ("MMCME2_ADV","mmcm")):
                    value = re.search(r"^\| " + label + r"\*? +\| +([\d.]+) +\|", table, re.M)[1]
                    self.assertEqual(float(value), r[key])
                if name == "memory":
                    continue
                names = Counter(row["primitive"] for row in rows(report / "memory.tsv", "\t"))
                self.assertEqual(names["RAMB36E1"], r["ramb36"])
                self.assertEqual(names["RAMB18E1"], r["ramb18"])
                timing = summary[step]["timing"]
                detail = rows(report / "paths.csv")
                for key, variants in (("wns_ns", ("setup", "recovery", "max")),
                                      ("whs_ns", ("hold", "removal", "min"))):
                    values = [float(p["slack_ns"]) for p in detail if p["analysis"] in variants
                              and p["start_clock"] and p["end_clock"]]
                    self.assertAlmostEqual(min(values), timing[key], places=3, msg=(name, step, key))

    def test_identical_option_sets(self):
        self.assertEqual(sha(BASE / "profile/ports.json"), sha(BASE / "buffers/ports.json"))
        pins = load(BASE / "profile/ports.json")
        self.assertEqual(len(pins), 259)
        self.assertEqual(sum(name == value for name, value in pins.items()), 108)
        self.assertEqual({name for name, value in pins.items() if value == "1'd1"},
                         set("SPUon SPUSDRAM videoout_on pauseOnCDSlow PadPortEnable1 PadPortDigital1 "
                             "PadPortEnable2 PadPortDigital2".split()))
        self.assertEqual(pins["save_state"], "1'd0")
        self.assertEqual(pins["load_state"], "1'd0")
        audit = load(BASE / "profile-audit.json")
        self.assertEqual(sha(BASE / "profile/ports.json"), audit["vivado_inputs"]["ports.json"])
        self.assertEqual(audit["profile"], {"in": 57, "out": 51, "zero": 117, "one": 8, "open": 26})
        self.assertEqual(audit["ports"], sum(audit["profile"].values()))

    def test_gpu_timing_and_route_coverage(self):
        baseline = load(BASE / "baseline/summary.json")
        self.assertLess(baseline["route"]["timing"]["wns_ns"], 0)
        for name in ("gpu", "fixture", "pal"):
            summary = load(BASE / name / "summary.json")
            self.assertEqual(summary["standard"], "pal" if name == "pal" else "ntsc")
            t = summary["route"]
            self.assertEqual(t["resources"]["mmcm"], 3)
            self.assertEqual(t["checks"]["unconstrained_internal_endpoints"], 0)
            self.assertEqual(t["checks"]["no_clock"], 0)
            self.assertEqual(t["checks"]["multiple_clock"], 0)
            self.assertEqual(summary["nets"]["nets_with_routing_errors"], 0)
            self.assertTrue(summary["bus_skew"]["passed"])
            self.assertEqual(t["timing"]["pulse_failed"], 0, name)
            if name in ("fixture", "pal"):
                self.assertEqual(t["timing"]["setup_failed"], 0, name)
                self.assertEqual(t["timing"]["hold_failed"], 0, name)
                self.assertGreaterEqual(t["timing"]["wns_ns"], 0, name)
                self.assertGreaterEqual(t["timing"]["whs_ns"], 0, name)
            else:
                self.assertEqual(t["timing"]["setup_failed"], 21)
                self.assertLess(t["timing"]["wns_ns"], 0)
            self.assertGreater(t["timing"]["setup_total"], 10000)
            self.assertGreater(len(rows(BASE / name / "receivers.tsv", "\t")), 2)
            cdc = Counter(r["rule"] for r in rows(BASE / name / "route/cdc.csv"))
            self.assertEqual(cdc, Counter({k:v["count"] for k, v in summary["cdc"].items()}))


class SimulationTest(unittest.TestCase):
    def test_simulation_provenance(self):
        summary = load(SIM / "summary.json")
        for file in ("probes.json", "transactions.json", "polygons.json", "replay-inputs.json", "summary.json"):
            for name, value in load(SIM / file)["sources"].items():
                if name.startswith(("phase-b1/", "experiments/")):
                    self.assertEqual(value, sha(ROOT / name), file)
        for key, value in summary["files"].items():
            self.assertEqual(sha(SIM / key), value)
        replay = load(SIM / "replay-inputs.json")
        inputs = load(BASE / "gpu/manifest.json")["inputs"]
        self.assertEqual(replay["stage_manifest_sha256"], sha(SIM / "replay-stage.json"))
        self.assertEqual(len(replay["staged_rtl"]), 22)
        for key, value in replay["staged_rtl"].items():
            self.assertEqual(inputs[key], value, key)

    def test_inferred_ports_and_queue_coverage(self):
        self.assertEqual(sha(SIM / "ram.log"), sha(ROOT / "results/ram-probe.log"))
        self.assertEqual((SIM / "ram.log").read_text().count("PASS,"), 8)
        self.assertIn("CS,CE,WRITE_FIRST", (SIM / "ports.log").read_text())
        data = rows(SIM / "fifo.csv")
        self.assertEqual(len(data), 19)
        self.assertEqual(sum(len(r["clients"].split()) for r in data), 21)
        checks = [sum(int(r[k]) for r in data) for k in ("cycles", "checked", "wraps", "simultaneous")]
        self.assertEqual(checks, [193302, 190430, 710, 57940])
        net = (SIM / "storage.log").read_text()
        self.assertEqual(net.count("PASS,RAM,"), 9)
        self.assertEqual(net.count("PASS,FIFO,"), 6)
        self.assertIn("PASS,MLAB,256,10", net)
        self.assertTrue(net.rstrip().endswith("PASS,storage"))

    def test_nominal_ratios_reset_and_measurements(self):
        inter = Fraction(100) * 63 / 5 / Fraction("15.625")
        cpu = inter * 63 / 5 / 30
        self.assertEqual(cpu, Fraction("33.8688"))
        self.assertEqual(cpu * 1000000 / 768, 44100)
        for name, div, mult, out in (("ntsc", 2, "23.625", "22"), ("pal", 5, "34.25", "12.875")):
            expected = {"clk1x":cpu, "clk2x":cpu*2, "clk3x":cpu*3,
                        "clkvid":Fraction(100)*Fraction(mult)/div/Fraction(out)}
            event = (SIM / f"clocks-{name}.log").read_text()
            observed = {k:float(v) for k,v in re.findall(r"^PERIOD,(\w+),([\d.]+),", event, re.M)}
            self.assertEqual(observed.keys(), expected.keys())
            for key, freq in expected.items():
                self.assertLess(abs(observed[key] * float(freq) - 1000000), 500)
            self.assertIn("WARM_RESET,8", event)
            self.assertIn("RELOCK,", event)
        lines = (SIM / "guard.log").read_text()
        self.assertEqual(lines.count("LOCK_LOSS,"), 3)
        self.assertIn("WATCHDOG,131072", lines)
        proof = (SIM / "model.log").read_text().splitlines()
        self.assertEqual(proof[1::2], ["unsat","sat","unsat","unsat","sat","sat"])

    def test_transfers_and_fault_injection(self):
        meta = load(SIM / "transactions.json")["cases"]
        events = load(SIM / "transactions-traces.json")
        self.assertEqual(len(meta), 14)
        count = writes = injections = 0
        for item in meta:
            messages = events[f"{item['case']}-{item['interval']}"]
            self.assertEqual(trace(messages), item["data_sha256"])
            self.assertEqual(len(messages), item["accesses"])
            self.assertEqual(item["writes"], sum(s.startswith("W,") for s in messages))
            injections += sum(item["overlapping_reads"].values())
            count += len(messages)
            writes += item["writes"]
            self.assertFalse(any("X" in row or "U" in row for row in messages))
        self.assertEqual((count, writes, injections), (692, 510, 278))

    def test_visible_triangle_against_independent_integer_edges(self):
        events = load(SIM / "polygons-traces.json")
        meta = load(SIM / "polygons.json")["cases"]
        self.assertNotEqual(meta[0]["cycles"], meta[1]["cycles"])
        for n, item in enumerate(meta):
            messages = events[str(n+20)]
            self.assertEqual(trace(messages), item["trace_sha256"])
            if n < 2:
                self.assertEqual(messages, events[str(n+22)][:len(messages)])
        # Evaluate the three oriented half-planes for every candidate pixel.
        edges = [((-4, 9), (6, 12)), ((6, 12), (0, 19)), ((0, 19), (-4, 9))]
        def inside(x, y):
            for (x0, y0), (x1, y1) in edges:
                cross = (x1-x0)*(y-y0) - (y1-y0)*(x-x0)
                if cross < 0 or (cross == 0 and y1 > y0):
                    return False
            return True
        visible = {(x,y) for x in range(7) for y in range(9,20) if inside(x,y)}
        self.assertEqual(len(visible), 30)
        for setting in (22, 23):
            pixels = []
            for entry in events[str(setting)][len(events[str(setting-2)]):-1]:
                kind, direction, _, address, burst, mask, data = entry.split(",")
                self.assertEqual((kind, direction, burst), ("B1", "W", "01"))
                y, x_bytes = divmod(int(address, 16), 2048)
                for lane in range(4):
                    if int(mask, 16) >> (lane*2) & 3:
                        self.assertEqual((int(mask,16) >> (lane*2)) & 3, 3)
                        self.assertEqual((int(data,16) >> (lane*16)) & 65535, 31)
                        pixels.append((x_bytes//2 + lane, y))
            self.assertCountEqual(pixels, visible)
        expected = sum(1 << (x + (y-11)*8) for x, y in visible)
        net = (SIM / "graphics.log").read_text()
        self.assertIn(f"CLIP,11,30,{expected:016x}", net)
        self.assertEqual(net.count("FILL,"), 2)
        self.assertEqual(net.count("STATUS,"), 6)
        self.assertTrue(net.rstrip().endswith("PASS,graphics"))

    def test_negative_controls_and_revised_comparison(self):
        comparison = load(SIM / "summary.json")["comparison"]
        self.assertEqual(comparison["pairs"], 4096*1024)
        self.assertEqual(comparison["revised_errors"], 0)
        self.assertTrue((SIM / "clipping.log").read_text().endswith("PASS,clipping\n"))
        self.assertIn("bound check failure at rtl/gpu_poly.vhd:1024",
                      (BASE / "controls/ghdl.log").read_text())
        self.assertIn("Fatal: Clipping: 3 pixels in 2 writes, idle 1",
                      (BASE / "controls/xsim.log").read_text())
        self.assertEqual(sha(PHASE / "sim/baseline_clocks.sv"),
                         load(BASE / "baseline/manifest.json")["inputs"]["rtl/clocks.sv"])

    def test_held_read_requests_and_partial_lanes(self):
        data = rows(SIM / "readback.csv")
        self.assertEqual(len(data), 64)
        self.assertEqual(sum(int(row["cpu_words"]) for row in data), 288)
        self.assertEqual(sum(int(row["beats"]) for row in data), 204)
        self.assertEqual(sum(int(row["extra_beats"]) for row in data), 20)
        for row in data:
            x, w = int(row["x"]), int(row["width"])
            self.assertEqual(int(row["minimum"]), (x+w+3)//4)
            self.assertEqual(int(row["cpu_words"]), (w+1)//2)
            self.assertGreater(int(row["stall_cycles"]), 0)
            if (x,w)==(1,6):
                self.assertEqual(int(row["beats"]), 3)
        events = (SIM / "graphics.log").read_text().splitlines()
        words = [s.split(",")[1] for s in events if s.startswith("GPUREAD,")]
        self.assertEqual(words, ["33332222", "55554444", "77776666"])
        held, = [s for s in events if s.startswith("READBACK,")]
        self.assertEqual(held.split(",")[1:3], ["1","3"])
        self.assertGreater(int(held.split(",")[-1]), 0)

    def test_workloads_against_original_archive(self):
        runs = load(SIM / "replay.json")
        self.assertEqual({(item["case"],item["model_mhz"]) for item in runs},
                         {(7,100),(10,100),(7,162),(10,162),(11,162),(13,162)})
        for item in runs:
            reference = ROOT / "results/gpu-traces" / item["name"]
            self.assertEqual(sha(reference), item["reference_sha256"])
            lines = [re.sub(r"^.*?\.vhd:\d+:\d+:@", "@", s) for s in reference.read_text().splitlines()]
            self.assertEqual(trace(lines), item["trace_sha256"])
            self.assertEqual(len(lines), item["records"])
            completed, = [row for row in lines if "COMPLETED," in row]
            self.assertEqual(int(completed.split("COMPLETED,")[1].split(",")[0]), item["draw_cycles"])


class EvidenceTest(unittest.TestCase):
    def test_memory_blocks_and_added_storage(self):
        block_rows = rows(BASE / "bram/blocks.csv")
        cells = rows(BASE / "bram/cells.csv")
        self.assertEqual(len(cells), 203)
        self.assertEqual(len({(v["tool"], v["name"]) for v in cells}), len(cells))
        self.assertEqual(len(block_rows), 10)
        for engine, total in (("yosys", 73.5), ("vivado", 89.5)):
            calc = Counter()
            for item in cells:
                if item["tool"] == engine:
                    calc[item["block"]] += {"RAMB36E1": 1, "RAMB18E1": 0.5}[item["primitive"]]
            self.assertEqual(total, sum(calc.values()))
            for item in block_rows:
                self.assertEqual(calc[item["block"]], float(item[engine]))
                self.assertEqual(float(item["delta"]), float(item["vivado"]) - float(item["yosys"]))
        self.assertEqual(sum(float(r["delta"]) for r in block_rows), 16)
        mapped = Counter((r["name"].split("/")[0], r["primitive"]) for r in
                         rows(BASE / "buffers/synth/memory.tsv", "\t"))
        self.assertEqual(mapped, {("spu_store", "RAMB36E1"): 112, ("cd_store", "RAMB36E1"): 19,
                                  ("subsystem", "RAMB36E1"): 73, ("subsystem", "RAMB18E1"): 33})

    def test_netlist_and_replay_bindings(self):
        for bench, stage in (("storage", "memory"), ("graphics", "gpu")):
            captured = load(SIM / f"{bench}-inputs.json")
            meta = load(BASE / stage / "summary.json")
            for key in ("manifest.json", "post_synth.dcp"):
                self.assertEqual(captured[key], meta["hashes"][key])
            for key in ("netlist.sh", f"{bench}_tb.sv"):
                self.assertEqual(captured[key], sha(PHASE / "sim" / key))
            if stage == "memory":
                self.assertEqual(captured["netlist.v"], meta["hashes"]["netlist.v"])
            else:
                self.assertEqual(captured["netlist.v"], load(SIM / "summary.json")["netlists"]["netlist_sha256"])
                self.assertEqual(captured["manifest.json"], sha(SIM / "replay-stage.json"))

    def test_implementation_path_accounting(self):
        for stage in ("baseline", "gpu", "fixture", "pal"):
            folder = BASE / "checks" / stage
            results = load(folder / "summary.json")
            paths = rows(folder / "endpoints.tsv", "\t")
            full = load(BASE / stage / "summary.json")
            info = results["inputs"]
            self.assertEqual(info["summary.json"], sha(BASE / stage / "summary.json"))
            for key in ("manifest.json", "routed.dcp"):
                self.assertEqual(info[key], full["hashes"][key])
            for file in ("flow/review.tcl", "review.sh", "review.py"):
                self.assertEqual(info[Path(file).name], sha(PHASE / file))
            self.assertEqual(info["endpoints.tsv"], sha(folder / "endpoints.tsv"))
            for tag, slot, slack in (("max", "setup", "wns_ns"), ("min", "hold", "whs_ns")):
                summary = results[slot]
                timing = full["route"]["timing"]
                group = [r for r in paths if r["mode"] == tag]
                negative = [r for r in group if r["group"] == "violation"]
                self.assertEqual(len(negative), summary["failed"])
                self.assertEqual(len(negative), timing[slot + "_failed"])
                self.assertEqual(len(negative), sum(summary["categories"].values()))
                if negative:
                    self.assertEqual(min(float(p["SLACK"]) for p in negative), timing[slack])
                    self.assertTrue(all(float(p["SLACK"]) < 0 for p in negative))
                regs, = [float(p["SLACK"]) for p in group if p["group"] == "registers"]
                self.assertEqual(regs, summary["slack_ns"]["registers"])
                if stage in ("fixture", "pal"):
                    self.assertGreaterEqual(regs, 0)
                    self.assertEqual(negative, [])
                elif stage == "gpu" and tag == "min":
                    self.assertGreaterEqual(regs, 0)
                    self.assertTrue(all(p["STARTPOINT_PIN"].startswith(("bus_", "vram_", "video_enable"))
                                        for p in negative))
            if stage == "baseline":
                self.assertEqual(results["hold"]["categories"], {"vram_input": 859, "bus_input": 267})
                self.assertEqual(results["setup"]["categories"], {"internal": 273})
                continue
            if stage == "gpu":
                self.assertEqual(results["setup"]["categories"], {"internal": 21})
            self.assertEqual(results["payload"]["endpoints"], 20)
            self.assertEqual(results["settings_a"]["endpoints"], results["settings_b"]["endpoints"])
            for name in ("line_tag", "payload", "settings_tag", "settings_a", "settings_b"):
                samples = [r for r in paths if r["group"] == name]
                limit = 4 if name == "settings_tag" else 8
                self.assertEqual(len(samples), results[name]["endpoints"])
                self.assertEqual(max(float(r["DATAPATH_DELAY"]) for r in samples), results[name]["max_data_ns"])
                self.assertTrue(all(float(r["REQUIREMENT"]) == limit and float(r["SLACK"]) >= 0
                                    for r in samples))
                self.assertLessEqual(results[name]["max_data_ns"], limit)
            self.assertGreaterEqual(min(results["publish"].values()), 0)

    def test_bram_collision_guard_and_control(self):
        hazards = load(BASE / "hazards/summary.json")
        self.assertEqual(hazards["revision"], REV)
        self.assertEqual(hazards["stage_sha256"], sha(BASE / "gpu/manifest.json"))
        for key, value in hazards["sources"].items():
            self.assertEqual(value, sha(ROOT / key), key)
        tx = hazards["transactions"]
        self.assertEqual(len(tx), 14)
        self.assertEqual(sum(item["requests"] for item in tx), 692)
        orig = Counter()
        for item in tx:
            self.assertEqual(item["protected"], {})
            orig.update(item["original"])
        self.assertEqual(orig, {"icache": 256, "ilineram": 22})
        dither_hits = sum(v for k, v in hazards["control_instances"].items() if ":igpu_dither:" in k)
        self.assertEqual(dither_hits, 4)
        self.assertEqual(hazards["readback"]["reference"], {})
        self.assertEqual(hazards["readback"]["protected"], {})
        self.assertGreater(hazards["readback"]["original"]["ilineram"], 0)

        control = load(BASE / "hazards/control/summary.json")
        self.assertEqual(control["revision"], REV)
        self.assertEqual(control["errors_at_readback"], 2)
        self.assertEqual(control["log_sha256"], sha(BASE / "hazards/control/unprotected.log"))
        self.assertEqual(control["script_sha256"], sha(PHASE / "sim/hazard_log.py"))
        self.assertEqual(control["inputs"]["netlist.sh"], sha(PHASE / "sim/netlist.sh"))
        self.assertEqual(control["inputs"]["graphics_tb.sv"], sha(PHASE / "sim/graphics_tb.sv"))

    def test_gp1_skew_and_timing_windows(self):
        folder = BASE / "settings"
        stats = load(folder / "summary.json")
        self.assertEqual(stats["csv_sha256"], sha(folder / "gp1.csv"))
        self.assertEqual(stats["proof_sha256"], sha(folder / "windows.log"))
        for key, value in stats["sources"].items():
            self.assertEqual(value, sha(ROOT / key))
        data = rows(folder / "gp1.csv")
        self.assertEqual(Counter(r["standard"] for r in data), {"ntsc": 6, "pal": 6})
        self.assertEqual(len({(r["standard"], r["phase_ps"]) for r in data}), 12)
        for row in data:
            self.assertEqual(int(row["words"]), 4096)
            self.assertEqual(row["words"], row["delayed_words"])
            self.assertGreater(int(row["original_mixed_samples"]), 0)
            self.assertEqual(int(row["revised_errors"]), 0)
        self.assertEqual(sum(int(v["original_mixed_samples"]) for v in data), 6044)
        checks = (folder / "windows.log").read_text().splitlines()[1::2]
        self.assertEqual(checks, ["unsat", "sat", "sat", "unsat", "sat"])
        # Independent endpoint arithmetic for the bounded-skew assumptions.
        self.assertEqual(-1 + 2*18 - (16 + 8), 11)
        self.assertAlmostEqual(2*29.3 + 13 - (4 + 3*19.5 + 1), 8.1)
        self.assertEqual(-1 + 2*14 - 8, 19)
        self.assertEqual(60 - (8 + 3*15.5 + 1), 4.5)

    def test_scanline_timing_and_bursts(self):
        folder = BASE / "lines"
        info = load(folder / "summary.json")
        self.assertEqual(info["inputs"]["stage_sha256"], sha(BASE / "gpu/manifest.json"))
        for name, value in info["inputs"]["scripts"].items():
            self.assertEqual(sha(ROOT / name), value)
        for name, value in info["traces"].items():
            self.assertEqual(sha(folder / name), value)
        requests = rows(folder / "requests.csv")
        changes = rows(folder / "changes.csv")
        self.assertEqual(len(requests), 12 * 24)
        self.assertEqual(len(info["cases"]), 12)
        def select(table, case, mode, ps):
            return [r for r in table if int(r["workload"]) == case and r["mode"] == mode and int(r["delay_ps"]) == ps]
        for case in [4, 5, 6]:
            ref = select(requests, case, "original", 0)
            for mode in ("original", "toggle"):
                for delay in (0, 2300):
                    observed = select(requests, case, mode, delay)
                    self.assertEqual(len(observed), 24)
                    for i, sample in enumerate(observed):
                        if case == 4:
                            expected = ((i + 1) * 2048, 80)
                        else:
                            expected = ((i // 2 + 1) * 4096 + (i % 2)*1024, 128 if i % 2 == 0 else
                                        (32 if case == 5 else 112))
                        self.assertEqual((int(sample["address_bytes"]), int(sample["beats"])), expected)
                    signals = select(changes, case, mode, delay)
                    src, dst = [[int(v["line"]) for v in signals if v["side"] == side] for side in ("SRC", "DST")]
                    record, = [v for v in info["cases"] if v["workload"] == case and
                               v["mode"] == mode and v["delay_ps"] == delay]
                    diff = [int(a["cycle"]) - int(b["cycle"]) for a,b in zip(observed, ref, strict=True)]
                    self.assertEqual(sum(x != 0 for x in diff), record["shifted"])
                    if mode == "original" and delay:
                        self.assertNotEqual(src, dst)
                        self.assertTrue(record["intermediate"])
                        self.assertEqual(max(map(abs, diff)), 1)
                    else:
                        self.assertEqual(src, dst)
                        self.assertFalse(any(diff))
                        self.assertFalse(record["intermediate"])

    def test_frequency_matrix(self):
        folder = BASE / "model"
        info = load(folder / "summary.json")
        self.assertEqual(sha(folder / "comparison.csv"), info["comparison_sha256"])
        self.assertEqual(sha(PHASE / "sim/frequencies.py"), info["script_sha256"])
        self.assertEqual(sha(BASE / "gpu/manifest.json"), info["stage_sha256"])
        self.assertEqual(info["simulation_sha256"], load(SIM / "replay-inputs.json")["executable_sha256"])
        self.assertEqual(set(info["reference"]), {r["name"] for r in load(SIM / "replay.json")})
        table = rows(folder / "comparison.csv")
        self.assertEqual([(int(r["workload"]), int(r["mhz"])) for r in table],
                         [(n, f) for n in (7, 10, 11, 13) for f in (100, 110, 162)])
        for row in table:
            name = "-".join(row[k] for k in ("workload", "mhz", "target_MB_s")) + "-8-true.log"
            log = (folder if name in info["new_simulations"] else ROOT/"results/gpu-traces") / name
            self.assertEqual(info["traces"][name], sha(log))
            text = log.read_text()
            self.assertEqual(row["layout"], "split")
            self.assertEqual(row["bypass"], "1")
            self.assertEqual(int(row["target_MB_s"]), 32 if int(row["workload"]) <= 10 else 48)
            fetch = [int(t) for t in re.findall(r"FETCH,(\d+)", text.split("START,")[1])]
            self.assertEqual(len(fetch), int(row["completed_line_fetches"]))
            self.assertEqual(max(fetch, default=0), int(row["max_fetch_cycles"]))
            if row["status"] == "gpu_error":
                self.assertIn(name, info["aborted"])
                self.assertIn("(assertion failure): GPU error", text)
                self.assertIn("START,", text)
                self.assertEqual(row["draw_cycles"], "")
                self.assertEqual(row["fields_crossed"], "")
            else:
                self.assertEqual(row["status"], "ok")
                self.assertIn("simulation finished", text)
                draw, fields = re.search(r"COMPLETED,(\d+),(\d+)", text).groups()
                self.assertEqual((draw, fields), (row["draw_cycles"], row["fields_crossed"]))
                self.assertEqual(round(int(draw) / 67737.6, 4), float(row["draw_ms"]))


class DeliverableTest(unittest.TestCase):
    def test_budget_not_double_counting_the_gpu_or_demo(self):
        data = load(BASE / "budget.json")
        a = load(ROOT / "results/phase-a/vivado/100/summary.json")["routed"]
        b = load(BASE / "buffers/summary.json")["synth"]["resources"]
        gpu = load(BASE / "gpu/summary.json")["route"]["resources"]
        for key in ("lut", "ff", "dsp", "ramb18", "ramb36"):
            shell = a["mega65_r6"][key] - a["CORE"][key]
            self.assertEqual(shell, data["phase_a_minus_demo"][key])
            self.assertEqual(shell + gpu[key], data["phase_b"]["used"][key])
            amount = shell + b[key] + data["gpu_boundary_only"][key]
            self.assertEqual(amount, data["core_with_buffers"]["used"][key])
        self.assertEqual(data["core_with_buffers"]["free"]["bram36_equivalent"] - 9.5,
                         data["remaining_after_fir"]["bram36_equivalent"])
        self.assertEqual(data["vram_tiles_16bit"], 256)
        self.assertLess(data["remaining_after_fir"]["bram36_equivalent"], 256)
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            command(PHASE / "diagrams.py", "--out", folder)
            for name in ("clocks", "budget", "windows"):
                file = f"phase-b1-{name}.svg"
                self.assertEqual(sha(folder/file), sha(ROOT/"assets"/file))

    def test_workbook_keeps_manual_decisions_and_board_captures(self):
        with tempfile.TemporaryDirectory() as work:
            generated = Path(work) / "copy.xlsx"
            command(PHASE / "status.py", generated)
            # Compare the members, not the container: the compressed bytes depend on the zlib version
            with ZipFile(generated) as new, ZipFile(BASE / "status.xlsx") as ref:
                self.assertEqual(new.namelist(), ref.namelist())
                for name in ref.namelist():
                    self.assertEqual(new.read(name), ref.read(name), name)
            self.assertEqual(sha(generated.with_suffix(".runs.json")),
                             sha(ROOT / "results/phase-a/status.runs.json"))
        with ZipFile(ROOT / "results/phase-a/status.xlsx") as a, ZipFile(BASE / "status.xlsx") as b:
            self.assertEqual(a.namelist(), b.namelist())
            def xml(book, sheet):
                return ET.fromstring(book.read(f"xl/worksheets/sheet{sheet}.xml"))
            for key in a.namelist():
                if key not in (f"xl/worksheets/sheet{i}.xml" for i in [1,2,5]):
                    self.assertEqual(a.read(key), b.read(key))
                elif key.endswith(".xml"):
                    self.assertEqual(re.findall(b"<f>.*?</f>", a.read(key)), re.findall(b"<f>.*?</f>", b.read(key)))
            self.assertEqual(xml(b,1).find(".//{*}c[@r='J9']/{*}v").text, "1 / 4")
            self.assertEqual(xml(b,2).find(".//{*}c[@r='G10']/{*}is/{*}t").text, "Erledigt")
            for row in range(5,9):
                for col in ("D","E","F"):
                    addr = f".//{{*}}c[@r='{col}{row}']"
                    self.assertEqual(ET.tostring(xml(a,5).find(addr)), ET.tostring(xml(b,5).find(addr)))

    def test_local_references(self):
        for file in (PHASE / "README.md", BASE / "README.md"):
            for target in re.findall(r"\]\(([^)]+)\)", file.read_text()):
                if target.startswith(("https://", "#")):
                    continue
                path = (file.parent / target.split("#")[0]).resolve()
                self.assertTrue(path.is_relative_to(ROOT) and path.exists(), target)
        self.assertTrue((BASE / "phase-b1.pdf").read_bytes().startswith(b"%PDF-"))


if __name__ == "__main__":
    unittest.main()
