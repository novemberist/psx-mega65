"""Reference vectors use synthetic data only. Run at the repository root."""

import os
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

    def _write_minimal_iso_disc(self, system_cnf_text, *, volume_id="PSXTEST"):
        # 170 sectors in Track 1 (LBA 150..319): PVD @16, RootDir @18, SYSTEM.CNF @19
        raw = bytearray(170 * 2352)
        sync = b"\x00" + b"\xff" * 10 + b"\x00"
        for sec in range(170):
            abs_f = 150 + sec
            m = p65.bcd(abs_f // 4500)
            s = p65.bcd((abs_f // 75) % 60)
            f = p65.bcd(abs_f % 75)
            raw[sec * 2352 : sec * 2352 + 16] = sync + bytes((m, s, f, 2))
        pvd_off = 16 * 2352 + 24
        raw[pvd_off : pvd_off + 7] = b"\x01CD001\x01"
        raw[pvd_off + 40 : pvd_off + 72] = volume_id.encode("ascii").ljust(32, b" ")
        # Root directory record at offset 156: extent=18, size=2048
        raw[pvd_off + 156] = 34
        raw[pvd_off + 158 : pvd_off + 162] = (18).to_bytes(4, "little")
        raw[pvd_off + 166 : pvd_off + 170] = (2048).to_bytes(4, "little")

        # Root directory sector @18 containing SYSTEM.CNF;1 at extent 19
        dir_off = 18 * 2352 + 24
        name = b"SYSTEM.CNF;1"
        rec_len = 33 + len(name)
        cnf_bytes = system_cnf_text.encode("ascii")
        raw[dir_off] = rec_len
        raw[dir_off + 2 : dir_off + 6] = (19).to_bytes(4, "little")
        raw[dir_off + 10 : dir_off + 14] = len(cnf_bytes).to_bytes(4, "little")
        raw[dir_off + 32] = len(name)
        raw[dir_off + 33 : dir_off + 33 + len(name)] = name

        # SYSTEM.CNF contents @19
        cnf_off = 19 * 2352 + 24
        raw[cnf_off : cnf_off + len(cnf_bytes)] = cnf_bytes
        self.data.write_bytes(raw)

    def test_sbi_and_info_and_force_and_strict(self):
        self._write_minimal_iso_disc("BOOT = cdrom:\\SLES_012.34;1\r\n", volume_id="PAL_GAME")
        sbi = self.base / "game.sbi"
        # Sector 14105 = 03:08:05 (bit 15, type 1 -> 10B), sector 16172 = 03:35:47 (bit 0, type 2 -> 3B)
        sbi_data = bytearray(b"SBI\x00")
        sbi_data += bytes([0x03, 0x08, 0x05, 0x01]) + bytes(10)
        sbi_data += bytes([0x03, 0x35, 0x47, 0x02]) + bytes(3)
        sbi.write_bytes(sbi_data)

        runner = [sys.executable, "-B", str(Path(p65.__file__))]
        res = subprocess.run(
            runner + ["pack", str(self.cue), str(self.image), "--sbi", str(sbi), "--strict"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        meta = p65.inspect_image(self.image)
        self.assertEqual(meta["region"], 3)
        self.assertEqual(meta["libcrypt_key"], 0x8001)
        self.assertEqual(meta["volume_id"], "PAL_GAME")

        info = subprocess.run(runner + ["info", str(self.image)], capture_output=True, text=True)
        self.assertEqual(info.returncode, 0, info.stderr)
        self.assertIn("region eu (3)", info.stdout)
        self.assertIn("libcrypt 0x8001", info.stdout)
        self.assertIn("volume_id=PAL_GAME", info.stdout)

        # --force replaces existing image cleanly without leaving temp files
        res2 = subprocess.run(
            runner + ["pack", str(self.cue), str(self.image), "--region", "us", "--force"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertEqual(p65.inspect_image(self.image)["region"], 2)
        self.assertFalse((self.base / f".{self.image.name}.tmp").exists())

        # --strict rejects Mode 1
        self.cue.write_text(self.single.replace("MODE2/2352", "MODE1/2352"), encoding="utf-8")
        res3 = subprocess.run(
            runner + ["pack", str(self.cue), str(self.image), "--strict", "--force"],
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(res3.returncode, 0)

    def test_auto_region_detection_us_jp(self):
        for serial, expected in (
            ("SCUS_941.00", 2),
            ("SLPS_010.57", 1),
            ("SUBDIR\\SLES_012.34", 3),
            ("UNKNOWN.EXE", 0),
        ):
            with self.subTest(serial=serial):
                self._write_minimal_iso_disc(f"BOOT = cdrom:\\{serial};1\n")
                p65.pack(self.cue, self.image, force=True, auto_detect_region=True)
                self.assertEqual(p65.verify(self.image)[1], expected)

    def test_force_input_guard_and_empty_sbi_warning(self):
        runner = [sys.executable, "-B", str(Path(p65.__file__))]
        for protected in (self.cue, self.data):
            res = subprocess.run(
                runner + ["pack", str(self.cue), str(protected), "--force"],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res.returncode, 0)
        empty_sbi = self.base / "empty.sbi"
        empty_sbi.write_bytes(b"SBI\x00" + bytes([0x00, 0x03, 0x00, 0x01]) + bytes(10))
        res_warn = subprocess.run(
            runner + ["pack", str(self.cue), str(self.image), "--sbi", str(empty_sbi)],
            capture_output=True,
            text=True,
        )
        self.assertEqual(res_warn.returncode, 0, res_warn.stderr)
        self.assertIn("matched zero LibCrypt sector pairs", res_warn.stderr)

    def test_init_sd_non_overwriting(self):
        sd_root = self.base / "sd"
        sd_root.mkdir()
        (sd_root / "psx").mkdir()
        existing_cfg = sd_root / "psx" / "keys.cfg"
        existing_cfg.write_bytes(b"P65K" + b"\x05" * 28)

        runner = [sys.executable, "-B", str(Path(p65.__file__))]
        res = subprocess.run(runner + ["init-sd", str(sd_root)], capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, res.stderr)
        mcd = sd_root / "psx" / "saves" / "card1.mcd"
        self.assertEqual(mcd.stat().st_size, 128 * 1024)
        self.assertEqual((sd_root / "psx" / "psxcfg").read_bytes(), bytes([0xFF] * 59))
        self.assertEqual(existing_cfg.read_bytes(), b"P65K" + b"\x05" * 28)

        # Legacy /psx/card1.mcd must not be shadowed by creating /psx/saves/card1.mcd,
        # and stale 55-byte psxcfg emits a migration warning without overwriting.
        sd_legacy = self.base / "sd_legacy"
        (sd_legacy / "psx").mkdir(parents=True)
        (sd_legacy / "psx" / "card1.mcd").write_bytes(b"\xAA" * (128 * 1024))
        (sd_legacy / "psx" / "psxcfg").write_bytes(bytes(55))
        res_leg = subprocess.run(runner + ["init-sd", str(sd_legacy)], capture_output=True, text=True)
        self.assertEqual(res_leg.returncode, 0, res_leg.stderr)
        self.assertFalse((sd_legacy / "psx" / "saves" / "card1.mcd").exists())
        self.assertIn("legacy psx/card1.mcd exists", res_leg.stdout)
        self.assertIn("expected 59 for beta.3", res_leg.stdout)
        self.assertEqual((sd_legacy / "psx" / "psxcfg").stat().st_size, 55)

        # Wrong-size card1.mcd triggers a clear warning without overwriting
        sd_bad_mc = self.base / "sd_bad_mc"
        (sd_bad_mc / "psx" / "saves").mkdir(parents=True)
        (sd_bad_mc / "psx" / "saves" / "card1.mcd").write_bytes(bytes(1024))
        res_bad = subprocess.run(runner + ["init-sd", str(sd_bad_mc)], capture_output=True, text=True)
        self.assertEqual(res_bad.returncode, 0, res_bad.stderr)
        self.assertIn("expected 131072 bytes", res_bad.stdout)
        self.assertEqual((sd_bad_mc / "psx" / "saves" / "card1.mcd").stat().st_size, 1024)

    def test_cue_flags_songwriter_and_latin1(self):
        latin1_cue = self.base / "latin1.cue"
        latin1_cue.write_bytes(
            b'TITLE "Wait\x85"\r\nSONGWRITER "Jos\xe9"\nFILE "data.bin" BINARY\n'
            b" TRACK 01 MODE2/2352\n FLAGS DCP\n INDEX 01 00:00:00\n"
        )
        p65.pack(latin1_cue, self.image)
        tracks, _, _ = p65.verify(self.image)
        self.assertEqual(tracks, [p65.Track(0, 150, 153, 2)])

    def test_force_pack_never_clobbers_temp_named_input(self):
        raw = self.data.read_bytes()
        tmp_named_bin = self.base / f".{self.image.name}.tmp"
        tmp_named_bin.write_bytes(raw)
        cue = self.base / "collide.cue"
        cue.write_text(f'FILE "{tmp_named_bin.name}" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n')
        p65.pack(cue, self.image, force=True)
        self.assertEqual(tmp_named_bin.read_bytes(), raw)
        tracks, region, _ = p65.verify(self.image)
        self.assertEqual((tracks, region), ([p65.Track(0, 150, 153, 2)], 0))

    def test_force_pack_long_output_filename(self):
        long_out = self.base / ("a" * 238 + ".p65")
        self.assertEqual(len(long_out.name), 242)
        p65.pack(self.cue, long_out, force=True)
        tracks, region, _ = p65.verify(long_out)
        self.assertEqual((tracks, region), ([p65.Track(0, 150, 153, 2)], 0))
        self.assertEqual(list(self.base.glob(".p65tmp.*.tmp")), [])

    def test_forced_output_follows_umask_and_keeps_mode(self):
        old = os.umask(0o022)
        try:
            p65.pack(self.cue, self.image, force=True)
            self.assertEqual(self.image.stat().st_mode & 0o777, 0o644)
            self.image.chmod(0o640)
            p65.pack(self.cue, self.image, force=True)
            self.assertEqual(self.image.stat().st_mode & 0o777, 0o640)
        finally:
            os.umask(old)

    def test_init_sd_dual_card_and_short_keys_warning(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            p65.init_sd(root)
            card = bytes(range(256)) * 512
            (root / "psx/saves/card1.mcd").write_bytes(card)
            (root / "psx/keys.cfg").write_bytes(b"P65K")
            res = p65.init_sd(root, dual=True)
            self.assertIn("warning", res["psx/keys.cfg"])
            self.assertEqual((root / "psx/saves/card1_a.mcd").read_bytes(), card)
            meta = (root / "psx/saves/card1.meta").read_bytes()
            self.assertEqual(meta, struct.pack("<4sIII", b"P65M", 0, 1, zlib.crc32(card)))
            (root / "psx/saves/card1_a.mcd").write_bytes(bytes(131072))
            p65.init_sd(root, dual=True)
            self.assertEqual((root / "psx/saves/card1_a.mcd").read_bytes(), bytes(131072))


if __name__ == "__main__":
    unittest.main()
