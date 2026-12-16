#!/usr/bin/env python3
"""Decode and validate U44 counter dumps and framed UART captures."""

import argparse
import json
from pathlib import Path
import struct
import zlib

MAGIC = b"R6U44A_1"
PAIR_MAGIC = b"R6U44L11"
PAIR_RATES = (7500, 1297, 721, 432)
PAYLOAD = 320 * 8
FRAME = PAYLOAD + 8
MODES = "IMSDF"
NAMES = ("cpu", "short_read", "long_read", "long_write")
RATES = {"M": (5000, 1440, 288, 578), "S": (7500, 2592, 864, 720)}
GPU_HZ = 67_737_600
SEED = 0x65A15EED


def decode(raw, *, framed=True):
    """Return decoded words and the board-local sequence, or reject the capture."""
    if len(raw) != (FRAME if framed else PAYLOAD) or not raw.startswith((MAGIC,PAIR_MAGIC)):
        raise ValueError("Invalid U44 header or frame length")
    seq = None
    if framed:
        seq, checksum = struct.unpack_from("<II", raw, PAYLOAD)
        if zlib.crc32(raw[:-4]) != checksum:
            raise ValueError("Invalid UART CRC-32")
    words = struct.unpack_from("<320Q", raw)
    if words[1] & 0xFFFFFFFF not in (100, 110, 133, 162) or words[2] >= len(MODES) or words[3] & ~127:
        raise ValueError("Invalid frequency, mode or flags")
    if words[16] & 0xFFFFFFFF != SEED:
        raise ValueError("Unknown pattern seed")
    return words, seq


class Framer:
    """Resynchronize after a partial first frame, line noise or bad CRC."""
    def __init__(self, magic=MAGIC):
        if magic not in (MAGIC,PAIR_MAGIC):
            raise ValueError("Unexpected telemetry type")
        self.magic = magic
        self.buffer = bytearray()
        self.bad_frames = 0

    def feed(self, chunk):
        self.buffer.extend(chunk)
        frames = []
        while True:
            start = self.buffer.find(self.magic)
            if start == -1:
                del self.buffer[:-len(self.magic) + 1]
                break
            del self.buffer[:start]
            if len(self.buffer) < FRAME:
                break
            packet = bytes(self.buffer[:FRAME])
            try:
                decode(packet)
            except ValueError:
                self.bad_frames += 1
                del self.buffer[0]
            else:
                frames.append(packet)
                del self.buffer[:FRAME]
        return frames


def percentile(histogram, percent, clipped=0):
    """Exact nearest-rank quantile. Return None if the result exceeds 255."""
    rank = (sum(histogram) * percent + 99) // 100
    if not rank:
        return None
    for i, count in enumerate(histogram):
        if i == 255:
            count -= clipped
        rank -= count
        if rank <= 0:
            return i
    return None


