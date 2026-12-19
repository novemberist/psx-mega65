#!/usr/bin/env python3
"""Prepare local temporary simulation hex assets from testdata/ps1_bios and build/phase-d/baphomet.p65.

NEVER copies copyrighted bytes into git-tracked paths or results/. All output stays under build/phase-d/.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools import p65  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out-dir", type=Path, required=True)
    ap.add_argument(
        "--bios",
        type=Path,
        default=ROOT / "testdata" / "ps1_bios" / "scph5502.bin",
    )
    ap.add_argument(
        "--disc",
        type=Path,
        default=ROOT / "build" / "phase-d" / "baphomet.p65",
    )
    ap.add_argument("--cd-sectors", type=int, default=64)
    args = ap.parse_args()

    if not args.bios.is_file():
        raise FileNotFoundError(f"Missing local BIOS file: {args.bios}")
    if not args.disc.is_file():
        raise FileNotFoundError(f"Missing local P65CD image: {args.disc}")

    bios_bytes = args.bios.read_bytes()
    if len(bios_bytes) != 524288:
        raise ValueError(f"Expected 524288-byte BIOS, got {len(bios_bytes)}")

    args.out_dir.mkdir(parents=True, exist_ok=True)
    (args.out_dir / "bios_512k.hex").write_text(
        "".join(f"{w:08x}\n" for w, in struct.iter_unpack("<I", bios_bytes))
    )

    tracks, region, flags = p65.verify(args.disc)
    leadout = tracks[-1].end + 1
    with args.disc.open("rb") as f:
        header = f.read(p65.HEADER)
        toc_raw = header[p65.TOC_BASE : p65.TOC_BASE + 400 * 4]
        (args.out_dir / "toc.hex").write_text(
            "".join(f"{w:08x}\n" for w, in struct.iter_unpack("<I", toc_raw))
        )
        words_hex: list[str] = []
        end_frame = min(leadout, 150 + args.cd_sectors)
        for frame in range(150, end_frame):
            blk, off, cnt = p65.sector_window(frame, leadout)
            f.seek(blk * 512)
            raw = f.read(cnt * 512)
            sec = raw[off : off + p65.SECTOR]
            for hw, in struct.iter_unpack("<H", sec):
                words_hex.append(f"{hw:04x}\n")
        (args.out_dir / "cd_words.hex").write_text("".join(words_hex))

    print(
        f"REAL_BIOS_PREP_OK bios_bytes={len(bios_bytes)} disc_region={region} disc_flags={flags} cd_sectors={end_frame - 150}"
    )


if __name__ == "__main__":
    main()
