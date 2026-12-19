#!/usr/bin/env python3
"""Collect Phase B3 simulation logs and Vivado OOC reports into portable results/phase-b3/."""
from __future__ import annotations

import csv
import json
from pathlib import Path
import re
import shutil

ROOT = Path(__file__).resolve().parents[2]
RGB_DIR = ROOT / "build" / "phase-b3" / "rgb"
SCALER_DIR = ROOT / "build" / "phase-b3" / "scaler"
OOC_DIR = ROOT / "build" / "phase-b3" / "ooc" / "b3_sdr110_bm3"
OUT = ROOT / "results" / "phase-b3"


def parse_kv_line(line: str) -> dict[str, str]:
    parts = [p.strip() for p in line.strip().split(",") if p.strip()]
    out = {"tag": parts[0]}
    for p in parts[1:]:
        if "=" in p:
            k, v = p.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def collect_rgb() -> list[dict[str, str]]:
    cases = ["golden_240p", "sdram_240p", "golden_480i", "sdram_480i", "sdram_switch"]
    sim_out = OUT / "sim"
    sim_out.mkdir(parents=True, exist_ok=True)
    rows: list[dict[str, str]] = []
    for name in cases:
        log_path = RGB_DIR / f"{name}.log"
        text = log_path.read_text()
        shutil.copy2(log_path, sim_out / f"rgb_{name}.log")
        m = re.search(r"^PASS_RGB,.*$", text, re.M)
        if not m:
            raise RuntimeError(f"Missing PASS_RGB in {log_path}")
        kv = parse_kv_line(m.group(0))
        crc_val = kv.get("crc", "")
        crc_even = kv.get("crc_even", "")
        crc_odd = kv.get("crc_odd", "")
        rows.append(
            {
                "case": name,
                "scen": kv["scen"],
                "ideal": kv["ideal"],
                "mhz": kv["mhz"],
                "bank_mode": kv["bank_mode"],
                "cpu_rate": kv["cpu_rate"],
                "crc": crc_val,
                "crc_even": crc_even,
                "crc_odd": crc_odd,
                "cpu_MB_s": kv["cpu_MB_s"],
                "peak_debt": kv["peak_debt"],
                "scanout_lines": kv["scanout_lines"],
                "max_scanout_us": kv["max_scanout_us"],
            }
        )

    csv_path = OUT / "rgb_sim.csv"
    with csv_path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    return rows


def collect_scaler() -> list[dict[str, str]]:
    cases = [
        ("scaler_240p_24bpp", "240p_24bpp"),
        ("scaler_480i_24bpp", "480i_24bpp"),
        ("scaler_480i_16bpp", "480i_16bpp"),
        ("scaler_switch_24bpp", "switch_24bpp"),
    ]
    sim_out = OUT / "sim"
    sim_out.mkdir(parents=True, exist_ok=True)
    rows: list[dict[str, str]] = []
    for name, label in cases:
        log_path = SCALER_DIR / f"{name}.log"
        text = log_path.read_text()
        shutil.copy2(log_path, sim_out / f"{name}.log")
        m = re.search(r"^PASS_SCALER,.*$", text, re.M)
        if not m:
            raise RuntimeError(f"Missing PASS_SCALER in {log_path}")
        kv = parse_kv_line(m.group(0))
        frames = re.findall(r"^HDMI_FRAME,.*$", text, re.M)
        last_frame = parse_kv_line(frames[-1]) if frames else {}
        rows.append(
            {
                "case": name,
                "label": label,
                "scen": kv["scen"],
                "fmt": kv["fmt"],
                "hdmax": kv["hdmax"],
                "vdmax": kv["vdmax"],
                "ihsize": last_frame.get("ih", ""),
                "ivsize": last_frame.get("iv", ""),
                "act_px": last_frame.get("act_px", ""),
                "lines": last_frame.get("lines", ""),
                "i_inter": kv["i_inter"],
                "nonblack": kv["nonblack"],
                "quads": last_frame.get("quads", ""),
                "hr_wr_MB_s": kv["hr_wr_MB_s"],
                "hr_rd_MB_s": kv["hr_rd_MB_s"],
                "hr_tot_MB_s": kv["hr_tot_MB_s"],
                "peak_wait": kv["peak_wait"],
                "max_burst": kv["max_burst"],
            }
        )

    csv_path = OUT / "scaler_sim.csv"
    with csv_path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    return rows