def analyze(raw, *, framed=True, origin="simulation", expected_ms=None):
    """The host never promotes a short run or simulation to an R6 qualification."""
    if origin not in ("simulation", "board", "unknown"):
        raise ValueError("Unknown measurement origin")
    b, seq = decode(raw, framed=framed)
    mhz, mode, flags = b[1] & 0xFFFFFFFF, MODES[b[2]], b[3]
    measured = (b[1] >> 32) & 0x7FFFFFFF
    fast = bool(flags & 64)
    if origin == "board" and (fast or not framed):
        raise ValueError("A hardware run requires a full-size CRC-protected frame")
    faults = []
    deviations = []

    def require(ok, label):
        if not ok:
            faults.append(label)

    def target(ok, label):
        if not ok:
            deviations.append(label)

    load = mode in "MSD"
    paired = raw.startswith(PAIR_MAGIC)
    if paired:
        require(mhz == 110, "diagnostic_clock")
    if origin == "board" or b[1] >> 32:
        require(not (b[1] >> 63) and abs(measured - mhz * 10000) <= 1, "clock_ratio")
    expected_fault = mode == "F"
    require(flags & 32, "not_initialized")
    require(not (flags & 30), "controller_fifo_or_refresh_fault")
    require(b[4] == b[5] and 1 <= b[31] <= 3, "outstanding_or_reordered")
    limit = mhz * 1000 // 128
    require(0 < b[13] <= limit and b[12], "refresh_gap")
    # Allow for initialization plus one partial interval at either end.
    require(b[17] <= 120 * mhz + 64 + b[12] * b[13] + 2 * limit, "refresh_accounting")
    require(b[11] == 3 * (4096 if fast else 8388608) + 1025, "incomplete_bist")
    require(b[30] == (40960 if load else 0), "incomplete_write_audit")
    require(b[17] >= b[18] + b[19] and b[17] >= b[4] * 4, "elapsed_time")
    require(bool(flags & 1) == bool(b[6]), "inconsistent_error_flag")
    if expected_fault:
        require(b[6:11] == (1, 0x1FFFF8, 0x0123456789ABCDEE, 0x0123456789ABCDEF, 2),
                "fault_injection_not_detected")
    else:
        require(not b[6], "data_mismatch")
        if not b[6]:
            require(not any(b[7:11]), "unexpected_error_record")

    ms, remainder = divmod(b[18], mhz * 1000)
    require(not remainder, "partial_millisecond")
    if load:
        require(ms >= 10, "missing_or_short_window")
        if expected_ms is not None:
            require(ms == expected_ms, "unexpected_window")
        if mode == "D":
            require(ms == 1_800_000, "duration_less_than_30_minutes")
        elif paired:
            require(ms == 100, "diagnostic_window")
        require(0 < b[26] <= b[12] and 0 < b[27] <= b[14] and 0 < b[28] <= b[15],
                "missing_service_counters")
    else:
        require(not any(b[18:30]), "unexpected_workload")

    classes = {}
    rate = PAIR_RATES if paired else RATES["S" if mode == "S" else "M"]
    total, target_bytes, physical_expected = 0, 0, 0
    for j, name in enumerate(NAMES):
        i = 32 + j * 8
        offers, done, useful, peak, end, drained, after, ms_peak = b[i:i+8]
        expected = rate[j] * ms
        all_bytes = expected * (8, 8, 64, 64)[j] if j else (expected // 5) * 32
        if j == 0:
            credited = (done // 5) * 32 + (0, 16, 20, 24, 28)[done % 5]
            physical_expected += (done // 5) * 48 + (0, 16, 24, 32, 40)[done % 5]
        else:
            credited = done * (0, 8, 64, 64)[j]
            physical_expected += credited
        require(offers == expected and drained == offers and after == all_bytes, name + "_lost")
        require(done <= offers and useful == credited and end == offers - done, name + "_credit")
        require(end <= ms_peak <= peak <= offers, name + "_depth")
        if load:
            target(useful * 100 >= 99 * all_bytes, name + "_rate")
        total += useful
        target_bytes += all_bytes
        if load:
            classes[name] = dict(offered=offers, completed=done, useful_bytes=useful,
                                 target_bytes=all_bytes, peak_outstanding=peak, backlog=end,
                                 drained=drained, bytes_after_drain=after, peak_at_ms_end=ms_peak,
                                 served_percent=round(100 * useful / all_bytes, 5) if all_bytes else None)

    # At most one unfinished command per class contributes uncredited beats.
    require(0 <= b[24] - physical_expected <= 8 + 56 + 56 and b[24] % 8 == 0, "physical_bytes")
    require(b[25] == (b[33] // 5) * 8 + (4 if b[33] % 5 == 4 else 0), "masked_bytes")
    expected_commands = 6 * (4096 if fast else 8388608) + 3074
    if load:
        expected_commands += (393216 if fast else 0) + 40960
        expected_commands += ms * (rate[0] * 6 // 5 + rate[1] + 8 * (rate[2] + rate[3]))
    require(b[4] == expected_commands, "command_count")
    hist = b[64:]
    require(sum(hist) == b[20] == b[40] and b[23] <= hist[-1], "histogram_count")
    minimum_sum = sum(i * n for i, n in enumerate(hist))
    if b[23]:
        require(b[22] > 255 and b[21] >= minimum_sum + b[23], "clipped_histogram")
    else:
        require(b[21] == minimum_sum and b[22] == max((i for i, n in enumerate(hist) if n), default=0),
                "histogram_values")
    if load:
        target(b[19] <= 1000 * mhz, "drain_over_1ms")
        target(b[20] > 0 and b[21] * GPU_HZ <= 16 * mhz * 1_000_000 * b[20], "mean_over_16_gpu_cycles")

    def ns(ticks):
        return None if ticks is None else round(ticks * 1000 / mhz, 4)

    mean = b[21] / b[20] if b[20] else None
    phase_steps = struct.unpack("<i", struct.pack("<I", b[16] >> 32))[0]
    result = dict(
        origin=origin, fast=fast, sequence=seq, mhz=mhz, phase_steps=phase_steps,
        measured_mhz=measured / 10000 if measured else None,
        profile=mode, seed=f"{SEED:08x}", cycles=b[17], window_ms=ms,
        commands=b[4], bist_reads=b[11], audit_reads=b[30], data_errors=b[6],
        first_error=None if not b[6] else dict(address=f"0x{b[7]:08x}", expected=f"0x{b[8]:016x}",
                                              actual=f"0x{b[9]:016x}", step=b[10]),
        injected=expected_fault, total_refreshes=b[12], max_refresh_gap=b[13],
        max_refresh_gap_ns=ns(b[13]), max_inflight=b[31], workload_refreshes=b[26],
        workload_activations=b[27], workload_precharges=b[28], direction_changes=b[29],
        workload_physical_bytes=b[24], masked_write_bytes=b[25], useful_bytes=total,
        useful_MBps=round(total / (ms * 1000), 6) if ms else None,
        target_MBps=round(target_bytes / (ms * 1000), 6) if ms else None,
        drain_ticks=b[19], drain_ms=round(b[19] / (1000 * mhz), 8),
        short_reads=b[20], mean_ns=ns(mean), median_ns=ns(percentile(hist, 50, b[23])),
        p99_ns=ns(percentile(hist, 99, b[23])), max_ns=ns(b[22]) if b[20] else None,
        mean_gpu_cycles=round(mean * GPU_HZ / (mhz * 1_000_000), 5) if b[20] else None,
        clipped=b[23], classes=classes, errors=faults, missed_targets=deviations,
        long_run_candidate=bool(not paired and origin == "board" and mode == "D" and not faults and not deviations),
    )
    if paired:
        result.update(diagnostic="load11", layout="single" if mode == "S" else "stripes")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument("--raw", action="store_true", help="Unframed simulation dump")
    args = parser.parse_args()
    result = analyze(args.file.read_bytes(), framed=not args.raw, origin="simulation" if args.raw else "unknown")
    print(json.dumps(result, indent=2))
    if result["errors"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
