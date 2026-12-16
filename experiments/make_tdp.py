#!/usr/bin/env python3
"""Emit write-through dual-clock RAMs with no priority between clock domains."""

from pathlib import Path
import re

names = re.findall(
    r"^module .*# \\(dpram_Brtl_L\w+?_(\d+)_(\d+))$", Path("psx.il").read_text(), re.M
)
print(len(names), "dual-port RAM variants")
assert len(names) == 23, "Expected 23 dual-port RAM variants"
with open("tdp.v", "w") as f:
    for name, aw, dw in names:
        print(
            f"""module {name} (
  input clock_a, clken_a, wren_a, clock_b, clken_b, wren_b,
  input [{aw}-1:0] address_a, address_b,
  input [{dw}-1:0] data_a, data_b,
  output reg [{dw}-1:0] q_a, q_b
);
  reg [{dw}-1:0] ram[0:{2**int(aw)-1}];
  initial $readmemh("zero_{aw}.hex",ram);""",
            file=f,
        )
        Path(f"zero_{aw}.hex").write_text("0\n" * (2 ** int(aw)))
        for port in ["a", "b"]:
            print(
                f"""  always @(posedge clock_{port}) if (clken_{port}) begin
    if (wren_{port}) begin
      ram[address_{port}] <= data_{port};
      q_{port} <= data_{port};
    end else q_{port} <= ram[address_{port}];
  end""",
                file=f,
            )
        print("endmodule", file=f)
