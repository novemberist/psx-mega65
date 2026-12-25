#!/usr/bin/env python3
"""Generate synthetic FAT32 SD card images for Phase E B1 QNICE firmware XSim verification."""
from __future__ import annotations

import argparse
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[2]
SECTOR_SIZE = 512
TOTAL_SECTORS = 2048  # 1 MiB image
PART_START = 16
RSVD_SECS = 16
NUM_FATS = 2
FAT_SECS = 16
INDEX01_T1 = 0x00012345  # distinct test value, both 16-bit halves nonzero
CLUSTER_START = PART_START + RSVD_SECS + NUM_FATS * FAT_SECS  # LBA 64


def pad_83(name: str, ext: str = "") -> bytes:
    n = name.upper().encode("ascii")[:8].ljust(8, b" ")
    e = ext.upper().encode("ascii")[:3].ljust(3, b" ")
    return n + e


def make_dirent(name83: bytes, attrib: int, cluster: int, size: int) -> bytes:
    ent = bytearray(32)
    ent[0:11] = name83
    ent[11] = attrib
    struct.pack_into("<HH", ent, 20, (cluster >> 16) & 0xFFFF, 0)
    struct.pack_into("<HH", ent, 26, cluster & 0xFFFF, 0)
    struct.pack_into("<I", ent, 28, size)
    return bytes(ent)


