#!/usr/bin/env python3
"""Generate a nominal 160/147 FIR ROM and independent fixed-point stereo vectors."""

import argparse
from cmath import exp
from math import cos, sin, pi, log10
from pathlib import Path
import struct
import zlib

SCALE, COUNT = 1 << 17, 4800


def phase_coeffs(phase, taps):
    # Blackman window at two ideal low-pass cutoffs.
    cutoff = {64: 20286, 112: 20900}[taps] / 22050
    half = taps // 2

    def weight(x):
        h = sin(cutoff * pi * x) / (pi * x) if x else cutoff
        return h * (0.42 + 0.5 * cos(pi * x / half) + 0.08 * cos(2 * pi * x / half))

    floating = [weight(k + phase / 160 - half) for k in range(taps)]
    total = sum(floating)
    fixed = [round(h * SCALE / total) for h in floating]
    fixed[half] += SCALE - sum(fixed)
    assert sum(fixed) == SCALE and all(-SCALE <= c < SCALE for c in fixed)
    return fixed


def encode(left, right):
    return f"{left&65535:04x}{right&65535:04x}\n"


def stimulus(i):
    if i < 128:
        return (28000 if i == 0 else 0, -18000 if i == 21 else 0)
    if i < 384:
        return (32767 if i < 256 else -32768, 0)
    if i < 1024:
        return ((i * 11491) % 65536 - 32768, (i * 401) % 65536 - 32768)
    return (
        round(20000 * sin(2 * pi * i * 1000 / 44100)),
        round(18000 * sin(2 * pi * i * 11000 / 44100)),
    )


def rounded(x):
    return min(32767, max(-32768, (x + SCALE // 2) // SCALE))


def generate(taps):
    rom = [phase_coeffs(p, taps) for p in range(160)]
    for hz in (1000, 11000, 18000, 19000, 20000, 21000, 22050):
        waves = [exp(-2j * pi * hz * k / 44100) for k in range(taps)]
        db = [
            20 * log10(max(1e-10, abs(sum(n * z for n, z in zip(coeffs, waves))) / SCALE))
            for coeffs in rom
        ]
        print(f"Response,dB,{hz},{min(db):.6f},{max(db):.6f}")
    samples = [stimulus(i) for i in range(COUNT * 147 // 160)]
    output = []
    clips = 0
    for m in range(COUNT):
        n, p = divmod(m * 147, 160)
        total = [
            sum(c * samples[n - k][ch] for k, c in enumerate(rom[p]) if k <= n) for ch in (0, 1)
        ]
        clips += sum(not -32768 <= (v + SCALE // 2) // SCALE <= 32767 for v in total)
        output.append(tuple(rounded(value) for value in total))
    coeffs = "".join(f"{c&0x3ffff:05x}\n" for phase in rom for c in phase)
    Path("audio_coeff.hex").write_text(coeffs)
    Path("audio_in.hex").write_text("".join(encode(*pair) for pair in samples))
    Path("audio_expected.hex").write_text("".join(encode(*pair) for pair in output))
    assert clips > 0
    checksum = zlib.crc32(b"".join(struct.pack("<hh", *pair) for pair in output))
    print(
        f"Reference: {len(samples)} -> {len(output)} pairs, {clips} clipped values, output CRC32 {checksum:08x}"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--taps", type=int, choices=(64, 112), default=112)
    generate(parser.parse_args().taps)
