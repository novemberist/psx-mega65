#!/usr/bin/env python3
"""Read or start an R6 test. Configuration is opt-in and SRAM-only."""

import argparse
import csv
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

from check_project import check_stage
from io_review import review
from lanes import inspect as inspect_lanes
from measure import MAGIC, PAIR_MAGIC, Framer, analyze
from prepare import BUILD, HERE, VHD, XDC, digest

EXPECTED_ID = 0x03636093
DEMO_SIGNON = (b"MiSTer2MEGA65 Firmware and Shell", b"M2M DEMO CORE V1.0")


def check_demo(data):
    """Match the pinned M2M banner and config.vhd, ignoring any SD-card messages."""
    if not data:
        raise TimeoutError("Demo UART silent")
    if not all(marker in data for marker in DEMO_SIGNON):
        raise ValueError("Incomplete demo banner or unexpected core identity on UART")


def usb_pair(port=None):
    if port is None:
        candidates = list(Path("/dev/serial/by-id").glob("usb-Xilinx_Trenz_USB_Device_*-if01-port0"))
        if len(candidates) != 1:
            raise ValueError(f"Expected one Trenz UART, got {len(candidates)}")
        port = candidates[0]
    port = Path(port).resolve(strict=True)
    device = (Path("/sys/class/tty") / port.name / "device").resolve(strict=True)
    interface = device.parent
    usb = interface.parent
    if (interface / "bInterfaceNumber").read_text().strip() != "01":
        raise ValueError("Select FTDI interface 1 (the UART)")
    if [(usb / k).read_text().strip() for k in ("idVendor", "idProduct")] != ["0403", "6010"]:
        raise ValueError("Expected FT2232")
    bus, dev = [int((usb / k).read_text()) for k in ("busnum", "devnum")]
    return str(port), f"{bus}:{dev}", f"/dev/bus/usb/{bus:03d}/{dev:03d}"


def loader(bus, *args):
    cmd = ["openFPGALoader", "--cable", "ft2232", "--busdev-num", bus, *args]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=100)
    output = re.sub(r"\x1b\[[\d;]*[a-zA-Z]", "", proc.stdout)
    if proc.returncode:
        raise RuntimeError(f"JTAG command failed\n{output[-1200:]}")
    return output


def detect(bus):
    output = loader(bus, "--detect")
    found = [int(v, 16) for v in re.findall(r"idcode\s+0x([0-9a-f]+)", output, re.I)]
    if found != [EXPECTED_ID]:
        raise ValueError(f"Unexpected JTAG chain: {found}")
    return output


def read_timing(reports):
    with (reports / "timing.tsv").open() as stream:
        rows = list(csv.DictReader(stream, delimiter="\t"))
    metrics = {row["metric"]: float(row["value_ns"]) for row in rows}
    if (len(rows) != 4 or set(metrics) != {"WNS", "WHS", "TNS", "THS"}
            or not all(math.isfinite(value) for value in metrics.values())):
        raise ValueError("Incomplete or invalid timing summary")
    if not (metrics["WNS"] >= 0 and metrics["WHS"] >= 0 and metrics["TNS"] == metrics["THS"] == 0):
        raise ValueError("Unmet post-route timing")
    return metrics


def check_probe_top(source):
    """Verify the actual top bindings before accessing a USB device."""
    compact = " ".join(source.split())
    required = ["qnice_audio_mute_i => '1',", "main_audio_l_i => (others => '0'),",
                "main_audio_r_i => (others => '0'),"]
    for port in ("sd", "sd2"):
        for suffix, value in (("reset_o", 1), ("mosi_o", 1), ("clk_o", 0)):
            required.extend((f"{port}_{suffix} <= '{value}';", f"{port}_{suffix} => open,"))
        required.extend((f"{port}_cd_i => '1',", f"{port}_miso_i => '1',"))
    if any(compact.count(fragment) != 1 for fragment in required):
        raise ValueError("Check probe mute and SD isolation in the staged R6 top")


