#!/usr/bin/env python3
"""Generate a fixed option set for a second, flattened, out-of-context estimate."""

from pathlib import Path
import re

signals = Path("psx.il").read_text().split("# \\psx_mister\n", 1)[1].split("\nend\n", 1)[0]
one = set("""SPUon SPUSDRAM videoout_on pauseOnCDSlow
             PadPortEnable1 PadPortDigital1 PadPortEnable2 PadPortDigital2""".split())
inputs = re.compile(
    r"clk\w+|reset|pause|errorOn|cdslowOn|isPal|region|biosregion|hasCD|LIDopen|"
    r"ram_.*|cache_.*|dma_.*|DDRAM_.*|spuram_.*|trackinfo_.*|cd_hps_.*|"
    r"memcard1_.*|memcard_save|Key.*"
)
ignored = re.compile(
    r"cheat.*|.*snac.*|memcard2_.*|Rumble.*|padMode|.*state.*|"
    r"video_fb.*|video_frameindex|cd_hps_lba_sim",
    re.I,
)
pins, mapping = [], []
for line in signals.splitlines():
    match = re.match(r"  wire (?:width (\d+) )?(input|output) \d+ ", line)
    if not match:
        continue
    width, direction = int(match[1] or "1"), match[2]
    name = line.split()[-1].removeprefix("\\")
    value = name
    if direction == "input" and not inputs.fullmatch(name):
        value = f"{width}'d{int(name in one)}"
    elif direction == "output" and ignored.fullmatch(name):
        value = ""
    if value == name:
        pins.append(f"{direction} [{width-1}:0] {name}")
    mapping.append(f".{name}({value})")
assert len(mapping) == 259, "Unexpected psx_mister port list"
assert all(f".{pin}(1'd1)" in mapping for pin in one)
Path("profile.v").write_text(
    "module profile(\n"
    + ",\n".join(pins)
    + "\n);\npsx_mister dut(\n"
    + ",\n".join(mapping)
    + "\n);\nendmodule\n"
)

# Keep the visible CD lookup handshake. Replace the three CD response inputs
# and all SPU memory pins with actual nets to the two storage probes.
outer = []
internal = []
connections = []
for pin in pins:
    direction, width, name = pin.split()
    if name.startswith("spuram_") or name in {"cd_hps_ack", "cd_hps_write", "cd_hps_data"}:
        internal.append(f"wire {width} {name};")
    else:
        outer.append(pin)
    connections.append(f".{name}({name})")
assert len(internal) == 10
outer += [
    "input dma_clk, dma_write",
    "input [15:0] wr_word, wr_data",
    "input hit",
    "input [4:0] slot",
]
Path("with_buffers.v").write_text(
    "module with_buffers(\n"
    + ",\n".join(outer)
    + "\n);\n"
    + "\n".join(internal)
    + "\nprofile subsystem(\n"
    + ",\n".join(connections)
    + """
);
spu_local spu_store(
  .clk1x(clk1x), .reset(reset), .spuram_Adr(spuram_Adr),
  .spuram_dataWrite(spuram_dataWrite), .spuram_be(spuram_be),
  .spuram_rnw(spuram_rnw), .spuram_ena(spuram_ena),
  .spuram_dataRead(spuram_dataRead), .spuram_done(spuram_done)
);
cd_local cd_store(
  .dma_clk(dma_clk), .dma_write(dma_write), .wr_word(wr_word), .wr_data(wr_data),
  .clk1x(clk1x), .reset(reset), .cd_hps_req(cd_hps_req), .hit(hit), .slot(slot),
  .cd_hps_ack(cd_hps_ack), .cd_hps_write(cd_hps_write), .cd_hps_data(cd_hps_data)
);
endmodule
"""
)