def parse_utilization(text: str) -> dict:
    def grab(pattern: str, is_float: bool = False):
        m = re.search(pattern, text)
        if not m:
            raise RuntimeError(f"Utilization pattern not found: {pattern}")
        used = float(m.group(1)) if is_float else int(m.group(1))
        avail = int(m.group(2))
        pct = float(m.group(3))
        return {"used": used, "available": avail, "pct": pct}

    return {
        "slice_luts": grab(r"\|\s*Slice LUTs\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
        "slice_ffs": grab(r"\|\s*Register as Flip Flop\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
        "bram_tiles": grab(r"\|\s*Block RAM Tile\s*\|\s*([0-9.]+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|", is_float=True),
        "dsps": grab(r"\|\s*DSPs\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
        "mmcme2": grab(r"\|\s*MMCME2_ADV\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
        "bufgctrl": grab(r"\|\s*BUFGCTRL\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
        "lut_mem": grab(r"\|\s*LUT as Memory\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*\d+\s*\|\s*(\d+)\s*\|\s*([0-9.]+)\s*\|"),
    }


def parse_hierarchy(text: str) -> dict:
    mods: dict[str, dict[str, int]] = {}
    for line in text.splitlines():
        if not line.startswith("|"):
            continue
        cols = [c.strip() for c in line.strip("|").split("|")]
        if len(cols) != 10 or cols[0] in ("Instance", ""):
            continue
        inst, mod = cols[0], cols[1]
        if inst in ("b3_subsystem", "u_b2", "u_gpu", "core", "u_bridge", "u_arbiter", "u_ctrl", "u_tap", "u_scaler", "i_ascal", "i_avm_decrease", "u_hdmi", "i_vga_to_hdmi"):
            mods[inst] = {
                "module": mod,
                "luts": int(cols[2]),
                "logic_luts": int(cols[3]),
                "lutrams": int(cols[4]),
                "srls": int(cols[5]),
                "ffs": int(cols[6]),
                "ramb36": int(cols[7]),
                "ramb18": int(cols[8]),
                "dsp48": int(cols[9]),
            }
    return mods


def parse_endpoints(path: Path) -> dict:
    with path.open(newline="") as f:
        rows = list(csv.DictReader(f, delimiter="\t"))
    reg_violations = [r for r in rows if r["group"] == "reg_violation"]
    by_group = {}
    for r in rows:
        if r["group"] == "reg_violation":
            continue
        by_group[f"{r['group']}_{r['mode']}"] = {
            "slack_ns": float(r["SLACK"]) if r["SLACK"] else None,
            "requirement_ns": float(r["REQUIREMENT"]) if r["REQUIREMENT"] else None,
            "datapath_ns": float(r["DATAPATH_DELAY"]) if r["DATAPATH_DELAY"] else None,
            "start_clk": r["STARTPOINT_CLOCK"],
            "end_clk": r["ENDPOINT_CLOCK"],
        }
    return {"reg_violation_count": len(reg_violations), "paths": by_group}


def parse_cdc(text: str) -> dict:
    counts = {}
    for line in text.splitlines():
        m = re.match(r"^(CDC-\d+)\s+(Info|Warning|Critical)\s+(\d+)\s+(.+)$", line.strip())
        if m:
            counts[m.group(1)] = {
                "severity": m.group(2),
                "count": int(m.group(3)),
                "description": m.group(4).strip(),
            }
    critical_rows = []
    for line in text.splitlines():
        m = re.match(r"^\s*\d+\s+(CDC-\d+)\s+Critical\s+.+?\s{2,}(\S+)\s+(\S+)\s*$", line)
        if m:
            critical_rows.append({"id": m.group(1), "from": m.group(2), "to": m.group(3)})
    return {"by_rule": counts, "critical_rows": critical_rows}


def collect_vivado() -> dict:
    rte = OOC_DIR / "reports" / "route"
    vout = OUT / "vivado" / "b3_sdr110_bm3"
    vout.mkdir(parents=True, exist_ok=True)
    for fname in [
        "utilization.rpt",
        "hierarchy.rpt",
        "timing.rpt",
        "endpoints.tsv",
        "cdc.rpt",
        "skew.rpt",
        "ignored.rpt",
        "check.rpt",
        "drc.rpt",
        "clocks.rpt",
        "clock-utilization.rpt",
        "route.rpt",
    ]:
        shutil.copy2(rte / fname, vout / fname)
    shutil.copy2(OOC_DIR / "reports" / "done.txt", vout / "done.txt")
    shutil.copy2(OOC_DIR / "reports" / "receivers.tsv", vout / "receivers.tsv")

    util = parse_utilization((rte / "utilization.rpt").read_text())
    hier = parse_hierarchy((rte / "hierarchy.rpt").read_text())
    ep = parse_endpoints(rte / "endpoints.tsv")
    cdc = parse_cdc((rte / "cdc.rpt").read_text())
    skew_txt = (rte / "skew.rpt").read_text()
    skew_met = len(re.findall(r"Slack \(MET\)", skew_txt))
    skew_violated = "VIOLATED" in skew_txt
    ignored_clean = "No ignored timing exceptions found." in (rte / "ignored.rpt").read_text()
    check_txt = (rte / "check.rpt").read_text()

    return {
        "tag": "b3_sdr110_bm3",
        "done": (vout / "done.txt").read_text().strip(),
        "utilization": util,
        "hierarchy": hier,
        "endpoints": ep,
        "cdc": cdc,
        "skew": {"met": skew_met, "violated": skew_violated},
        "ignored_exceptions": 0 if ignored_clean else -1,
        "check_timing": {
            "no_clock_0": "checking no_clock (0)" in check_txt,
            "constant_clock_0": "checking constant_clock (0)" in check_txt,
            "unconstrained_internal_0": "checking unconstrained_internal_endpoints (0)" in check_txt,
            "loops_0": "checking loops (0)" in check_txt,
            "latch_loops_0": "checking latch_loops (0)" in check_txt,
        },
    }


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    rgb_rows = collect_rgb()
    scaler_rows = collect_scaler()
    viv = collect_vivado()

    # Read Phase A 110 MHz summary for accurate full-system CMT budget accounting
    phase_a_110 = json.loads((ROOT / "results" / "phase-a" / "vivado" / "110" / "summary.json").read_text())

    summary = {
        "phase": "phase-b3",
        "part": "xc7a200tfbg484-2",
        "rgb_sim": rgb_rows,
        "scaler_sim": scaler_rows,
        "vivado": viv,
        "hyperram_probe_ceiling_MB_s": 185.5,
        "full_system_budget": {
            "device": "xc7a200tfbg484-2",
            "b3_ooc_slice_luts_used": viv["utilization"]["slice_luts"]["used"],
            "b3_ooc_slice_luts_avail": viv["utilization"]["slice_luts"]["available"],
            "b3_ooc_slice_ffs_used": viv["utilization"]["slice_ffs"]["used"],
            "b3_ooc_slice_ffs_avail": viv["utilization"]["slice_ffs"]["available"],
            "b3_ooc_bram_tiles_used": viv["utilization"]["bram_tiles"]["used"],
            "b3_ooc_bram_tiles_avail": viv["utilization"]["bram_tiles"]["available"],
            "b3_ooc_dsps_used": viv["utilization"]["dsps"]["used"],
            "b3_ooc_dsps_avail": viv["utilization"]["dsps"]["available"],
            "clock_management_tiles": {
                "total_mmcme2_avail": 10,
                "total_plle2_avail": 10,
                "total_cmt_avail": 20,
                "b1_gpu_clocks_mmcme2": 3,
                "m2m_clk_audio_mmcme2": 1,
                "m2m_video_out_clock_mmcme2": 1,
                "phase_a_u44_sdram_mmcme2": 1,
                "m2m_clk_qnice_hr_plle2": 1,
                "total_mmcme2_planned": 6,
                "total_plle2_planned": 1,
                "total_cmt_planned": 7,
                "remaining_mmcme2": 4,
                "remaining_plle2": 9,
            },
            "hyperram_peak_480i_24bpp_MB_s": 83.039,
            "hyperram_peak_480i_16bpp_MB_s": 55.360,
            "hyperram_utilization_pct_24bpp": round(83.039 / 185.5 * 100.0, 2),
        },
        "cdc_audit": {
            "hyperram_rx_rwds": {
                "idelaye2_value": 20,
                "idelaye2_refclk_mhz": 200.0,
                "iddr_edge_mode": "SAME_EDGE",
                "fifo": "hyperram_fifo (16-bit LUTRAM, Gray pointers)",
                "hb_read_o_cdc": "Held during read bursts into RWDS src_valid_i; Phase A M2M demo showed 27 CDC-13 + 1 CDC-4 + 1 xpm_cdc_single CDC-3",
                "common_xdc_bound": "set_max_delay 2 -datapath_only -from hr_rwds -to hr_clk",
            },
            "ascal_crossings": {
                "ooc_constraint_method": "Explicit set_max_delay -datapath_only 8.000 between pixel, hr_clk, hdmi_clk inside u_scaler/i_ascal (no set_clock_groups, no blanket data false paths)",
                "ooc_critical_cdc_count": len(viv["cdc"]["critical_rows"]),
                "ooc_cdc11_count": viv["cdc"]["by_rule"].get("CDC-11", {}).get("count", 0),
                "all_criticals_inside_m2m_ascal": all(
                    row["to"].startswith("u_scaler/i_ascal/") for row in viv["cdc"]["critical_rows"]
                ),
            },
            "reset_order": {
                "coupled_hr_ascal_reset": "clk_m2m hr_rst_o (i_xpm_cdc_async_rst_hr from not(qnice_locked and sys_rstn_i and core_rstn_i)) coupled with b3_subsystem ascal_reset_n (~hr_rst)",
                "tap_clkvid_reset": "Dedicated single-fanout tap_rst_launch FF in clk1x -> 2-FF ASYNC_REG rst_vid_sync in clkvid (eliminated CDC-11)",
            },
            "hdmi_reqp_1580": {
                "count_in_m2m_demo": phase_a_110["drc"]["REQP-1580"]["count"],
                "root_cause": "video_out_clock.vhd drives OSERDESE2 CLK (371.25 MHz) through U_BUFG_0 (BUFG) while CLKDIV (74.25 MHz) goes through U_BUFG_1 (BUFGCTRL bufgmux_ctrl)",
                "phase_c_fix": "Match buffer types on CLK and CLKDIV (use matching BUFGCTRL for U_BUFG_0 or static BUFG pair without live MMCM reconfiguration)",
            },
        },
    }

    (OUT / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(f"Collected Phase B3 results to {OUT}")


if __name__ == "__main__":
    main()
