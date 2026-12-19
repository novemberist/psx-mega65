#!/usr/bin/env python3
"""Open-source MIPS R3000A Phase D Test BIOS assembler & ROM generator (1024 words / 4 KiB).

Exercises all Phase C + Phase D subsystems from reset vector 0xBFC00000:
  Bit 0 (0x01): Main RAM (0xA0000400) & Scratchpad (0x1F800000) 32/16/8-bit R/W
  Bit 1 (0x02): KSEG0 I-Cache fill & checksum subroutine at 0x80001000
  Bit 2 (0x04): COP2 / GTE SQR(10,20,30) -> MAC1..3 = 100,400,900 (sum=1400)
  Bit 3 (0x08): Local SPU BRAM write/DMA4 readback + Voice 0 ADPCM key-on (drives d1_audio_path)
  Bit 4 (0x10): Joypad Port 1 digital read (0xBFD7) + pad_menu_lock=1 mask check (0xFFFF)
  Bit 5 (0x20): CD-ROM ReadN Frame 166 through d2_cd_ring -> verifies ISO-9660 'CD001' marker
  Bit 6 (0x40): MemCard 1 SPI read preloaded sector 0, write modified sector 0, readback verify
  Bit 7 (0x80): GPU GP1 init + DMA Ch6 OTC + DMA Ch2 Linked-List 320x240 RGB scene

Writes completion signature at 0xA0000000:
  [0x00] = 0xD4505001 (magic)
  [0x04] = $s7        (0x000000FF if all 8 tests pass)
  [0x08] = pad_word   (0x0000BFD7)
  [0x0C] = gte_sum    (0x00000578 = 1400)
  [0x10] = mailbox    (1 = request pad_menu_lock=1, 2 = release pad_menu_lock=0)
  [0x14] = cd_word0   (0x30444301 = '\x01CD0' from P65CD Frame 166)
  [0x18] = mc_word0   (0xA6A7A4A5 from modified MemCard 1 sector 0 readback)
"""
from __future__ import annotations

import argparse
from pathlib import Path

ROM_WORDS = 1024  # 4 KiB = 512 x 64-bit SDRAM beats (2 rows of Bank 0 BIOS window)

REG = {
    "$zero": 0, "$at": 1, "$v0": 2, "$v1": 3,
    "$a0": 4, "$a1": 5, "$a2": 6, "$a3": 7,
    "$t0": 8, "$t1": 9, "$t2": 10, "$t3": 11,
    "$t4": 12, "$t5": 13, "$t6": 14, "$t7": 15,
    "$s0": 16, "$s1": 17, "$s2": 18, "$s3": 19,
    "$s4": 20, "$s5": 21, "$s6": 22, "$s7": 23,
    "$t8": 24, "$t9": 25, "$k0": 26, "$k1": 27,
    "$gp": 28, "$sp": 29, "$fp": 30, "$ra": 31,
}


def r_type(funct: int, rs: int = 0, rt: int = 0, rd: int = 0, shamt: int = 0) -> int:
    return ((rs & 0x1F) << 21) | ((rt & 0x1F) << 16) | ((rd & 0x1F) << 11) | ((shamt & 0x1F) << 6) | (funct & 0x3F)


def i_type(op: int, rs: int, rt: int, imm: int) -> int:
    return ((op & 0x3F) << 26) | ((rs & 0x1F) << 21) | ((rt & 0x1F) << 16) | (imm & 0xFFFF)


