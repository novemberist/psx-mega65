"""Boundary checks for the proposed R6 SDRAM adapter."""

import unittest
from tools import memory_map as m


class MappingTest(unittest.TestCase):
    def test_windows(self):
        regions = m.MAIN + m.DDR
        for r in regions:
            self.assertEqual(m.translate(regions, r.logical, r.size), r.physical)
            self.assertEqual(
                m.translate(regions, r.logical + r.size - 1, 1), r.physical + r.size - 1
            )
            with self.assertRaises(ValueError):
                m.translate(regions, r.logical + r.size - 1, 2)
            self.assertTrue(0 <= r.physical < r.physical + r.size <= m.SDRAM_BYTES)
            for s in regions:
                if r != s:
                    self.assertTrue(
                        r.physical + r.size <= s.physical or s.physical + s.size <= r.physical
                    )

    def test_dual_address_spaces(self):
        self.assertEqual(m.ddr_to_sdr(0x30000000 // 8, 128), 0x01000000)
        self.assertEqual(m.ddr_to_sdr(0x300FFFF8 // 8, 1), 0x010FFFF8)
        self.assertEqual(m.ddr_to_sdr(0x30200000 // 8, 1), 0x02020000)
        self.assertEqual(m.translate(m.MAIN, 0x01000000, 32), 0x02400000)
        self.assertEqual(m.ddr_to_sdr(0x3EFFFFFF // 8, 1, states_enabled=True), 0x03FFFFF8)
        for inactive in [0x30300000, 0x30400000, 0x38000000, 0x3E000000, 0x30120000]:
            with self.assertRaises(ValueError):
                m.ddr_to_sdr(inactive // 8, 1)
        with self.assertRaises(ValueError):
            m.ddr_to_sdr(0x300FFFF8 // 8, 2)

    def test_columns_and_rows(self):
        self.assertEqual(m.decode(1024), (0, 0, 512, 0))
        self.assertEqual(m.decode(2047), (0, 0, 1023, 1))
        self.assertEqual(m.decode(2048), (0, 1, 0, 0))
        for bank in range(4):
            self.assertEqual(m.decode(m.BANK * bank), (bank, 0, 0, 0))
            self.assertEqual(m.decode(m.BANK * (bank + 1) - 1), (bank, 8191, 1023, 1))
        for bad in (-1, m.SDRAM_BYTES):
            with self.assertRaises(ValueError):
                m.decode(bad)

    def test_read_split(self):
        for start in range(0, m.ROW, 8):
            addr = start
            for pos, length in m.split_read(start, 1024):
                self.assertEqual(pos, addr)
                self.assertEqual(pos // m.ROW, (pos + length - 1) // m.ROW)
                self.assertTrue(0 < length <= 128 and length % 8 == 0)
                addr += length
            self.assertEqual(addr, start + 1024)

    def test_all_write_masks(self):
        original = b"abcdefgh"
        data = b"ABCDEFGH"
        for be in range(256):
            result = bytearray(original)
            for pos, word, dqm in m.write_lanes(0, int.from_bytes(data, "little"), be):
                for i in (0, 1):
                    if dqm & (1 << i) == 0:
                        result[pos + i] = (word >> (8 * i)) & 255
            self.assertEqual(
                bytes(result), bytes(data[i] if be & (1 << i) else original[i] for i in range(8))
            )


if __name__ == "__main__":
    unittest.main()
