#!/usr/bin/env python3
"""Reference writer, inspector, and SD helper for P65CD v1 images (PSX-MEGA65).

Accepts a strict CUE subset with raw BINARY files. No third-party dependencies.
Payload is indexed by absolute MSF frames, including a virtualized first pregap.
"""

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import re
import signal
import struct
import sys
import tempfile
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
MODE_NAMES = {0: "AUDIO", 1: "MODE1/2352", 2: "MODE2/2352"}
REGIONS = {"auto": 0, "jp": 1, "us": 2, "eu": 3}
REGION_NAMES = {v: k for k, v in REGIONS.items()}
CHUNK = 128 * SECTOR
MEMCARD_BYTES = 128 * 1024
KEYCFG_BYTES = 32
PSXCFG_BYTES = 59

# LibCrypt magic sector pairs checked against (lastReadSector + 2) in cd_top.vhd, bits 15..0.
LIBCRYPT_PAIRS = (
    (14105, 14110),
    (14231, 14236),
    (14485, 14490),
    (14579, 14584),
    (14649, 14654),
    (14899, 14904),
    (15056, 15061),
    (15130, 15135),
    (15242, 15247),
    (15312, 15317),
    (15378, 15383),
    (15628, 15633),
    (15919, 15924),
    (16031, 16036),
    (16101, 16106),
    (16167, 16172),
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bcd(value):
    require(0 <= value < 100, "BCD value out of range")
    return (value // 10) * 16 + value % 10


def from_bcd(byte_val):
    hi, lo = byte_val >> 4, byte_val & 0x0F
    require(hi <= 9 and lo <= 9, f"Invalid BCD byte: 0x{byte_val:02x}")
    return hi * 10 + lo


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


def parse_sbi(sbi_path):
    """Parse a PS1 LibCrypt .sbi file into a 16-bit cd_top.vhd libcryptKey mask."""
    raw = sbi_path.read_bytes()
    require(len(raw) >= 4 and raw[:4] == b"SBI\x00", f"{sbi_path.name}: missing SBI header")
    frames = set()
    pos = 4
    while pos < len(raw):
        require(pos + 4 <= len(raw), f"{sbi_path.name}: truncated SBI record")
        mm = from_bcd(raw[pos])
        ss = from_bcd(raw[pos + 1])
        ff = from_bcd(raw[pos + 2])
        require(ss < 60 and ff < 75, f"{sbi_path.name}: invalid MSF in SBI record")
        rec_type = raw[pos + 3]
        pos += 4
        if rec_type == 1:
            payload_len = 10
        elif rec_type in (2, 3):
            payload_len = 3
        else:
            raise ValueError(f"{sbi_path.name}: unsupported SBI record type {rec_type}")
        require(pos + payload_len <= len(raw), f"{sbi_path.name}: truncated SBI payload")
        pos += payload_len
        frames.add((mm * 60 + ss) * 75 + ff)

    key = 0
    for idx, (sec_a, sec_b) in enumerate(LIBCRYPT_PAIRS):
        if sec_a in frames or sec_b in frames:
            key |= 1 << (15 - idx)
    return key


def _read_cue_text(cue):
    raw = cue.read_bytes()
    try:
        return raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


def parse_cue(cue):
    """Stop on ambiguous layouts rather than changing the sector timeline."""
    base = cue.resolve().parent
    records = []
    current_path = None
    seen = set()
    for line_no, text in enumerate(re.split(r"\r\n|\r|\n", _read_cue_text(cue)), 1):
        text = text.strip()
        if not text or text.split()[0].upper() in {
            "REM",
            "TITLE",
            "PERFORMER",
            "CATALOG",
            "ISRC",
            "FLAGS",
            "SONGWRITER",
        }:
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


def _read_frame_from_spans(spans, frame):
    cursor = 0
    for span in spans:
        span_end = cursor + span.prepend + span.count
        if frame < span_end:
            if frame < cursor + span.prepend:
                return bytes(SECTOR)
            offset = frame - (cursor + span.prepend)
            with span.path.open("rb") as source:
                source.seek((span.file_start + offset) * SECTOR)
                return source.read(SECTOR)
        cursor = span_end
    return b""


def _extract_iso_user_data(raw, track_mode):
    if len(raw) != SECTOR:
        return b""
    offset = 24 if track_mode == 2 else 16
    return raw[offset : offset + 2048]


def _region_from_system_cnf(text):
    match = re.search(r"BOOT\s*=\s*cdrom[0-9]*\s*:\s*([^\r\n;]+)", text, re.I)
    if not match:
        return 0
    serial = match.group(1).strip().replace("\\", "/").split("/")[-1].upper()
    if serial.startswith(("SCES", "SLES", "SCED", "SLED")):
        return REGIONS["eu"]
    if serial.startswith(("SCUS", "SLUS")):
        return REGIONS["us"]
    if serial.startswith(("SCPS", "SLPS", "SLPM", "PAPX", "PCPX")):
        return REGIONS["jp"]
    return 0


def detect_region_from_spans(spans, track1_mode):
    """Best-effort region detection via Track 1 ISO-9660 SYSTEM.CNF. Returns 0 if unknown."""
    if track1_mode not in (1, 2):
        return 0
    pvd = _extract_iso_user_data(_read_frame_from_spans(spans, 166), track1_mode)
    if len(pvd) != 2048 or pvd[:7] != b"\x01CD001\x01":
        return 0
    root_lba = int.from_bytes(pvd[158:162], "little")
    root_len = min(int.from_bytes(pvd[166:170], "little"), 64 * 2048)
    sys_lba = None
    sys_len = 0
    n_dir_secs = max(1, (root_len + 2047) // 2048)
    for sec in range(n_dir_secs):
        blk = _extract_iso_user_data(_read_frame_from_spans(spans, 150 + root_lba + sec), track1_mode)
        if len(blk) != 2048:
            break
        pos = 0
        while pos < 2048:
            rec_len = blk[pos]
            if rec_len == 0:
                break
            if pos + rec_len > 2048 or rec_len < 34:
                break
            name_len = blk[pos + 32]
            if pos + 33 + name_len <= pos + rec_len:
                name = blk[pos + 33 : pos + 33 + name_len].decode("ascii", errors="ignore")
                if name.split(";")[0].upper() == "SYSTEM.CNF":
                    sys_lba = int.from_bytes(blk[pos + 2 : pos + 6], "little")
                    sys_len = min(int.from_bytes(blk[pos + 10 : pos + 14], "little"), 16 * 2048)
                    break
            pos += rec_len
        if sys_lba is not None:
            break
    if sys_lba is None or sys_len == 0:
        return 0
    chunks = []
    remaining = sys_len
    sec = 0
    while remaining > 0:
        blk = _extract_iso_user_data(_read_frame_from_spans(spans, 150 + sys_lba + sec), track1_mode)
        if not blk:
            break
        take = min(remaining, len(blk))
        chunks.append(blk[:take])
        remaining -= take
        sec += 1
    return _region_from_system_cnf(b"".join(chunks).decode("ascii", errors="ignore"))


def make_header(tracks, region, payload_crc, libcrypt_key=0):
    """Generate an exact 1600-byte disk_t block and a lossless INDEX 01 extension."""
    require(1 <= len(tracks) <= 99 and 0 <= region <= 3, "Bad track count or region")
    require(0 <= libcrypt_key <= 0xFFFF, "LibCrypt key out of 16-bit range")
    require(tracks[0].index01 == 150 and tracks[0].mode in (1, 2), "Invalid first data track")
    leadout = tracks[-1].end + 1
    require(150 < leadout <= MAX_LEADOUT, "Invalid lead-out")
    data = bytearray(HEADER)
    flags = int(any(track.index01 - track.start != 150 for track in tracks))
    PREAMBLE.pack_into(
        data, 0, MAGIC, 1, HEADER, SECTOR, len(tracks), leadout, 0, payload_crc, flags
    )
    WORD_ROW.pack_into(
        data,
        TOC_BASE,
        len(tracks) | (bcd(len(tracks)) << 8),
        leadout,
        mmss(leadout),
        (region << 16) | libcrypt_key,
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


def decode_header_ext(raw):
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
    word3 = WORD_ROW.unpack_from(raw, TOC_BASE)[3]
    require((word3 >> 18) == 0, "Header region/reserved bits out of range")
    region = (word3 >> 16) & 0x3
    libcrypt_key = word3 & 0xFFFF
    tracks = []
    for i in range(count):
        start, end, _, _ = WORD_ROW.unpack_from(raw, TOC_BASE + 16 * (i + 1))
        index01, mode, _, _ = WORD_ROW.unpack_from(raw, EXT_BASE + 16 * i)
        tracks.append(Track(start, index01, end, mode))
    require(
        make_header(tracks, region, payload_crc, libcrypt_key) == raw,
        "Inconsistent TOC, flags or reserved fields",
    )
    return tracks, region, libcrypt_key, payload_crc, flags


def decode_header(raw):
    tracks, region, _, payload_crc, flags = decode_header_ext(raw)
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


def _progress_update(label, done, total, enabled):
    if not enabled or total <= 0:
        return
    pct = min(100, (done * 100) // total)
    sys.stderr.write(f"\r{label}: {pct:3d}% ({done // (1024 * 1024)}/{total // (1024 * 1024)} MiB)")
    sys.stderr.flush()


def pack(
    cue,
    output,
    region=0,
    *,
    libcrypt_key=0,
    force=False,
    auto_detect_region=False,
    strict=False,
    show_progress=False,
    protected_paths=(),
):
    tracks, spans = parse_cue(cue)
    protected = {cue.resolve(), *(s.path.resolve() for s in spans), *(Path(p).resolve() for p in protected_paths)}
    if output.resolve() in protected:
        raise ValueError(f"Refusing to overwrite input file: {output}")
    if region == 0 and auto_detect_region:
        region = detect_region_from_spans(spans, tracks[0].mode)
    if strict:
        flags = int(any(t.index01 - t.start != 150 for t in tracks))
        require(flags == 0, "Strict mode rejected non-150-frame track pregap")
        require(not any(t.mode == 1 for t in tracks), "Strict mode rejected Mode 1 track")
        require(tracks[0].mode == 2 and tracks[0].end >= 166, "Strict mode requires Mode 2 track with frame 166")
        pvd = _extract_iso_user_data(_read_frame_from_spans(spans, 166), tracks[0].mode)
        require(pvd[:7] == b"\x01CD001\x01", "Strict mode requires valid ISO-9660 primary volume marker at frame 166")

    total_bytes = (tracks[-1].end + 1) * SECTOR
    if force:
        fd, tmp_name = tempfile.mkstemp(dir=output.parent, prefix=".p65tmp.", suffix=".tmp")
        tmp_target = Path(tmp_name)
        # mkstemp creates 0600; keep the mode of a replaced file, else follow the umask like open() does
        if output.exists():
            mode = output.stat().st_mode & 0o777
        else:
            umask = os.umask(0)
            os.umask(umask)
            mode = 0o666 & ~umask
        try:
            os.chmod(tmp_target, mode)
        except OSError:
            pass  # e.g. FAT-formatted SD cards
        target = os.fdopen(fd, "wb")
    else:
        tmp_target = output
        target = tmp_target.open("xb")
    try:
        with target as stream:
            stream.write(bytes(HEADER))
            crc = 0
            written = 0
            for block in payload(spans):
                crc = zlib.crc32(block, crc)
                stream.write(block)
                written += len(block)
                _progress_update("Packing", written, total_bytes, show_progress)
            require(stream.tell() == HEADER + total_bytes, "Unexpected image length")
            stream.seek(0)
            stream.write(make_header(tracks, region, crc, libcrypt_key=libcrypt_key))
        if show_progress:
            sys.stderr.write("\n")
        verify(tmp_target, show_progress=show_progress)
        if force:
            tmp_target.replace(output)
    except BaseException:
        tmp_target.unlink(missing_ok=True)
        raise
    return tracks


def verify(image, *, show_progress=False):
    with image.open("rb") as stream:
        header = stream.read(HEADER)
        tracks, region, _, payload_crc, flags = decode_header_ext(header)
        total_bytes = (tracks[-1].end + 1) * SECTOR
        require(
            image.stat().st_size == HEADER + total_bytes,
            "Unexpected image length",
        )
        crc = 0
        start = 0
        while block := stream.read(CHUNK):
            if start < 150 * SECTOR:
                require(not any(block[: 150 * SECTOR - start]), "Bad first pregap")
            crc = zlib.crc32(block, crc)
            start += len(block)
            _progress_update("Verifying", start, total_bytes, show_progress)
        if show_progress:
            sys.stderr.write("\n")
        require(crc == payload_crc, "Bad payload CRC")
    return tracks, region, flags


def sector_window(frame, leadout):
    """Return file-relative SD block, byte offset and count, before FAT extent mapping."""
    require(0 <= frame < leadout <= MAX_LEADOUT, "Frame outside image")
    block, offset = divmod(HEADER + frame * SECTOR, 512)
    return block, offset, (offset + SECTOR + 511) // 512


def check_boot_layout(image, tracks):
    """Check selected PSX-MEGA65 boot markers, after verify() has checked both CRCs."""
    require(len(tracks) == 1 and tracks[0].mode == 2, "PSX-MEGA65 expects one MODE2/2352 data track")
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


def inspect_image(image):
    """Return decoded header metadata plus optional ISO volume label."""
    with image.open("rb") as stream:
        header = stream.read(HEADER)
        tracks, region, libcrypt_key, payload_crc, flags = decode_header_ext(header)
        header_crc = int.from_bytes(header[HEADER_CRC : HEADER_CRC + 4], "little")
        volume_id = ""
        if tracks[0].mode in (1, 2) and tracks[0].end >= 166:
            stream.seek(HEADER + 166 * SECTOR)
            pvd = _extract_iso_user_data(stream.read(SECTOR), tracks[0].mode)
            if len(pvd) == 2048 and pvd[:7] == b"\x01CD001\x01":
                volume_id = pvd[40:72].decode("ascii", errors="ignore").strip()
    return {
        "tracks": tracks,
        "region": region,
        "region_name": REGION_NAMES.get(region, f"unknown({region})"),
        "libcrypt_key": libcrypt_key,
        "header_crc": header_crc,
        "payload_crc": payload_crc,
        "flags": flags,
        "leadout": tracks[-1].end + 1,
        "volume_id": volume_id,
    }


def make_card_meta(card, copy=0, generation=1):
    """16-byte card1.meta record: magic, active copy, generation and CRC-32 of that copy."""
    return struct.pack("<4sIII", b"P65M", copy, generation, zlib.crc32(card))


def _init_dual_card(target_dir, results):
    """Create card1_a/card1_b/card1.meta; an existing single card becomes copy A and is kept."""
    saves = target_dir / "psx/saves"
    names = ("card1_a.mcd", "card1_b.mcd", "card1.meta")
    present = [name for name in names if (saves / name).exists()]
    if present:
        state = "kept (already exists)" if len(present) == 3 else f"warning: incomplete set, only {present}; not changed"
        results["psx/saves/card1_a|b"] = state
        return
    card, origin = bytes(MEMCARD_BYTES), "empty"
    for rel in ("psx/saves/card1.mcd", "psx/card1.mcd"):
        source = target_dir / rel
        if source.exists() and source.stat().st_size == MEMCARD_BYTES:
            card, origin = source.read_bytes(), f"copied from {rel}"
            break
    (saves / "card1_a.mcd").write_bytes(card)
    (saves / "card1_b.mcd").write_bytes(card)
    (saves / "card1.meta").write_bytes(make_card_meta(card))
    results["psx/saves/card1_a|b"] = f"created ({origin}); card1.mcd is no longer used"


def init_sd(target_dir, *, dual=False):
    """Prepare /psx SD directory skeleton without overwriting existing files."""
    require(target_dir.exists() and target_dir.is_dir(), f"Target directory does not exist: {target_dir}")
    psx_dir = target_dir / "psx"
    saves_dir = psx_dir / "saves"
    psx_dir.mkdir(exist_ok=True)
    saves_dir.mkdir(exist_ok=True)
    results = {}

    mcd_dest = target_dir / "psx/saves/card1.mcd"
    legacy_mcd = target_dir / "psx/card1.mcd"
    if mcd_dest.exists():
        sz = mcd_dest.stat().st_size
        if sz != MEMCARD_BYTES:
            results["psx/saves/card1.mcd"] = (
                f"warning: existing file is {sz} bytes (expected {MEMCARD_BYTES} bytes)"
            )
        else:
            results["psx/saves/card1.mcd"] = "kept (already exists)"
    elif legacy_mcd.exists():
        sz = legacy_mcd.stat().st_size
        if sz != MEMCARD_BYTES:
            results["psx/saves/card1.mcd"] = (
                f"warning: legacy psx/card1.mcd is {sz} bytes (expected {MEMCARD_BYTES} bytes)"
            )
        else:
            results["psx/saves/card1.mcd"] = "skipped (legacy psx/card1.mcd exists; kept unsilenced)"
    else:
        mcd_dest.write_bytes(bytes(MEMCARD_BYTES))
        results["psx/saves/card1.mcd"] = f"created ({MEMCARD_BYTES} bytes)"

    if dual:
        _init_dual_card(target_dir, results)

    keys_dest = target_dir / "psx/keys.cfg"
    if keys_dest.exists():
        sz = keys_dest.stat().st_size
        if sz < KEYCFG_BYTES:
            results["psx/keys.cfg"] = (
                f"warning: existing file is {sz} bytes (needs {KEYCFG_BYTES}; key bindings cannot be saved, "
                "delete it and re-run 'p65.py init-sd')"
            )
        else:
            results["psx/keys.cfg"] = "kept (already exists)"
    else:
        keys_dest.write_bytes(bytes(KEYCFG_BYTES))
        results["psx/keys.cfg"] = f"created ({KEYCFG_BYTES} bytes)"

    cfg_dest = target_dir / "psx/psxcfg"
    if cfg_dest.exists():
        sz = cfg_dest.stat().st_size
        if sz != PSXCFG_BYTES:
            results["psx/psxcfg"] = (
                f"warning: existing file is {sz} bytes (expected {PSXCFG_BYTES} for beta.3; "
                "delete it and re-run 'p65.py init-sd' to recreate a 59-byte file for saving settings)"
            )
        else:
            results["psx/psxcfg"] = "kept (already exists)"
    else:
        cfg_dest.write_bytes(bytes([0xFF] * PSXCFG_BYTES))
        results["psx/psxcfg"] = f"created ({PSXCFG_BYTES} bytes, defaults)"
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)

    writer = commands.add_parser("pack", help="Convert a raw BINARY CUE sheet")
    writer.add_argument("cue", type=Path)
    writer.add_argument("output", type=Path)
    writer.add_argument("--region", choices=REGIONS, default="auto")
    writer.add_argument("--sbi", type=Path, help="Optional Redump .sbi file for LibCrypt protection")
    writer.add_argument("--force", action="store_true", help="Overwrite existing output image safely")
    writer.add_argument("--strict", action="store_true", help="Fail if warnings or unsupported modes are present")
    writer.add_argument("--progress", action="store_true", help="Print progress on stderr")

    checker = commands.add_parser("check", help="Check all CRCs and the TOC")
    checker.add_argument("image", type=Path)
    checker.add_argument("--boot-layout", action="store_true", help="Also test PSX-MEGA65 layout markers")
    checker.add_argument("--progress", action="store_true", help="Print progress on stderr")

    inspector = commands.add_parser("info", help="Print .p65 header metadata and track table")
    inspector.add_argument("image", type=Path)

    sd_init = commands.add_parser("init-sd", help="Create /psx folders, empty card1.mcd and keys.cfg")
    sd_init.add_argument("target_dir", type=Path)
    sd_init.add_argument(
        "--dual-card", action="store_true", help="Also create the crash-safe card1_a/card1_b/card1.meta set"
    )

    args = parser.parse_args()
    # Turn SIGTERM into an exception so an unfinished image is removed
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(128 + signum))
    try:
        if args.action == "init-sd":
            res = init_sd(args.target_dir, dual=args.dual_card)
            for rel, status in res.items():
                print(f"{rel}: {status}")
            print("Place your 512 KiB PlayStation BIOS at <target>/psx/bios.bin")
            return
        if args.action == "info":
            meta = inspect_image(args.image)
            print(
                f"{args.image.name}: {len(meta['tracks'])} track(s), lead-out {meta['leadout']}, "
                f"region {meta['region_name']} ({meta['region']}), libcrypt 0x{meta['libcrypt_key']:04X}, "
                f"flags {meta['flags']}"
            )
            print(f"header_crc=0x{meta['header_crc']:08X} payload_crc=0x{meta['payload_crc']:08X}")
            if meta["volume_id"]:
                print(f"volume_id={meta['volume_id']}")
            for i, t in enumerate(meta["tracks"], 1):
                print(f"{i:02} type={MODE_NAMES[t.mode]} start={t.start} index01={t.index01} end={t.end}")
            return

        show_progress = bool(getattr(args, "progress", False) or sys.stderr.isatty())
        if args.action == "pack":
            libcrypt_key = 0
            if args.sbi is not None:
                libcrypt_key = parse_sbi(args.sbi)
                if libcrypt_key == 0:
                    if args.strict:
                        require(False, f"{args.sbi.name}: matched zero LibCrypt sector pairs")
                    print(
                        f"Warning: {args.sbi.name} matched zero LibCrypt sector pairs; packing key=0x0000",
                        file=sys.stderr,
                    )
            tracks = pack(
                args.cue,
                args.output,
                REGIONS[args.region],
                libcrypt_key=libcrypt_key,
                force=args.force,
                auto_detect_region=(args.region == "auto"),
                strict=args.strict,
                show_progress=show_progress,
                protected_paths=(args.sbi,) if args.sbi is not None else (),
            )
            flags = int(any(t.index01 - t.start != 150 for t in tracks))
        else:
            tracks, _, flags = verify(args.image, show_progress=show_progress)
            if args.boot_layout:
                check_boot_layout(args.image, tracks)
                print("PSX-MEGA65 layout markers found. Bootability has not been tested.")
        print(f"{len(tracks)} track(s), lead-out {tracks[-1].end+1}, flags {flags}")
        if flags:
            print(
                "Note: pregap other than 150 frames; needs a core with INDEX 01 support "
                "(older releases report wrong track-relative positions).",
                file=sys.stderr,
            )
        if any(t.mode == 1 for t in tracks):
            print("Warning: Mode 1 is not supported by the current cd_top 2048-byte read path.", file=sys.stderr)
        for i, t in enumerate(tracks, 1):
            print(f"{i:02} type={t.mode} start={t.start} index01={t.index01} end={t.end}")
    except FileNotFoundError as exc:
        parser.error(f"File not found: {exc.filename}")
    except (ValueError, OSError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
