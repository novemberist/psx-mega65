#!/usr/bin/env python3
"""Compute explicit bandwidth and service-time scenarios from the isolated probes.

No game traces. Frequencies are nominal. MB/s uses powers of ten.
The efficiency sweep and transaction scheduling model are separate calculations.
"""

import csv
from dataclasses import dataclass
from math import ceil
from pathlib import Path

RESULTS = Path(__file__).resolve().parents[1] / "results"
M = 1_000_000


@dataclass(frozen=True)
class Case:
    name: str
    width: int
    height: int  # active lines per field or progressive frame
    refresh: int
    display_bytes: int
    cpu: int  # MB/s incl. DMA, BIOS and CD payload already in main RAM
    spu: int  # hypothetical traffic when SPU is external
    commands: tuple[str, ...]  # 320x240 primitives issued once per output field


CASES = (
    Case("menu", 320, 240, 60, 2, 12, 2, ("fill", "opaque_x1")),
    Case("mixed", 320, 240, 60, 2, 32, 6, ("fill", "texture4", "blend_texture15", "opaque_x1")),
    Case("pal", 640, 256, 50, 2, 32, 6, ("fill", "texture4", "blend_texture15", "opaque_x1")),
    Case(
        "stress",
        640,
        240,
        60,
        3,
        48,
        6,
        ("fill", "texture4", "blend_texture15", "blend_texture15", "copy"),
    ),
)


def load_data():
    with (RESULTS / "gpu-probe.csv").open() as stream:
        gpu = {(r["name"], int(r["write_interval"])): r for r in csv.DictReader(stream)}
    with (RESULTS / "hyperram-probe.csv").open() as stream:
        hr = {
            (
                int(r["rx_delay_cycles"]),
                int(r["long_latency"]),
                int(r["write"]),
                int(r["words16"]),
            ): int(r["transaction_cycles"])
            for r in csv.DictReader(stream)
        }
    return gpu, hr


