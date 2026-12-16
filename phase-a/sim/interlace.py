#!/usr/bin/env python3
"""Compare the measured counter totals of offline simulations at identical offer rates."""

import argparse
from pathlib import Path
import tempfile

import load11
import bank_mapping
import campaign
import measure
import quotas


def verified_table(folder, rows, filename="summary.csv"):
    with tempfile.TemporaryDirectory() as work:
        path = Path(work)/filename
        campaign.write_csv(rows,path)
        if path.read_bytes() != (folder/path.name).read_bytes():
            raise ValueError(f"{folder}: inconsistent results")


def collect(root):
    priority = quotas.collect(root/"priority")
    verified_table(root/"priority",priority)
    matrix = []
    for layout in ("single",*bank_mapping.SELECT):
        folder = root/layout
        rows = load11.collect(folder,layout)
        verified_table(folder,rows)
        for row in rows:
            mhz,cpu = row["mhz"],row["cpu_MBps"]
            data = (folder/f"{mhz}-cpu{cpu}.bin").read_bytes()
            r,_ = measure.decode(data,framed=False)
            activations, turns = r[27], r[29]
            classes = [100*r[k]/r[k+4] for k in (34,42,50,58)]
            if (r[18] != load11.WINDOW_MS*mhz*1000 or r[6] or r[30] != 40_960
                    or r[11] != 25_166_849 or row["data_errors"]
                    or row["alignments"] != mhz*1000//128-27):
                raise ValueError("Unexpected workload dimensions")
            if not row["min_service_percent_min"]-1e-6 <= min(classes) <= row["min_service_percent_max"]+1e-6:
                raise ValueError("Counter totals and model range disagree")
            matrix.append(dict(
                layout=layout,mhz=mhz,cpu_MBps=cpu,target_MBps=row["target_MBps"],
                rtl_useful_MBps=row["rtl_MBps"],rtl_activations=activations,rtl_direction_changes=turns,
                rtl_mean_ns=row["rtl_mean_ns"],rtl_p99_ns=row["rtl_p99_ns"],
                rtl_backlog=sum(r[36:64:8]),rtl_drain_ms=row["rtl_drain_ms"],
                **{"rtl_"+n+"_percent":round(v,6) for n,v in zip(measure.NAMES,classes)},
                model_min_service_percent=row["min_service_percent_min"],
                model_best_weakest_percent=row["min_service_percent_max"],
                model_max_drain_ms=row["drain_ms_max"],model_max_ms_peak=row["ms_peak_max"],
                model_max_mean_ns=row["mean_ns_max"],alignments=row["alignments"]))
    return sorted(matrix,key=lambda r:(r["cpu_MBps"],r["mhz"]))


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=campaign.RESULTS/"interlace")
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    table=collect(args.root)
    for r in table:
        print("{mhz} MHz, CPU {cpu_MBps}, {layout:7}: {rtl_useful_MBps:.4f} MB/s, "
              "worst {model_min_service_percent:.3f} %, peak {model_max_ms_peak}".format(**r))
    if args.out:
        campaign.write_csv(table,args.out)
