#!/usr/bin/env python3
"""Proposed SDRAM map for R4..R6. Addresses are bytes unless named word_address.

This executable specification covers normal RAM, BIOS, optional EXE staging,
direct VRAM, virtual cards and a future four-slot snapshot area. It deliberately
rejects unused DDR3 windows. This is not a pin-level controller.
"""

from dataclasses import dataclass

KIB = 1024
MIB = 1024 * KIB
BANK = 16 * MIB
ROW = 2048
SDRAM_BYTES = 4 * BANK


@dataclass(frozen=True)
class Region:
    name: str
    logical: int
    physical: int
    size: int


MAIN = (
    Region("ram", 0, 0, 2 * MIB),
    Region("bios_slots", 8 * MIB, 8 * MIB, 4 * 512 * KIB),
    Region("exe", 16 * MIB, 36 * MIB, 8 * MIB),
)
DDR = (
    Region("vram", 0x30000000, BANK, MIB),
    Region("card1", 0x30100000, 2 * BANK, 128 * KIB),
    Region("card2", 0x30200000, 2 * BANK + 128 * KIB, 128 * KIB),
    Region("states", 0x3E000000, 3 * BANK, 4 * 4 * MIB),
)


def translate(regions, address, length):
    """The main port already applies the two-MiB mirror in psx_top."""
    if length <= 0:
        raise ValueError("Invalid byte length")
    for r in regions:
        if r.logical <= address and address + length <= r.logical + r.size:
            return r.physical + address - r.logical
    raise ValueError("Access outside enabled window")


def ddr_to_sdr(word_address, beats, *, states_enabled=False):
    """psx_mister.DDRAM_ADDR counts 64-bit words. One beat holds eight bytes."""
    if not 1 <= beats <= 255:
        raise ValueError("Invalid burst length")
    return translate(DDR if states_enabled else DDR[:-1], word_address * 8, beats * 8)


def decode(address):
    """Return bank, row, column and byte lane for the x16 MEGA65 part."""
    if not 0 <= address < SDRAM_BYTES:
        raise ValueError("Address outside SDRAM")
    bank, offset = divmod(address, BANK)
    row, offset = divmod(offset, ROW)
    column, lane = divmod(offset, 2)
    return bank, row, column, lane


def split_read(address, length, quantum=128):
    """Bound each logical service fragment by scheduling quantum and row.

    Fragments may require more than one physical BL4 command.
    """
    if address % 2 or length % 2 or length <= 0 or quantum % 2 or quantum < 2:
        raise ValueError("Expected aligned halfwords")
    decode(address)
    decode(address + length - 1)
    while length:
        size = min(length, quantum, ROW - address % ROW)
        yield address, size
        address += size
        length -= size


def write_lanes(address, value, enables):
    """Convert one aligned GPU write to x16 words and active-high DQM masks."""
    if address % 8 or not 0 <= value < 2**64 or not 0 <= enables < 256:
        raise ValueError("Invalid write address, data or byte enables")
    decode(address)
    for i in range(4):
        payload = (value >> (16 * i)) & 0xFFFF
        mask = (~(enables >> (2 * i))) & 3
        yield address + 2 * i, payload, mask
