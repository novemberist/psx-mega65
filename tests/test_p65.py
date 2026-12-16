"""Reference vectors use synthetic data only. Run at the repository root."""

import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

from tools import p65


class ImageTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.base = Path(directory.name)
        self.cue = self.base / "test.cue"
        self.image = self.base / "test.p65"
        self.data = self.base / "data.bin"
        self.data.write_bytes(b"\x17" * 2352 * 4)
        self.audio = self.base / "track 02.bin"
        self.stereo = struct.pack("<hh", -129, 32767) * 588
        self.audio.write_bytes(self.stereo * 3)
        self.single = "FILE data.bin BINARY\n TRACK 01 MODE2/2352\n INDEX 01 00:00:00\n"
        self.cue.write_text(self.single, encoding="utf-8")

    def test_fixed_gap_layout(self):
        self.cue.write_text(
            self.single + 'FILE "track 02.bin" BINARY\n TRACK 02 AUDIO\n'
            " PREGAP 00:02:00\n INDEX 01 00:00:00\n",
            encoding="utf-8",
        )
        p65.pack(self.cue, self.image, region=2)
        tracks, region, flags = p65.verify(self.image)
        self.assertEqual((region, flags), (2, 0))
        self.assertEqual(tracks, [p65.Track(0, 150, 153, 2), p65.Track(154, 304, 306, 0)])
        raw = self.image.read_bytes()
        header = bytearray(raw[:4096])
        self.assertEqual(header[:8], b"P65CD1\r\n")
        self.assertEqual(struct.unpack_from("<4HI", header, 8), (1, 4096, 2352, 2, 307))
        self.assertEqual(struct.unpack_from("<4I", header, 0x40), (0x0202, 307, 4, 2 << 16))
        self.assertEqual(struct.unpack_from("<4I", header, 0x50), (0, 153, 2, 0))
        self.assertEqual(struct.unpack_from("<4I", header, 0x60), (154, 306, 0x10004, 0))
        self.assertEqual(struct.unpack_from("<4I", header, 0x810), (304, 0, 0, 0))
        crc = int.from_bytes(header[20:24], "little")
        header[20:24] = bytes(4)
        self.assertEqual(crc, zlib.crc32(header))
        self.assertEqual(int.from_bytes(header[24:28], "little"), zlib.crc32(raw[4096:]))
        self.assertEqual(
            raw[4096:],
            bytes(150 * 2352) + self.data.read_bytes() + bytes(150 * 2352) + self.stereo * 3,
        )
        # 1176 16-bit cycles. Alternating L/R is also the core's 32-bit lane order.
        self.assertEqual(struct.unpack("<1176h", raw[-2352:]), (-129, 32767) * 588)

    def test_shared_bin_index00(self):
        self.data.write_bytes(self.data.read_bytes() + self.stereo * 3)
        self.cue.write_text(
            self.single + " TRACK 02 AUDIO\n INDEX 00 00:00:04\n" " INDEX 01 00:00:05\n",
            encoding="utf-8",
        )
        p65.pack(self.cue, self.image)
        tracks, _, flags = p65.verify(self.image)
        self.assertEqual(tracks[1], p65.Track(154, 155, 156, 0))
        self.assertEqual(flags, 1)
        self.assertEqual(self.image.read_bytes()[356896:], self.data.read_bytes())

    def test_multiple_bins_zero_gap(self):
        self.cue.write_text(
            self.single + 'FILE "track 02.bin" BINARY\n ' "TRACK 02 AUDIO\n INDEX 01 00:00:00\n",
            encoding="utf-8",
        )
        p65.pack(self.cue, self.image)
        tracks, _, flags = p65.verify(self.image)
        self.assertEqual(tracks[1], p65.Track(154, 154, 156, 0))
        self.assertEqual(flags, 1)

    def test_msf_and_windows(self):
        self.assertEqual(p65.msf("00:02:00"), 150)
        self.assertEqual(p65.mmss(p65.msf("12:34:56")), 0x1234)
        self.assertEqual(p65.msf("99:59:74"), 449999)
        self.assertEqual(p65.sector_window(150, 151), (697, 32, 5))
        counts = []
        for i in range(32):
            block, offset, count = p65.sector_window(i, 100)
            self.assertEqual(block * 512 + offset, 4096 + i * 2352)
            self.assertLess((count - 1) * 512, offset + 2352)
            self.assertGreaterEqual(count * 512, offset + 2352)
            counts.append(count)
        self.assertEqual((counts.count(5), counts.count(6)), (14, 18))
        self.assertEqual(p65.sector_window(32, 33), (8 + 147, 0, 5))
        for bad in (-1, 150, 151):
            with self.assertRaises(ValueError):
                p65.sector_window(bad, 150)

    def test_crc_and_length(self):
        p65.pack(self.cue, self.image)
        raw = self.image.read_bytes()
        for index in (20, 2000, len(raw) - 15):
            changed = bytearray(raw)
            changed[index] ^= 1
            self.image.write_bytes(changed)
            with self.assertRaisesRegex(ValueError, "CRC"):
                p65.verify(self.image)
        for changed in (raw[:10], raw[:-1], raw + b"\x00"):
            self.image.write_bytes(changed)
            with self.assertRaises(ValueError):
                p65.verify(self.image)

    def test_semantics_with_valid_crc(self):
        p65.pack(self.cue, self.image)
        raw = self.image.read_bytes()
        for index in (0x1C, 0x40, 0x50, 0x5C, 0x800, 0xFFE):
            header = bytearray(raw[:4096])
            header[index] ^= 1
            header[20:24] = bytes(4)
            header[20:24] = zlib.crc32(header).to_bytes(4, "little")
            with self.assertRaises(ValueError):
                p65.decode_header(header)

    def test_invalid_inputs(self):
        for bad in (
            "",
            "FILE data.bin BINARY",
            self.single.replace("MODE2/2352", "MODE1/2048"),
            self.single.replace("MODE2/2352", "AUDIO"),
            self.single.replace("INDEX 01", "INDEX 02"),
            self.single.replace("00:00:00", "00:60:00"),
            self.single.replace("00:00:00", "00:00:75"),
            self.single.replace("00:00:00", "00:00:01"),
            self.single + "POSTGAP 00:01:00",
            self.single + "TRACK 03 AUDIO\n INDEX 01 00:00:01",
            self.single + "TRACK 02 AUDIO\n INDEX 01 00:00:04",
            self.single
            + "TRACK 02 AUDIO\n PREGAP 00:00:01\n INDEX 00 00:00:02\n INDEX 01 00:00:03",
        ):
            with self.subTest(bad=bad):
                self.cue.write_text(bad, encoding="utf-8")
                with self.assertRaises(ValueError):
                    p65.pack(self.cue, self.image)
                self.assertFalse(self.image.exists())
        self.cue.write_text(self.single, encoding="utf-8")
        self.data.write_bytes(bytes(2048))
        with self.assertRaises(ValueError):
            p65.pack(self.cue, self.image)

    def test_relative_paths(self):
        self.cue.write_text(self.single.replace("data.bin", f'"{self.data}"'), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "relative BINARY path"):
            p65.pack(self.cue, self.image)
        subdir = self.base / "subdirectory"
        subdir.mkdir()
        self.data.rename(subdir / self.data.name)
        for separator in ["/", "\\"]:
            relative = f"subdirectory{separator}data.bin"
            self.cue.write_text(self.single.replace("data.bin", relative), encoding="utf-8")
            self.assertEqual(
                p65.parse_cue(self.cue)[1][0].path, (subdir / self.data.name).resolve()
            )

    def test_failed_conversion(self):
        with patch.object(p65, "verify", side_effect=ValueError("test")):
            with self.assertRaises(ValueError):
                p65.pack(self.cue, self.image)
        self.assertFalse(self.image.exists())

    def test_boot_layout(self):
        raw = bytearray(17 * 2352)
        sync = b"\x00" + b"\xff" * 10 + b"\x00"
        for sector, frame_bcd in ((0, 0), (16, 0x16)):
            start = sector * 2352
            raw[start : start + 16] = sync + bytes([0, 2, frame_bcd, 2])
        pvd = 16 * 2352
        raw[pvd + 24 : pvd + 31] = b"\x01CD001\x01"
        self.data.write_bytes(raw)
        tracks = p65.pack(self.cue, self.image)
        p65.check_boot_layout(self.image, tracks)
        result = subprocess.run(
            [sys.executable, "-B", str(Path(p65.__file__)), "check", self.image, "--boot-layout"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        for offsets in ((0,), (pvd + 14,), (pvd + 18,), (pvd + 18, pvd + 22), (pvd + 25,)):
            raw_copy = bytearray(raw)
            for offset in offsets:
                raw_copy[offset] ^= 0x20
            self.image.unlink()
            self.data.write_bytes(raw_copy)
            tracks = p65.pack(self.cue, self.image)
            with self.assertRaises(ValueError):
                p65.check_boot_layout(self.image, tracks)
        with self.assertRaises(ValueError):
            p65.check_boot_layout(self.image, [p65.Track(0, 150, 166, 1)])

    def test_cli_and_overwrite_guard(self):
        runner = [sys.executable, "-B", str(Path(p65.__file__))]
        options = dict(capture_output=True, text=True)
        for args in (["pack", self.cue, self.image, "--region", "eu"], ["check", self.image]):
            result = subprocess.run(runner + args, **options)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("lead-out 154, flags 0", result.stdout)
        with self.assertRaises(FileExistsError):
            p65.pack(self.cue, self.image)
        self.assertEqual(p65.verify(self.image)[1], 3)


if __name__ == "__main__":
    unittest.main()
