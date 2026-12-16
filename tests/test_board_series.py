"""Audit measured SDRAM series, timing forecasts and the portable results workbook."""

from datetime import datetime
from hashlib import sha256
from contextlib import redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, Mock, patch
from xml.etree import ElementTree as ET
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-a"
RESULTS = ROOT / "results/phase-a"
VIVADO = RESULTS / "vivado"
REFRESH = RESULTS / "refresh"
sys.path.insert(0, str(PHASE))
sys.path.insert(0, str(PHASE / "sim"))
import campaign
import figures
import hardware
import margin
import measure
import record
import recovery
import reproduce
import schedule
import series
import status


def load(path):
    return json.loads(path.read_text())


class ForecastTests(unittest.TestCase):
    def test_schedule_ranges_match_every_capture(self):
        manifest = load(REFRESH / "manifest.json")
        self.assertEqual(len(set(schedule.FIELDS)), 300)
        self.assertEqual(list(schedule.FIELDS), manifest["fields"])
        for mhz in schedule.LONG_CLOCKS:
            self.assertRegex(manifest[f"crosscheck_{mhz}mhz_64ms_sha256"], r"^[0-9a-f]{64}$")
        limits, matches = schedule.analyze(REFRESH, RESULTS)
        self.assertEqual(len(limits), 10)
        for row in limits:
            self.assertEqual(row["offsets"], row["mhz"] * 1000 // 128 - 27)
            self.assertGreater(row["distinct"], 1)
            if row["profile"] == "S" and row["mhz"] < 162:
                self.assertGreater(row["drain_ms_min"], 1)
                self.assertLess(row["min_service_percent_max"], 99)
            else:
                self.assertEqual(row["ms_peak_max"], 0)
                self.assertEqual(row["min_service_percent_min"], 100)
                self.assertEqual(row["drain_ms_max"], 0)
        expected = {"vivado/" + r["frame"] for r in campaign.collect() if r["profile"] in "MSD"}
        self.assertEqual({r["file"] for r in matches if r["file"].startswith("vivado/")}, expected)
        self.assertEqual(len(matches), len(expected)+8)
        self.assertTrue(all(r["compatible_offsets"] >= 1 and r["counters"] == 300 for r in matches))
        with tempfile.TemporaryDirectory() as work:
            for name, rows in (("bounds", limits), ("matches", matches)):
                target = Path(work) / f"{name}.csv"
                campaign.write_csv(rows, target)
                self.assertEqual(target.read_bytes(), (REFRESH / target.name).read_bytes())

    def test_forecast_was_recorded_before_telemetry(self):
        for row in (r for r in campaign.collect() if r["profile"] == "D"):
            path = VIVADO / row["frame"]
            file = "prediction.json" if row["mhz"] == 100 else f"prediction-{row['mhz']}.json"
            forecast = load(REFRESH / file)
            issued = datetime.fromisoformat(forecast.pop("issued_utc"))
            received = load(path.parent / "run.json")["capture_files"][path.name]["file_mtime_utc"]
            self.assertLess(issued, datetime.fromisoformat(received))
            self.assertEqual(forecast, schedule.prediction(REFRESH, path.parent.parent))
            counters, _ = measure.decode(path.read_bytes())
            stats = schedule.stats(counters, row["mhz"])
            for key, (low, high) in forecast["bounds"].items():
                self.assertLessEqual(low, stats[key])
                self.assertLessEqual(stats[key], high)

    def test_110_full_simulation(self):
        folder = RESULTS / "full-110"
        manifest = load(folder / "manifest.json")
        self.assertEqual(manifest["sources"], record.fingerprints())
        self.assertEqual(manifest["clocks"], [110])
        self.assertFalse(manifest["fast"])
        with tempfile.TemporaryDirectory() as work:
            copy = Path(work) / "data"
            shutil.copytree(folder, copy)
            record.collect(copy)
            for name in ("summary.csv", "metrics.json"):
                self.assertEqual((copy / name).read_bytes(), (folder / name).read_bytes())


class BoardSeriesTests(unittest.TestCase):
    def test_reference_wrapper_reproduces_recorded_demo_inputs(self):
        manifest=load(RESULTS/"demo-manifest.json")
        self.assertEqual(manifest,load(next((VIVADO/"demo").glob("*/manifest.json"))))
        wrapper=PHASE/"board/demo.tcl"
        self.assertEqual(manifest["build_tcl_sha256"],campaign.digest(wrapper))
        # The post-route probes were added later. Everything through routing
        # and the opening of the implementation run must be identical.
        original=wrapper.read_text().split("report_utilization -hierarchical")[0]
        current=(PHASE/"board/build.tcl").read_text().split("report_utilization -hierarchical")[0]
        self.assertEqual(original,current)
        self.assertIn("run_stage impl_1 route_design",current)

    def test_idle_identity_before_followup(self):
        long_file, = (VIVADO / "100").glob("*/01-D.frame")
        previous = long_file.read_bytes()
        link = Mock(in_waiting=0)
        link.read.side_effect = [previous[900:], previous[:200], previous[200:]]
        hardware.expect_running(link, previous)
        link.read.side_effect = [long_file.with_name("00-initial.frame").read_bytes()]
        with self.assertRaises(RuntimeError):
            hardware.expect_running(link, previous)
        with self.assertRaises(TimeoutError):
            hardware.expect_running(link, previous, 0)
        link.write.assert_not_called()

    def test_reset_interrupts_each_handover_before_programming_or_uart(self):
        """A reset at either idle check, or before a command, must stop the series."""
        old, = (VIVADO/"100-p15").glob("*/04-S.frame")
        latest = old.read_bytes()
        reboot = (old.parent/"00-initial.frame").read_bytes()
        config = load(old.parent/"manifest.json")
        for program, packets, scanned in ((True,[reboot],0), (True,[latest,reboot],1),
                                          (False,[reboot],0), (False,[latest,reboot],0)):
            with self.subTest(program=program,packets=len(packets)), tempfile.TemporaryDirectory() as work:
                root = Path(work)
                argv = ["hardware.py",str(root),"--expect-running",str(old),"--commands","D",
                        "--out",str(root/"out")]
                if program:
                    argv.append("--program-r6")
                serial = Mock()
                link = MagicMock(in_waiting=0)
                link.read.side_effect = packets
                serial.Serial.return_value = link

                def stub_archive(stage,directory,config,sha,programming):
                    directory.mkdir()

                with (patch.dict(sys.modules,{"serial":serial}), patch.dict(os.environ,{}),
                      patch.object(sys,"argv",argv), patch.object(hardware,"check_stage",return_value=config),
                      patch.object(hardware,"check_build",return_value=(root/"probe.bit","0"*64)),
                      patch.object(hardware,"usb_pair",return_value=("mock",0,"mock")),
                      patch.object(hardware.shutil,"which",return_value=None),
                      patch.object(hardware,"archive",side_effect=stub_archive),
                      patch.object(hardware,"detect",return_value="test") as detect,
                      patch.object(hardware,"loader") as program_loader,
                      redirect_stdout(StringIO()), self.assertRaises(RuntimeError)):
                    hardware.main()
                self.assertEqual(detect.call_count,scanned)
                program_loader.assert_not_called()
                link.write.assert_not_called()
                self.assertFalse(link.dtr)
                self.assertFalse(link.rts)

    def test_histogram_aggregation(self):
        windows = list(series.collect())
        self.assertEqual(sum(r["windows"] for r in windows),
                         sum(r["profile"] in "MSD" for r in campaign.collect()))
        for w in windows:
            rate = 2592 if w["profile"] == "S" else 1440
            self.assertEqual(w["short_reads"], rate*w["each_ms"]*w["windows"])
            self.assertLessEqual(w["p50_ns"], w["p99_ns"])
            self.assertLessEqual(w["p99_ns"], w["max_ns"])
            self.assertGreater(w["reads_over_16_gpu_cycles"], 0)
            self.assertLess(w["reads_over_16_gpu_cycles"], w["short_reads"])
            self.assertGreaterEqual(w["mean_ns"], w["mean_ns_min"] - 0.00005)
            self.assertLessEqual(w["mean_ns"], w["mean_ns_max"] + 0.00005)
            if w["profile"] != "S":
                self.assertEqual(w["min_rate_percent"], 100)
                self.assertEqual(w["max_ms_peak"], 0)
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "windows.csv"
            campaign.write_csv(windows, path)
            self.assertEqual(path.read_bytes(), (RESULTS / path.name).read_bytes())

    def test_board_csv_and_identifiers(self):
        rows = campaign.collect()
        self.assertEqual(len({r["frame"] for r in rows}), len(rows))
        self.assertEqual(sum(r["faults"] != "" for r in rows), 1)
        self.assertEqual(rows[0]["data_errors"], 25_166_849)
        self.assertEqual(rows[0]["faults"], "data_mismatch")
        self.assertTrue(all(r["data_errors"] == int(r["profile"] == "F") for r in rows[1:]))
        self.assertEqual(sum(r["profile"] == "D" and r["mhz"] == 100 for r in rows), 1)
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "board.csv"
            campaign.write_csv(rows, path)
            self.assertEqual(path.read_bytes(), (RESULTS / path.name).read_bytes())

    def test_long_capture(self):
        long = [r for r in campaign.collect() if r["profile"] == "D"]
        self.assertEqual([(r["mhz"],r["phase_steps"],r["after_uart_gap"]) for r in long],
                         [(100,13,False),(110,14,True)])
        for row in long:
            packet = VIVADO / row["frame"]
            r, timing, sha = status.archived(packet)
            self.assertTrue(r["long_run_candidate"])
            self.assertFalse(r["missed_targets"])
            self.assertFalse(r["errors"])
            self.assertFalse(r["clipped"])
            self.assertEqual(r["window_ms"], 1_800_000)
            self.assertEqual(r["workload_physical_bytes"], 206_899_200_000)
            self.assertEqual(r["useful_bytes"], 178_099_200_000)
            self.assertEqual(r["masked_write_bytes"], 14_400_000_000)
            self.assertEqual(r["short_reads"], 2_592_000_000)
            self.assertEqual(r["commands"], (6000 + 1440 + 8*(288+578))*1_800_000 + 50_334_722 + 40_960)
            self.assertEqual(r["audit_reads"], 40_960)
            self.assertEqual(r["bist_reads"], 25_166_849)
            self.assertEqual(r["classes"]["cpu"]["offered"], 9_000_000_000)
            self.assertEqual(r["drain_ticks"], 0)
            self.assertLessEqual(r["mean_gpu_cycles"], 16)
            self.assertLessEqual(r["max_refresh_gap"], r["mhz"]*1000//128)
            self.assertGreaterEqual(row["host_file_interval_s"], 1799)
            self.assertLess(row["host_file_interval_s"], 1810)
            self.assertGreaterEqual(min(timing.values()), 0)
            self.assertEqual(sha, row["bitstream_sha256"])
            ticks, _ = measure.decode(packet.read_bytes())
            self.assertEqual(ticks[18], r["mhz"]*1_800_000_000)
            self.assertEqual(sum(ticks[64:]), r["short_reads"])
            self.assertFalse(measure.analyze(packet.read_bytes())["long_run_candidate"])
            for c in r["classes"].values():
                self.assertEqual(c["peak_at_ms_end"], 0)
                self.assertEqual(c["offered"], c["completed"])
                self.assertEqual(c["offered"], c["drained"])
                self.assertEqual(c["served_percent"], 100)
        self.assertEqual((ROOT/"assets/phase-a-board.svg").read_text(), figures.board())

    def test_interrupted_uart_receipt_and_negative_controls(self):
        run, = (VIVADO / "110").glob("*/01-D.frame")
        folder = run.parent
        meta = load(folder / "run.json")
        self.assertEqual(campaign.check_reception(folder, meta), run.name)
        self.assertEqual(meta["frame_sha256"][run.name], meta["capture_files"][run.name]["uart_sha256"])
        self.assertEqual(run.stat().st_size, 2568)
        for key, value in (("received_before_interruption",1), ("received_bytes",2567),
                           ("interrupted_utc",meta["start_utc"]), ("listen_start_utc",meta["start_utc"]),
                           ("received_utc",meta["start_utc"]), ("mode","active")):
            broken = load(folder / "run.json")
            broken["uart_recovery"][key] = value
            with self.assertRaises(ValueError):
                campaign.check_reception(folder, broken)
        bad = load(folder / "run.json")
        bad["commands"][-1] = "DD"
        with self.assertRaises(ValueError):
            campaign.check_reception(folder, bad)
        del bad["capture_files"][run.name]
        with self.assertRaises(ValueError):
            campaign.check_reception(folder, bad)

    def test_passive_recovery_never_sends_or_accepts_a_restart(self):
        long, = (VIVADO/"110").glob("*/01-D.frame")
        previous = (long.parent/"00-initial.frame").read_bytes()
        reboot = next((VIVADO/"110").glob("*/01-F.frame")).with_name("00-initial.frame").read_bytes()
        good = long.read_bytes()
        link = Mock(in_waiting=0)
        link.read.side_effect = [good[850:],good[:38],good[38:]]
        packet,report=recovery.receive(link,previous,1)
        self.assertEqual(packet,good)
        self.assertEqual(report,load(long.with_suffix(".json")))
        corrupt = good[:-1]+bytes([good[-1]^1])
        for invalid in (reboot,previous,corrupt,next((VIVADO/"100").glob("*/01-D.frame")).read_bytes()):
            link.read.side_effect = [invalid]
            with self.assertRaises(ValueError):
                recovery.receive(link,previous,1)
        with self.assertRaises(TimeoutError):
            recovery.receive(link,previous,0)
        link.write.assert_not_called()

    def test_passive_reception_merge_preserves_empty_file_and_metadata(self):
        long, = (VIVADO/"110").glob("*/01-D.frame")
        info=load(long.parent/"run.json")
        gap=info.pop("uart_recovery")
        with tempfile.TemporaryDirectory() as work:
            src=Path(work)/"input"
            rx=src/"reception"
            dst=Path(work)/"verified"
            shutil.copytree(long.parent,src)
            rx.mkdir()
            for name in ("01-D.frame","01-D.json"):
                (src/name).rename(rx/name)
            (rx/"01-D.uart").write_bytes(long.read_bytes())
            (src/"01-D.uart").touch()
            # Reconstruct the time relationship from the portable recording.
            for name,file in (("00-initial",src/"00-initial.uart"),("01-D",rx/"01-D.uart")):
                file.touch()
                t=datetime.fromisoformat(info["capture_files"][name+".frame"]["file_mtime_utc"]).timestamp()
                os.utime(file,(t,t))
            (src/"run.json").write_text(json.dumps(info))
            (rx/"reception.json").write_text(json.dumps({k:gap[k] for k in (
                "mode","listen_start_utc","received_utc","received_bytes")}))
            with self.assertRaises(ValueError):
                recovery.merge(src,rx,dst,info["start_utc"],gap["reason"])
            self.assertFalse(dst.exists())
            recovery.merge(src,rx,dst,gap["interrupted_utc"],gap["reason"])
            self.assertEqual((src/"01-D.uart").stat().st_size,0)
            self.assertEqual((dst/"01-D.frame").read_bytes(),long.read_bytes())
            self.assertEqual(load(dst/"run.json")["uart_recovery"],gap)
            self.assertEqual(campaign.check_reception(dst,load(dst/"run.json")),long.name)
            (src/"01-D.uart").write_bytes(b"partial")
            with self.assertRaises(ValueError):
                recovery.pending(src)

    def test_two_clock_series_have_independent_repeats(self):
        windows = {(r["mhz"],r["phase_steps"],r["profile"]): r for r in series.collect()}
        for mhz, steps in ((100,13),(110,14)):
            m, s, d = (windows[mhz,steps,profile] for profile in "MSD")
            self.assertEqual((m["windows"],s["windows"],d["windows"]),(13,13,1))
            self.assertEqual((m["each_ms"],s["each_ms"],d["each_ms"]),(10,10,1_800_000))
            self.assertEqual(m["useful_MBps_min"],d["useful_MBps_max"])
            self.assertEqual(m["useful_MBps_max"],98.944)
            self.assertGreater(s["drain_ms_min"],1)
            self.assertLess(s["useful_MBps_max"],170.112)
        for metric in ("p50_ns","p99_ns","mean_ns","max_ns","fraction_over_16_percent"):
            self.assertLess(windows[110,14,"D"][metric],windows[100,13,"D"][metric])

    def test_incomplete_drive_paths_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            directory = Path(work) / "bad"
            shutil.copytree(VIVADO / "100", directory)
            data = directory / "drive-paths.csv"
            data.write_text("".join(data.read_text().splitlines(keepends=True)[:-1]))
            with self.assertRaises(ValueError):
                campaign.compare_design(directory, VIVADO / "demo")

    def test_phase_sweep_unique_pin_groups(self):
        data = margin.collect()
        measured = {r["steps"]:r for r in data if r["runs_M"]}
        self.assertEqual(set(measured),{11,13,15})
        self.assertEqual([measured[k]["worst_ps"] for k in (11,13,15)],[174,486,215])
        self.assertEqual((ROOT/"assets/phase-a-margin.svg").read_text(),figures.margin())
        center = VIVADO / "100"
        central_paths = margin.unique_paths(center)
        self.assertEqual(len(central_paths),140)
        self.assertEqual(margin.compare_paths(central_paths,central_paths,0),0)
        with self.assertRaises(ValueError):
            margin.compare_paths(central_paths,central_paths,0.3125)
        for r in data:
            self.assertEqual(r["paths"],140)
            self.assertLessEqual(r["max_slack_deviation_ps"],0.5)
            self.assertEqual(r["checks_without_injection"],25_166_849*sum(r["runs_"+k] for k in "IMSD"))
            self.assertEqual(r["shift_ps"],(r["steps"]-13)*156.25)
            self.assertGreaterEqual(r["worst_ps"],0)
            if r["runs_M"]:
                self.assertGreaterEqual(r["runs_I"],2)
                self.assertGreaterEqual(r["runs_F"],1)
                self.assertGreaterEqual(r["runs_S"],1)
        with tempfile.TemporaryDirectory() as work:
            table = Path(work)/"margin.csv"
            campaign.write_csv(data,table)
            self.assertEqual(table.read_bytes(),(RESULTS / table.name).read_bytes())

    def test_corrupted_drive_and_template_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            target = Path(work)/"changed"
            shutil.copytree(VIVADO / "100",target)
            report = target/"drive-paths.csv"
            lines = report.read_text().splitlines(keepends=True)
            report.write_text(lines[0]+lines[1]+"".join(lines[1:]))
            with self.assertRaises(ValueError):
                margin.unique_paths(target)
            path = target/"manifest.json"
            manifest = load(path)
            manifest["probe_files"]["u44_r6.sv"] = "0"*64
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                margin.shared_inputs(target)

    def test_compare_routed_variants_and_reject_failed_clock(self):
        routes = series.routed()
        runs = {r["bitstream_sha256"] for r in campaign.collect() if not r["faults"]}
        for r in routes:
            path = VIVADO/r["folder"]
            if r["r6_sessions"]:
                self.assertTrue(r["timing_passed"])
                self.assertIn(r["bitstream_sha256"], runs)
                self.assertEqual(status.read_timing(path), load(path/"summary.json")["timing_ns"])
            if not r["timing_passed"]:
                self.assertIsNone(r["bitstream_sha256"])
                self.assertFalse(r["r6_sessions"])
                self.assertLess(r["width_ns"], 0)
                with self.assertRaises(ValueError):
                    status.read_timing(path)
        failed, = (r for r in routes if r["folder"] == "133-first")
        self.assertEqual(failed["internal_setup_fail"], 905)
        self.assertEqual(failed["rx_setup_fail"], 16)
        self.assertEqual(failed["rx_hold_fail"], 16)
        self.assertEqual(failed["all_setup_fail"], 921)
        self.assertEqual(failed["width_ns"], -0.718)
        self.assertEqual(failed["all_hold_fail"], 16)
        upper, = (r for r in routes if r["folder"] == "162-first")
        self.assertEqual((upper["all_setup_fail"],upper["all_hold_fail"]),(6315,0))
        self.assertEqual((upper["rx_setup_fail"],upper["rx_hold_fail"]),(16,0))
        self.assertEqual(upper["width_ns"],-2.014)
        self.assertLess(upper["wns_ns"],-3.14)
        self.assertGreater(upper["whs_ns"],0)
        with tempfile.TemporaryDirectory() as work:
            file = Path(work)/"routed.csv"
            campaign.write_csv(routes, file)
            self.assertEqual(file.read_bytes(), (RESULTS/file.name).read_bytes())

    def test_negative_timing_records_do_not_become_measurements(self):
        trial=VIVADO/"133-first"
        frequency,slack=status.routing_stop(trial)
        self.assertEqual(frequency,133)
        self.assertLess(slack["WNS"],0)
        for folder in (VIVADO/"100",RESULTS/"interlace/board-first"):
            with self.assertRaises(ValueError):
                status.routing_stop(folder)
        with tempfile.TemporaryDirectory() as work:
            path=Path(work)/"only_timing.xlsx"
            with self.assertRaises(ValueError):
                status.export(path,stops=[trial,trial])
            status.export(path,stops=[trial])
            self.assertFalse(path.with_suffix(".runs.json").exists())
            with ZipFile(path) as workbook:
                sheet = ET.fromstring(workbook.read("xl/worksheets/sheet3.xml"))
                for col in ("E","F"):
                    for addr in range(6,14):
                        self.assertIsNone(sheet.findtext(f'.//{{*}}c[@r="{col}{addr}"]/{{*}}v'))
                    for addr,name in ((26,"WNS"),(27,"WHS")):
                        self.assertEqual(float(sheet.findtext(f'.//{{*}}c[@r="{col}{addr}"]/{{*}}v')),slack[name])
                    self.assertEqual(sheet.findtext(f'.//{{*}}c[@r="{col}28"]/{{*}}v'),"Offen")
            copy=Path(work)/"corrupt"
            shutil.copytree(trial,copy)
            metrics=copy/"timing.tsv"
            metrics.write_text(metrics.read_text().replace(str(slack["WNS"]),"-0.001"))
            with self.assertRaises(ValueError):
                status.routing_stop(copy)

    def test_failed_endpoints_include_framework_clocks(self):
        for folder in (VIVADO/"133-first",VIVADO/"162-first",RESULTS/"interlace/board-first"):
            total=load(folder/"lanes.json")["endpoints"]["all"]
            original=(folder/"clock-groups.txt").read_text()
            internal,other=original.split("| Inter Clock Table\n")
            crossing,_=other.split("| Other Path Groups Table\n")
            failing={}
            for body,names in ((internal,1),(crossing,2)):
                for line in body.splitlines():
                    cols=line.split()
                    if len(cols)>=names+8 and any(cols[k].startswith("-") and cols[k][1:2].isdigit()
                                                  for k in (names,names+4)):
                        failing[tuple(cols[:names])]=(int(cols[names+2]),int(cols[names+6]))
            self.assertEqual(sum(pair[0] for pair in failing.values()),total["setup_fail"])
            self.assertEqual(sum(pair[1] for pair in failing.values()),total["hold_fail"])
            if folder.name=="162-first":
                self.assertEqual(failing,{("u44_logic",):(6290,0),("hr_rwds",):(8,0),
                                          ("hr_clk","hr_clk_del"):(1,0),("u44_ck","u44_logic"):(16,0)})

    def test_repeated_build_payload_and_timing(self):
        pair=load(RESULTS/"reproducibility.json")
        first,second=pair["first"],pair["second"]
        for key in ("identical_resources","identical_timing","identical_except_date_time"):
            self.assertTrue(pair[key])
        self.assertNotEqual(first["bitstream_sha256"],second["bitstream_sha256"])
        self.assertNotEqual(first["header"]["time"],second["header"]["time"])
        self.assertEqual(first["payload_bytes"],4_159_040)
        self.assertEqual(first["payload_sha256"],"89f8ce0e20e9d147d83330d52ed0de96fa3c01722b9c47b9e9f8b97aaf2198e3")
        for key in ("design","part","date"):
            self.assertEqual(first["header"][key],second["header"][key])
        for key in ("manifest_sha256","resources","tools","timing_ns","payload_bytes","payload_sha256"):
            self.assertEqual(first[key],second[key])
        for label,info in (("100",first),("100-repeat",second)):
            path=VIVADO/label
            summary=load(path/"summary.json")
            self.assertEqual(sha256((path/"manifest.json").read_bytes()).hexdigest(),info["manifest_sha256"])
            self.assertEqual(info["resources"],summary["routed"]["mega65_r6"])
            self.assertEqual(info["tools"],summary["version"])
            for key in ("timing_ns","bitstream_sha256"):
                self.assertEqual(info[key],summary[key])
        self.assertFalse(list((VIVADO/"100-repeat").glob("*/run.json")))

    def test_bitstream_header_keeps_the_complete_payload(self):
        def counted(data, n=2):
            return len(data).to_bytes(n, "big") + data
        start = counted(b"\x0f\xf0"*4+b"\0")+counted(b"a")
        fields = (b"mega65_r6;test", b"7a200tfbg484", b"2026/12/16", b"03:05:07")
        header = start + counted(fields[0]+b"\0")
        for letter, field in zip(b"bcd", fields[1:]):
            header += bytes([letter])+counted(field+b"\0")
        payload = b"\xff"*304+b"\xaa\x99\x55\x66"+bytes(range(128))
        data = header + b"e" + counted(payload, 4)
        facts, raw = reproduce.split_bitstream(data)
        self.assertEqual(facts["part"], fields[1].decode())
        self.assertEqual(raw, payload)
        for bad in (data[:-1], data+b"x", data[1:], data.replace(b"7a200t", b"7a100t"),
                    data.replace(b"\xaa\x99", b"\x99\xaa")):
            with self.assertRaises(ValueError):
                reproduce.split_bitstream(bad)

    def test_measured_workbook_preserves_plan_formulas(self):
        with ZipFile(RESULTS / "status.xlsx") as actual, ZipFile(ROOT / "work-plan.xlsx") as template:
            def sheet(z, i):
                return ET.fromstring(z.read(f"xl/worksheets/sheet{i}.xml"))

            def formulas(z):
                return {(i, c.get("r")): c.findtext("{*}f") for i in range(1,6)
                        for c in sheet(z,i).findall(".//{*}c") if c.findtext("{*}f")}

            self.assertEqual(formulas(template), formulas(actual))
            self.assertEqual(len(formulas(actual)), 87)
            for num in range(5, 10):
                self.assertEqual(sheet(actual,2).findtext(f'.//{{*}}c[@r="G{num}"]/{{*}}is/{{*}}t'), "Erledigt")
            for ref, expected in (("C28","Kurztest OK"), ("D28","Diagnose"), ("I28","Ziel erfüllt"),
                                  ("J28","Ziel erfüllt"), ("I7","100.0"), ("J7","110.0")):
                self.assertEqual(sheet(actual,3).findtext(f'.//{{*}}c[@r="{ref}"]/{{*}}v'), expected)
            self.assertEqual(sheet(actual,3).findtext('.//{*}c[@r="J4"]/{*}is/{*}t'), "2. Taktstufe")
            for clock,columns in ((133,"EF"),(162,"GH")):
                frequency,slack=status.routing_stop(VIVADO/f"{clock}-first")
                self.assertEqual(frequency,clock)
                for col in columns:
                    for row,key in ((26,"WNS"),(27,"WHS")):
                        value=sheet(actual,3).findtext(f'.//{{*}}c[@r="{col}{row}"]/{{*}}v')
                        self.assertEqual(float(value),slack[key])
                    for row in (6,7,9,10,11,12,13,23):
                        self.assertIsNone(sheet(actual,3).findtext(f'.//{{*}}c[@r="{col}{row}"]/{{*}}v'))
            self.assertIn("UART-Unterbrechung",sheet(actual,3).findtext('.//{*}c[@r="A38"]/{*}is/{*}t'))
            self.assertIn("100 MHz",sheet(actual,1).findtext('.//{*}c[@r="A2"]/{*}is/{*}t'))
            self.assertEqual(sheet(actual,5).findtext('.//{*}c[@r="D5"]/{*}v'),
                             sheet(template,5).findtext('.//{*}c[@r="D5"]/{*}v'))
        for key, relative in load(RESULTS / "status.runs.json").items():
            r, _, sha = status.archived(ROOT / relative)
            self.assertEqual(key, f"{sha[:6]}-{r['sequence']}")

    def test_workbook_recreated_offline(self):
        primary, alternate = VIVADO / "100", VIVADO / "110"
        ids = [load(p / "summary.json")["bitstream_sha256"] for p in (primary, alternate)]
        sessions = [next(p.glob("*/01-F.frame")).parent for p in (primary, alternate)]
        captures = sorted(sessions[0].glob("*.frame"))
        captures += [next(primary.glob("*/01-D.frame")), sessions[1]/"00-initial.frame",
                     next(alternate.glob("*/01-D.frame"))]
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "snapshot.xlsx"
            status.export(path, captures=captures, reviewed=ids, qualified=ids[0],
                          stops=[VIVADO/"133-first",VIVADO/"162-first"],
                          demo=next((VIVADO / "demo").glob("*/demo.uart")).parent, screen=True)
            self.assertEqual(load(path.with_suffix(".runs.json")), load(RESULTS / "status.runs.json"))
            with ZipFile(path) as generated, ZipFile(RESULTS / "status.xlsx") as stored:
                self.assertEqual(generated.namelist(), stored.namelist())
                for entry in generated.namelist():
                    self.assertEqual(generated.read(entry),stored.read(entry),entry)


if __name__ == "__main__":
    unittest.main()
