"""Transfer the coherent scanline request with one synchronized toggle."""
import re

DECLARATIONS = """   -- Only the per-line request crosses into the VRAM domain.
   signal videoout_request_s2 : std_logic := '0';
   signal videoout_request_s1 : std_logic := '0';
   signal b1_line_tag         : std_logic := '0';
   signal b1_line_seen        : std_logic := '0';
   signal b1_line_width       : unsigned(9 downto 0) := (others => '0');
   signal b1_line_capture     : unsigned(19 downto 0) := (others => '0');
   attribute DONT_TOUCH : string;
   attribute DONT_TOUCH of b1_line_capture : signal is "TRUE";
"""

RECEIVER = """         videoout_request_s1 <= b1_line_tag;
         videoout_request_s2 <= videoout_request_s1;
         b1_line_seen <= videoout_request_s2;
         if b1_line_seen /= videoout_request_s2 then
            -- Sample after two complete receiver periods. Data arrives within
            -- 8 ns and the next line is at least 3406 source clocks away.
            b1_line_capture <= videoout_request.fetch & b1_line_width & videoout_request.lineInNext;
            -- synthesis translate_off
            assert videoout_request.lineInNext'stable(8 ns) and videoout_request.fetch'stable(8 ns)
               and b1_line_width'stable(8 ns) report "Unstable line payload" severity failure;
            -- synthesis translate_on
         end if;
"""

OUTPUTS = """   videoout_request_2x.fetch      <= b1_line_capture(19);
   videoout_request_2x.fetchsize  <= b1_line_capture(18 downto 9);
   videoout_request_2x.lineInNext <= b1_line_capture(8 downto 0);
   -- xpos and lineDisp are consumed only on videoout_request_vid.
   videoout_request_2x.xpos       <= 0;
   videoout_request_2x.lineDisp   <= (others => '0');

   -- synthesis translate_off
   process
      variable previous : time := 0 ns;
   begin
      wait on b1_line_tag;
      assert previous=0 ns or now-previous>=60 ns report "Line events too close" severity failure;
      previous := now;
   end process;
   -- synthesis translate_on
"""


def bridge(text):
    """Use only the single, registered end-of-line transition of the pinned GPU."""
    if ("signal htotal                       : integer range 3406 to 3413;" not in text
        or text.count("videoout_request.lineInNext <=") != 2 or text.count("videoout_request.fetch      <=") != 4
        or text.count("nextLineCalcSaved <= nextLineCalc;") != 1):
        raise ValueError("Unexpected line cadence or payload assignments")
    source = "               nextLineCalcSaved <= nextLineCalc;"
    first = text.index("               nextHCount <= htotal;")
    last = text.index("            if (softReset = '1') then", first)
    for pin in ("lineInNext", "fetch"):
        if not all(first < m.start() < last for m in re.finditer(r"videoout_request\." + pin + r"\s*<=", text)):
            raise ValueError(f"{pin} is no longer a registered line signal")
    text = text.replace(source, source + """
               b1_line_tag <= not b1_line_tag;
               b1_line_width <= to_unsigned(xmax, 10);""")
    text, count = re.subn(r"^   signal videoout_request_s2[^\n]*\n   signal videoout_request_s1[^\n]*\n",
                          DECLARATIONS, text, flags=re.M)
    if count != 1:
        raise ValueError("Original CDC declarations missing")
    text, count = re.subn(r"^         videoout_request_s1  <= videoout_request;[^\n]*\n"
                          r"         videoout_request_s2  <= videoout_request_s1;[^\n]*\n"
                          r"         videoout_request_2x  <= videoout_request_s2;[^\n]*\n",
                          RECEIVER, text, flags=re.M)
    if count != 1:
        raise ValueError("Original line sampling missing")
    return text.replace("   -- video timing\n", OUTPUTS + "\n   -- video timing\n", 1)


def check_consumer(text):
    fields = set(re.findall(r"videoout_request_clk2x\.(\w+)", text))
    if fields != {"fetch", "fetchsize", "lineInNext"}:
        raise ValueError(f"Unexpected VRAM request fields: {fields}")
