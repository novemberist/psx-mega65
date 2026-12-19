#!/usr/bin/env python3
"""Run and verify Phase B2.3 XSim performance & deadline matrix."""
import argparse
import csv
import os
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
XSIM_DIR = ROOT / "build" / "phase-b2" / "xsim"
PERF_DIR = ROOT / "build" / "phase-b2" / "perf"
STAGE_DIR = ROOT / "build" / "phase-b2" / "gpu-stage"

TARGET_MB_S = {0: 0.0, 1: 32.0, 2: 48.0}
WORKLOAD_NAMES = {7: "texture15", 10: "mixed", 11: "interlace_skip", 13: "stress"}
MODE11_VALID_CRCS = {"e2fd2162", "0e3c982d"}

SV_SOURCES = [
    ROOT / "phase-b2" / "rtl" / "b2_async_fifo.sv",
    ROOT / "phase-b2" / "rtl" / "b2_vram_bridge.sv",
    ROOT / "phase-b2" / "rtl" / "b2_arbiter.sv",
    ROOT / "phase-b2" / "rtl" / "b2_cpu_load.sv",
    ROOT / "phase-b2" / "rtl" / "b2_sequencer.sv",
    ROOT / "phase-a" / "rtl" / "u44_controller.sv",
    ROOT / "phase-b2" / "sim" / "vram_ideal.sv",
    ROOT / "phase-b2" / "sim" / "sdram_model.sv",
    ROOT / "phase-b2" / "sim" / "gpu_perf_tb.sv",
]


def vivado_env():
    out = subprocess.check_output(
        [
            "bash",
            "-c",
            (
                "set -euo pipefail; "
                "source phase-b1/flow/environment.sh >/dev/null; "
                'compat="$XILINX_VIVADO/lib/lnx64.o/Rhel/10"; '
                'if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then '
                '  export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; '
                "fi; "
                "env -0"
            ),
        ],
        cwd=ROOT,
    )
    env = {}
    for entry in out.split(b"\0"):
        if not entry or b"=" not in entry:
            continue
        k, v = entry.split(b"=", 1)
        env[k.decode("utf-8", errors="replace")] = v.decode("utf-8", errors="replace")
    env["TMPDIR"] = str(XSIM_DIR)
    return env


def ensure_vhdl_compiled(env):
    if not (STAGE_DIR / "manifest.json").exists():
        subprocess.run(
            ["python3", "-B", "phase-b1/prepare.py", "--out", str(STAGE_DIR), "--target", "gpu"],
            cwd=ROOT,
            check=True,
        )
    # Compile VHDL only if xsim.dir/work/gpu does not yet exist
    if not (XSIM_DIR / "xsim.dir" / "work" / "gpu@gpu_default.sdb").exists() and not (
        XSIM_DIR / "xsim.dir" / "work"
    ).exists():
        XSIM_DIR.mkdir(parents=True, exist_ok=True)
        subprocess.run(["xvhdl", "-work", "mem", str(STAGE_DIR / "inputs/rtl/memories.vhd")], cwd=XSIM_DIR, env=env, check=True)
        subprocess.run(["xvhdl", "-2008", "-work", "mem", str(STAGE_DIR / "inputs/rtl/fifos.vhd")], cwd=XSIM_DIR, env=env, check=True)
        for rel in (STAGE_DIR / "inputs/psx.lst").read_text().splitlines():
            rel = rel.strip()
            if rel:
                subprocess.run(["xvhdl", "-2008", "-work", "work", str(STAGE_DIR / "inputs" / rel)], cwd=XSIM_DIR, env=env, check=True)


def compile_sv(env):
    XSIM_DIR.mkdir(parents=True, exist_ok=True)
    vivado_root = Path(env["XILINX_VIVADO"])
    cmd = ["xvlog", "-sv", "-work", "work"] + [str(p) for p in SV_SOURCES] + [str(vivado_root / "data/verilog/src/glbl.v")]
    subprocess.run(cmd, cwd=XSIM_DIR, env=env, check=True)


def parse_kv_line(line):
    parts = line.strip().split(",")
    tag = parts[0]
    row = {"tag": tag}
    for item in parts[1:]:
        if "=" in item:
            k, v = item.split("=", 1)
            row[k] = v
    return row


def _elapsed_from_log(stdout):
    m = re.search(r"elapsed\s*=\s*(\d+):(\d+):(\d+)", stdout)
    if not m:
        return "cached"
    h, mm, ss = int(m.group(1)), int(m.group(2)), int(m.group(3))
    return f"{h * 3600 + mm * 60 + ss:.2f}"


