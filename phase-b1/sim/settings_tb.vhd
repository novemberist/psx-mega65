-- Stream distinguishable complete GP1 images on every rising edge.
-- The two control and three revised DUTs use the same source registers.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.pGPU.all;

entity settings_probe is
  generic (pal : boolean := false; phase_ps : natural := 0);
end entity;
architecture sim of settings_probe is
  constant count : positive := 4096;
  function half_period return time is
  begin
    if pal then return 9397810 fs; else return 9312170 fs; end if;
  end function;

  function image(id : natural) return tvideoout_settings is
    variable bits : unsigned(23 downto 0) := to_unsigned(id, 24);
    variable v : tvideoout_settings;
  begin
    v.GPUSTAT_VerRes         := bits(0);
    v.GPUSTAT_PalVideoMode   := bits(1);
    v.GPUSTAT_VertInterlace  := not bits(2);
    v.GPUSTAT_HorRes2        := bits(3);
    v.GPUSTAT_HorRes1        := std_logic_vector(bits(5 downto 4));
    v.GPUSTAT_ColorDepth24   := bits(6);
    v.GPUSTAT_DisplayDisable := not bits(7);
    v.hDisplayRange := bits;
    v.vDisplayRange := not bits(19 downto 0);
    v.vramRange := bits(17 downto 0) & '0';
    v.pal60 := '0'; v.syncInterlace := '0'; v.rotate180 := '0';
    v.fixedVBlank := '0'; v.vCrop := "00"; v.hCrop := '0';
    v.dither24 := '0'; v.render24 := '0';
    return v;
  end function;

  signal clk1x, clkvid : std_logic := '0';
  signal s : tvideoout_settings := image(0);
  signal golden, distorted, instant, limited, latest : tvideoout_settings;
begin
  clk1x <= not clk1x after 14762850 fs;
  process
  begin
    wait for phase_ps * 1 ps;
    loop
      wait for half_period;
      clkvid <= not clkvid;
    end loop;
  end process;

  process
  begin
    for i in 1 to count + 32 loop
      wait until rising_edge(clk1x);
      s <= image(i);
    end loop;
    wait for 1 us;
    assert false report "No end of GP1 stream" severity failure;
    wait;
  end process;

  raw : entity work.control generic map(0 ps,0 ps) port map(clk1x,clkvid,s,golden);
  raw_skew : entity work.control generic map(2300 ps,0 ps) port map(clk1x,clkvid,s,distorted);
  clean : entity work.crossing generic map(0 ps,0 ps) port map(clk1x,clkvid,s,instant);
  skew : entity work.crossing generic map(2300 ps,0 ps) port map(clk1x,clkvid,s,limited);
  delayed : entity work.crossing generic map(8000 ps,4000 ps) port map(clk1x,clkvid,s,latest);

  process
    variable previous, last_delayed, wrong, valid, late, n, later : natural := 0;
  begin
    wait for 200 ns;
    loop
      wait until falling_edge(clkvid);
      n := to_integer(golden.hDisplayRange);
      later := to_integer(latest.hDisplayRange);
      if n >= 16 and n < count + 16 then
        assert golden = image(n) and (n = previous or n = previous + 1 or previous = 0)
          report "Invalid control pattern" severity failure;
        if n /= previous then valid := valid + 1; end if;
        previous := n;
        if distorted /= golden then
          assert (distorted.hDisplayRange xor golden.hDisplayRange) = 1 severity failure;
          wrong := wrong + 1;
        end if;
        assert instant = golden and limited = golden
          report "Unexpected latency or data change at unchanged tag" severity failure;
      end if;
      if later >= 16 and later < count + 16 then
        assert latest = image(later) and (n = later or n = later + 1)
          report "Incorrect transfer with late control" severity failure;
        assert later = last_delayed or later = last_delayed + 1 or last_delayed = 0
          report "Lost or reordered image" severity failure;
        if later /= last_delayed then late := late + 1; end if;
        last_delayed := later;
      elsif later >= count + 16 then
        assert wrong > 0 and valid = count and late = count severity failure;
        report "PASS,GP1," & boolean'image(pal) & "," & integer'image(phase_ps) &
               "," & integer'image(valid) & "," & integer'image(wrong) & "," & integer'image(late);
        std.env.finish;
      end if;
    end loop;
  end process;
end architecture;
