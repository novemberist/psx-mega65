#!/usr/bin/env python3
"""Generate polyphase 160/147 Blackman FIR coefficients and verification vectors for D1."""
from __future__ import annotations

import argparse
from cmath import exp
from math import cos, log10, pi, sin
from pathlib import Path
import struct
import zlib

SCALE = 1 << 17
DEFAULT_COUNT = 4800


def phase_coeffs(phase: int, taps: int) -> list[int]:
    cutoff = {64: 20286, 112: 20900}[taps] / 22050
    half = taps // 2

    def weight(x: float) -> float:
        h = sin(cutoff * pi * x) / (pi * x) if x else cutoff
        return h * (0.42 + 0.5 * cos(pi * x / half) + 0.08 * cos(2 * pi * x / half))

    floating = [weight(k + phase / 160 - half) for k in range(taps)]
    total = sum(floating)
    fixed = [round(h * SCALE / total) for h in floating]
    fixed[half] += SCALE - sum(fixed)
    assert sum(fixed) == SCALE and all(-SCALE <= c < SCALE for c in fixed)
    return fixed


def stimulus(i: int) -> tuple[int, int]:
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


def rounded(x: int) -> int:
    return min(32767, max(-32768, (x + SCALE // 2) // SCALE))


def encode_pair(left: int, right: int) -> str:
    return f"{left & 0xFFFF:04x}{right & 0xFFFF:04x}\n"


def generate(taps: int, coeff_out: Path, vectors_dir: Path | None, count: int) -> int:
    rom = [phase_coeffs(p, taps) for p in range(160)]
    coeff_out.parent.mkdir(parents=True, exist_ok=True)
    coeff_lines = "".join(f"{c & 0x3FFFF:05x}\n" for phase in rom for c in phase)
    coeff_out.write_text(coeff_lines)

    samples = [stimulus(i) for i in range(count * 147 // 160)]
    output: list[tuple[int, int]] = []
    clips = 0
    for m in range(count):
        n, p = divmod(m * 147, 160)
        total = [
            sum(c * samples[n - k][ch] for k, c in enumerate(rom[p]) if k <= n)
            for ch in (0, 1)
        ]
        clips += sum(not -32768 <= (v + SCALE // 2) // SCALE <= 32767 for v in total)
        output.append((rounded(total[0]), rounded(total[1])))

    checksum = zlib.crc32(b"".join(struct.pack("<hh", *pair) for pair in output))
    if vectors_dir is not None:
        vectors_dir.mkdir(parents=True, exist_ok=True)
        (vectors_dir / "audio_in.hex").write_text("".join(encode_pair(*pair) for pair in samples))
        (vectors_dir / "audio_expected.hex").write_text(
            "".join(encode_pair(*pair) for pair in output)
        )
        summary = []
        for hz in (1000, 11000, 18000, 19000, 20000, 21000, 22050):
            waves = [exp(-2j * pi * hz * k / 44100) for k in range(taps)]
            db = [
                20 * log10(max(1e-10, abs(sum(n * z for n, z in zip(coeffs, waves))) / SCALE))
                for coeffs in rom
            ]
            summary.append(f"Response,dB,{hz},{min(db):.6f},{max(db):.6f}")
        summary.append(
            f"Reference: {len(samples)} -> {len(output)} pairs, {clips} clipped, crc32={checksum:08x}"
        )
        (vectors_dir / "reference.txt").write_text("\n".join(summary) + "\n")
    print(f"Generated {taps}-tap coeffs ({len(rom) * taps} entries) -> {coeff_out}; crc32={checksum:08x}")
    return checksum


def main() -> None:
    root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--taps", type=int, choices=(64, 112), default=112)
    parser.add_argument(
        "--coeff-out",
        type=Path,
        default=root / "phase-d" / "rtl" / "audio_coeff_112.hex",
    )
    parser.add_argument("--vectors-dir", type=Path, default=None)
    parser.add_argument("--count", type=int, default=DEFAULT_COUNT)
    args = parser.parse_args()
    generate(args.taps, args.coeff_out, args.vectors_dir, args.count)


if __name__ == "__main__":
    main()
