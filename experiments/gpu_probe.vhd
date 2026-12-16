-- Synthetic GP0 traffic with either a fixed or a transaction-based service model.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library psx;

entity gpu_probe is
  generic (
    workload       : natural := 0;
    write_interval : positive := 1;
    read_interval  : positive := 1;
    read_latency   : positive := 8;
    active_width   : positive := 320;
    active_lines   : positive := 240;
    sdr_mhz        : natural := 0;
    cpu_mb         : natural := 32;
    scaler_hz      : natural := 0;
    row_run        : positive := 8;
    write_group    : positive := 8;
    bypass_writes  : boolean := true;
    warmup_fields  : natural := 2
  );
end entity;

architecture test of gpu_probe is
  signal clk1x, clk2x, clkvid, reset : std_logic := '1';
  signal toggle, toggle_latched, cycle_index, bus_write : std_logic := '0';
  signal reg_addr : unsigned(3 downto 0) := (others => '0');
  signal reg_data : std_logic_vector(31 downto 0) := (others => '0');
  signal idle, fifo_error, gpu_error, rect_error, rd, wr, busy, vblank_irq : std_logic;
  signal valid : std_logic := '0';
  signal burst, enables : std_logic_vector(7 downto 0);
  signal address_bus : std_logic_vector(27 downto 0);
  signal write_data : std_logic_vector(63 downto 0);
  signal cooldown, pending, cycles, requests, read_words, write_words,
         write_bytes, max_burst, first_write, last_write, frames : natural := 0;
  signal video_enable : std_logic := '0';
  signal previous_irq : std_logic := '0';
  signal measuring, finish, drained : std_logic := '0';
  constant tick : time := 7381425 fs; -- quarter of a 33.8688 MHz period