def check_artifacts(stage, config):
    """Verify identities and completeness, including unprogrammed diagnostic builds."""
    bit = stage / f"{config['target']}.bit"
    reports = stage / "reports"
    expected = (reports / "bitstream.sha256").read_text().split()[0]
    with bit.open("rb") as stream:
        header = stream.read(512)
    if digest(bit) != expected or b"7a200tfbg484" not in header:
        raise ValueError("Bitstream hash or FPGA mismatch")
    read_timing(reports)
    names = ["timing.rpt", "cdc.rpt", "io.rpt", "drc.rpt", "vivado-version.txt",
             "check-timing.rpt", "clock-interaction.rpt", "clocks.rpt", "utilization.rpt"]
    if config["target"] == "probe":
        names += [f"{side}-{edge}.rpt" for side in ("input", "output") for edge in ("min", "max")]
        names += ["dq-registers.tsv", "bus-skew.rpt"]
    for name in names:
        if not (reports / name).stat().st_size:
            raise ValueError(f"Missing report: {name}")
    return bit, expected


def check_build(stage, config):
    bit, expected = check_artifacts(stage, config)
    if config["target"] == "probe":
        check_probe_top((stage / "m2m" / VHD).read_text())
        audit, _ = review(stage / "reports", config)
        if audit["issues"]:
            raise ValueError(f"U44 review failed: {audit['issues']}")
        if (stage / "lanes").is_dir():
            separate, _, _ = inspect_lanes(stage)
            if not separate["passed"]:
                raise ValueError("Check separate DQ drive and output-enable paths")
    return bit, expected


def archive(stage, directory, config, bit_hash, programming):
    directory.mkdir(parents=True, exist_ok=False)
    shutil.copytree(stage / "reports", directory / "reports")
    for filename in ("manifest.json", "build.tcl"):
        shutil.copyfile(stage / filename, directory / filename)
    # Preserve the exact helper scripts that recreated the ROM inside Vivado.
    helpers = directory / "helpers"
    helpers.mkdir()
    for name in ("cc", "xclip", "verify_rom.tcl"):
        shutil.copy(stage / "helpers" / name, helpers)
    constraints = directory / "constraints"
    constraints.mkdir()
    for name in (XDC, "M2M/common.xdc", "CORE/CORE.xdc"):
        shutil.copy(stage / "m2m" / name, constraints)
    if config["target"] == "probe":
        shutil.copy(stage / "probe/u44.xdc", constraints)
    record = dict(origin="board", revision="R6", bitstream_sha256=bit_hash,
                  programmed_this_session=programming, start_utc=datetime.now(timezone.utc).isoformat(),
                  commands=sys.argv[1:], host_validation="Timing and CDC still require engineering review")
    (directory / "run.json").write_text(json.dumps(record, indent=2) + "\n")


def receive(link, config, archive_path, timeout, previous=None, expected_mode=None):
    """Wait for a complete, matching telemetry frame before any new command."""
    parser = Framer(PAIR_MAGIC if "load11" in config else MAGIC)
    deadline = time.monotonic() + timeout
    with archive_path.with_suffix(".uart").open("xb") as stream:
        while time.monotonic() < deadline:
            chunk = link.read(max(1, min(4096, link.in_waiting)))
            if not chunk:
                continue
            stream.write(chunk)
            for packet in parser.feed(chunk):
                r = analyze(packet, origin="board", expected_ms=1800000 if expected_mode == "D" else None)
                if previous is not None and r["sequence"] == previous:
                    continue
                archive_path.with_suffix(".frame").write_bytes(packet)
                r["corrupt_frames"] = parser.bad_frames
                if parser.bad_frames:
                    r["errors"].append("uart_crc")
                if previous is not None and r["sequence"] != (previous + 1) & 0xFFFFFFFF:
                    r["errors"].append("unexpected_run_id")
                if expected_mode is not None and r["profile"] != expected_mode:
                    r["errors"].append("unexpected_mode")
                if r["mhz"] != config["clock"]["mhz"] or r["phase_steps"] != config["clock"]["steps"]:
                    r["errors"].append("wrong_clock")
                if r["profile"] in "MS" and r["window_ms"] != config["short_ms"]:
                    r["errors"].append("wrong_duration")
                if r["errors"]:
                    r["long_run_candidate"] = False
                archive_path.with_suffix(".json").write_text(json.dumps(r, indent=2) + "\n")
                print(f"{r['sequence']} {r['profile']} {r['mhz']} MHz  errors={r['data_errors']}  "
                      f"MB/s={r['useful_MBps']}  mean_ns={r['mean_ns']}  "
                      f"drain_ms={r['drain_ms']}  targets={r['missed_targets']}", flush=True)
                if r["errors"]:
                    raise ValueError(f"{r['errors']}: {r['first_error']}")
                return r
    raise TimeoutError(f"Missing R6 response. CRC failures: {parser.bad_frames}")