def schedule(case, gpu, combine):
    """Build assumed physical transfers (subsystem, write, bytes, transfers/s).

    50% of CPU/DMA bytes are 16-byte reads, 25% 4-byte reads and 25% 4-byte writes.
    Model GPU read traffic at 8 B per texture miss and 128 B per long segment.
    Group linear writes with no change in byte count. Real grouping depends on queue
    capacity and dependencies. The scenario models an ideal line reader and bob.
    """
    freq = case.refresh
    yield "cpu", 0, 16, case.cpu * M / 32
    yield "cpu", 0, 4, case.cpu * M / 16
    yield "cpu", 1, 4, case.cpu * M / 16
    for name in case.commands:
        draw = gpu[name, 1]
        reads = int(draw["read_words"])
        writes = int(draw["write_words"])
        if name in ("texture15", "blend_texture15", "texture4"):
            misses = 4800 if name == "texture4" else 19200
            yield "gpu", 0, 8, freq * misses
            reads -= misses
        if name == "texture4":
            assert reads == 4  # one 16-entry palette
            yield "gpu", 0, 32, freq
        else:
            assert reads % 16 == 0
            yield "gpu", 0, 128, freq * (reads // 16)
        # 80 full or 81 partially enabled beats per line for the tested draws.
        assert writes % 240 == 0
        groups, tail = divmod(writes // 240, combine)
        yield "gpu", 1, combine * 8, freq * 240 * groups
        if tail:
            yield "gpu", 1, tail * 8, freq * 240
    full, tail = divmod(case.width * case.display_bytes, 128)
    yield "scan", 0, 128, full * freq * case.height
    if tail:
        yield "scan", 0, tail, freq * case.height
    # ASCal uses padded 128-byte units. One source line in and one out.
    for write in (1, 0):
        yield "scaler", write, 128, ceil(3 * case.width / 128) * case.height * freq
    # External SPU is included only in the all-SDRAM payload calculation.
    yield "spu", 0, 2, case.spu * M / 2


def model(gpu, hr):
    for case in CASES:
        loads = {}
        for bus, write, size, rate in schedule(case, gpu, 8):
            loads[bus] = loads.get(bus, 0) + size * rate / M
        assert abs(loads["cpu"] - case.cpu) < 1e-8
        expected = sum(int(gpu[name, 1]["bus_bytes"]) for name in case.commands) * case.refresh / M
        assert abs(loads["gpu"] - expected) < 1e-8
        split = loads["gpu"] + loads["scan"] + loads["cpu"]
        total = split + loads["scaler"] + loads["spu"]
        row = dict(
            case=case.name,
            field_Hz=case.refresh,
            cpu=loads["cpu"],
            gpu=loads["gpu"],
            scan=loads["scan"],
            spu=loads["spu"],
            scaler=loads["scaler"],
            all_MB_s=total,
            split_sdram_MB_s=split,
            split_hr_MB_s=loads["scaler"],
        )
        for mhz in [100, 133, 162, 166]:
            row[f"all_min_eff_{mhz}_pct"] = total / (mhz * 2) * 100
            row[f"split_min_eff_{mhz}_pct"] = split / (mhz * 2) * 100
        for interval in (1, 3, 5):
            row[f"draw_only_ms_i{interval}"] = (
                sum(int(gpu[name, interval]["cycles"]) for name in case.commands) / 67737.6
            )
        yield row


def service(gpu, hr):
    for case in CASES:
        for combine in (1, 8):
            # R3 assumes local SPU. SDRAM scheduling assumes the scaler also lives on HyperRAM.
            all_traffic = list(schedule(case, gpu, combine))
            traffic = [t for t in all_traffic if t[0] != "spu"]
            row = dict(case=case.name, combined_writes=combine)
            for extra in (2, 4, 8):
                clocks = sum(
                    (size / 2 + extra) * rate for bus, _, size, rate in traffic if bus != "scaler"
                )
                # 10 clocks per refresh at 162 MHz, ignoring extra time to close open rows.
                row[f"split_sdram_162MHz_overhead{extra}_pct"] = (
                    (clocks + 10 * 8192 / 0.064) / 162e6 * 100
                )
                all_clocks = sum((size / 2 + extra) * rate for _, _, size, rate in all_traffic)
                row[f"all_sdram_162MHz_overhead{extra}_pct"] = (
                    (all_clocks + 10 * 8192 / 0.064) / 162e6 * 100
                )
                if extra == 4:
                    # Keep external traffic constant. These optimistic alternatives
                    # replace 2-byte reads with cache transactions, with no prefetch loss.
                    for batch in (8, 64):
                        saved = case.spu * M * (1 / 2 - 1 / batch) * extra
                        row[f"all_sdram_h4_spu{batch}_pct"] = (
                            (all_clocks - saved + 10 * 8192 / 0.064) / 162e6 * 100
                        )
            for delay, long in ((0, 0), (4, 0), (4, 1), (8, 1)):
                for tag, buses in [
                    ("only_scaler", {"scaler"}),
                    ("r3", {"cpu", "gpu", "scan", "scaler"}),
                ]:
                    clocks = sum(
                        hr[delay, long, write, size // 2] * rate
                        for bus, write, size, rate in traffic
                        if bus in buses
                    )
                    row[f"{tag}_rx{delay}_long{long}_pct"] = clocks / 100e6 * 100
            yield row


def capacity():
    for mhz in [100, 133, 162, 166]:
        yield dict(
            clock_MHz=mhz, peak_MB_s=mhz * 2, eff55=mhz * 1.1, eff70=mhz * 1.4, eff85=mhz * 1.7
        )


def write_csv(name, rows):
    rows = list(rows)
    with (RESULTS / name).open("w") as stream:
        writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow(
                {
                    key: round(value, 4) if isinstance(value, float) else value
                    for key, value in row.items()
                }
            )


if __name__ == "__main__":
    inputs = load_data()
    write_csv("bandwidth.csv", model(*inputs))
    write_csv("bus-service.csv", service(*inputs))
    write_csv("capacity.csv", capacity())