begin
  clk1x <= not clk1x after 2*tick;
  clk2x <= not clk2x after tick;
  clkvid <= not clkvid after 9312170 fs; -- NTSC clock
  toggle <= not toggle when rising_edge(clk1x);

  process(clk2x)
  begin
    if rising_edge(clk2x) then
      toggle_latched <= toggle;
      cycle_index <= not (toggle_latched xor toggle);
    end if;
  end process;

  dut : entity psx.gpu
    port map (
      clk1x => clk1x, clk2x => clk2x, clk2xIndex => cycle_index, clkvid => clkvid,
      reset => reset, ce => '1', savestate_busy => '0', system_paused => '0',
      ditherOff => '0', interlaced480pHack => '0', REPRODUCIBLEGPUTIMING => '0',
      videoout_on => video_enable, isPal => '0', pal60 => '0', fpscountOn => '0',
      noTexture => '0', textureFilter => "00", textureFilterStrength => "00",
      textureFilter2DOff => '0', dither24 => '0', render24 => '0', drawSlow => '0',
      debugmodeOn => '0', syncVideoOut => '0', syncInterlace => '0', rotate180 => '0',
      fixedVBlank => '0', vCrop => "00", hCrop => '0', oldGPU => '0',
      Gun1CrosshairOn => '0', Gun1X => x"00", Gun1Y_scanlines => (others => '0'),
      Gun1offscreen => '1', Gun2CrosshairOn => '0', Gun2X => x"00",
      Gun2Y_scanlines => (others => '0'), Gun2offscreen => '1',
      cdSlow => '0', errorOn => '0', errorEna => '0', errorCode => x"0",
      LBAOn => '0', LBAdisplay => (others => '0'), errorFIFO => fifo_error,
      errorGPU => gpu_error, errorRECT => rect_error,
      bus_addr => reg_addr, bus_dataWrite => reg_data, bus_read => '0', bus_write => bus_write,
      dmaOn => '0', DMA_GPU_waiting => '0', DMA_GPU_writeEna => '0', DMA_GPU_readEna => '0',
      DMA_GPU_write => (others => '0'), irq_VBLANK => vblank_irq,
      vram_pause => '0', vram_BUSY => busy, vram_DOUT => x"1234123412341234",
      vram_DOUT_READY => valid, vram_BURSTCNT => burst, vram_ADDR => address_bus,
      vram_DIN => write_data, vram_BE => enables, vram_WE => wr, vram_RD => rd,
      loading_savestate => '0', SS_reset => reset, SS_DataWrite => (others => '0'),
      SS_Adr => (others => '0'), SS_wren_GPU => '0', SS_wren_Timing => '0',
      SS_rden_GPU => '0', SS_rden_Timing => '0', SS_Idle => idle
    );

  fixed : if sdr_mhz = 0 generate
    assert workload < 10 severity failure;
    busy <= '1' when cooldown > 0 or pending > 0 else '0';
    process(clk2x)
      variable bytes : natural;
    begin
      if rising_edge(clk2x) then
        cycles <= cycles + 1;
        previous_irq <= vblank_irq;
        if previous_irq = '0' and vblank_irq = '1' then frames <= frames + 1; end if;
        valid <= '0';
        if reset = '0' then
          assert fifo_error /= '1' and gpu_error /= '1' and rect_error /= '1'
            report "GPU error" severity failure;
          if cooldown > 0 then
            cooldown <= cooldown - 1;
          elsif pending > 0 then
            valid <= '1';
            pending <= pending - 1;
            if pending > 1 then cooldown <= read_interval - 1; end if;
          elsif rd = '1' then
            assert wr = '0' and unsigned(burst) > 0 severity failure;
            requests <= requests + 1;
            pending <= to_integer(unsigned(burst));
            read_words <= read_words + to_integer(unsigned(burst));
            if unsigned(burst) > max_burst then max_burst <= to_integer(unsigned(burst)); end if;
            cooldown <= read_latency - 1;
          elsif wr = '1' then
            assert burst = x"01" and not is_x(enables) severity failure;
            bytes := 0;
            for k in enables'range loop
              if enables(k)='1' then bytes := bytes+1; end if;
            end loop;
            if workload = 0 then
              assert bytes = 8 and write_data = x"001F001F001F001F" severity failure;
              assert unsigned(address_bus) = (write_words / (active_width / 4)) * 2048 +
                       (write_words mod (active_width / 4)) * 8 severity failure;
            end if;
            if write_words = 0 then first_write <= cycles; end if;
            last_write <= cycles;
            write_bytes <= write_bytes + bytes;
            write_words <= write_words + 1;
            cooldown <= write_interval-1;
          end if;
        end if;
      end if;
    end process;

  end generate;

  scheduled : if sdr_mhz > 0 generate
    service : entity work.sdr_service
      generic map (mhz => sdr_mhz, cpu_mb => cpu_mb, scaler_hz => scaler_hz, row_run => row_run,
                   write_group => write_group, bypass_writes => bypass_writes)
      port map (clk2x => clk2x, reset => reset, measure => measuring, finish => finish,
                req_read => rd, req_write => wr, addr => address_bus, words => burst,
                busy => busy, valid => valid, drained => drained);
    process(clk2x)
    begin
      if rising_edge(clk2x) then
        cycles <= cycles + 1;
        previous_irq <= vblank_irq;
        if previous_irq = '0' and vblank_irq = '1' then frames <= frames + 1; end if;
        if reset = '0' then
          assert fifo_error /= '1' and gpu_error /= '1' and rect_error /= '1'
            report "GPU error" severity failure;
        end if;
      end if;
    end process;
  end generate;

  process
    procedure send_word(addr : natural; data : std_logic_vector(31 downto 0)) is
    begin
      wait until rising_edge(clk1x);
      bus_write <= '1';
      reg_addr <= to_unsigned(addr,4);
      reg_data <= data;
      wait until rising_edge(clk1x);
      bus_write <= '0';
    end procedure;
    procedure draw(op : natural) is
    begin
      case op is
        when 0 =>
          send_word(0,x"020000FF");
          send_word(0,x"00000000");
        when 1 =>
          send_word(0,x"80000000");
          send_word(0,x"00000000");
          send_word(0,x"01000000");
        when 3 =>
          send_word(0,x"600000FF");
          send_word(0,x"00000001");
        when 7 | 8 | 9 =>
          if workload=13 then
            if op=9 then send_word(0,x"E1000408");
            else send_word(0,x"E1000508"); end if;
          elsif op=9 then send_word(0,x"E1000008");
          else send_word(0,x"E1000108"); end if;
          if op=8 then send_word(0,x"67808080");
          else send_word(0,x"65808080"); end if;
          send_word(0,x"00000000");
          send_word(0,x"40000000");
        when others => report "Unknown command" severity failure;
      end case;
      send_word(0, std_logic_vector(to_unsigned(active_lines,16)) &
                   std_logic_vector(to_unsigned(active_width,16)));
      wait for 2 us;
      for i in 1 to 25 loop
        wait until rising_edge(clk1x) and idle='1' and drained='1';
      end loop;
      report "DRAW," & integer'image(op) & "," & integer'image(cycles);
    end procedure;
    variable t0, r0, b0, start_frame, draw_end : natural;
  begin
    wait for 2 us;
    wait until rising_edge(clk1x);
    reset <= '0';
    wait for 1 us;
    send_word(4,x"00000000");
    wait for 1 us;
    send_word(0,x"E3000000"); -- top left
    send_word(0,x"E407FFFF"); -- bottom right
    wait for 1 us;
    if sdr_mhz > 0 then
      if workload >= 10 then
        if workload=11 or workload=13 then send_word(4,x"08000037");
        else send_word(4,x"08000001"); end if;
        send_word(4,x"06C60260");
        send_word(4,x"07040010");
        send_word(4,x"03000000");
        video_enable <= '1';
        if warmup_fields > 0 then wait until frames = warmup_fields; end if;
      end if;
      measuring <= '1';
      start_frame := frames;
      t0 := cycles;
      report "START," & integer'image(t0);
      -- Case 13 draws both parities, including the displayed field, like the
      -- synthetic stress budget. Case 11 lets the PSX skip the active parity.
      if workload=13 then send_word(0,x"E1000400"); end if;
      case workload is
        when 10 => draw(0); draw(9); draw(8); draw(3);
        when 11 | 13 => draw(0); draw(9); draw(8); draw(8); draw(1);
        when 12 => draw(0); draw(3);
        when others => draw(workload);
      end case;
      draw_end := cycles;
      report "COMPLETED," & integer'image(draw_end-t0) & "," & integer'image(frames-start_frame);
      if workload >= 10 and frames = start_frame and warmup_fields > 0 then
        wait until frames > start_frame;
      end if;
      finish <= '1';
      wait until rising_edge(clk2x);
      wait for 1 ns;
      std.env.finish;
    end if;
    t0 := cycles;
    r0 := 0;
    b0 := 0;
    case workload is
      when 0 => -- fill
        send_word(0,x"020000FF");
        send_word(0,x"00000000");
      when 1 => -- non-overlapping VRAM copy
        send_word(0,x"80000000");
        send_word(0,x"00000000");
        send_word(0,x"01000000");
      when 2 => -- translucent rectangle, destination read
        send_word(0,x"620000FF");
        send_word(0,x"00000000");
      when 3 => -- unaligned opaque rectangle
        send_word(0,x"600000FF");
        send_word(0,x"00000001");
      when 4 | 5 | 6 => -- scanout, 320 NTSC, 640 interlaced, 640 interlaced packed 24-bit
        if workload=4 then send_word(4,x"08000001");
        elsif workload=5 then send_word(4,x"08000027");
        else send_word(4,x"08000037"); end if;
        send_word(4,x"06C60260");
        send_word(4,x"07040010");
        send_word(4,x"03000000");
        video_enable <= '1';
        wait until frames = 2;
        t0 := cycles;
        r0 := requests;
        b0 := read_words;
        wait until frames = 3;
      when 7 | 8 | 9 => -- direct 15-bit texture, semi-transparent, or 4-bit indexed
        if workload=9 then send_word(0,x"E1000008");
        else send_word(0,x"E1000108"); end if;
        if workload=8 then send_word(0,x"67808080");
        else send_word(0,x"65808080"); end if;
        send_word(0,x"00000000");
        send_word(0,x"40000000"); -- palette at (0,256), UV=0
      when others => report "Unknown workload" severity failure;
    end case;
    if workload <= 3 or workload >= 7 then
      send_word(0, std_logic_vector(to_unsigned(active_lines,16)) &
                   std_logic_vector(to_unsigned(active_width,16)));
      wait for 2 us;
      for i in 1 to 25 loop
        wait until rising_edge(clk1x) and idle='1' and busy='0';
      end loop;
      assert write_bytes = 2 * active_width * active_lines
        report "Unexpected write payload " & integer'image(write_bytes) severity failure;
    else
      assert read_words > b0 severity failure;
    end if;
    report "PROBE," & integer'image(workload) & "," & integer'image(active_width) & "," &
      integer'image(active_lines) & "," & integer'image(write_interval) & "," &
      integer'image(read_interval) & "," & integer'image(read_latency) & "," &
      integer'image(cycles-t0) & "," & integer'image(requests-r0) & "," &
      integer'image(read_words-b0) & "," & integer'image(max_burst) & "," &
      integer'image(write_words) & "," & integer'image(write_bytes) & "," &
      integer'image(last_write-first_write+1);
    std.env.finish;
  end process;
  process
  begin
    wait for 100 ms;
    report "Probe timed out" severity failure;
  end process;
end architecture;