def expect_running(link, packet, timeout=4):
    """Only continue a series if the previous measurement is still on the wire."""
    data = analyze(packet, origin="board")
    if data["errors"]:
        raise ValueError("Expected a complete, clean prior board measurement")
    parser = Framer(packet[:8])
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        buf = link.read(max(1, min(4096, link.in_waiting)))
        for observed in parser.feed(buf):
            if observed != packet:
                raise RuntimeError("The board has changed since the previous measurement")
            return
    raise TimeoutError("Prior telemetry missing. No JTAG access or command sent")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--program-r6", action="store_true", help="Replace the running core in SRAM")
    parser.add_argument("--port", type=Path, help="Override automatic Trenz UART selection")
    parser.add_argument("--commands", default="", help="I=integrity F=injection M=mixed S=stress D=30 minutes")
    parser.add_argument("--expect-running", type=Path, metavar="FRAME",
                        help="Require a byte-identical idle reply before JTAG or a test command")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    stage = args.stage.resolve()
    os.environ["PATH"] = str(BUILD / "oss-cad-suite/bin") + os.pathsep + os.environ["PATH"]
    config = check_stage(stage)
    if not re.fullmatch("[IFMSD]*", args.commands):
        parser.error("Unknown probe command")
    if (args.commands or args.expect_running) and config["target"] != "probe":
        parser.error("Demo console is read-only")
    if config["target"] == "probe" and config.get("audio_muted") is not True:
        parser.error("Prepare a silent R6 probe before testing")
    bit, sha = check_build(stage, config)
    port, bus, usb = usb_pair(args.port)
    if shutil.which("fuser"):
        devices = [port, usb] if args.program_r6 else [port]
        if subprocess.run(["fuser", *devices], capture_output=True).returncode == 0:
            raise RuntimeError("Device in use")
    import serial
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    directory = args.out or HERE.parent / "runs" / sha[:16] / timestamp
    expected = args.expect_running.read_bytes() if args.expect_running else None
    link = serial.Serial(port=None, baudrate=115200, timeout=0.1, write_timeout=1, exclusive=True)
    link.dtr = False
    link.rts = False
    link.port = port
    with link:
        link.reset_input_buffer()
        if expected is not None:
            expect_running(link, expected)
        archive(stage, directory, config, sha, args.program_r6)
        print(directory, flush=True)
        if args.program_r6:
            (directory / "jtag.log").write_text(detect(bus))
            if expected is not None:
                link.reset_input_buffer()
                expect_running(link, expected)
            link.reset_input_buffer()
            log = loader(bus, "--write-sram", str(bit))
            (directory / "load.log").write_text(log)
        if config["target"] == "demo":
            start_time = time.monotonic()
            data = bytearray()
            while time.monotonic() - start_time < 12:
                data.extend(link.read(1024))
            (directory / "demo.uart").write_bytes(data)
            print(f"{len(data)} bytes recorded from the unmodified demo")
            check_demo(data)
            print("Confirmed the M2M firmware banner and demo core identity")
            return
        current = receive(link, config, directory / "00-initial", 30,
                          expected_mode="I" if args.program_r6 else None)
        if (expected is not None and not args.program_r6
                and (directory / "00-initial.frame").read_bytes() != expected):
            raise RuntimeError("The active test changed before a command could be sent")
        for i, mode in enumerate(args.commands, start=1):
            # No output to an unidentified serial port, and no retry of a long command.
            time.sleep(0.02)
            link.write(mode.encode("ascii"))
            link.flush()
            current = receive(link, config, directory / f"{i:02d}-{mode}",
                              1900 if mode == "D" else 45, current["sequence"], mode)


if __name__ == "__main__":
    main()
