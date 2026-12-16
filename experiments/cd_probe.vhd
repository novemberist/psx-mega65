-- Present a two-track P65CD vector to the original CD controller.
-- Uses real register commands. No game, BIOS, SD controller or firmware required.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
library psx;

entity cd_probe is
  generic (play_audio : boolean := false);
end entity;

architecture test of cd_probe is
  signal clk : std_logic := '0';
  signal reset, ss_reset : std_logic := '1';
  signal has_disc, rd, wr, tick, req, ack, write_data, toc_write : std_logic := '0';
  signal reg_addr : unsigned(3 downto 0) := (others => '0');
  signal reg_input : std_logic_vector(7 downto 0) := x"00";
  signal reg_output : std_logic_vector(7 downto 0);
  signal disc_region : std_logic_vector(1 downto 0);
  signal left_sample, right_sample : signed(15 downto 0);
  signal lba : std_logic_vector(31 downto 0);
  signal payload : std_logic_vector(15 downto 0) := (others => '0');
  signal toc_data : std_logic_vector(31 downto 0) := (others => '0');
  signal toc_addr : std_logic_vector(8 downto 0) := (others => '0');
  signal received, cycles : natural := 0;
  signal cd_error, is_slow : std_logic;
begin
  clk <= not clk after 14762850 fs;
  dut : entity psx.cd_top
    port map (
      clk1x => clk, ce => has_disc, reset => reset, INSTANTSEEK => '1',
      FORCECDSPEED => "000", LIMITREADSPEED => '0', hasCD => has_disc, LIDopen => not has_disc,
      fastCD => '0', testSeek => '0', pauseOnCDSlow => '1', region => "11",
      region_out => disc_region, spu_tick => tick, cd_left => left_sample,
      cd_right => right_sample, mdec_idle => '1', bus_addr => reg_addr,
      bus_dataWrite => reg_input, bus_read => rd, bus_write => wr, bus_dataRead => reg_output,
      dma_read => '0', cd_hps_req => req, cd_hps_lba => lba, cd_hps_ack => ack,
      cd_hps_write => write_data, cd_hps_data => payload, trackinfo_data => toc_data,
      trackinfo_addr => toc_addr, trackinfo_write => toc_write, SS_reset => ss_reset,
      SS_DataWrite => (others => '0'), SS_Adr => (others => '0'), SS_wren => '0',
      SS_rden => '0', error => cd_error, cdSlow => is_slow
    );

  process(clk)
  begin
    if rising_edge(clk) then
      cycles <= cycles + 1;
      tick <= '0';
      if cycles mod 768 = 767 then tick <= '1'; end if;
      if reset = '0' then
        assert cd_error /= '1' and is_slow /= '1' report "CD error or slow service" severity failure;
      end if;
    end if;
  end process;

  -- Each vector is a complete, already buffered sector. Model a small lookup delay.
  process
    type contents is array (0 to 16*1176-1) of std_logic_vector(15 downto 0);
    variable ram : contents;
    file source : text open read_mode is "cd_words.hex";
    variable row : line;
    variable frame, slot : natural;
  begin
    for i in ram'range loop
      readline(source, row);
      hread(row, ram(i));
    end loop;
    assert endfile(source) severity failure;
    loop
      wait until rising_edge(clk) and req = '1';
      frame := to_integer(unsigned(lba));
      report "REQUEST," & integer'image(frame) & "," & integer'image(cycles);
      if play_audio then
        assert frame = 308 + received and frame < 316 severity failure;
        slot := frame - 308 + 8;
      else
        assert frame = 150 + received and frame < 158 severity failure;
        slot := frame - 150;
      end if;
      for i in 1 to 7 loop wait until rising_edge(clk); end loop;
      assert req = '1' and unsigned(lba) = frame severity failure;
      ack <= '1';
      wait until rising_edge(clk);
      for i in 0 to 1175 loop
        write_data <= '1';
        payload <= ram(slot * 1176 + i);
        wait until rising_edge(clk);
        assert req = '0' severity failure;
      end loop;
      write_data <= '0';
      ack <= '0';
      received <= received + 1;
    end loop;
  end process;

  process
    file toc : text open read_mode is "toc.hex";
    variable row : line;
    variable word : std_logic_vector(31 downto 0);
    variable value, count, start : natural;
    procedure wait_cycles(n : positive) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;
    procedure store(addr, data : natural) is
    begin
      reg_addr <= to_unsigned(addr,4);
      reg_input <= std_logic_vector(to_unsigned(data,8));
      wr <= '1';
      wait_cycles(1);
      wr <= '0';
      wait_cycles(3);
    end procedure;
    procedure load(addr : natural; variable data : out natural) is
    begin
      reg_addr <= to_unsigned(addr,4);
      rd <= '1';
      wait_cycles(1);
      rd <= '0';
      wait_cycles(2);
      assert not is_x(reg_output) severity failure;
      data := to_integer(unsigned(reg_output));
    end procedure;
    procedure interrupt(expected : natural) is
      variable flags, response : natural;
    begin
      store(0, 1);
      loop
        wait_cycles(128);
        load(3, flags);
        exit when flags mod 32 /= 0;
      end loop;
      assert flags mod 32 = expected report "Unexpected IRQ " & integer'image(flags mod 32)
        severity failure;
      load(1, response);
      assert response mod 2 = 0 report "Error response" severity failure;
      store(3, 31);
      store(0, 0);
      wait_cycles(16);
    end procedure;
    procedure command(code : natural) is
    begin
      store(1, code);
      interrupt(3);
    end procedure;
  begin
    wait_cycles(8);
    -- TOC writes are outside the ce guard, but ignored while reset is high.
    reset <= '0';
    ss_reset <= '0';
    for i in 0 to 399 loop
      readline(toc,row);
      hread(row,word);
      toc_data <= word;
      toc_addr <= std_logic_vector(to_unsigned(i,9));
      toc_write <= '1';
      wait_cycles(1);
      toc_write <= '0';
      wait_cycles(1);
    end loop;
    assert endfile(toc) severity failure;
    wait_cycles(8);
    assert disc_region = "11" report "Bad TOC region" severity failure;
    report "TOC,400,EU";
    has_disc <= '1';
    ss_reset <= '1';
    reset <= '1';
    wait_cycles(4);
    ss_reset <= '0';
    wait_cycles(4);
    reset <= '0';
    wait_cycles(128);
    store(0,1);
    store(2,31);
    store(0,0);
    if not play_audio then
      store(2,16#80#); -- double speed, 2048-byte output
      command(16#0E#);
      store(2,0);
      store(2,2);
      store(2,0);
      command(2); -- Setloc 00:02:00
      command(6); -- ReadN
      for sector in 0 to 1 loop
        interrupt(1);
        store(3,16#80#);
        wait_cycles(4096);
        for i in 0 to 2047 loop
          load(2,value);
          assert value = (sector * 7 + i * 19 + i / 32) mod 256
            report "Data mismatch at " & integer'image(i) & " got " & integer'image(value)
            severity failure;
        end loop;
        report "DATA," & integer'image(sector + 150) & ",2048";
        store(3,0);
      end loop;
      report "PASS,ReadN,4096 bytes";
    else
      store(2,2);
      command(3); -- Play track 02
      count := 0;
      while count < 1176 loop
        wait until rising_edge(clk) and tick = '1';
        wait_cycles(14);
        if count > 0 or left_sample /= 0 or right_sample /= 0 then
          if count = 0 then start := cycles; end if;
          assert left_sample = 1234 + count and right_sample = -9876 + count
            report "CDDA mismatch at " & integer'image(count) & " L/R " &
              integer'image(to_integer(left_sample)) & "/" & integer'image(to_integer(right_sample))
            severity failure;
          count := count + 1;
        end if;
      end loop;
      assert cycles - start = 1175 * 768 severity failure;
      report "PASS,Play,1176 stereo samples";
    end if;
    std.env.finish;
  end process;

  process
  begin
    wait for 110 ms;
    report "CD test timed out" severity failure;
  end process;
end architecture;