class Asm:
    def __init__(self, base: int = 0xBFC00000) -> None:
        self.base = base
        self.words: list[int] = []
        self.labels: dict[str, int] = {}
        self.fixups: list[tuple[int, str, str]] = []

    def label(self, name: str) -> None:
        if name in self.labels:
            raise ValueError(f"Duplicate label: {name}")
        self.labels[name] = len(self.words)

    def emit(self, word: int) -> None:
        self.words.append(word & 0xFFFFFFFF)

    def nop(self, count: int = 1) -> None:
        for _ in range(count):
            self.emit(0)

    def lui(self, rt: str, imm: int) -> None:
        self.emit(i_type(0x0F, 0, REG[rt], imm))

    def ori(self, rt: str, rs: str, imm: int) -> None:
        self.emit(i_type(0x0D, REG[rs], REG[rt], imm))

    def addiu(self, rt: str, rs: str, imm: int) -> None:
        self.emit(i_type(0x09, REG[rs], REG[rt], imm))

    def andi(self, rt: str, rs: str, imm: int) -> None:
        self.emit(i_type(0x0C, REG[rs], REG[rt], imm))

    def xori(self, rt: str, rs: str, imm: int) -> None:
        self.emit(i_type(0x0E, REG[rs], REG[rt], imm))

    def li(self, rt: str, val: int) -> None:
        val &= 0xFFFFFFFF
        if val <= 0xFFFF:
            self.ori(rt, "$zero", val)
        else:
            self.lui(rt, (val >> 16) & 0xFFFF)
            if val & 0xFFFF:
                self.ori(rt, rt, val & 0xFFFF)

    def addu(self, rd: str, rs: str, rt: str) -> None:
        self.emit(r_type(0x21, REG[rs], REG[rt], REG[rd]))

    def and_(self, rd: str, rs: str, rt: str) -> None:
        self.emit(r_type(0x24, REG[rs], REG[rt], REG[rd]))

    def or_(self, rd: str, rs: str, rt: str) -> None:
        self.emit(r_type(0x25, REG[rs], REG[rt], REG[rd]))

    def xor_(self, rd: str, rs: str, rt: str) -> None:
        self.emit(r_type(0x26, REG[rs], REG[rt], REG[rd]))

    def sll(self, rd: str, rt: str, sa: int) -> None:
        self.emit(r_type(0x00, 0, REG[rt], REG[rd], sa))

    def lw(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x23, REG[rs], REG[rt], off))

    def lhu(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x25, REG[rs], REG[rt], off))

    def lbu(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x24, REG[rs], REG[rt], off))

    def sw(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x2B, REG[rs], REG[rt], off))

    def sh(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x29, REG[rs], REG[rt], off))

    def sb(self, rt: str, off: int, rs: str) -> None:
        self.emit(i_type(0x28, REG[rs], REG[rt], off))

    def jalr(self, rs: str, rd: str = "$ra") -> None:
        self.emit(r_type(0x09, REG[rs], 0, REG[rd]))

    def jr(self, rs: str) -> None:
        self.emit(r_type(0x08, REG[rs], 0, 0))

    def mtc0(self, rt: str, rd_num: int) -> None:
        self.emit((0x10 << 26) | (0x04 << 21) | (REG[rt] << 16) | ((rd_num & 0x1F) << 11))

    def mfc2(self, rt: str, rd_num: int) -> None:
        self.emit((0x12 << 26) | (0x00 << 21) | (REG[rt] << 16) | ((rd_num & 0x1F) << 11))

    def mtc2(self, rt: str, rd_num: int) -> None:
        self.emit((0x12 << 26) | (0x04 << 21) | (REG[rt] << 16) | ((rd_num & 0x1F) << 11))

    def cop2_cmd(self, func25: int) -> None:
        self.emit((0x12 << 26) | (1 << 25) | (func25 & 0x1FFFFFF))

    def beq(self, rs: str, rt: str, target: str) -> None:
        idx = len(self.words)
        self.emit(i_type(0x04, REG[rs], REG[rt], 0))
        self.fixups.append((idx, "branch", target))

    def bne(self, rs: str, rt: str, target: str) -> None:
        idx = len(self.words)
        self.emit(i_type(0x05, REG[rs], REG[rt], 0))
        self.fixups.append((idx, "branch", target))

    def jal(self, target: str) -> None:
        idx = len(self.words)
        self.emit(i_type(0x03, 0, 0, 0))
        self.fixups.append((idx, "jump", target))

    def li_label(self, rt: str, target: str) -> None:
        idx = len(self.words)
        self.lui(rt, 0)
        self.ori(rt, rt, 0)
        self.fixups.append((idx, "addr32", target))

    def resolve(self) -> list[int]:
        for idx, kind, target in self.fixups:
            if target not in self.labels:
                raise ValueError(f"Unresolved label: {target}")
            t_idx = self.labels[target]
            if kind == "branch":
                off = t_idx - (idx + 1)
                if off < -32768 or off > 32767:
                    raise ValueError(f"Branch out of range for {target}: {off}")
                self.words[idx] |= (off & 0xFFFF)
            elif kind == "jump":
                addr = self.base + t_idx * 4
                self.words[idx] |= ((addr >> 2) & 0x03FFFFFF)
            elif kind == "addr32":
                addr = self.base + t_idx * 4
                self.words[idx] |= (addr >> 16) & 0xFFFF
                self.words[idx + 1] |= addr & 0xFFFF
            else:
                raise ValueError(f"Unknown fixup kind: {kind}")
        return self.words


