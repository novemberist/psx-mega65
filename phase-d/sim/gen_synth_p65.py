#!/usr/bin/env python3
"""Generate an open-source synthetic Mode-2 Form-1 P65CD image + hex vectors for XSim D2."""
from __future__ import annotations

import argparse
from pathlib import Path
import struct
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools import p65  # noqa: E402


def bcd(val: int) -> int:
    return ((val // 10) << 4) | (val % 10)


def make_sector(index: int) -> bytes:
    abs_frame = 150 + index
    minute = abs_frame // 4500
    second = (abs_frame // 75) % 60
    frame = abs_frame % 75
    sync = b"\x00" + b"\xff" * 10 + b"\x00"
    header = bytes((bcd(minute), bcd(second), bcd(frame), 2))
    subheader = b"\x00\x00\x08\x00" * 2
    payload = bytearray(((index * 13 + i * 17 + (i >> 5)) & 0xFF) for i in range(2048))
    if abs_frame == 166:
        payload[:7] = b"\x01CD001\x01"
    edc_ecc = bytes(280)
    return sync + header + subheader + bytes(payload) + edc_ecc


def emit(out_dir: Path, sectors: int = 64) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        tpath = Path(tmp)
        raw_bin = tpath / "synth.bin"
        raw_bin.write_bytes(b"".join(make_sector(i) for i in range(sectors)))
        cue = tpath / "synth.cue"
        cue.write_text('FILE "synth.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n')
        p65_path = out_dir / "synth.p65"
        if p65_path.exists():
            p65_path.unlink()
        tracks = p65.pack(cue, p65_path, p65.REGIONS["eu"])
        p65.check_boot_layout(p65_path, tracks)

    raw = p65_path.read_bytes()
    toc_raw = raw[64 : 64 + 400 * 4]
    (out_dir / "toc.hex").write_text(
        "".join(f"{w:08x}\n" for w, in struct.iter_unpack("<I", toc_raw))
    )

    words_hex: list[str] = []
    payload_hex: list[str] = []
    leadout = 150 + sectors
    for frame in range(150, leadout):
        blk, off, cnt = p65.sector_window(frame, leadout)
        sec = raw[blk * 512 + off : blk * 512 + off + 2352]
        assert len(sec) == 2352
        for w, in struct.iter_unpack("<H", sec):
            words_hex.append(f"{w:04x}\n")
        for b in sec[24 : 24 + 2048]:
            payload_hex.append(f"{b:02x}\n")

    (out_dir / "cd_words.hex").write_text("".join(words_hex))
    (out_dir / "cd_payload.hex").write_text("".join(payload_hex))
    print(f"SYNTH_P65_OK sectors={sectors} frames=150..{leadout - 1} boot_layout=1")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out-dir", type=Path, required=True)
    ap.add_argument("-n", "--sectors", type=int, default=64)
    args = ap.parse_args()
    emit(args.out_dir, args.sectors)
