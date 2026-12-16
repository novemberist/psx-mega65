#!/usr/bin/env python3
"""Reference writer and verifier for the proposed P65CD v1 format.

Accepts a strict CUE subset with raw BINARY files. No third-party dependencies.
Payload is indexed by absolute MSF frames, including a virtualized first pregap.
"""

import argparse
import re
from dataclasses import dataclass
from pathlib import Path
import struct
import zlib

SECTOR = 2352
HEADER = 4096
MAX_LEADOUT = 100 * 60 * 75 - 1
MAGIC = b"P65CD1\r\n"
PREAMBLE = struct.Struct("<8sHHHHIIII")
WORD_ROW = struct.Struct("<IIII")
TOC_BASE = 0x40
EXT_BASE = 0x800
HEADER_CRC = 0x14
TOC_LENGTH = 100 * WORD_ROW.size
MODES = {"AUDIO": 0, "MODE1/2352": 1, "MODE2/2352": 2}
REGIONS = {"auto": 0, "jp": 1, "us": 2, "eu": 3}
CHUNK = 128 * SECTOR


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bcd(value):
    require(0 <= value < 100, "BCD value out of range")
    return (value // 10) * 16 + value % 10


def mmss(frame):
    return bcd(frame // 4500) * 256 + bcd((frame // 75) % 60)


def msf(value):
    require(re.fullmatch(r"[0-9]+:[0-9]{2}:[0-9]{2}", value), "Expected MM:SS:FF")
    minute, second, frame = map(int, value.split(":"))
    require(minute < 100 and second < 60 and frame < 75, "Invalid MSF")
    return (minute * 60 + second) * 75 + frame


@dataclass
class Source:
    path: Path
    mode: int
    index00: int | None = None
    index01: int | None = None
    pregap: int | None = None


@dataclass(frozen=True)
class Track:
    start: int
    index01: int
    end: int  # inclusive
    mode: int


@dataclass(frozen=True)
class Span:
    path: Path
    file_start: int
    count: int
    prepend: int  # frames of silence / zeroes


def parse_cue(cue):
    """Stop on ambiguous layouts rather than changing the sector timeline."""
    base = cue.resolve().parent
    records = []
    current_path = None
    seen = set()
    for line_no, text in enumerate(cue.read_text(encoding="utf-8-sig").splitlines(), 1):
        text = text.strip()
        if not text or text.split()[0].upper() in {"REM", "TITLE", "PERFORMER", "CATALOG", "ISRC"}:
            continue
        error = f"Unsupported or malformed CUE at line {line_no}: {text}"
        match = re.fullmatch(r'FILE\s+(?:"([^"]+)"|(\S+))\s+BINARY', text, re.I)
        if match:
            require(current_path is None or (records and records[-1].path == current_path), error)
            name = (match[1] or match[2]).replace("\\", "/")
            require(not Path(name).is_absolute(), "Use a relative BINARY path")
            current_path = (base / name).resolve()
            require(current_path.is_relative_to(base) and current_path.is_file(), error)
            require(current_path not in seen, "Only one FILE command per binary")
            seen.add(current_path)
            continue
        parts = text.upper().split()
        if parts[0] == "TRACK":
            require(current_path is not None and len(parts) == 3 and parts[2] in MODES, error)
            require(
                parts[1].isdigit() and int(parts[1]) == len(records) + 1 and len(records) < 99,
                error,
            )
            records.append(Source(current_path, MODES[parts[2]]))
            continue
        require(records and current_path == records[-1].path, error)
        rec = records[-1]
        if parts[0] == "PREGAP":
            require(
                len(parts) == 2
                and rec.index00 is None
                and rec.pregap is None
                and rec.index01 is None,
                error,
            )
            rec.pregap = msf(parts[1])
        elif parts[0] == "INDEX":
            require(len(parts) == 3 and rec.index01 is None, error)
            if parts[1] == "00":
                require(rec.pregap is None and rec.index00 is None, error)
                rec.index00 = msf(parts[2])
            elif parts[1] == "01":
                rec.index01 = msf(parts[2])
            else:
                raise ValueError(error)
        else:
            raise ValueError(error)
    require(records and records[-1].path == current_path, "Missing TRACK")
    require(all(r.index01 is not None for r in records), "Missing INDEX 01")
    require(records[0].mode != 0, "The reference writer expects a PSX data track first")
    require(
        records[0].index01 == 0 and records[0].index00 is None and records[0].pregap in (None, 150),
        "First track must start at file frame 0, implicit or explicit 150-frame pregap",
    )
    tracks = []
    spans = []
    cursor = 0
    for i, rec in enumerate(records):
        start = rec.index00 if rec.index00 is not None else rec.index01
        if not i or records[i - 1].path != rec.path:
            require(start == 0, "Unreferenced frames at start of file")
        length, remainder = divmod(rec.path.stat().st_size, SECTOR)
        require(not remainder, f"{rec.path.name}: expected a multiple of 2352 bytes")
        stop = length
        if i + 1 < len(records) and records[i + 1].path == rec.path:
            following = records[i + 1]
            stop = following.index00 if following.index00 is not None else following.index01
        require(0 <= start <= rec.index01 < stop <= length, f"Bad track bounds on track {i+1}")
        prepend = 150 if i == 0 else (rec.pregap or 0)
        end = cursor + prepend + stop - start
        require(end <= MAX_LEADOUT, "Lead-out exceeds BCD address range")
        tracks.append(Track(cursor, cursor + prepend + rec.index01 - start, end - 1, rec.mode))
        spans.append(Span(rec.path, start, stop - start, prepend))
        cursor = end
    return tracks, spans


def make_header(tracks, region, payload_crc):
    """Generate an exact 1600-byte disk_t block and a lossless INDEX 01 extension."""
    require(1 <= len(tracks) <= 99 and 0 <= region <= 3, "Bad track count or region")
    require(tracks[0].index01 == 150 and tracks[0].mode in (1, 2), "Invalid first data track")
    leadout = tracks[-1].end + 1
    require(150 < leadout <= MAX_LEADOUT, "Invalid lead-out")
    data = bytearray(HEADER)
    flags = int(any(track.index01 - track.start != 150 for track in tracks))
    PREAMBLE.pack_into(
        data, 0, MAGIC, 1, HEADER, SECTOR, len(tracks), leadout, 0, payload_crc, flags
    )
    WORD_ROW.pack_into(
        data, TOC_BASE, len(tracks) | (bcd(len(tracks)) << 8), leadout, mmss(leadout), region << 16
    )
    cursor = 0
    for i, track in enumerate(tracks):
        require(
            track.mode in (0, 1, 2) and cursor == track.start <= track.index01 <= track.end,
            f"Invalid or non-contiguous track {i+1}",
        )
        WORD_ROW.pack_into(
            data,
            TOC_BASE + (i + 1) * 16,
            track.start,
            track.end,
            mmss(track.index01) | (int(track.mode == 0) << 16),
            0,
        )
        WORD_ROW.pack_into(data, EXT_BASE + i * 16, track.index01, track.mode, 0, 0)
        cursor = track.end + 1
    struct.pack_into("<I", data, HEADER_CRC, zlib.crc32(data))
    return bytes(data)


def decode_header(raw):
    require(len(raw) == HEADER, "Truncated header")
    magic, version, header_size, sector_size, count, leadout, crc, payload_crc, flags = (
        PREAMBLE.unpack_from(raw)
    )
    require(
        (magic, version, header_size, sector_size) == (MAGIC, 1, HEADER, SECTOR),
        "Unknown P65 format",
    )
    require(1 <= count <= 99 and 150 < leadout <= MAX_LEADOUT, "Header bounds")
    data = bytearray(raw)
    struct.pack_into("<I", data, HEADER_CRC, 0)
    require(zlib.crc32(data) == crc, "Bad header CRC")
    region = WORD_ROW.unpack_from(raw, TOC_BASE)[3] >> 16
    tracks = []
    for i in range(count):
        start, end, _, _ = WORD_ROW.unpack_from(raw, TOC_BASE + 16 * (i + 1))
        index01, mode, _, _ = WORD_ROW.unpack_from(raw, EXT_BASE + 16 * i)
        tracks.append(Track(start, index01, end, mode))
    require(
        make_header(tracks, region, payload_crc) == raw,
        "Inconsistent TOC, flags or reserved fields",
    )
    return tracks, region, payload_crc, flags


def payload(spans):
    for span in spans:
        n = span.prepend * SECTOR
        while n:
            block = bytes(min(n, CHUNK))
            yield block
            n -= len(block)
        with span.path.open("rb") as source:
            source.seek(span.file_start * SECTOR)
            n = span.count * SECTOR
            while n:
                block = source.read(min(n, CHUNK))
                require(block, "Unexpected end of raw input")
                yield block
                n -= len(block)


def pack(cue, output, region=0):
    tracks, spans = parse_cue(cue)
    # Exclusive creation protects existing files and works on FAT volumes.
    # The all-zero placeholder cannot pass verification if conversion stops.
    target = output.open("xb")
    try:
        with target as stream:
            stream.write(bytes(HEADER))
            crc = 0
            for block in payload(spans):
                crc = zlib.crc32(block, crc)
                stream.write(block)
            require(
                stream.tell() == HEADER + (tracks[-1].end + 1) * SECTOR, "Unexpected image length"
            )
            stream.seek(0)
            stream.write(make_header(tracks, region, crc))
        verify(output)
    except BaseException:
        output.unlink(missing_ok=True)
        raise
    return tracks


def verify(image):
    with image.open("rb") as stream:
        header = stream.read(HEADER)
        tracks, region, payload_crc, flags = decode_header(header)
        require(
            image.stat().st_size == HEADER + (tracks[-1].end + 1) * SECTOR,
            "Unexpected image length",
        )
        crc = 0
        start = 0
        while block := stream.read(CHUNK):
            if start < 150 * SECTOR:
                require(not any(block[: 150 * SECTOR - start]), "Bad first pregap")
            crc = zlib.crc32(block, crc)
            start += len(block)
        require(crc == payload_crc, "Bad payload CRC")
    return tracks, region, flags


def sector_window(frame, leadout):
    """Return file-relative SD block, byte offset and count, before FAT extent mapping."""
    require(0 <= frame < leadout <= MAX_LEADOUT, "Frame outside image")
    block, offset = divmod(HEADER + frame * SECTOR, 512)
    return block, offset, (offset + SECTOR + 511) // 512


def check_boot_layout(image, tracks):
    """Check selected layout markers for M6, after verify() has checked both CRCs."""
    require(len(tracks) == 1 and tracks[0].mode == 2, "M6 expects one MODE2/2352 data track")
    require(tracks[0].end >= 166, "Missing ISO volume descriptor at frame 166")
    with image.open("rb") as stream:
        for frame in (150, 166):
            stream.seek(HEADER + frame * SECTOR)
            raw = stream.read(SECTOR)
            sync = b"\x00" + b"\xff" * 10 + b"\x00"
            prefix = sync + bytes((0, 2, bcd(frame - 150), 2))
            require(raw.startswith(prefix), f"Invalid sync, MSF or mode at frame {frame}")
            require(raw[16:20] == raw[20:24], f"Mismatched subheader at frame {frame}")
            if frame == 166:
                require(not raw[18] & 0x20, "Volume descriptor must use Mode 2 Form 1")
                require(raw[24:31] == b"\x01CD001\x01", "Invalid ISO primary volume marker")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    writer = commands.add_parser("pack", help="Convert a raw BINARY CUE sheet")
    writer.add_argument("cue", type=Path)
    writer.add_argument("output", type=Path)
    writer.add_argument("--region", choices=REGIONS, default="auto")
    checker = commands.add_parser("check", help="Check all CRCs and the TOC")
    checker.add_argument("image", type=Path)
    checker.add_argument("--boot-layout", action="store_true", help="Also test M6 layout markers")
    args = parser.parse_args()
    try:
        if args.action == "pack":
            tracks = pack(args.cue, args.output, REGIONS[args.region])
            flags = int(any(t.index01 - t.start != 150 for t in tracks))
        else:
            tracks, _, flags = verify(args.image)
            if args.boot_layout:
                check_boot_layout(args.image, tracks)
                print("M6 layout markers found. Bootability has not been tested.")
        print(f"{len(tracks)} track(s), lead-out {tracks[-1].end+1}, flags {flags}")
        if flags:
            print("Requires variable-gap RTL support. Reject on the unmodified cd_top.")
        if any(t.mode == 1 for t in tracks):
            print("Mode 1 is not supported by the current cd_top 2048-byte read path.")
        for i, t in enumerate(tracks, 1):
            print(f"{i:02} type={t.mode} start={t.start} index01={t.index01} end={t.end}")
    except (ValueError, OSError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
