#!/usr/bin/env python3
"""Open-source MIPS R3000A Mini-BIOS assembler & ROM generator for Phase C cold-boot verification.

Generates a self-contained BIOS ROM loaded at 0xBFC00000 (Bank 0 0x800000) that:
  Bit 0 (0x01): Main RAM (0xA0000400) & Scratchpad (0x1F800000) 32/16/8-bit R/W verification
  Bit 1 (0x02): Copy checksum routine to 0xA0001000 and call via KSEG0 (0x80001000 -> I-cache fill)
  Bit 2 (0x04): COP2 / GTE enable, IR1..3 load, SQR (sf=0), readback MAC1..3 (100, 400, 900)
  Bit 3 (0x08): Local SPU BRAM (c_spu_local @ 0x02000) FIFO write + DMA Ch4 readback to 0xA0003000
  Bit 4 (0x10): Joypad Port 1 digital controller poll (ID=0x41, Ready=0x5A, button state capture)
  Bit 5 (0x20): DMA Ch6 (OTC) reverse ordering table generation at 0x00004000..0x0000400C
  Bit 6 (0x40): GP1 320x240 display init + DMA Ch2 GPU Linked-List 3-node scene -> 320x240 RGB frame
Writes signature at 0xA0000000:
  [0] = 0xC01DB007 (magic)
  [1] = $s7        (0x0000007F if all 7 tests pass)
  [2] = pad_word   (0x0000BFD7 expected for Start|Right|Cross pressed)
  [3] = gte_sum    (0x00000578 = 1400)
"""
from __future__ import annotations

import argparse
from pathlib import Path

ROM_WORDS = 512  # 2 KiB = 256 x 64-bit SDRAM beats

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

    def pc(self) -> int:
        return self.base + len(self.words) * 4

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

    def or_(self, rd: str, rs: str, rt: str) -> None:
        self.emit(r_type(0x25, REG[rs], REG[rt], REG[rd]))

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

    def mfc0(self, rt: str, rd_num: int) -> None:
        self.emit((0x10 << 26) | (0x00 << 21) | (REG[rt] << 16) | ((rd_num & 0x1F) << 11))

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
            elif kind == "addr32":
                addr = self.base + t_idx * 4
                self.words[idx] |= (addr >> 16) & 0xFFFF
                self.words[idx + 1] |= addr & 0xFFFF
            else:
                raise ValueError(f"Unknown fixup kind: {kind}")
        return self.words