def emit_delay(a: Asm, uid: str, cycles: int) -> None:
    a.li("$t8", cycles)
    a.label(f"dly_{uid}")
    a.addiu("$t8", "$t8", -1)
    a.bne("$t8", "$zero", f"dly_{uid}")
    a.nop(1)


def build_d_bios() -> list[int]:
    a = Asm(0xBFC00000)

    a.ori("$s7", "$zero", 0)
    a.ori("$s5", "$zero", 0)
    a.ori("$s6", "$zero", 0)
    a.ori("$s3", "$zero", 0)  # cd_word0
    a.ori("$s4", "$zero", 0)  # mc_word0
    a.lui("$s0", 0x1F80)      # HW IO base
    a.lui("$s1", 0xA000)      # Uncached Main RAM base
    a.sw("$zero", 0x0010, "$s1")  # Clear mailbox

    # Enable COP2 in CP0 Status ($12)
    a.li("$t0", 0x40000000)
    a.mtc0("$t0", 12)
    a.nop(3)

    # -------------------------------------------------------------------------
    # Test 0 (Bit 0 = 0x01): Main RAM & Scratchpad 32/16/8-bit
    # -------------------------------------------------------------------------
    a.li("$t0", 0xA55A1234); a.sw("$t0", 0x0400, "$s1")
    a.li("$t1", 0xCAFE);     a.sh("$t1", 0x0404, "$s1")
    a.li("$t2", 0x7E);       a.sb("$t2", 0x0406, "$s1")
    a.lw("$t3", 0x0400, "$s1");  a.nop(1); a.bne("$t3", "$t0", "t0_fail"); a.nop(1)
    a.lhu("$t3", 0x0404, "$s1"); a.nop(1); a.bne("$t3", "$t1", "t0_fail"); a.nop(1)
    a.lbu("$t3", 0x0406, "$s1"); a.nop(1); a.bne("$t3", "$t2", "t0_fail"); a.nop(1)

    a.li("$t0", 0x12345678); a.sw("$t0", 0x0010, "$s0")
    a.sh("$t1", 0x0014, "$s0")
    a.sb("$t2", 0x0016, "$s0")
    a.lw("$t3", 0x0010, "$s0");  a.nop(1); a.bne("$t3", "$t0", "t0_fail"); a.nop(1)
    a.lhu("$t3", 0x0014, "$s0"); a.nop(1); a.bne("$t3", "$t1", "t0_fail"); a.nop(1)
    a.lbu("$t3", 0x0016, "$s0"); a.nop(1); a.bne("$t3", "$t2", "t0_fail"); a.nop(1)
    a.ori("$s7", "$s7", 0x01)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t0_fail")

    # -------------------------------------------------------------------------
    # Test 1 (Bit 1 = 0x02): KSEG0 I-Cache fill
    # -------------------------------------------------------------------------
    a.li_label("$t0", "icache_fn")
    a.li_label("$t1", "icache_fn_end")
    a.ori("$t2", "$s1", 0x1000)
    a.label("copy_ic_loop")
    a.lw("$t3", 0, "$t0"); a.nop(1); a.sw("$t3", 0, "$t2")
    a.addiu("$t0", "$t0", 4); a.addiu("$t2", "$t2", 4)
    a.bne("$t0", "$t1", "copy_ic_loop"); a.nop(1)
    a.li("$t4", 0x80001000); a.li("$a0", 5); a.jalr("$t4"); a.nop(1)
    a.li("$t0", 15); a.bne("$v0", "$t0", "t1_fail"); a.nop(1)
    a.ori("$s7", "$s7", 0x02)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t1_fail")

    # -------------------------------------------------------------------------
    # Test 2 (Bit 2 = 0x04): GTE SQR(10, 20, 30)
    # -------------------------------------------------------------------------
    a.li("$t0", 10); a.mtc2("$t0", 9)
    a.li("$t0", 20); a.mtc2("$t0", 10)
    a.li("$t0", 30); a.mtc2("$t0", 11)
    a.nop(2); a.cop2_cmd(0x0A00428); a.nop(6)
    a.mfc2("$t1", 25); a.mfc2("$t2", 26); a.mfc2("$t3", 27); a.nop(2)
    a.addu("$s6", "$t1", "$t2"); a.addu("$s6", "$s6", "$t3")
    a.li("$t0", 1400); a.bne("$s6", "$t0", "t2_fail"); a.nop(1)
    a.ori("$s7", "$s7", 0x04)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t2_fail")

    # -------------------------------------------------------------------------
    # Test 3 (Bit 3 = 0x08): c_spu_local DMA4 verify + Voice 0 Key-On for d1_audio_path
    # -------------------------------------------------------------------------
    a.li("$t0", 0xC000); a.sh("$t0", 0x1DAA, "$s0")
    a.li("$t0", 0x0400); a.sh("$t0", 0x1DA6, "$s0")  # byte 0x02000
    for hw in (0x1122, 0x3344, 0x5566, 0x7788, 0x99AA, 0xBBCC, 0xDDEE, 0xFF00):
        a.li("$t1", hw); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t0", 0xC010); a.sh("$t0", 0x1DAA, "$s0")
    emit_delay(a, "spu1", 400)

    a.li("$t0", 0xC000); a.sh("$t0", 0x1DAA, "$s0")
    a.li("$t0", 0x0400); a.sh("$t0", 0x1DA6, "$s0")
    a.li("$t0", 0xC030); a.sh("$t0", 0x1DAA, "$s0")
    a.li("$t4", 4000)
    a.label("spu_rd_ready")
    a.lhu("$t1", 0x1DAE, "$s0"); a.addiu("$t4", "$t4", -1)
    a.andi("$t2", "$t1", 0x0100); a.bne("$t2", "$zero", "spu_rd_go"); a.nop(1)
    a.bne("$t4", "$zero", "spu_rd_ready"); a.nop(1)
    a.beq("$zero", "$zero", "t3_fail"); a.nop(1)

    a.label("spu_rd_go")
    a.lw("$t0", 0x10F0, "$s0"); a.li("$t1", 0x00080000); a.or_("$t0", "$t0", "$t1"); a.sw("$t0", 0x10F0, "$s0")
    a.li("$t0", 0x00003000); a.sw("$t0", 0x10C0, "$s0")
    a.li("$t0", 0x00010004); a.sw("$t0", 0x10C4, "$s0")
    a.li("$t0", 0x01000200); a.sw("$t0", 0x10C8, "$s0")
    a.label("dma4_wait")
    a.lw("$t0", 0x10C8, "$s0"); a.li("$t1", 0x01000000); a.and_("$t2", "$t0", "$t1")
    a.bne("$t2", "$zero", "dma4_wait"); a.nop(1)
    a.lw("$t0", 0x3000, "$s1"); a.li("$t1", 0x33441122); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)
    a.lw("$t0", 0x300C, "$s1"); a.li("$t1", 0xFF00DDEE); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)

    # Write non-zero looping ADPCM block at SPU addr 0x0800 (byte 0x04000) & key-on Voice 0
    a.li("$t0", 0xC000); a.sh("$t0", 0x1DAA, "$s0")
    a.li("$t0", 0x0800); a.sh("$t0", 0x1DA6, "$s0")
    a.li("$t1", 0x0300); a.sh("$t1", 0x1DA8, "$s0")  # shift=0, filter=0, flags=3 (loop start+repeat)
    a.li("$t1", 0x7777)
    for _ in range(7):
        a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t0", 0xC010); a.sh("$t0", 0x1DAA, "$s0")
    emit_delay(a, "spu2", 400)
    a.li("$t0", 0x3FFF)
    a.sh("$t0", 0x1D80, "$s0")  # MainVolL
    a.sh("$t0", 0x1D82, "$s0")  # MainVolR
    a.sh("$t0", 0x1C00, "$s0")  # Voice 0 VolL
    a.sh("$t0", 0x1C02, "$s0")  # Voice 0 VolR
    a.li("$t0", 0x1000); a.sh("$t0", 0x1C04, "$s0")  # Sample rate = 44.1 kHz
    a.li("$t0", 0x0800)
    a.sh("$t0", 0x1C06, "$s0")  # StartAddr
    a.sh("$t0", 0x1C0E, "$s0")  # RepeatAddr
    a.li("$t0", 0x00FF); a.sh("$t0", 0x1C08, "$s0")  # ADSR lo
    a.li("$t0", 0x7FC0); a.sh("$t0", 0x1C0A, "$s0")  # ADSR hi
    a.li("$t0", 0xC000); a.sh("$t0", 0x1DAA, "$s0")  # Unmute SPU
    a.li("$t0", 0x0001); a.sh("$t0", 0x1D88, "$s0")  # Key On Voice 0
    a.ori("$s7", "$s7", 0x08)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t3_fail")

    # -------------------------------------------------------------------------
    # Test 4 (Bit 4 = 0x10): Joypad Port 1 + pad_menu_lock=1 mask check
    # -------------------------------------------------------------------------
    a.li("$t0", 0x0040); a.sh("$t0", 0x104A, "$s0"); a.nop(4)
    a.li("$t0", 0x000D); a.sh("$t0", 0x1048, "$s0")
    a.li("$t0", 0x0020); a.sh("$t0", 0x104E, "$s0")

    a.jal("poll_pad1"); a.nop(1)
    a.addu("$s5", "$v0", "$zero")
    a.li("$t0", 0xBFD7); a.bne("$s5", "$t0", "t4_fail"); a.nop(1)

    # Request TB to lock pad (pad_menu_lock=1) via mailbox [0x10] = 1
    a.li("$t0", 1); a.sw("$t0", 0x0010, "$s1")
    emit_delay(a, "padlk", 250)
    a.jal("poll_pad1"); a.nop(1)
    a.li("$t0", 0xFFFF); a.bne("$v0", "$t0", "t4_fail"); a.nop(1)
    a.li("$t0", 2); a.sw("$t0", 0x0010, "$s1")  # Release pad lock
    a.ori("$s7", "$s7", 0x10)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t4_fail")

    # -------------------------------------------------------------------------
    # Test 5 (Bit 5 = 0x20): CD-ROM ReadN Frame 166 via d2_cd_ring -> verify 'CD001'
    # -------------------------------------------------------------------------
    a.ori("$t0", "$zero", 1); a.sb("$t0", 0x1800, "$s0")
    a.li("$t0", 0x1F); a.sb("$t0", 0x1802, "$s0"); a.sb("$t0", 0x1803, "$s0")

    # Setmode(0x80) = 2x speed, 2048-byte sectors
    a.sb("$zero", 0x1800, "$s0")
    a.li("$t0", 0x80); a.sb("$t0", 0x1802, "$s0")
    a.li("$t0", 0x0E); a.sb("$t0", 0x1801, "$s0")
    a.jal("cd_wait_int3"); a.nop(1)

    # Setloc(00, 02, 16) = Frame 166 (ISO-9660 primary volume descriptor)
    a.sb("$zero", 0x1800, "$s0")
    a.sb("$zero", 0x1802, "$s0")
    a.li("$t0", 0x02); a.sb("$t0", 0x1802, "$s0")
    a.li("$t0", 0x16); a.sb("$t0", 0x1802, "$s0")
    a.li("$t0", 0x02); a.sb("$t0", 0x1801, "$s0")
    a.jal("cd_wait_int3"); a.nop(1)

    # ReadN(0x06) -> INT3 ack + INT1 data ready
    a.sb("$zero", 0x1800, "$s0")
    a.li("$t0", 0x06); a.sb("$t0", 0x1801, "$s0")
    a.jal("cd_wait_int3"); a.nop(1)

    a.li("$a0", 1); a.jal("cd_wait_irq"); a.nop(1)
    # Request data FIFO (BFRD = 0x80 on bank 0 reg3)
    a.sb("$zero", 0x1800, "$s0")
    a.li("$t0", 0x80); a.sb("$t0", 0x1803, "$s0")
    emit_delay(a, "cdrddly", 120)

    # Read first 6 bytes from 0x1F801802: expect 01, 'C', 'D', '0', '0', '1'
    a.lbu("$t0", 0x1802, "$s0"); a.nop(1)
    a.lbu("$t1", 0x1802, "$s0"); a.nop(1)
    a.lbu("$t2", 0x1802, "$s0"); a.nop(1)
    a.lbu("$t3", 0x1802, "$s0"); a.nop(1)
    a.sll("$t1", "$t1", 8);  a.or_("$s3", "$t0", "$t1")
    a.sll("$t2", "$t2", 16); a.or_("$s3", "$s3", "$t2")
    a.sll("$t3", "$t3", 24); a.or_("$s3", "$s3", "$t3")
    a.lbu("$t4", 0x1802, "$s0"); a.nop(1)  # '0' = 0x30
    a.lbu("$t5", 0x1802, "$s0"); a.nop(1)  # '1' = 0x31
    a.sb("$zero", 0x1803, "$s0")           # Clear BFRD

    a.li("$t6", 0x30444301); a.bne("$s3", "$t6", "t5_fail"); a.nop(1)
    a.li("$t6", 0x30);       a.bne("$t4", "$t6", "t5_fail"); a.nop(1)
    a.li("$t6", 0x31);       a.bne("$t5", "$t6", "t5_fail"); a.nop(1)

    # Pause CD drive (INT3 immediately stops drive in cd_top)
    a.sb("$zero", 0x1800, "$s0")
    a.li("$t0", 0x09); a.sb("$t0", 0x1801, "$s0")
    a.jal("cd_wait_int3"); a.nop(1)
    a.ori("$s7", "$s7", 0x20)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t5_fail")

    # -------------------------------------------------------------------------
    # Test 6 (Bit 6 = 0x40): MemCard 1 SPI read/write/readback on sector 0
    # -------------------------------------------------------------------------
    # Preloaded sector 0 pattern: byte[i] = (37*i + 19) & 0xFF -> [0]=0x13, [1]=0x38, [2]=0x5D, [3]=0x82
    a.li("$a0", 0); a.jal("mc_read_sec0"); a.nop(1)
    a.li("$t0", 0x825D3813); a.bne("$v0", "$t0", "t6_fail"); a.nop(1)

    # Write modified sector 0: byte[i] = (i ^ 0xA5)
    a.jal("mc_write_sec0"); a.nop(1)

    # Re-read sector 0 via MemCard SPI -> expect 0xA6A7A4A5
    a.jal("mc_read_sec0"); a.nop(1)
    a.addu("$s4", "$v0", "$zero")
    a.li("$t0", 0xA6A7A4A5); a.bne("$s4", "$t0", "t6_fail"); a.nop(1)
    a.ori("$s7", "$s7", 0x40)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t6_fail")

    # -------------------------------------------------------------------------
    # Test 7 (Bit 7 = 0x80): DMA6 OTC + GPU GP1 320x240 + DMA2 Linked-List scene
    # -------------------------------------------------------------------------
    a.lw("$t0", 0x10F0, "$s0"); a.li("$t1", 0x08000000); a.or_("$t0", "$t0", "$t1"); a.sw("$t0", 0x10F0, "$s0")
    a.li("$t0", 0x0000400C); a.sw("$t0", 0x10E0, "$s0")
    a.li("$t0", 0x00000004); a.sw("$t0", 0x10E4, "$s0")
    a.li("$t0", 0x11000002); a.sw("$t0", 0x10E8, "$s0")
    a.label("dma6_wait")
    a.lw("$t0", 0x10E8, "$s0"); a.li("$t1", 0x01000000); a.and_("$t2", "$t0", "$t1")
    a.bne("$t2", "$zero", "dma6_wait"); a.nop(1)
    a.lw("$t0", 0x400C, "$s1"); a.li("$t1", 0x00004008); a.bne("$t0", "$t1", "t7_fail"); a.nop(1)
    a.lw("$t0", 0x4000, "$s1"); a.li("$t1", 0x00FFFFFF); a.bne("$t0", "$t1", "t7_fail"); a.nop(1)

    a.sw("$zero", 0x1814, "$s0")
    a.li("$t0", 0x03000000); a.sw("$t0", 0x1814, "$s0")
    a.li("$t0", 0x04000002); a.sw("$t0", 0x1814, "$s0")
    a.li("$t0", 0x05000000); a.sw("$t0", 0x1814, "$s0")
    a.li("$t0", 0x06C60260); a.sw("$t0", 0x1814, "$s0")
    a.li("$t0", 0x07040010); a.sw("$t0", 0x1814, "$s0")
    a.li("$t0", 0x08000001); a.sw("$t0", 0x1814, "$s0")

    node1 = [0x07005020, 0xE3000000, 0xE40FF3FF, 0xE5000000, 0xE1000400, 0x02302010, 0x00000000, 0x00F00140]
    node2 = [0x0C005060, 0x600000F8, 0x00100010, 0x00580078, 0x6000F800, 0x001000B0, 0x00580078,
             0x60F80000, 0x00800010, 0x00580078, 0x6000F8F8, 0x008000B0, 0x00580078]
    node3 = [0x06FFFFFF, 0x300000F8, 0x003000A0, 0x0000F800, 0x00C00038, 0x00F80000, 0x00C00108]
    for base_off, words in ((0x5000, node1), (0x5020, node2), (0x5060, node3)):
        for idx, w in enumerate(words):
            a.li("$t0", w); a.sw("$t0", base_off + idx * 4, "$s1")

    a.lw("$t0", 0x10F0, "$s0"); a.li("$t1", 0x00000800); a.or_("$t0", "$t0", "$t1"); a.sw("$t0", 0x10F0, "$s0")
    a.li("$t0", 0x00005000); a.sw("$t0", 0x10A0, "$s0")
    a.sw("$zero", 0x10A4, "$s0")
    a.li("$t0", 0x01000401); a.sw("$t0", 0x10A8, "$s0")
    a.label("dma2_wait")
    a.lw("$t0", 0x10A8, "$s0"); a.li("$t1", 0x01000000); a.and_("$t2", "$t0", "$t1")
    a.bne("$t2", "$zero", "dma2_wait"); a.nop(1)

    a.li("$t1", 0x14000000)
    a.label("gpu_idle_wait")
    a.lw("$t0", 0x1814, "$s0"); a.nop(1); a.and_("$t2", "$t0", "$t1")
    a.bne("$t2", "$t1", "gpu_idle_wait"); a.nop(1)
    a.ori("$s7", "$s7", 0x80)
    a.sw("$s7", 0x0004, "$s1")
    a.label("t7_fail")

    # Drain CD Pause (0x09) INT2 response so cd_top FifoResponse is empty and SS_Idle_cd=1 for MemCard save
    a.li("$a0", 2); a.jal("cd_wait_irq"); a.nop(1)

    # -------------------------------------------------------------------------
    # Publish results at 0xA0000000..0xA0000018 & halt
    # -------------------------------------------------------------------------
    a.sw("$s7", 0x0004, "$s1")
    a.sw("$s5", 0x0008, "$s1")
    a.sw("$s6", 0x000C, "$s1")
    a.sw("$s3", 0x0014, "$s1")
    a.sw("$s4", 0x0018, "$s1")
    a.li("$t0", 0xD4505001)
    a.sw("$t0", 0x0000, "$s1")
    a.label("halt_loop")
    a.beq("$zero", "$zero", "halt_loop")
    a.nop(1)

    # =========================================================================
    # Subroutines
    # =========================================================================

    # KSEG0 I-Cache function
    a.label("icache_fn")
    a.ori("$v0", "$zero", 0)
    a.label("ic_loop")
    a.addu("$v0", "$v0", "$a0"); a.addiu("$a0", "$a0", -1)
    a.bne("$a0", "$zero", "ic_loop"); a.nop(1)
    a.jr("$ra"); a.nop(1)
    a.label("icache_fn_end")

    # poll_pad1 -> returns $v0 = (msb << 8) | lsb (or 0xDEAD if bad ID)
    a.label("poll_pad1")
    a.addiu("$sp", "$ra", 0)
    a.li("$t0", 0x0003); a.sh("$t0", 0x104A, "$s0")
    a.li("$a0", 0x01); a.jal("sio_xchg"); a.nop(1)
    a.li("$a0", 0x42); a.jal("sio_xchg"); a.nop(1)
    a.li("$t0", 0x41); a.bne("$v0", "$t0", "pad_bad"); a.nop(1)
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)
    a.li("$t0", 0x5A); a.bne("$v0", "$t0", "pad_bad"); a.nop(1)
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1); a.addu("$t4", "$v0", "$zero")
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)
    a.sll("$v0", "$v0", 8); a.or_("$v0", "$v0", "$t4")
    a.sh("$zero", 0x104A, "$s0")
    a.jr("$sp"); a.nop(1)
    a.label("pad_bad")
    a.sh("$zero", 0x104A, "$s0")
    a.li("$v0", 0xDEAD)
    a.jr("$sp"); a.nop(1)

    # sio_xchg($a0=tx) -> $v0=rx (with generous ~800-cycle inter-byte guard for MemCard DMA)
    a.label("sio_xchg")
    a.sb("$a0", 0x1040, "$s0")
    a.label("sio_wait_rx")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "sio_wait_rx"); a.nop(1)
    a.lbu("$v0", 0x1040, "$s0"); a.nop(1)
    emit_delay(a, "sio", 4)
    a.jr("$ra"); a.nop(1)

    # cd_wait_int3 -> calls cd_wait_irq(3)
    a.label("cd_wait_int3")
    a.ori("$a0", "$zero", 3)
    a.label("cd_wait_irq")
    a.addu("$t9", "$ra", "$zero")
    a.ori("$t0", "$zero", 1); a.sb("$t0", 0x1800, "$s0")
    a.label("cd_irq_poll")
    emit_delay(a, "cdirq", 48)
    a.lbu("$t1", 0x1803, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x1F)
    a.beq("$t1", "$zero", "cd_irq_poll"); a.nop(1)
    a.lbu("$t2", 0x1801, "$s0"); a.nop(1)  # consume response status
    a.ori("$t0", "$zero", 0x1F); a.sb("$t0", 0x1803, "$s0")
    a.sb("$zero", 0x1800, "$s0")
    emit_delay(a, "cdack", 12)
    a.bne("$t1", "$a0", "cd_irq_mismatch"); a.nop(1)
    a.jr("$t9"); a.nop(1)
    a.label("cd_irq_mismatch")
    a.li("$s7", 0xEE00)  # sentinel if unexpected CD IRQ
    a.jr("$t9"); a.nop(1)

    # mc_read_sec0 -> returns first 4 data bytes packed LE in $v0 (uses $sp=$ra, $k0=cnt, $k1=acc, $gp=xsum)
    a.label("mc_read_sec0")
    a.addu("$sp", "$ra", "$zero")
    a.li("$t0", 0x0003); a.sh("$t0", 0x104A, "$s0")
    for tx in (0x81, 0x52, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00):
        a.li("$a0", tx); a.jal("sio_xchg"); a.nop(1)
    a.ori("$k0", "$zero", 0)
    a.ori("$k1", "$zero", 0)
    a.ori("$gp", "$zero", 0)
    a.label("mcr_loop")
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)
    a.xor_("$gp", "$gp", "$v0")
    # Capture bytes 0..3 into $k1
    a.ori("$t2", "$zero", 0); a.bne("$k0", "$t2", "mcr_b1"); a.nop(1); a.or_("$k1", "$k1", "$v0")
    a.label("mcr_b1")
    a.ori("$t2", "$zero", 1); a.bne("$k0", "$t2", "mcr_b2"); a.nop(1); a.sll("$t3", "$v0", 8); a.or_("$k1", "$k1", "$t3")
    a.label("mcr_b2")
    a.ori("$t2", "$zero", 2); a.bne("$k0", "$t2", "mcr_b3"); a.nop(1); a.sll("$t3", "$v0", 16); a.or_("$k1", "$k1", "$t3")
    a.label("mcr_b3")
    a.ori("$t2", "$zero", 3); a.bne("$k0", "$t2", "mcr_nx"); a.nop(1); a.sll("$t3", "$v0", 24); a.or_("$k1", "$k1", "$t3")
    a.label("mcr_nx")
    a.addiu("$k0", "$k0", 1)
    a.li("$t0", 128); a.bne("$k0", "$t0", "mcr_loop"); a.nop(1)
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)  # checksum
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)  # end byte 0x47
    a.sh("$zero", 0x104A, "$s0")
    a.addu("$v0", "$k1", "$zero")
    a.jr("$sp"); a.nop(1)

    # mc_write_sec0 -> writes sector 0 with byte[i] = i ^ 0xA5
    a.label("mc_write_sec0")
    a.addu("$sp", "$ra", "$zero")
    a.li("$t0", 0x0003); a.sh("$t0", 0x104A, "$s0")
    for tx in (0x81, 0x57, 0x00, 0x00, 0x00, 0x00):
        a.li("$a0", tx); a.jal("sio_xchg"); a.nop(1)
    a.ori("$k0", "$zero", 0)
    a.ori("$gp", "$zero", 0)
    a.label("mcw_loop")
    a.xori("$a0", "$k0", 0xA5)
    a.xor_("$gp", "$gp", "$a0")
    a.jal("sio_xchg"); a.nop(1)
    a.addiu("$k0", "$k0", 1)
    a.li("$t0", 128); a.bne("$k0", "$t0", "mcw_loop"); a.nop(1)
    a.addu("$a0", "$gp", "$zero"); a.jal("sio_xchg"); a.nop(1)  # checksum
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)      # 0x5C
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)      # 0x5D
    a.ori("$a0", "$zero", 0); a.jal("sio_xchg"); a.nop(1)      # 0x47
    a.sh("$zero", 0x104A, "$s0")
    emit_delay(a, "mcwrdone", 20)
    a.jr("$sp"); a.nop(1)

    words = a.resolve()
    if len(words) > ROM_WORDS:
        raise ValueError(f"Phase D BIOS exceeded {ROM_WORDS} words: {len(words)}")
    while len(words) < ROM_WORDS:
        words.append(0)
    return words


def self_test(words: list[int]) -> None:
    assert len(words) == ROM_WORDS
    assert words[0] == 0x34170000
    assert 0xD4505001 in words or (((0x3C080000 | 0xD450) in words) and ((0x35080000 | 0x5001) in words))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--output", default="d_bios.hex")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    words = build_d_bios()
    self_test(words)
    if args.self_test:
        print(f"SELFTEST_OK words={len(words)}")
        return
    out = Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("".join(f"{w:08x}\n" for w in words))
    print(f"Generated Phase D BIOS ({len(words) * 4} bytes) -> {out}")


if __name__ == "__main__":
    main()
