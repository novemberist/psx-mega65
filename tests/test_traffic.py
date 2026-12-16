"""Audit the optional interlace models and keep their protocol separate from phase A."""

from pathlib import Path
from datetime import datetime
from hashlib import sha256
import shutil
import struct
import sys
import tempfile
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-a"
RESULTS = ROOT / "results/phase-a"
sys.path.insert(0,str(ROOT / "tools"))
sys.path.insert(0,str(PHASE))
sys.path.insert(0,str(PHASE/"sim"))
import bank_mapping
import cadence
import campaign
import figures
import interlace
import load11
import measure
import memory_map
import packet_rtl
import packets
import paired
import paired_data
import quotas
import schedule
import status
import stride
import sustain

TRAFFIC = RESULTS/"interlace"


class TrafficTests(unittest.TestCase):
    def test_priority_sweep_and_calibration(self):
        source = RESULTS/"interlace/priority"
        data = quotas.collect(source)
        self.assertEqual(len(data),32)
        self.assertEqual(sum(r["alignments"] for r in data),25_376)
        self.assertEqual(sum(r["met_all_99"] for r in data),0)
        for r in data:
            simultaneous = [r[k+"_percent_at_best"] for k in measure.NAMES]
            self.assertEqual(min(simultaneous),r["weakest_max_percent"])
            self.assertLessEqual(r["weakest_min_percent"],r["weakest_max_percent"])
            self.assertLess(r["weakest_max_percent"],99)
        for mhz,best in ((100,84.931667),(110,97.631667)):
            points=[r for r in data if r["mhz"]==mhz]
            self.assertEqual([r["quota"] for r in points],list(range(16)))
            self.assertEqual(points[6]["weakest_max_percent"],best)
            self.assertEqual(max(r["weakest_max_percent"] for r in points),best)
        with tempfile.TemporaryDirectory() as work:
            file=Path(work)/"summary.csv"
            campaign.write_csv(data,file)
            self.assertEqual(file.read_bytes(),(source/file.name).read_bytes())
        self.assertEqual((ROOT/"assets/phase-a-priority.svg").read_text(),figures.priority())

    def test_interlace_mean_rate_reconstruction(self):
        p = load11.profile()
        self.assertEqual(p["reference_cycles"],1_128_101)
        self.assertEqual(p["reference_mhz"],162)
        self.assertEqual(p["single_words"]+p["stream_words"],117_604)
        self.assertEqual(p["draw_words"],57_600)
        self.assertEqual(p["vram_requests_per_ms"],[1297,721,432])
        self.assertAlmostEqual(p["reference_ms"],16.65398538)
        self.assertAlmostEqual(p["vram_MBps"],84.161957,places=6)
        payload = sum(n*size for n,size in zip(p["vram_requests_per_ms"],(8,64,64)))
        self.assertEqual(payload,84_168)
        self.assertLess(abs(payload-p["vram_MBps"]*1000),7)

    def test_address_transform_is_an_involution_over_64_mib(self):
        stride, extent = memory_map.ROW, memory_map.SDRAM_BYTES
        self.assertEqual(stride,bank_mapping.ROW)
        reserved = [r for r in (*memory_map.MAIN,*memory_map.DDR) if r.name!="vram"]
        for layout in ("single","halves","stripes"):
            positions = set()
            vram_positions = set()
            swapped = 0
            moved = []
            for a in range(0,extent,stride):
                b = bank_mapping.physical(a,layout)
                self.assertEqual(b%stride,0)
                self.assertEqual(bank_mapping.physical(b,layout),a)
                self.assertEqual(bank_mapping.physical(a+stride-1,layout),b+stride-1)
                positions.add(b)
                swapped += a != b
                if any(r.physical <= a < r.physical+r.size for r in reserved):
                    self.assertEqual(a,b)
                if memory_map.BANK <= a < memory_map.BANK+memory_map.MIB:
                    vram_positions.add(b)
                    if a!=b:
                        moved.append((a-memory_map.BANK)//stride)
                        self.assertEqual(memory_map.decode(b)[0],2)
            self.assertEqual(len(positions),32_768)
            self.assertEqual(len(vram_positions),512)
            self.assertEqual(swapped,0 if layout=="single" else 512)
            expected = {"single":[],"halves":list(range(256,512)),"stripes":list(range(1,512,2))}
            self.assertEqual(moved,expected[layout])
        for bad in (-1,extent):
            with self.assertRaises(ValueError):
                bank_mapping.physical(bad,"stripes")

    def test_only_stimulus_and_meter_change_inside_baseline_rtl(self):
        original = {p.name:p.read_text() for p in (PHASE/"rtl").glob("*.sv*")}
        rates, single = load11.specialization()
        self.assertEqual(rates,{"M":(5000,1297,721,432),"S":(7500,1297,721,432)})
        self.assertEqual({name for name in original if single[name] != original[name]},
                         {"u44_source.sv","u44_metrics.sv"})
        self.assertIn("M-only accelerator",single["schedule.cpp"])
        for layout in bank_mapping.SELECT:
            new_rates, mapped = load11.specialization(layout)
            self.assertEqual(new_rates,rates)
            self.assertEqual({name for name in single if single[name] != mapped[name]},
                             {"u44_probe.sv","probe.cpp","schedule.cpp"})
            self.assertIn("permuted column",mapped["probe.cpp"])
            self.assertIn(".addr(physical_index)",mapped["u44_probe.sv"])
        self.assertEqual(measure.RATES["M"],(5000,1440,288,578))

    def test_paired_decoder_keeps_protocols_separate(self):
        baseline = next((RESULTS/"vivado/110").glob("*/01-F.frame")).read_bytes()

        def reframe(frame):
            payload = measure.PAIR_MAGIC+frame[8:-4]
            return payload+struct.pack("<I",zlib.crc32(payload))

        test = reframe(baseline)
        self.assertEqual(measure.Framer().feed(test+baseline),[baseline])
        parser = measure.Framer(measure.PAIR_MAGIC)
        self.assertEqual(parser.feed(baseline+test[:777]),[])
        self.assertEqual(parser.feed(test[777:]),[test])
        info = measure.analyze(test,origin="board")
        self.assertEqual(info["diagnostic"],"load11")
        self.assertEqual(info["layout"],"stripes")
        self.assertFalse(info["errors"])
        self.assertFalse(info["long_run_candidate"])
        window = next((RESULTS/"vivado/110").glob("*/03-M.frame"))
        altered = measure.analyze(reframe(window.read_bytes()),origin="board")
        self.assertIn("diagnostic_window",altered["errors"])
        self.assertIn("cpu_lost",altered["errors"])
        previous = next((RESULTS/"vivado/110").glob("*/01-D.frame"))
        altered = measure.analyze(reframe(previous.read_bytes()),origin="board")
        self.assertTrue(altered["errors"])
        self.assertFalse(altered["long_run_candidate"])
        with self.assertRaises(ValueError):
            measure.Framer(b"bad")

    def test_paired_controller_and_io_are_unchanged(self):
        sources = paired.specialization()
        original = {p.name:p.read_text() for p in (PHASE/"rtl").glob("*.sv*")}
        self.assertEqual({name for name in original if sources[name] != original[name]},
                         {"u44_probe.sv","u44_source.sv","u44_metrics.sv"})
        self.assertIn("!stress &&",sources["u44_probe.sv"])
        self.assertIn("7500 : 7500",sources["u44_source.sv"])
        self.assertEqual(paired.STUDY["rates"],[7500,1297,721,432])
        self.assertEqual(paired.STUDY["layouts"]["D"],"stripes")
        self.assertEqual(paired.STUDY["layouts"]["S"],"single")

    def test_hard_wired_layouts_and_switch_agree(self):
        data=interlace.collect(TRAFFIC)
        self.assertEqual(len(data),12)
        interlace.verified_table(TRAFFIC,data)
        self.assertEqual(sum(r["alignments"] for r in data),9_516)
        for r in data:
            baseline = r["layout"]=="single"
            light = r["cpu_MBps"]==32
            stable = light or (r["mhz"]==110 and not baseline)
            self.assertEqual(r["model_min_service_percent"]>=99,stable)
            if stable:
                self.assertEqual(r["rtl_useful_MBps"],r["target_MBps"])
                self.assertEqual(r["rtl_backlog"],0)
                self.assertEqual(r["model_max_drain_ms"],0)
                self.assertLessEqual(r["model_max_ms_peak"],15)
            else:
                self.assertGreater(r["rtl_backlog"],0)
                self.assertLess(r["rtl_useful_MBps"],r["target_MBps"])
            self.assertLess(r["model_max_mean_ns"],16e9/measure.GPU_HZ)
        comparison=paired_data.replay(TRAFFIC)
        self.assertEqual([r["compared_words"] for r in comparison],[318,318])
        interlace.verified_table(TRAFFIC,comparison,"comparison.csv")

    def test_strides_can_collapse_the_two_bank_schedule(self):
        source=TRAFFIC/"stride"
        data=stride.collect(source)
        interlace.verified_table(source,data)
        self.assertEqual(len(data),18)
        self.assertEqual(sum(r["offsets"] for r in data),14_976)
        self.assertEqual((ROOT/"assets/phase-a-stride.svg").read_text(),figures.stride())
        peaks = {
            "linear": (15,15,30), "even": (30031,15,15), "odd": (30031,15,15),
            "long_even": (62,11,4), "opposite": (4,11,5), "fourth": (30031,30031,30031),
        }
        for r in data:
            i=("bit11","bit12","xor").index(r["policy"])
            self.assertEqual(r["ms_peak_max"],peaks[r["pattern"]][i])
            self.assertEqual(r["all_99"],0 if r["identical_to"]=="single" else 832)
            settings=stride.PATTERNS[r["pattern"]]
            mask=stride.POLICIES[r["policy"]]
            lookup={((n*step+start)&mask).bit_count()%2
                    for step,start in settings for n in range(128)}
            self.assertEqual(len(lookup)==1,r["identical_to"]=="single")

    def test_first_combined_build_blocks_programming(self):
        root=TRAFFIC/"board-first"
        manifest=campaign.read(root/"manifest.json")
        paired.verify(manifest)
        result=campaign.read(root/"summary.json")
        self.assertLess(result["timing_ns"]["WNS"],0)
        self.assertIsNone(result["bitstream_sha256"])
        self.assertFalse(list(root.glob("*/run.json")))
        detail=campaign.read(root/"lanes.json")
        self.assertEqual(detail["endpoints"]["internal"]["setup_fail"],11)
        self.assertFalse(detail["passed"])
        self.assertTrue(detail["drive_passed"])
        self.assertEqual(detail["endpoints"]["rx"]["setup_fail"],0)
        self.assertEqual(detail["endpoints"]["rx"]["hold_fail"],0)
        manifest["implementation_strategy"]=paired.STRATEGY
        with self.assertRaises(ValueError):
            paired.verify(manifest)
        manifest["build_tcl_sha256"]=sha256(paired.exploration().encode()).hexdigest()
        paired.verify(manifest)
        manifest["implementation_strategy"]="default"
        with self.assertRaises(ValueError):
            paired.verify(manifest)

    def test_exact_paired_sources_except_for_implementation_strategy(self):
        trial=TRAFFIC/"board"
        initial=TRAFFIC/"board-first"
        baseline=campaign.read(initial/"manifest.json")
        manifest=campaign.read(trial/"manifest.json")
        paired.verify(manifest)
        paired.verify(baseline)
        changed={n for n in manifest if manifest[n]!=baseline.get(n)}
        self.assertEqual(changed,{"implementation_strategy","build_tcl_sha256"})
        self.assertEqual(set(baseline)-set(manifest),set())
        self.assertEqual(manifest["implementation_strategy"],"Performance_Explore")
        image=campaign.compare_design(trial,RESULTS/"vivado/demo")
        self.assertTrue(image["bitstream_sha256"])
        self.assertGreater(min(image["timing_ns"][k] for k in ("WNS","WHS")),0)
        self.assertEqual(sum(image["timing_ns"][k] for k in ("TNS","THS")),0)
        self.assertEqual(campaign.read(initial/"io-review.json")["worst_slack_ns"],
                         campaign.read(trial/"io-review.json")["worst_slack_ns"])
        forecast=campaign.read(TRAFFIC/"prediction.json")
        issued=datetime.fromisoformat(forecast.pop("issued_utc"))
        start=min(datetime.fromisoformat(campaign.read(p)["start_utc"]) for p in trial.glob("*/run.json"))
        self.assertLess(issued,start)
        self.assertEqual(forecast,paired_data.prediction(TRAFFIC))
        self.assertEqual(forecast["subject_bitstream_sha256"],image["bitstream_sha256"])

    def test_hardware_compares_same_traffic_in_both_banks(self):
        rows=paired_data.board(TRAFFIC)
        self.assertEqual([r["profile"] for r in rows[:5]],list("IFISM"))
        self.assertEqual([r["data_errors"] for r in rows[:5]],[0,1,0,0,0])
        self.assertEqual(len({r["bitstream_sha256"] for r in rows}),1)
        self.assertEqual((ROOT/"assets/phase-a-banks.svg").read_text(),figures.banks())
        for r in rows:
            filename=TRAFFIC/r["frame"]
            self.assertFalse(r["faults"])
            self.assertFalse(r["long_run_candidate"])
            with self.assertRaisesRegex(ValueError,"separate"):
                status.archived(filename)
            if r["profile"] in ("M","S"):
                self.assertTrue(r["model_offsets"])
                b,_=measure.decode(filename.read_bytes())
                self.assertEqual(b[32:64:8],(750000,129700,72100,43200))
                self.assertEqual(b[38:64:8],(4800000,1037600,4614400,2764800))
                self.assertEqual(r["short_reads"],129700)
                self.assertEqual(r["target_MBps"],132.168)
                if r["layout"]=="single":
                    self.assertLess(r["cpu_served_percent"],99)
                    self.assertGreater(r["drain_ms"],1)
                else:
                    self.assertEqual(r["useful_bytes"],13_216_800)
                    self.assertEqual(r["cpu_backlog"],0)
                    self.assertLessEqual(r["cpu_peak_at_ms_end"],15)
        self.assertEqual(rows[3]["cpu_backlog"],29951)
        self.assertEqual(rows[4]["cpu_peak_at_ms_end"],11)
        self.assertEqual("".join(r["profile"] for r in rows),"IFISMD"+"SM"*12)
        self.assertEqual([r["sequence"] for r in rows],list(range(1,31)))
        self.assertEqual(rows[3]["p99_ns"],rows[4]["p99_ns"])
        self.assertGreater(rows[3]["mean_ns"],rows[4]["mean_ns"])
        windows=list(paired_data.windows(TRAFFIC,rows))
        interlace.verified_table(TRAFFIC,rows,"board.csv")
        interlace.verified_table(TRAFFIC,windows,"windows.csv")
        for g in windows:
            if g["profile"]=="M":
                self.assertEqual(g["total_missing_bytes"],0)
                self.assertEqual(g["windows"],13)
                self.assertEqual(g["cpu_backlog_max"],0)
            elif g["profile"]=="S":
                self.assertEqual(g["windows"],13)
                self.assertEqual((g["cpu_backlog_min"],g["cpu_backlog_max"]),(29717,29991))
                self.assertGreater(g["total_missing_bytes"],0)
                self.assertLess(g["cpu_service_exact_percent"],99)
            elif g["profile"]=="D":
                self.assertEqual(g["total_missing_bytes"],36)
                self.assertEqual(g["total_useful_MBps"],132.16799998)
                self.assertEqual(g["cpu_service_exact_percent"],99.9999999583)
        with self.assertRaisesRegex(ValueError,"own campaign"):
            campaign.collect(TRAFFIC)
        with self.assertRaisesRegex(ValueError,"own campaign"):
            campaign.collect(RESULTS/"vivado",load11=True)

    def test_striped_hardware_duration_and_final_partial_cpu_group(self):
        trial,=[r for r in paired_data.board(TRAFFIC) if r["profile"]=="D"]
        self.assertEqual(trial["layout"],"stripes")
        self.assertFalse(trial["after_uart_gap"])
        self.assertEqual(trial["sequence"],6)
        self.assertEqual(trial["useful_bytes"],237_902_399_964)
        self.assertEqual(trial["cpu_peak_at_ms_end"],15)
        self.assertEqual(trial["cpu_peak_outstanding"],54)
        self.assertEqual(trial["cpu_backlog"],6)
        self.assertFalse(trial["missed_targets"])
        self.assertEqual(trial["model_offsets"],"180 181 182 183 184 185 186")
        b,_=measure.decode((TRAFFIC/trial["frame"]).read_bytes())
        self.assertEqual(b[18:21],(198_000_000_000,30,2_334_600_000))
        self.assertEqual(b[32:64:8],b[37:64:8])
        self.assertEqual(b[36:64:8],(6,0,0,0))
        self.assertEqual([b[i+6]-b[i+2] for i in range(32,64,8)],[36,0,0,0])
        self.assertEqual(sum(b[64:]),b[20])

    def test_grouped_model_and_rtl(self):
        source=TRAFFIC/"packets"
        model=packets.collect(source)
        interlace.verified_table(source,model)
        self.assertEqual(len(model),8)
        self.assertEqual(sum(r["offsets"] for r in model),6344)
        for r in model:
            served=r["cpu_MBps"]==32 or (r["layout"]=="stripes" and r["mhz"]==110)
            self.assertEqual(r["all_rates_99"],r["offsets"] if served else 0)
            self.assertEqual(r["cpu_backlog_max"]==0,served)
            self.assertLessEqual(r["group_p99_us_max"],r["group_max_us_max"])
            if (r["layout"],r["mhz"],r["cpu_MBps"])==("single",100,48):
                self.assertEqual(r["overlaps_min"],1217)
                self.assertEqual(r["overlaps_max"],1411)
                self.assertEqual(r["late_at_end_max"],18)
            else:
                self.assertLess(r["group_max_us_max"],44)
                self.assertEqual(r["overlaps_max"],0)
        self.assertEqual(model[-1]["group_max_us_max"],36.1090909)
        self.assertEqual(model[-1]["stream_peak_max"],31)
        rtl=TRAFFIC/"packet-rtl"
        results=packet_rtl.collect(rtl,source)
        interlace.verified_table(rtl,results)
        for a,b in zip(model,results,strict=True):
            for key in ("layout","mhz","cpu_MBps"):
                self.assertEqual(a[key],b[key])
            self.assertTrue(b["matched_offsets"])
            self.assertEqual(b["data_errors"],0)
            for name in ("group_p99_us","group_max_us","overlaps","late_at_end"):
                self.assertLessEqual(a[name+"_min"]-1e-6,b[name])
                self.assertLessEqual(b[name],a[name+"_max"]+1e-6)

    def test_group_calendars_and_invalid_boundaries(self):
        for mhz in (100,110):
            rom,identity=packet_rtl.calendar(mhz)
            times=[int(t,16) for t in rom.splitlines()]
            self.assertEqual(times.pop(),0xffffff)
            self.assertEqual(len(times),72100)
            self.assertEqual(times[:30],list(range(30)))
            self.assertEqual(times[30],(30*mhz*1000+720)//721)
            self.assertEqual(sha256(struct.pack("<72100q",*times)).hexdigest(),identity)
            for index in (29,30,-1):
                bad=times.copy()
                bad[index]+=1
                with self.assertRaises(ValueError):
                    packets.check_release(struct.pack("<72100q",*bad),mhz,True)
            cycle=mhz*100000//1440
            data=[cycle-1]*1440
            for shift,wanted in ((-1,0),(0,1),(1,1)):
                data[0]=cycle+shift
                actual=packet_rtl.group_stats(struct.pack("<1440Q",*data),mhz)
                self.assertEqual(actual[-2],wanted)
            data[0]=cycle*3
            with self.assertRaises(ValueError):
                packet_rtl.group_stats(struct.pack("<1440Q",*data),mhz)

    def test_start_times_recovered_from_log_with_blank_intervals(self):
        original=cadence.offsets()
        self.assertEqual(len(original),240)
        self.assertEqual(original[:3],[90417,94723,99028])
        starts,indices,times=cadence.calendar()
        self.assertEqual((len(starts),len(indices),len(times)),(1440,1440,72100))
        intervals=[b-a for a,b in zip(starts,starts[1:])]
        self.assertEqual(sum(t>100000 for t in intervals),5)
        self.assertEqual(min(intervals),6990)
        on_edge=0
        for t,i in zip(starts,indices,strict=True):
            self.assertLess((i-1)*110000,(t-1)*721+1)
            self.assertGreater(i*110000,(t-1)*721)
            self.assertEqual(times[i:i+30],list(range(t,t+30)))
            on_edge+=int(i<(t*721+109999)//110000)
        self.assertEqual(on_edge,10)
        with tempfile.TemporaryDirectory() as work:
            path=Path(work)/"bad.log"
            path.write_text(cadence.TRACE.read_text().replace("33258781879500fs","33258781879501fs"))
            with self.assertRaises(ValueError):
                cadence.offsets(path)

    def test_cadence_replay_and_per_line_capture(self):
        source=TRAFFIC/"cadence"
        rows=cadence.collect(source)
        details=list(cadence.lines(source))
        interlace.verified_table(source,rows)
        interlace.verified_table(source,details,"lines.csv")
        self.assertEqual(len(details),1440)
        self.assertEqual((details[0]["field"],details[0]["line"]),(0,0))
        self.assertEqual((details[-1]["field"],details[-1]["line"]),(5,239))
        self.assertEqual([x["layout"] for x in rows],["single","stripes"])
        for row in rows:
            self.assertEqual(row["offsets"],832)
            self.assertTrue(row["matched_offsets"])
            self.assertEqual(row["data_errors"],0)
            delay=row["layout"]+"_duration_ck"
            self.assertEqual(max(d[delay] for d in details),
                             round(row["rtl_group_max_us"]*110))
            self.assertTrue(all(d["release_ck"]+d[delay]<d["next_ck"] for d in details))
            self.assertLess(row["group_max_us_max"],63.55)
            self.assertEqual(row["overlaps_max"],0)
        self.assertEqual(rows[0]["cpu_backlog_max"],14021)
        self.assertEqual(rows[0]["cpu_backlog_min"],13575)
        self.assertEqual(rows[1]["cpu_backlog_max"],0)
        self.assertEqual(rows[1]["peak_cpu_max"],54)
        self.assertEqual([x["stream_peak_max"] for x in rows],[31,31])
        self.assertEqual([x["group_max_us_max"] for x in rows],[36.6454545,35.8636364])
        with tempfile.TemporaryDirectory() as work:
            damaged=Path(work)/"damaged"
            shutil.copytree(source,damaged)
            trace=damaged/"single.bin.groups"
            data=bytearray(trace.read_bytes())
            data[0]^=1
            trace.write_bytes(data)
            with self.assertRaises(ValueError):
                cadence.collect(damaged)

    def test_striped_prediction_and_direct_checks(self):
        data = TRAFFIC/"continuous"
        manifest = campaign.read(data/"manifest.json")
        self.assertEqual(manifest["crosscheck_offsets"],[-4,137,827])
        self.assertGreater(manifest["max_skipped_in_8192ms"],0)
        # A counter match on the short unaccelerated simulation is not enough.
        self.assertEqual(manifest["state_graph"]["max_period_ms"],512)
        self.assertLess(manifest["state_graph"]["max_prefix_and_cycle_ms"],8192)
        rows = sustain.summarize(data)
        interlace.verified_table(data,rows,"bounds.csv")
        self.assertEqual([r["ms"] for r in rows],[100,1_800_000,8192])
        self.assertEqual([r["offsets"] for r in rows],[832,832,3])
        long=rows[1]
        self.assertEqual(long["cpu_boundary_max"],15)
        self.assertEqual(long["cpu_peak_max"],55)
        self.assertEqual(long["cpu_backlog_min"],6)
        self.assertEqual(long["cpu_backlog_max"],6)
        self.assertLess(long["useful_MBps_max"],132.168)
        self.assertGreater(long["min_service_percent_min"],99.999999)
        self.assertLess(long["min_service_percent_max"],100)
        for b in sustain.read(data,sustain.FILES[1]):
            self.assertEqual(b[18],198_000_000_000)
            self.assertEqual(b[19],30)
            self.assertEqual(b[20],2_334_600_000)
            self.assertEqual(b[32],13_500_000_000)
            self.assertEqual(b[36:64:8],(6,0,0,0))
            self.assertEqual(sum(b[38:64:8])-sum(b[34:64:8]),36)

    def test_paired_short_simulation_and_negative_control(self):
        rows=paired_data.simulation(TRAFFIC)
        self.assertEqual([(m,l) for m,l,_,_,_ in rows],[("S","single"),("M","stripes")])
        first,second = rows
        self.assertEqual(first[3]["classes"]["cpu"]["backlog"],29_951)
        self.assertEqual(second[3]["classes"]["cpu"]["backlog"],0)
        self.assertEqual(first[3]["missed_targets"],["cpu_rate","drain_over_1ms"])
        self.assertEqual(second[3]["missed_targets"],[])
        for _,layout,_,result,counters in rows:
            self.assertFalse(result["errors"])
            self.assertFalse(result["long_run_candidate"])
            self.assertEqual(counters[32:64:8],(750_000,129_700,72_100,43_200))
            self.assertEqual(len(schedule.signature(counters)),300)
            self.assertEqual(sum(map(len,paired_data.offsets(TRAFFIC,layout,False).values())),832)
        with tempfile.TemporaryDirectory() as work:
            path = Path(work)
            shutil.copytree(TRAFFIC/"paired",path/"paired")
            broken = path/"paired/single.bin"
            payload = bytearray(broken.read_bytes())
            payload[27*8] ^= 1
            broken.write_bytes(payload)
            with self.assertRaises(ValueError):
                paired_data.simulation(path)
            with self.assertRaises(ValueError):
                paired_data.offsets(TRAFFIC,"single",True)


if __name__ == "__main__":
    unittest.main()