def run_case(env, *, ideal, mhz, bank_mode, mode, cpu_rate, resume=True, prefix="perf", perf_dir=PERF_DIR):
    snap = f"{prefix}_i{ideal}_m{mode}_sdr{mhz}_bm{bank_mode}_c{cpu_rate}"
    log_path = perf_dir / f"{snap}.log"
    if resume and log_path.exists():
        cached = log_path.read_text()
        if not re.search(r"^(Fatal:|Error:)", cached, re.M):
            for line in cached.splitlines():
                if line.startswith("PASS_PERF,") or line.startswith("FAIL_GPU_ERROR,"):
                    parsed = parse_kv_line(line)
                    parsed["name"] = WORKLOAD_NAMES.get(mode, f"mode{mode}")
                    parsed["ideal"] = str(ideal)
                    parsed["mhz"] = str(mhz)
                    parsed["bank_mode"] = str(bank_mode)
                    parsed["mode"] = str(mode)
                    parsed["cpu_rate"] = str(cpu_rate)
                    parsed["target_MB_s"] = f"{TARGET_MB_S[cpu_rate]:.1f}"
                    parsed["wall_elab_s"] = "0.00"
                    parsed["wall_sim_s"] = _elapsed_from_log(cached)
                    return parsed

    t0 = time.monotonic()
    xelab_cmd = [
        "nice",
        "-n",
        "10",
        "xelab",
        "-mt",
        "off",
        "-L",
        "unisims_ver",
        "-L",
        "unimacro_ver",
        "-L",
        "secureip",
        "-generic_top",
        f"MHZ={mhz}",
        "-generic_top",
        f"BANK_MODE={bank_mode}",
        "-generic_top",
        f"MODE={mode}",
        "-generic_top",
        f"CPU_RATE={cpu_rate}",
        "-generic_top",
        f"USE_IDEAL={ideal}",
        "work.gpu_perf_tb",
        "work.glbl",
        "-s",
        snap,
    ]
    subprocess.run(xelab_cmd, cwd=XSIM_DIR, env=env, check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    t1 = time.monotonic()
    res = subprocess.run(
        ["nice", "-n", "10", "xsim", snap, "-runall"],
        cwd=XSIM_DIR,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        check=True,
    )
    t2 = time.monotonic()
    log_path.write_text(res.stdout)

    # Check for fatal errors
    if re.search(r"^(Fatal:|Error:)", res.stdout, re.M):
        raise RuntimeError(f"XSim fatal/error in {snap}: see {log_path}")

    parsed = None
    for line in res.stdout.splitlines():
        if line.startswith("PASS_PERF,") or line.startswith("FAIL_GPU_ERROR,"):
            parsed = parse_kv_line(line)
            break
    if parsed is None:
        raise RuntimeError(f"No PASS_PERF/FAIL_GPU_ERROR line in {log_path}")

    parsed["name"] = WORKLOAD_NAMES.get(mode, f"mode{mode}")
    parsed["ideal"] = str(ideal)
    parsed["mhz"] = str(mhz)
    parsed["bank_mode"] = str(bank_mode)
    parsed["mode"] = str(mode)
    parsed["cpu_rate"] = str(cpu_rate)
    parsed["target_MB_s"] = f"{TARGET_MB_S[cpu_rate]:.1f}"
    parsed["wall_elab_s"] = f"{t1 - t0:.2f}"
    parsed["wall_sim_s"] = f"{t2 - t1:.2f}"
    return parsed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probe-only", action="store_true", help="Run Mode 7 ideal + SDRAM 100MHz bm=0 speed check only")
    ap.add_argument("--ab-check", action="store_true", help="Run 4-case A/B optimization comparison with ab_ prefix")
    ap.add_argument("--compact-100", action="store_true", help="Run 100MHz bm=0,3 for modes 10/11/13 and full bm=0..3 for 110MHz")
    ap.add_argument("--bm3-only", action="store_true", help="Run Golden + Modes 7/10/11/13 at 100/110MHz for BANK_MODE=3 only (12 rows)")
    ap.add_argument("--perf-dir", type=Path, default=PERF_DIR, help="Output directory for logs and matrix.csv")
    ap.add_argument("--all-bank-modes-13", action="store_true", help="Include BANK_MODE=1,2 for Mode 13 as well")
    ap.add_argument("--no-resume", action="store_true", help="Re-run all cases even if valid logs exist")
    args = ap.parse_args()
    resume = not args.no_resume
    perf_dir = args.perf_dir if args.perf_dir.is_absolute() else (ROOT / args.perf_dir)

    perf_dir.mkdir(parents=True, exist_ok=True)
    env = vivado_env()
    ensure_vhdl_compiled(env)
    compile_sv(env)

    rows = []
    if args.probe_only:
        r_ideal = run_case(env, ideal=1, mhz=100, bank_mode=0, mode=7, cpu_rate=0, perf_dir=perf_dir)
        print("PROBE_IDEAL:", r_ideal, flush=True)
        rows.append(r_ideal)
        r_sdr = run_case(env, ideal=0, mhz=100, bank_mode=0, mode=7, cpu_rate=1, perf_dir=perf_dir)
        print("PROBE_SDRAM:", r_sdr, flush=True)
        rows.append(r_sdr)
        if r_ideal["tag"] != "PASS_PERF" or r_sdr["tag"] != "PASS_PERF":
            raise SystemExit("Mode 7 probe failed")
        if r_ideal["crc"] != "6554357f" or r_sdr["crc"] != "6554357f":
            raise SystemExit(f"CRC mismatch: ideal={r_ideal['crc']} sdr={r_sdr['crc']}")
        return

    if args.ab_check:
        ab_cases = [
            (7, 1, 100, 3, "6554357f"),
            (10, 1, 100, 3, "89958c30"),
            (11, 2, 110, 3, "e2fd2162"),
            (11, 2, 100, 3, "e2fd2162"),
        ]
        ab_rows = []
        for mode, cpu_rate, mhz, bm, g_crc in ab_cases:
            r = run_case(env, ideal=0, mhz=mhz, bank_mode=bm, mode=mode, cpu_rate=cpu_rate, resume=False, prefix="ab", perf_dir=perf_dir)
            if r["tag"] != "PASS_PERF":
                raise SystemExit(f"AB case failed: {r}")
            if mode == 11:
                if r["crc"] not in MODE11_VALID_CRCS:
                    raise SystemExit(f"AB CRC mismatch on mode=11 mhz={mhz} bm={bm}: {r['crc']} not in {sorted(MODE11_VALID_CRCS)}")
                r["crc_match"] = "1" if r["crc"] == g_crc else "1_alt_field"
            elif r["crc"] == g_crc:
                r["crc_match"] = "1"
            else:
                raise SystemExit(f"AB CRC mismatch on mode={mode} mhz={mhz} bm={bm}: {r['crc']} != {g_crc}")
            if float(r["cpu_MB_s"]) < 0.99 * TARGET_MB_S[cpu_rate]:
                raise SystemExit(f"AB CPU throughput miss on mode={mode} mhz={mhz} bm={bm}: {r['cpu_MB_s']}")
            r["scanout_ok"] = "0" if (int(r["scanout_lines"]) > 0 and float(r["max_scanout_us"]) >= 63.555) else "1"
            print(
                f"AB mode={mode} mhz={mhz} bm={bm}: draw_ms={r['draw_ms']} fields={r['fields']} "
                f"cpu={r['cpu_MB_s']} peak_debt={r['peak_debt']} max_scan_us={r['max_scanout_us']} "
                f"crc={r['crc']} ({r['crc_match']}) sim_s={r['wall_sim_s']}",
                flush=True,
            )
            ab_rows.append(r)
        ab_csv = perf_dir / "ab_compare.csv"
        fieldnames = [
            "tag", "name", "ideal", "mode", "mhz", "bank_mode", "cpu_rate", "target_MB_s",
            "crc", "crc_match", "draw_cycles", "draw_ms", "fields", "cpu_MB_s", "peak_debt",
            "vram_busy_pct", "scanout_lines", "max_scanout_us", "scanout_ok",
            "activates", "precharges", "refreshes", "sdr_reads", "sdr_writes",
            "errors", "wall_elab_s", "wall_sim_s",
        ]
        with ab_csv.open("w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=fieldnames, extrasaction="ignore")
            w.writeheader()
            for r in ab_rows:
                w.writerow(r)
        print(f"Wrote {ab_csv} ({len(ab_rows)} rows)")
        return

    golden_crc = {}
    for mode in (7, 10, 11, 13):
        r = run_case(env, ideal=1, mhz=100, bank_mode=0, mode=mode, cpu_rate=0, resume=resume, perf_dir=perf_dir)
        print(f"GOLDEN mode={mode}: crc={r.get('crc')} draw_ms={r.get('draw_ms')} sim_s={r['wall_sim_s']}", flush=True)
        if r["tag"] != "PASS_PERF":
            raise SystemExit(f"Golden mode {mode} failed: {r}")
        if mode == 11 and r["crc"] not in MODE11_VALID_CRCS:
            raise SystemExit(f"Golden mode 11 invalid CRC {r['crc']} not in {sorted(MODE11_VALID_CRCS)}")
        r["crc_match"] = "1"
        r["scanout_ok"] = "1"
        golden_crc[mode] = r["crc"]
        rows.append(r)

    bm_13 = (0, 1, 2, 3) if args.all_bank_modes_13 else (0, 3)
    cases = []
    if args.bm3_only:
        for mode, cpu_rate in ((7, 1), (10, 1), (11, 2), (13, 2)):
            for mhz in (100, 110):
                cases.append((mode, cpu_rate, mhz, 3))
    elif args.compact_100:
        for bm in (0, 1, 2, 3):
            cases.append((7, 1, 100, bm))
        for bm in (0, 1, 2, 3):
            cases.append((7, 1, 110, bm))
        for bm in (0, 3):
            cases.append((10, 1, 100, bm))
        for bm in (0, 1, 2, 3):
            cases.append((10, 1, 110, bm))
        for bm in (0, 3):
            cases.append((11, 2, 100, bm))
        for bm in (0, 1, 2, 3):
            cases.append((11, 2, 110, bm))
        for mhz in (100, 110):
            for bm in (0, 3):
                cases.append((13, 2, mhz, bm))
    else:
        for mode, cpu_rate, bms in (
            (7, 1, (0, 1, 2, 3)),
            (10, 1, (0, 1, 2, 3)),
            (11, 2, (0, 1, 2, 3)),
            (13, 2, bm_13),
        ):
            for mhz in (100, 110):
                for bm in bms:
                    cases.append((mode, cpu_rate, mhz, bm))

    for mode, cpu_rate, mhz, bm in cases:
        r = run_case(env, ideal=0, mhz=mhz, bank_mode=bm, mode=mode, cpu_rate=cpu_rate, resume=resume, perf_dir=perf_dir)
        if r["tag"] == "PASS_PERF":
            if mode == 11:
                if r["crc"] not in MODE11_VALID_CRCS:
                    raise SystemExit(f"CRC mismatch on mode=11 mhz={mhz} bm={bm}: {r['crc']} not in {sorted(MODE11_VALID_CRCS)}")
                r["crc_match"] = "1" if r["crc"] == golden_crc[mode] else "1_alt_field"
            elif r["crc"] == golden_crc[mode]:
                r["crc_match"] = "1"
            else:
                raise SystemExit(f"CRC mismatch on mode={mode} mhz={mhz} bm={bm}: {r['crc']} != {golden_crc[mode]}")
            if float(r["cpu_MB_s"]) < 0.99 * TARGET_MB_S[cpu_rate]:
                raise SystemExit(f"CPU throughput miss on mode={mode} mhz={mhz} bm={bm}: {r['cpu_MB_s']}")
            if int(r["scanout_lines"]) > 0 and float(r["max_scanout_us"]) >= 63.555:
                r["scanout_ok"] = "0"
            else:
                r["scanout_ok"] = "1"
        else:
            r["crc_match"] = "0"
            r["scanout_ok"] = "0"
        print(
            f"CASE mode={mode} mhz={mhz} bm={bm}: tag={r['tag']} draw_ms={r.get('draw_ms', r.get('draw_cycles'))} "
            f"fields={r.get('fields')} cpu={r.get('cpu_MB_s','-')} max_scan_us={r.get('max_scanout_us')} sim_s={r['wall_sim_s']}",
            flush=True,
        )
        rows.append(r)

    fieldnames = [
        "tag", "name", "ideal", "mode", "mhz", "bank_mode", "cpu_rate", "target_MB_s",
        "crc", "crc_match", "draw_cycles", "draw_ms", "fields", "cpu_MB_s", "peak_debt",
        "vram_busy_pct", "scanout_lines", "max_scanout_us", "scanout_ok",
        "activates", "precharges", "refreshes", "sdr_reads", "sdr_writes",
        "errors", "wall_elab_s", "wall_sim_s",
    ]
    csv_path = perf_dir / "matrix.csv"
    with csv_path.open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow(r)
    print(f"Wrote {csv_path} ({len(rows)} rows)")


if __name__ == "__main__":
    main()
