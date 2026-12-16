#!/usr/bin/env python3
"""Translate the pinned VHDL for the GHDL synthesis front end in a scratch directory."""

import pathlib
import re

gpu = pathlib.Path("../psx/rtl/gpu_videoout.vhd").read_text()
for i, src in enumerate(("Gun1Y_screen", "Gun2Y_screen", "videoout_request_clkvid.lineDisp")):
    signal = f"bounded_y{i}"
    gpu = gpu.replace(f"=> to_integer({src}),", f"=> {signal},")
    gpu = gpu.replace(
        "\nbegin ",
        f"\n   signal {signal} : integer range 0 to 1023;\nbegin \n   {signal} <= to_integer({src});",
        1,
    )
pathlib.Path("gpu_videoout.vhd").write_text(gpu)

rtl = pathlib.Path("../psx/rtl")
sim = pathlib.Path("../psx/sim/system/src/mem")
f = "export.vhd"
pathlib.Path(f).write_text(
    re.sub(r"^\s*signal regs\s+: tExportRegs;", "", (rtl / f).read_text(), flags=re.M)
)
for f in ["gpu_poly.vhd", "mdec.vhd"]:
    src = (rtl / f).read_text().replace("abs(", "int_magnitude(")
    src = src.replace(
        "\nbegin ",
        """
  function int_magnitude(i:integer) return integer is
  begin
     if i < 0 then return -i; else return i; end if;
  end function;
begin """,
        1,
    )
    pathlib.Path(f).write_text(src)
f = "joypad_pad.vhd"
s = (rtl / f).read_text()
u = "case rumblecount is\n"
for i in range(6):
    part = f"portStates(portNr).dsRumbleConfig({i*8+7} downto {i*8})"
    u += f"when {i} => receiveBuffer <= {part}; {part} <= transmitValue;\n"
u += "end case;"
s = re.sub(
    r"receiveBuffer\s+<= portStates\(portNr\).dsRumbleConfig\(.*\n.*dsRumbleConfig\(.*;", u, s
)
pathlib.Path(f).write_text(s)
d = (sim / "dpram.vhd").read_text()
d = d[: d.index("architecture rtl of dpram_dif is")]
d += """
architecture banked of dpram_dif is
begin
  same_width: if data_width_a = data_width_b generate
     mem_same: entity work.dpram generic map(addr_width_a,data_width_a)
       port map(clock_a, clken_a, address_a, data_a, wren_a, q_a, clock_b, clken_b, address_b, data_b, wren_b, q_b);
  end generate;
"""
for big, small in [("a", "b"), ("b", "a")]:
    d += f"""
  wide_{big}: if data_width_{big} > data_width_{small} generate
    constant banks : integer := data_width_{big} / data_width_{small};
    constant shift : integer := addr_width_{small} - addr_width_{big};
    constant width : integer := data_width_{small};
    type lanes is array(0 to banks-1) of std_logic_vector(width-1 downto 0);
    signal outputs : lanes;
    signal index_in, index_out: integer range 0 to banks-1;
  begin
    index_in <= to_integer(unsigned(address_{small}(shift-1 downto 0)));
    process(clock_{small})
    begin
      if rising_edge(clock_{small}) and clken_{small}='1' then index_out <= index_in; end if;
    end process;
    q_{small} <= outputs(index_out);
    gen: for k in 0 to banks-1 generate
      signal wr: std_logic;
    begin
      wr <= wren_{small} when k=index_in else '0';
      bank: entity work.dpram generic map(addr_width_{big}, width)
        port map(clock_{big},clken_{big},address_{big},data_{big}(width*(k+1)-1 downto width*k),wren_{big},q_{big}(width*(k+1)-1 downto width*k),
          clock_{small},clken_{small},address_{small}(addr_width_{small}-1 downto shift),data_{small},wr,outputs(k));
    end generate;
  end generate;
"""
d += "end architecture;\n"
pathlib.Path("dpram.vhd").write_text(d)
fields = {
    "start": "out std_logic",
    "dividend": "out signed(44 downto 0)",
    "divisor": "out signed(24 downto 0)",
    "done": "in std_logic",
    "quotient": "in signed(44 downto 0)",
    "remainder": "in signed(24 downto 0)",
}
for f in ("gpu_line.vhd", "gpu_poly.vhd"):
    s = (rtl / f if f.startswith("gpu_line") else pathlib.Path(f)).read_text()
    s = re.sub(
        r"(div[1-6])\s+: inout div_type;",
        lambda m: "\n".join(f"{m[1]}_{field} : {kind};" for field, kind in fields.items()),
        s,
    )
    s = re.sub(r"(div[1-6])\.", r"\1_", s)
    pathlib.Path(f).write_text(s)
f = "gpu.vhd"
s = (rtl / f).read_text()
s = re.sub(
    r"(div[1-6])\s+=> ((?:line|poly)_div\(\d\)),",
    lambda m: "\n".join(f"{m[1]}_{field} => {m[2]}.{field}," for field in fields),
    s,
)
pathlib.Path(f).write_text(s)