def build_bios_bytes() -> bytes:
    with tempfile.TemporaryDirectory() as td:
        out_hex = Path(td) / "bios.hex"
        subprocess.run(
            [sys.executable, str(ROOT / "phase-d" / "sim" / "gen_d_bios.py"), "-o", str(out_hex)],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        words = [int(line.strip(), 16) for line in out_hex.read_text().splitlines() if line.strip()]
        assert len(words) == 1024
        return b"".join(struct.pack("<I", w) for w in words)


def build_boot_p65_bytes() -> tuple[bytes, int, int]:
    with tempfile.TemporaryDirectory() as td:
        subprocess.run(
            [sys.executable, str(ROOT / "phase-d" / "sim" / "gen_synth_p65.py"), "-o", td, "-n", "64"],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        p65_files = list(Path(td).glob("*.p65"))
        assert len(p65_files) == 1, f"Expected 1 .p65 in {td}, got {p65_files}"
        raw = bytearray(p65_files[0].read_bytes())
        struct.pack_into("<I", raw, 0x800, INDEX01_T1)  # EXT table, track 1: absolute INDEX 01 frame
        raw = bytes(raw)
        sec180_off = 4096 + 180 * 2352
        sec180 = raw[sec180_off : sec180_off + 2352]
        w0 = struct.unpack_from("<H", sec180, 0)[0]
        crc = zlib.crc32(sec180) & 0xFFFFFFFF
        return raw, w0, crc


def build_mc_bytes(pattern: str = "e3") -> tuple[bytes, int, int]:
    # 128 KiB = 16,384 QWORDs deterministic pattern
    if pattern == "e4":
        buf = bytearray(
            ((37 * idx + (idx // 83) + (idx // 257) + 19) & 0xFF)
            for idx in range(131072)
        )
        init_crc = zlib.crc32(buf) & 0xFFFFFFFF
        mod = bytearray(buf)
        for i in range(128):
            mod[i] = i ^ 0xA5
        mod_crc = zlib.crc32(mod) & 0xFFFFFFFF
        return bytes(buf), init_crc, mod_crc

    buf = bytearray()
    for q in range(16384):
        lo = ((q * 0x1021) ^ 0xA55A0000 | (q & 0xFFFF)) & 0xFFFFFFFF
        hi = ((~q) & 0xFFFF) | (((q * 3) & 0xFFFF) << 16)
        buf.extend(struct.pack("<II", lo, hi))
    init_crc = zlib.crc32(buf) & 0xFFFFFFFF
    mod = bytearray(buf)
    struct.pack_into("<Q", mod, 4 * 8, 0xCAFEBABE_12345678)
    mod_crc = zlib.crc32(mod) & 0xFFFFFFFF
    return bytes(buf), init_crc, mod_crc


def build_fat32_image(no_bios: bool = False, mc_pattern: str = "e3") -> tuple[bytes, dict]:
    disk = bytearray(TOTAL_SECTORS * SECTOR_SIZE)
    fat = [0] * (FAT_SECS * SECTOR_SIZE // 4)
    fat[0] = 0x0FFFFFF8
    fat[1] = 0xFFFFFFFF

    next_cluster = 2

    def alloc_chain(n_clusters: int) -> int:
        nonlocal next_cluster
        start = next_cluster
        for i in range(n_clusters):
            cur = next_cluster
            next_cluster += 1
            fat[cur] = cur + 1 if i + 1 < n_clusters else 0x0FFFFFFF
        return start

    def write_cluster_data(start_clus: int, data: bytes) -> None:
        n_clus = (len(data) + SECTOR_SIZE - 1) // SECTOR_SIZE
        for i in range(n_clus):
            lba = CLUSTER_START + ((start_clus + i) - 2)
            chunk = data[i * SECTOR_SIZE : (i + 1) * SECTOR_SIZE]
            disk[lba * SECTOR_SIZE : lba * SECTOR_SIZE + len(chunk)] = chunk

    root_clus = alloc_chain(1)   # 2
    psx_clus = alloc_chain(1)    # 3
    saves_clus = alloc_chain(1)  # 4

    bios_bytes = build_bios_bytes()
    bios_crc = zlib.crc32(bios_bytes) & 0xFFFFFFFF
    bios_w0 = struct.unpack_from("<Q", bios_bytes, 0)[0]
    bios_wlast = struct.unpack_from("<Q", bios_bytes, len(bios_bytes) - 8)[0]
    p65_bytes, lba180_w0, lba180_crc = build_boot_p65_bytes()
    mc_bytes, mc_init_crc, mc_mod_crc = build_mc_bytes(mc_pattern)

    if not no_bios:
        bios_clus = alloc_chain((len(bios_bytes) + SECTOR_SIZE - 1) // SECTOR_SIZE)
        write_cluster_data(bios_clus, bios_bytes)
    else:
        bios_clus = 0

    p65_clus = alloc_chain((len(p65_bytes) + SECTOR_SIZE - 1) // SECTOR_SIZE)
    write_cluster_data(p65_clus, p65_bytes)

    mc_clus = alloc_chain((len(mc_bytes) + SECTOR_SIZE - 1) // SECTOR_SIZE)
    write_cluster_data(mc_clus, mc_bytes)

    # Directories
    root_dir = make_dirent(pad_83("PSX"), 0x10, psx_clus, 0)
    write_cluster_data(root_clus, root_dir)

    psx_dir = bytearray()
    psx_dir.extend(make_dirent(pad_83("."), 0x10, psx_clus, 0))
    psx_dir.extend(make_dirent(pad_83(".."), 0x10, 0, 0))
    psx_dir.extend(make_dirent(pad_83("SAVES"), 0x10, saves_clus, 0))
    if not no_bios:
        psx_dir.extend(make_dirent(pad_83("BIOS", "BIN"), 0x20, bios_clus, len(bios_bytes)))
    psx_dir.extend(make_dirent(pad_83("BOOT", "P65"), 0x20, p65_clus, len(p65_bytes)))
    write_cluster_data(psx_clus, bytes(psx_dir))

    saves_dir = bytearray()
    saves_dir.extend(make_dirent(pad_83("."), 0x10, saves_clus, 0))
    saves_dir.extend(make_dirent(pad_83(".."), 0x10, psx_clus, 0))
    saves_dir.extend(make_dirent(pad_83("CARD1", "MCD"), 0x20, mc_clus, len(mc_bytes)))
    write_cluster_data(saves_clus, bytes(saves_dir))

    assert next_cluster <= TOTAL_SECTORS - CLUSTER_START + 2

    # MBR at LBA 0
    struct.pack_into("<BBBBBBBBII", disk, 0x1BE, 0x00, 0, 0, 0, 0x0C, 0, 0, 0, PART_START, TOTAL_SECTORS - PART_START)
    struct.pack_into("<H", disk, 0x1FE, 0xAA55)

    # FAT32 BPB at PART_START (LBA 16)
    bpb = PART_START * SECTOR_SIZE
    disk[bpb : bpb + 3] = b"\xEB\x58\x90"
    disk[bpb + 3 : bpb + 11] = b"PSXM65  "
    struct.pack_into("<HBHBHHBHHHII", disk, bpb + 0x0B, SECTOR_SIZE, 1, RSVD_SECS, NUM_FATS, 0, 0, 0xF8, 0, 32, 4, PART_START, TOTAL_SECTORS - PART_START)
    struct.pack_into("<IHHIHH", disk, bpb + 0x24, FAT_SECS, 0, 0, root_clus, 1, 6)
    struct.pack_into("<H", disk, bpb + 0x1FE, 0xAA55)

    # FAT1 & FAT2
    fat_bytes = b"".join(struct.pack("<I", v & 0xFFFFFFFF) for v in fat)
    for copy_idx in range(NUM_FATS):
        off = (PART_START + RSVD_SECS + copy_idx * FAT_SECS) * SECTOR_SIZE
        disk[off : off + len(fat_bytes)] = fat_bytes

    info = {
        "total_sectors": TOTAL_SECTORS,
        "index01_t1": f"{INDEX01_T1:08x}",
        "lba180_sd_lba": CLUSTER_START + (p65_clus - 2) + (4096 + 180 * 2352) // SECTOR_SIZE,
        "mc_start_lba": CLUSTER_START + (mc_clus - 2),
        "mc_sectors": len(mc_bytes) // SECTOR_SIZE,
        "bios_crc": f"{bios_crc:08x}",
        "bios_w0": f"{bios_w0:016x}",
        "bios_wlast": f"{bios_wlast:016x}",
        "lba180_w0": f"{lba180_w0:04x}",
        "lba180_crc": f"{lba180_crc:08x}",
        "mc_init_crc": f"{mc_init_crc:08x}",
        "mc_mod_crc": f"{mc_mod_crc:08x}",
    }
    return bytes(disk), info


def write_hex(disk: bytes, hex_path: Path) -> None:
    lines = []
    for sec in range(len(disk) // SECTOR_SIZE):
        chunk = disk[sec * SECTOR_SIZE : (sec + 1) * SECTOR_SIZE]
        lines.append(chunk.hex())
    hex_path.write_text("\n".join(lines) + "\n")


def self_test() -> None:
    img_pos, info = build_fat32_image(no_bios=False)
    img_neg, _ = build_fat32_image(no_bios=True)
    assert len(img_pos) == TOTAL_SECTORS * SECTOR_SIZE
    assert len(img_neg) == TOTAL_SECTORS * SECTOR_SIZE
    assert img_pos[0x1FE:0x200] == b"\x55\xAA"
    bpb = PART_START * SECTOR_SIZE
    assert img_pos[bpb + 0x1FE : bpb + 0x200] == b"\x55\xAA"
    assert b"BIOS    BIN" in img_pos[65 * 512 : 66 * 512]
    assert b"BIOS    BIN" not in img_neg[65 * 512 : 66 * 512]
    print(f"SELFTEST_E3_SD_OK sectors={info['total_sectors']} mc_lba={info['mc_start_lba']} bios_crc={info['bios_crc']}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out-hex", type=Path)
    ap.add_argument("--no-bios", action="store_true")
    ap.add_argument("--mc-pattern", choices=("e3", "e4"), default="e3")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        self_test()
        return 0
    if not args.out_hex:
        ap.error("--out-hex is required unless --self-test is given")
    img, info = build_fat32_image(no_bios=args.no_bios, mc_pattern=args.mc_pattern)
    write_hex(img, args.out_hex)
    print(",".join(f"{k}={v}" for k, v in info.items()))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
