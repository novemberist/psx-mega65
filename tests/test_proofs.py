"""Check formal evidence, readable traces and negative controls offline."""

from collections import Counter
import csv
import gzip
import hashlib
import json
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
PHASE = ROOT / "phase-a"
RESULTS = ROOT / "results/phase-a"
sys.path.insert(0,str(PHASE))
sys.path.insert(0,str(PHASE / "sim"))
import budget
import campaign
import figures
import formal
import measure
import service


def rows(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def verified_logs(folder, sources):
    meta = json.loads((folder/"manifest.json").read_text())
    if meta["sources"] != sources:
        raise ValueError(f"{folder}: input hash mismatch")
    logs = {}
    for name, sha in meta["log_sha256"].items():
        if name.endswith("/witness.log"):
            continue
        data = gzip.decompress((folder/(name+".gz")).read_bytes())
        if hashlib.sha256(data).hexdigest() != sha:
            raise ValueError(f"{name}: damaged proof log")
        logs[name] = data.decode()
    return meta, logs


class ProofTests(unittest.TestCase):
    def test_budget_counts_and_exclusions(self):
        ops = "RRRWW"
        for n in (1, 5, 8, 9, 40, 41, 79, 80, 81, 5000, 74250, 75000):
            brute = Counter((ops[(j-1)%5], ops[j%5], j%8==0) for j in range(1,n))
            self.assertEqual(budget.transitions(n),brute)
        for mhz in formal.CLOCKS:
            for a in "RW":
                for b in "RW":
                    same = 5 if a+b=="RW" else 0
                    changed = 2*(2 if mhz<=110 else 3) + (3 if a=="R" else 1)
                    self.assertEqual(budget.interval(mhz,a,b,False),same)
                    self.assertEqual(budget.interval(mhz,a,b,True),changed)
        estimates = budget.table()
        self.assertEqual({(r["mhz"],r["profile"],r["percent"]) for r in estimates
                          if r["excluded_by_budget"]}, {(100,"S",99),(100,"S",100),(110,"S",100)})
        s = budget.estimate(100,"S",100)
        self.assertEqual((s["data_ck"],s["cpu_turn_ck"],s["row_extra_ck"],s["refresh_ck"]),
                         (970560,75000,48745,7674))
        self.assertEqual(1103258,budget.estimate(110,"S",100)["minimum_ck"])
        self.assertEqual(1091050,budget.estimate(100,"S",99)["minimum_ck"])
        self.assertEqual(rows(RESULTS / "budget.csv"),
                         [{k:str(v) for k,v in r.items()} for r in estimates])
        self.assertEqual((ROOT/"assets/phase-a-budget.svg").read_text(), figures.budget())

    def test_clock_budget_against_measured_and_simulated_loads(self):
        data = [RESULTS/"vivado"/r["frame"] for r in campaign.collect() if r["profile"] in "MSD"]
        for name in ("full","full-110"):
            data.extend((RESULTS/name/"raw").glob("q*-*-[MS].bin"))
        for path in data:
            framed = path.suffix==".frame"
            words, _ = measure.decode(path.read_bytes(),framed=framed)
            info = measure.analyze(path.read_bytes(),framed=framed)
            mode = "S" if info["profile"]=="S" else "M"
            costs = budget.estimate(info["mhz"],mode,100,info["window_ms"])
            self.assertEqual(info["commands"]-50_334_722-40_960,costs["bl4"],path)
            self.assertGreaterEqual(words[18]+words[19],costs["minimum_ck"],path)
            self.assertGreaterEqual(words[26],costs["min_complete_refreshes"],path)
            for percent in (99,100):
                if min(c["served_percent"] for c in info["classes"].values()) >= percent:
                    estimate = budget.estimate(info["mhz"],mode,percent,info["window_ms"])
                    self.assertFalse(estimate["excluded_by_budget"],path)

    def test_controller_induction_and_negative_controls(self):
        folder = RESULTS/"formal"
        spec, logs = verified_logs(folder, formal.sources())
        self.assertEqual(len(logs), 16)
        self.assertEqual(spec["proof_command"], formal.PROOF)
        self.assertNotIn("-set-assumes", formal.PROOF)
        table = rows(folder/"proofs.csv")
        self.assertEqual([int(row["mhz"]) for row in table], list(formal.CLOCKS))
        for row in table:
            log = logs[row["mhz"]+"/proof.log"]
            self.assertEqual(row["monitor_sha256"], hashlib.sha256(formal.instrument("original").encode()).hexdigest())
            self.assertEqual(row["result"], "PASS")
            self.assertEqual(row["base_steps"], row["induction_steps"])
            self.assertEqual(row["induction_steps"], "9")
            self.assertIn("Induction step proven: SUCCESS!", log)
            self.assertIn("Base case for induction length 9 proven.", log)
            self.assertEqual(len(set(re.findall("^Import proof for assert: .+",log,re.M))), 52)
            self.assertEqual(row["checks"], "52")
            self.assertNotIn("ERROR:", log)
        witnesses = rows(folder/"witnesses.csv")
        self.assertEqual(len(witnesses),12)
        for row in witnesses:
            variant, mhz = row["variant"], int(row["mhz"])
            text = logs[f"{mhz}/{variant}.log"]
            self.assertEqual(text.count("ERROR:"), int(row["assertion_failures"]))
            self.assertEqual(bool(text.count("ERROR:")), variant != "original")
            self.assertEqual(int(row["max_refresh_gap"]) > mhz*1000//128, variant == "late")
            self.assertEqual(int(row["read_to_write"]), 8 if variant == "early" else 9)
            self.assertEqual(int(row["write_to_read"]), 4)
            self.assertEqual(int(row["peak_pending"]), 3)
            self.assertEqual(int(row["mrs"]), 1)
            self.assertIn("RESULT "+" ".join(row[k] for k in formal.FIELDS)+"\n", text)

    def test_stable_request_acceptance(self):
        folder = RESULTS/"service"
        spec, logs = verified_logs(folder, service.sources())
        for key in ("prepare","invariant","query"):
            self.assertEqual(spec[key], {"prepare":service.PREP,"invariant":service.INVARIANT,
                                         "query":service.QUERY}[key])
        summary = rows(folder/"limits.csv")
        expected = {(str(mhz),op) for mhz in formal.CLOCKS for op in ("READ","WRITE")}
        self.assertEqual({(r["mhz"],r["operation"]) for r in summary}, expected)
        self.assertEqual(len(logs),8)
        commands = rows(folder/"commands.csv")
        self.assertEqual(len(commands), sum(service.limit(mhz)+1 for mhz in formal.CLOCKS)*2)
        for row in summary:
            mhz, label = int(row["mhz"]), row["operation"]
            wait = {100:23,110:24,133:29,162:32}[mhz]
            self.assertEqual(wait,service.limit(mhz))
            self.assertEqual(wait,int(row["accepted_by_ck"]))
            self.assertEqual(int(row["done_by_ck"]),wait+(4 if label=="WRITE" else 9))
            self.assertAlmostEqual(float(row["done_by_ns"]), 1000*int(row["done_by_ck"])/mhz,places=6)
            self.assertEqual([row[k] for k in ("invariant","upper_bound","equality","from_reset")],
                             ["PASS","UNSAT","SAT","PASS"])
            text = logs[f"{mhz}-{label}/proof.log"]
            sequence = service.check_trace(text,wait,int(label=="WRITE"))
            recorded = [(int(r["edge"]),r["command"]) for r in commands
                        if int(r["mhz"])==mhz and r["operation"]==label]
            self.assertEqual([(edge,service.NAMES[value]) for edge,value in sequence],recorded)
            self.assertEqual([c for _,c in recorded if c!="NOP"],["PRE","ACT","PRE","REF","ACT",label])
            with self.assertRaises(ValueError):
                service.check_trace(text.replace("SAT solving finished - no model found.",""),wait,
                                    int(label=="WRITE"))
        self.assertEqual((ROOT/"assets/phase-a-service.svg").read_text(), figures.service())


if __name__ == "__main__":
    unittest.main()
