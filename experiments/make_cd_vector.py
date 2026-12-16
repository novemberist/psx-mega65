#!/usr/bin/env python3
"""Emit a synthetic two-track P65CD vector and unpack its physical sectors for GHDL."""

from pathlib import Path
import struct
import tempfile

from tools import p65


def data_sector(index):
    header = b"\x00" + b"\xff" * 10 + b"\x00" + bytes((0, 2, index, 2))
    subheader = b"\x01\x00\x08\x00" * 2
    payload = bytes((index * 7 + i * 19 + i // 32) & 255 for i in range(2048))
    # The core's data path does not check the EDC/ECC fields in this probe.
    return header + subheader + payload + bytes(280)


def audio_sector(index):
    first = index * 588
    return b"".join(struct.pack("<hh", 1234 + i, -9876 + i) for i in range(first, first + 588))


def save_words(name, raw, n):
    fmt = "<H" if n == 2 else "<I"
    Path(name).write_text("".join(f"{word:0{2*n}x}\n" for word, in struct.iter_unpack(fmt, raw)))


with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    (root / "data.bin").write_bytes(b"".join(data_sector(i) for i in range(8)))
    (root / "audio.bin").write_bytes(b"".join(audio_sector(i) for i in range(8)))
    cue = root / "probe.cue"
    cue.write_text("""FILE "data.bin" BINARY
 TRACK 01 MODE2/2352
  INDEX 01 00:00:00
FILE "audio.bin" BINARY
 TRACK 02 AUDIO
  PREGAP 00:02:00
  INDEX 01 00:00:00
""")
    image = root / "probe.p65"
    p65.pack(cue, image, p65.REGIONS["eu"])
    p65.verify(image)
    raw = image.read_bytes()
    save_words("toc.hex", raw[64 : 64 + 400 * 4], 4)
    output = bytearray()
    for frame in [*range(150, 158), *range(308, 316)]:
        block, skip, length = p65.sector_window(frame, 316)
        blocks = raw[block * 512 : (block + length) * 512]
        window = blocks[skip : skip + 2352]
        expected = data_sector(frame - 150) if frame < 158 else audio_sector(frame - 308)
        assert window == expected
        output.extend(window)
    save_words("cd_words.hex", output, 2)