def build_mini_bios() -> list[int]:
    a = Asm(0xBFC00000)

    # $s7 = accumulated pass mask (expected 0x7F), $s5 = pad_word, $s6 = gte_sum
    a.ori("$s7", "$zero", 0)
    a.ori("$s5", "$zero", 0)
    a.ori("$s6", "$zero", 0)
    # KSEG1 IO base in $s0 = 0x1F800000 (Wait: KSEG1 IO is 0xBF800000? Let's use 0x1F800000 via KUSEG or 0xBF800000!)
    # Wait: in PSX, 0x1F800000 is KUSEG (valid) AND 0xBF800000 is KSEG1! Real BIOS uses 0xBF800000 or 0x1F800000.
    # Use 0x1F800000 cleanly: Scratchpad = 0x1F800000..0x1F8003FF, HW regs = 0x1F801000..0x1F801FFF!
    a.lui("$s0", 0x1F80)
    a.lui("$s1", 0xA000)  # KSEG1 uncached Main RAM base

    # Enable COP2 in CP0 Status ($12) right away so GTE is ready later
    a.li("$t0", 0x40000000)
    a.mtc0("$t0", 12)
    a.nop(3)

    # -------------------------------------------------------------------------
    # Test 0 (Bit 0 = 0x01): Main RAM (0xA0000400) & Scratchpad (0x1F800000)
    # -------------------------------------------------------------------------
    a.li("$t0", 0xA55A1234)
    a.sw("$t0", 0x0400, "$s1")
    a.li("$t1", 0xCAFE)
    a.sh("$t1", 0x0404, "$s1")
    a.li("$t2", 0x7E)
    a.sb("$t2", 0x0406, "$s1")

    a.lw("$t3", 0x0400, "$s1")
    a.nop(1)
    a.bne("$t3", "$t0", "t0_fail")
    a.nop(1)

    a.lhu("$t3", 0x0404, "$s1")
    a.nop(1)
    a.bne("$t3", "$t1", "t0_fail")
    a.nop(1)

    a.lbu("$t3", 0x0406, "$s1")
    a.nop(1)
    a.bne("$t3", "$t2", "t0_fail")
    a.nop(1)

    # Scratchpad 32b / 16b / 8b
    a.li("$t0", 0x12345678)
    a.sw("$t0", 0x0010, "$s0")
    a.sh("$t1", 0x0014, "$s0")
    a.sb("$t2", 0x0016, "$s0")
    a.lw("$t3", 0x0010, "$s0")
    a.nop(1)
    a.bne("$t3", "$t0", "t0_fail")
    a.nop(1)
    a.lhu("$t3", 0x0014, "$s0")
    a.nop(1)
    a.bne("$t3", "$t1", "t0_fail")
    a.nop(1)
    a.lbu("$t3", 0x0016, "$s0")
    a.nop(1)
    a.bne("$t3", "$t2", "t0_fail")
    a.nop(1)

    a.ori("$s7", "$s7", 0x01)
    a.label("t0_fail")

    # -------------------------------------------------------------------------
    # Test 1 (Bit 1 = 0x02): Copy loop routine to 0xA0001000 and call at 0x80001000 (I-cache fill)
    # -------------------------------------------------------------------------
    a.li_label("$t0", "icache_fn")
    a.li_label("$t1", "icache_fn_end")
    a.ori("$t2", "$s1", 0x1000)  # dst = 0xA0001000
    a.label("copy_ic_loop")
    a.lw("$t3", 0, "$t0")
    a.nop(1)
    a.sw("$t3", 0, "$t2")
    a.addiu("$t0", "$t0", 4)
    a.addiu("$t2", "$t2", 4)
    a.bne("$t0", "$t1", "copy_ic_loop")
    a.nop(1)

    a.li("$t4", 0x80001000)
    a.li("$a0", 5)
    a.jalr("$t4")
    a.nop(1)
    # Expected sum 5+4+3+2+1 = 15 (0x0F)
    a.li("$t0", 15)
    a.bne("$v0", "$t0", "t1_fail")
    a.nop(1)
    a.ori("$s7", "$s7", 0x02)
    a.label("t1_fail")

    # -------------------------------------------------------------------------
    # Test 2 (Bit 2 = 0x04): GTE SQR(10, 20, 30) -> MAC1..3 == 100, 400, 900
    # -------------------------------------------------------------------------
    a.li("$t0", 10)
    a.mtc2("$t0", 9)   # IR1
    a.li("$t0", 20)
    a.mtc2("$t0", 10)  # IR2
    a.li("$t0", 30)
    a.mtc2("$t0", 11)  # IR3
    a.nop(2)
    a.cop2_cmd(0x0A00428)  # SQR, sf=0, lm=0
    a.nop(6)
    a.mfc2("$t1", 25)  # MAC1 = 100
    a.mfc2("$t2", 26)  # MAC2 = 400
    a.mfc2("$t3", 27)  # MAC3 = 900
    a.nop(2)
    a.addu("$s6", "$t1", "$t2")
    a.addu("$s6", "$s6", "$t3")
    a.li("$t0", 1400)
    a.bne("$s6", "$t0", "t2_fail")
    a.nop(1)
    a.ori("$s7", "$s7", 0x04)
    a.label("t2_fail")

    # -------------------------------------------------------------------------
    # Test 3 (Bit 3 = 0x08): Local SPU BRAM (0x02000) FIFO write + DMA Ch4 readback
    # -------------------------------------------------------------------------
    a.li("$t0", 0xC000)
    a.sh("$t0", 0x1DAA, "$s0")  # SPUCNT = on, transfer off
    a.li("$t0", 0x0400)
    a.sh("$t0", 0x1DA6, "$s0")  # SPU_TRANSFERADDR = 0x0400 (byte addr 0x02000 in c_spu_local)
    # Push 8 distinct halfwords to SPU FIFO (0x1F801DA8)
    a.li("$t1", 0x1122); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0x3344); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0x5566); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0x7788); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0x99AA); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0xBBCC); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0xDDEE); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t1", 0xFF00); a.sh("$t1", 0x1DA8, "$s0")
    a.li("$t0", 0xC010)
    a.sh("$t0", 0x1DAA, "$s0")  # SPUCNT = Manual Write
    # Wait ~1200 clk1x cycles for SPU FSM to commit all 8 halfwords to c_spu_local
    a.li("$t0", 400)
    a.label("spu_wr_wait")
    a.addiu("$t0", "$t0", -1)
    a.bne("$t0", "$zero", "spu_wr_wait")
    a.nop(1)

    # Set SPU_TRANSFERADDR back to 0x0400 and enable DMA read mode (0xC030)
    a.li("$t0", 0xC000)
    a.sh("$t0", 0x1DAA, "$s0")
    a.li("$t0", 0x0400)
    a.sh("$t0", 0x1DA6, "$s0")
    a.li("$t0", 0xC030)
    a.sh("$t0", 0x1DAA, "$s0")

    # Poll SPUSTAT (0x1F801DAE) bit 8 (0x0100 = FifoOut_NearFull / DMA read ready)
    a.li("$t4", 4000)
    a.label("spu_rd_ready")
    a.lhu("$t1", 0x1DAE, "$s0")
    a.addiu("$t4", "$t4", -1)
    a.andi("$t2", "$t1", 0x0100)
    a.bne("$t2", "$zero", "spu_rd_go")
    a.nop(1)
    a.bne("$t4", "$zero", "spu_rd_ready")
    a.nop(1)
    a.beq("$zero", "$zero", "t3_fail")
    a.nop(1)

    a.label("spu_rd_go")
    # Enable DMA Ch4 (bit 19 = 0x00080000) in DPCR (0x1F8010F0)
    a.lw("$t0", 0x10F0, "$s0")
    a.li("$t1", 0x00080000)
    a.or_("$t0", "$t0", "$t1")
    a.sw("$t0", 0x10F0, "$s0")
    # Configure DMA Ch4: MADR = 0x00003000, BCR = 0x00010004 (1 block of 4 words), CHCR = 0x01000200
    a.li("$t0", 0x00003000); a.sw("$t0", 0x10C0, "$s0")
    a.li("$t0", 0x00010004); a.sw("$t0", 0x10C4, "$s0")
    a.li("$t0", 0x01000200); a.sw("$t0", 0x10C8, "$s0")
    # Wait for CHCR bit 24 == 0
    a.label("dma4_wait")
    a.lw("$t0", 0x10C8, "$s0")
    a.li("$t1", 0x01000000)
    a.emit(r_type(0x24, REG["$t0"], REG["$t1"], REG["$t2"]))  # and $t2, $t0, $t1
    a.bne("$t2", "$zero", "dma4_wait")
    a.nop(1)

    # Verify all 4 32-bit words at 0xA0003000..0xA000300C
    a.lw("$t0", 0x3000, "$s1"); a.li("$t1", 0x33441122); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)
    a.lw("$t0", 0x3004, "$s1"); a.li("$t1", 0x77885566); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)
    a.lw("$t0", 0x3008, "$s1"); a.li("$t1", 0xBBCC99AA); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)
    a.lw("$t0", 0x300C, "$s1"); a.li("$t1", 0xFF00DDEE); a.bne("$t0", "$t1", "t3_fail"); a.nop(1)

    a.li("$t0", 0xC000)
    a.sh("$t0", 0x1DAA, "$s0")
    a.ori("$s7", "$s7", 0x08)
    a.label("t3_fail")

    # -------------------------------------------------------------------------
    # Test 4 (Bit 4 = 0x10): Digital Joypad Port 1 Poll
    # -------------------------------------------------------------------------
    a.li("$t0", 0x0040); a.sh("$t0", 0x104A, "$s0")  # JOY_CTRL = reset
    a.nop(4)
    a.li("$t0", 0x000D); a.sh("$t0", 0x1048, "$s0")  # JOY_MODE = 0x000D
    a.li("$t0", 0x0088); a.sh("$t0", 0x104E, "$s0")  # JOY_BAUD = 0x0088
    a.li("$t0", 0x0003); a.sh("$t0", 0x104A, "$s0")  # Select Port 1 + TX Enable

    # Byte 0: send 0x01
    a.li("$t0", 0x01); a.sb("$t0", 0x1040, "$s0")
    a.label("pad_rx0")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "pad_rx0"); a.nop(1)
    a.lbu("$zero", 0x1040, "$s0"); a.nop(1)
    a.li("$t2", 220)
    a.label("pad_w0"); a.addiu("$t2", "$t2", -1); a.bne("$t2", "$zero", "pad_w0"); a.nop(1)

    # Byte 1: send 0x42 -> expect ID 0x41
    a.li("$t0", 0x42); a.sb("$t0", 0x1040, "$s0")
    a.label("pad_rx1")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "pad_rx1"); a.nop(1)
    a.lbu("$t3", 0x1040, "$s0"); a.nop(1)
    a.li("$t0", 0x41); a.bne("$t3", "$t0", "t4_fail"); a.nop(1)
    a.li("$t2", 220)
    a.label("pad_w1"); a.addiu("$t2", "$t2", -1); a.bne("$t2", "$zero", "pad_w1"); a.nop(1)

    # Byte 2: send 0x00 -> expect 0x5A
    a.sb("$zero", 0x1040, "$s0")
    a.label("pad_rx2")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "pad_rx2"); a.nop(1)
    a.lbu("$t3", 0x1040, "$s0"); a.nop(1)
    a.li("$t0", 0x5A); a.bne("$t3", "$t0", "t4_fail"); a.nop(1)
    a.li("$t2", 220)
    a.label("pad_w2"); a.addiu("$t2", "$t2", -1); a.bne("$t2", "$zero", "pad_w2"); a.nop(1)

    # Byte 3: send 0x00 -> button LSB
    a.sb("$zero", 0x1040, "$s0")
    a.label("pad_rx3")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "pad_rx3"); a.nop(1)
    a.lbu("$t4", 0x1040, "$s0"); a.nop(1)
    a.li("$t2", 220)
    a.label("pad_w3"); a.addiu("$t2", "$t2", -1); a.bne("$t2", "$zero", "pad_w3"); a.nop(1)

    # Byte 4: send 0x00 -> button MSB
    a.sb("$zero", 0x1040, "$s0")
    a.label("pad_rx4")
    a.lhu("$t1", 0x1044, "$s0"); a.nop(1); a.andi("$t1", "$t1", 0x02)
    a.beq("$t1", "$zero", "pad_rx4"); a.nop(1)
    a.lbu("$t5", 0x1040, "$s0"); a.nop(1)
    a.sh("$zero", 0x104A, "$s0")  # Deselect Port 1

    a.sll("$t5", "$t5", 8)
    a.or_("$s5", "$t5", "$t4")
    a.li("$t0", 0xBFD7)
    a.bne("$s5", "$t0", "t4_fail")
    a.nop(1)
    a.ori("$s7", "$s7", 0x10)
    a.label("t4_fail")

    # -------------------------------------------------------------------------
    # Test 5 (Bit 5 = 0x20): DMA Ch6 (OTC) reverse ordering table at 0x00004000..400C
    # -------------------------------------------------------------------------
    a.lw("$t0", 0x10F0, "$s0")
    a.li("$t1", 0x08000000)  # Enable Ch6
    a.or_("$t0", "$t0", "$t1")
    a.sw("$t0", 0x10F0, "$s0")
    a.li("$t0", 0x0000400C); a.sw("$t0", 0x10E0, "$s0")
    a.li("$t0", 0x00000004); a.sw("$t0", 0x10E4, "$s0")
    a.li("$t0", 0x11000002); a.sw("$t0", 0x10E8, "$s0")
    a.label("dma6_wait")
    a.lw("$t0", 0x10E8, "$s0")
    a.li("$t1", 0x01000000)
    a.emit(r_type(0x24, REG["$t0"], REG["$t1"], REG["$t2"]))
    a.bne("$t2", "$zero", "dma6_wait")
    a.nop(1)

    a.lw("$t0", 0x400C, "$s1"); a.li("$t1", 0x00004008); a.bne("$t0", "$t1", "t5_fail"); a.nop(1)
    a.lw("$t0", 0x4008, "$s1"); a.li("$t1", 0x00004004); a.bne("$t0", "$t1", "t5_fail"); a.nop(1)
    a.lw("$t0", 0x4004, "$s1"); a.li("$t1", 0x00004000); a.bne("$t0", "$t1", "t5_fail"); a.nop(1)
    a.lw("$t0", 0x4000, "$s1"); a.li("$t1", 0x00FFFFFF); a.bne("$t0", "$t1", "t5_fail"); a.nop(1)
    a.ori("$s7", "$s7", 0x20)
    a.label("t5_fail")

    # -------------------------------------------------------------------------
    # Test 6 (Bit 6 = 0x40): GP1 Display Init (320x240) + DMA Ch2 Linked-List Scene
    # -------------------------------------------------------------------------
    a.sw("$zero", 0x1814, "$s0")              # GP1(0x00): Soft Reset
    a.li("$t0", 0x03000000); a.sw("$t0", 0x1814, "$s0")  # GP1(0x03): Display On
    a.li("$t0", 0x04000002); a.sw("$t0", 0x1814, "$s0")  # GP1(0x04): DMA CPU->GP0
    a.li("$t0", 0x05000000); a.sw("$t0", 0x1814, "$s0")  # GP1(0x05): VRAM start (0,0)
    a.li("$t0", 0x06C60260); a.sw("$t0", 0x1814, "$s0")  # GP1(0x06): Horiz range 320 px
    a.li("$t0", 0x07040010); a.sw("$t0", 0x1814, "$s0")  # GP1(0x07): Vert range 240 lines
    a.li("$t0", 0x08000001); a.sw("$t0", 0x1814, "$s0")  # GP1(0x08): 320x240 15bpp NTSC progressive

    # Build 3-node GPU Linked-List packet chain at 0xA0005000 (phys 0x00005000)
    # Node 1 @ 0x005000 -> 0x005020 (7 words: draw env + 320x240 background fill)
    node1 = [
        0x07005020,
        0xE3000000,  # Draw TL (0,0)
        0xE40FF3FF,  # Draw BR (1023,511)
        0xE5000000,  # Draw offset (0,0)
        0xE1000400,  # Draw mode: dfe=1
        0x02302010,  # Fill VRAM R=0x10, G=0x20, B=0x30
        0x00000000,  # (0, 0)
        0x00F00140,  # 320x240
    ]
    for i, w in enumerate(node1):
        a.li("$t0", w)
        a.sw("$t0", 0x5000 + i * 4, "$s1")

    # Node 2 @ 0x005020 -> 0x005060 (12 words: 4 colored quadrant rects)
    node2 = [
        0x0C005060,
        0x600000F8, 0x00100010, 0x00580078,  # Red
        0x6000F800, 0x001000B0, 0x00580078,  # Green
        0x60F80000, 0x00800010, 0x00580078,  # Blue
        0x6000F8F8, 0x008000B0, 0x00580078,  # Yellow
    ]
    for i, w in enumerate(node2):
        a.li("$t0", w)
        a.sw("$t0", 0x5020 + i * 4, "$s1")

    # Node 3 @ 0x005060 -> end 0xFFFFFF (6 words: Gouraud shaded RGB triangle)
    node3 = [
        0x06FFFFFF,
        0x300000F8, 0x003000A0,  # Red top (160,48)
        0x0000F800, 0x00C00038,  # Green bottom-left (56,192)
        0x00F80000, 0x00C00108,  # Blue bottom-right (264,192)
    ]
    for i, w in enumerate(node3):
        a.li("$t0", w)
        a.sw("$t0", 0x5060 + i * 4, "$s1")

    # Enable DMA Ch2 in DPCR (0x00000800) and launch Linked-List DMA
    a.lw("$t0", 0x10F0, "$s0")
    a.li("$t1", 0x00000800)
    a.or_("$t0", "$t0", "$t1")
    a.sw("$t0", 0x10F0, "$s0")

    a.li("$t0", 0x00005000); a.sw("$t0", 0x10A0, "$s0")
    a.sw("$zero", 0x10A4, "$s0")
    a.li("$t0", 0x01000401); a.sw("$t0", 0x10A8, "$s0")

    a.label("dma2_wait")
    a.lw("$t0", 0x10A8, "$s0")
    a.li("$t1", 0x01000000)
    a.emit(r_type(0x24, REG["$t0"], REG["$t1"], REG["$t2"]))
    a.bne("$t2", "$zero", "dma2_wait")
    a.nop(1)

    # Wait until GPUSTAT bits 28 & 26 (ready for DMA + ready for cmd) are both 1
    a.li("$t1", 0x14000000)
    a.label("gpu_idle_wait")
    a.lw("$t0", 0x1814, "$s0")
    a.nop(1)
    a.emit(r_type(0x24, REG["$t0"], REG["$t1"], REG["$t2"]))
    a.bne("$t2", "$t1", "gpu_idle_wait")
    a.nop(1)

    a.ori("$s7", "$s7", 0x40)

    # -------------------------------------------------------------------------
    # Write completion signature to 0xA0000000..0xA000000C & halt
    # -------------------------------------------------------------------------
    a.sw("$s7", 0x0004, "$s1")
    a.sw("$s5", 0x0008, "$s1")
    a.sw("$s6", 0x000C, "$s1")
    a.li("$t0", 0xC01DB007)
    a.sw("$t0", 0x0000, "$s1")  # Write magic last after results are visible

    a.label("halt_loop")
    a.beq("$zero", "$zero", "halt_loop")
    a.nop(1)

    # -------------------------------------------------------------------------
    # Relocatable I-Cache Checksum Subroutine (copied to 0xA0001000, run at 0x80001000)
    # Computes sum(1..$a0) -> $v0
    # -------------------------------------------------------------------------
    a.label("icache_fn")
    a.ori("$v0", "$zero", 0)
    a.label("ic_loop")
    a.addu("$v0", "$v0", "$a0")
    a.addiu("$a0", "$a0", -1)
    a.bne("$a0", "$zero", "ic_loop")
    a.nop(1)
    a.jr("$ra")
    a.nop(1)
    a.label("icache_fn_end")

    words = a.resolve()
    if len(words) > ROM_WORDS:
        raise ValueError(f"Mini-BIOS exceeded {ROM_WORDS} words: {len(words)}")
    while len(words) < ROM_WORDS:
        words.append(0)
    return words


def self_test(words: list[int]) -> None:
    assert len(words) == ROM_WORDS
    assert words[0] != 0
    # First instruction initializes $s7 = 0: ori $s7, $zero, 0 -> 0x34170000
    assert words[0] == 0x34170000, f"Unexpected entry word0: {words[0]:08x}"
    assert 0xC01DB007 in words or (
        ((0x3C080000 | 0xC01D) in words) and ((0x35080000 | 0xB007) in words)
    ), "Completion signature constant missing"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "-o", "--output",
        default=str(Path(__file__).resolve().parents[2] / "build" / "phase-c" / "mini_bios.hex"),
    )
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    words = build_mini_bios()
    self_test(words)
    if args.self_test:
        print(f"SELFTEST_OK words={len(words)}")
        return

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("".join(f"{w:08x}\n" for w in words))
    print(f"Generated Mini-BIOS ROM ({len(words) * 4} bytes) at {out_path}")


if __name__ == "__main__":
    main()
