"""Keep a complete GP1 register image for each synchronized source epoch."""

ORIGINAL_DECL = """   signal videoout_settings_s2 : tvideoout_settings;
   signal videoout_settings_s1 : tvideoout_settings;"""

ORIGINAL_INPUT = """         videoout_settings_s2 <= videoout_settings_1x;
         videoout_settings_s1 <= videoout_settings_s2;
         videoout_settings    <= videoout_settings_s1;"""

DECL = """   -- Only the bank selector crosses through two synchronizer registers.
   signal videoout_settings_s2 : std_logic := '0';
   signal videoout_settings_s1 : std_logic := '0';
   signal b1_cfg_tag       : std_logic := '0';
   signal b1_cfg_seen      : std_logic := '0';
   signal b1_cfg_a, b1_cfg_b : tvideoout_settings;
   signal b1_taken_a, b1_taken_b : tvideoout_settings;"""

PUBLISH = """   -- Fixed B1 clocks only. clkvid must keep running faster than clk1x.
   -- The new GP1 image is valid on the falling edge after the tag.
   process(clk1x)
   begin
      if rising_edge(clk1x) then
         b1_cfg_tag <= not b1_cfg_tag;
      end if;
   end process;
   process(clk1x)
   begin
      if falling_edge(clk1x) then
         if b1_cfg_tag = '0' then
            b1_cfg_a <= videoout_settings_1x;
         else
            b1_cfg_b <= videoout_settings_1x;
         end if;
      end if;
   end process;

   -- Multiplex only registered local copies. Neither data bus has
   -- combinational logic ahead of its clock-enabled receiving bank.
   videoout_settings <= b1_taken_a when b1_cfg_seen='0' else b1_taken_b;
"""

RECEIVE = """         videoout_settings_s2 <= b1_cfg_tag;
         videoout_settings_s1 <= videoout_settings_s2;
         b1_cfg_seen <= videoout_settings_s1;
         if b1_cfg_seen /= videoout_settings_s1 then
            if videoout_settings_s1 = '0' then
               b1_taken_a <= b1_cfg_a;
               -- synthesis translate_off
               assert b1_cfg_a'stable(8 ns) report "Unstable GP1 bank A" severity failure;
               -- synthesis translate_on
            else
               b1_taken_b <= b1_cfg_b;
               -- synthesis translate_off
               assert b1_cfg_b'stable(8 ns) report "Unstable GP1 bank B" severity failure;
               -- synthesis translate_on
            end if;
         end if;"""


def bridge(text):
    marker = "   -- clk1x -> clkvid\n   process (clkvid)"
    for old, new in [(ORIGINAL_DECL, DECL), (ORIGINAL_INPUT, RECEIVE), (marker, PUBLISH + "\n" + marker)]:
        if text.count(old) != 1:
            raise ValueError(f"Unexpected GP1 sampling point: {old}")
        text = text.replace(old, new)
    return text
