#!/usr/bin/env python3
"""Extract the left-edge comparison and its replacement for a synthesis experiment."""
import argparse
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from prepare import DEFAULT, verify
from specialize import signed_clip


def generate(source):
    verify(source)
    raw = (source / "rtl/gpu_poly.vhd").read_text()
    if not (re.search(r"signal xStart\s*: signed\(44 downto 0\)", raw) and
            re.search(r"drawingAreaRight\s*: in  unsigned\(9 downto 0\)", raw)):
        raise ValueError("Unexpected coordinate types")

    def expression(text):
        check, = re.findall(r"if \((to_integer\(xStart\(43 downto 32\)\) > .*?)\) then", text)
        return check

    return f"""-- Synthesis-only differential test of the two comparison expressions.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity b1_clip is
  port (x : in signed(11 downto 0);
        right_edge : in unsigned(9 downto 0);
        original, revised : out std_logic);
end entity;

architecture rtl of b1_clip is
  signal xStart : signed(44 downto 0);
  signal drawingAreaRight : unsigned(9 downto 0);
begin
  xStart <= x(11) & x & x"00000000";
  drawingAreaRight <= right_edge;
  process(all)
  begin
    original <= '0';
    revised <= '0';
    if ({expression(raw)}) then original <= '1'; end if;
    if ({expression(signed_clip(raw))}) then revised <= '1'; end if;
  end process;
end architecture;
"""


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source", type=Path, default=DEFAULT)
    print(generate(p.parse_args().source), end="")
