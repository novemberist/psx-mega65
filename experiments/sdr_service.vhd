-- Simulation-only, blocking SDR SDRAM service model for the PSX GPU.
-- No data store. Return timing is computed in integer SDRAM clocks.
-- Bank 0 CPU/DMA, 1 VRAM, optionally 2 scaler and 3 SPU. Open-page policy.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdr_service is
  generic (
    mhz            : positive := 162;
    cpu_mb         : natural := 32;
    scaler_hz      : natural := 0;
    row_run        : positive := 8;
    write_group    : positive := 8;
    bypass_writes  : boolean := true
  );
  port (
    clk2x, reset, measure, finish : in std_logic;
    req_read, req_write : in std_logic;
    addr : in std_logic_vector(27 downto 0);
    words : in std_logic_vector(7 downto 0);
    busy, valid, drained : out std_logic := '0'
  );
end entity;

architecture model of sdr_service is
  function delay_ns(ns : positive) return positive is
  begin
    return (ns * mhz + 999) / 1000;
  end function;

  function percentile_count(n : natural) return natural is
  begin
    return (99 * n + 99) / 100;
  end function;

  constant cl : positive := 3;
  constant rp : positive := delay_ns(18);
  constant rcd : positive := delay_ns(18);
  constant rc : positive := delay_ns(60);
  constant interval : positive := mhz * 77 / 10; -- target 7.7 us
  constant depth : positive := 32;
  type counters is array(natural range <>) of natural;
begin
  assert mhz >= 100 and mhz <= 166 and cpu_mb <= 64 severity failure;
  assert write_group <= 8 severity failure;

  process(clk2x)
    -- Separate command issue and data return. A 64-bit beat consists of one BL4.
    variable ticks, phase, blocked_until, refresh_due, refresh_last : natural := 0;
    variable t, origin, core_origin, core_cycles : natural := 0;
    variable cpu_phase, cpu_wait, cpu_index, cpu_bytes, max_cpu_wait : natural := 0;
    variable scaler_phase, scaler_wait, scaler_index, scaler_count : natural := 0;
    variable spu_phase, spu_wait, spu_index, spu_count : natural := 0;
    variable last_cpu, last_write, recording : boolean := false;
    variable rows : counters(0 to 3) := (others => 8192); -- closed
    variable write_addr, write_time : counters(0 to depth - 1);
    variable head, count, peak, end_write : natural := 0;
    variable pending, collision, take_read, take_write, take_cpu : boolean := false;
    variable read_addr, read_time, read_len, issued, sent, delivered, req_cycle : natural := 0;
    variable due : counters(0 to 127);
    variable ret : std_logic := '0';
    variable bank, row, chunk, pos, overhead, cost, delta : natural;
    variable writing, direction_known : boolean := false;
    variable singles, total_lat, max_lat, p99, subtotal : natural := 0;
    variable histogram : counters(0 to 2047) := (others => 0);
    variable opens, refreshes, occupied, wr_groups, wr_words, rd_words, ready_writes : natural := 0;
  begin
    if rising_edge(clk2x) and reset = '0' then
      core_cycles := core_cycles + 1;
      if measure = '1' and not recording then
        recording := true;
        origin := ticks;
        core_origin := core_cycles;
      end if;
      if refresh_due = 0 then refresh_due := interval; end if;
      if valid = '1' then
        assert pending and delivered < read_len severity failure;
        if read_len = 1 and recording then
          delta := core_cycles - req_cycle;
          assert delta < histogram'length severity failure;
          histogram(delta) := histogram(delta) + 1;
          singles := singles + 1;
          total_lat := total_lat + delta;
          if delta > max_lat then max_lat := delta; end if;
        end if;
        delivered := delivered + 1;
        if delivered = read_len then pending := false; end if;
      end if;

      -- Advance to this core edge at 67.7376 MHz, without rounding each ratio.
      phase := phase + mhz * 10000;
      while phase >= 677376 loop
        phase := phase - 677376;
        ticks := ticks + 1;
        t := ticks;
        -- One 16-byte read and four 4-byte transactions per 32 useful CPU bytes.
        -- Reserve a full BL4 even for short transfers. The arrivals are evenly spaced.
        cpu_phase := cpu_phase + 5 * cpu_mb;
        if cpu_phase >= 32 * mhz then
          cpu_phase := cpu_phase - 32 * mhz;
          cpu_wait := cpu_wait + 1;
          if recording and cpu_wait > max_cpu_wait then max_cpu_wait := cpu_wait; end if;
        end if;
        if scaler_hz > 0 then
          -- Evenly spaced 64-byte chunks for a scaler and a cached SPU.
          scaler_phase := scaler_phase + scaler_hz;
          if scaler_phase >= mhz * 1000000 then
            scaler_phase := scaler_phase - mhz * 1000000;
            scaler_wait := scaler_wait + 1;
          end if;
          spu_phase := spu_phase + 93750;
          if spu_phase >= mhz * 1000000 then
            spu_phase := spu_phase - mhz * 1000000;
            spu_wait := spu_wait + 1;
          end if;
        end if;
        if recording and t < blocked_until then occupied := occupied + 1; end if;
        if t < blocked_until then next; end if;

        -- Reserve a whole precharge plus refresh before another transaction can
        -- cross the limit. The longest read segment is 64 bytes.
        if t + rp + rcd + cl + 32 + 2 + rp >= refresh_due then
          assert (t + rp - refresh_last) * 128 <= mhz * 1000
            report "Missed refresh budget" severity failure;
          refresh_last := t + rp;
          refresh_due := refresh_last + interval;
          blocked_until := t + rp + rc;
          rows := (others => 8192);
          direction_known := false;
          if recording then
            refreshes := refreshes + 1;
            occupied := occupied + 1;
          end if;
          next;
        end if;

        -- Writes may be collected across different core cycles. Read-after-write
        -- overlap always forces ordered service at 64-bit granularity.
        take_read := pending and issued < read_len and t >= read_time;
        ready_writes := 0;
        collision := false;
        for i in 0 to count - 1 loop
          pos := (head + i) mod depth;
          if write_time(pos) <= t then ready_writes := ready_writes + 1; end if;
          if take_read and write_addr(pos) >= read_addr and
             write_addr(pos) < read_addr + 8 * read_len then
            collision := true;
          end if;
        end loop;
        if collision or (not bypass_writes and count > 0) then take_read := false; end if;
        take_write := ready_writes > 0 and
          (ready_writes >= write_group or t >= write_time(head) + 40 or
           (pending and not take_read and issued < read_len));
        take_cpu := cpu_wait > 0 and
          (not last_cpu or cpu_wait >= 2 or (not take_read and not take_write));
        if not (take_cpu or take_read or take_write or spu_wait > 0 or scaler_wait > 0)
          then next; end if;

        -- Additional fixed-rate clients have priority at transaction boundaries.
        if spu_wait > 0 then
          bank := 3;
          row := (spu_index * 17) mod 256;
          writing := false;
          chunk := 8;
          spu_wait := spu_wait - 1;
          spu_index := spu_index + 1;
          if recording then spu_count := spu_count + 1; end if;
        elsif scaler_wait > 0 then
          bank := 2;
          -- Alternate 128-byte writes and reads on independent 1 MiB pages.
          writing := scaler_index mod 4 < 2;
          row := (scaler_index / 64) mod 512;
          if not writing then row := row + 512; end if;
          chunk := 8;
          scaler_wait := scaler_wait - 1;
          scaler_index := scaler_index + 1;
          if recording then scaler_count := scaler_count + 1; end if;
        elsif take_cpu then
          bank := 0;
          row := (cpu_index / row_run) mod 1024;
          writing := cpu_index mod 5 >= 3;
          if cpu_index mod 5 = 0 then chunk := 2; else chunk := 1; end if;
          if recording then
            if chunk = 2 then cpu_bytes := cpu_bytes + 16;
            else cpu_bytes := cpu_bytes + 4; end if;
          end if;
          cpu_index := cpu_index + 1;
          cpu_wait := cpu_wait - 1;
        elsif take_read then
          bank := 1;
          row := (read_addr + issued * 8) / 2048;
          writing := false;
          chunk := 1;
          while chunk < 8 and issued + chunk < read_len and
                (read_addr + (issued + chunk) * 8) / 2048 = row loop
            chunk := chunk + 1;
          end loop;
        else
          bank := 1;
          row := write_addr(head) / 2048;
          writing := true;
          chunk := 1;
          while chunk < ready_writes and chunk < write_group loop
            pos := (head + chunk) mod depth;
            exit when write_addr(pos) /= write_addr(head) + chunk * 8 or
                      write_addr(pos) / 2048 /= row;
            chunk := chunk + 1;
          end loop;
          head := (head + chunk) mod depth;
          count := count - chunk;
        end if;
        last_cpu := bank = 0;

        overhead := 0;
        if rows(bank) /= row then
          if rows(bank) /= 8192 then overhead := rp; end if;
          overhead := overhead + rcd;
          rows(bank) := row;
          if recording then opens := opens + 1; end if;
        end if;
        if direction_known and writing /= last_write then overhead := overhead + 1; end if;
        direction_known := true;
        last_write := writing;
        -- No overlap across clients. CL3 only once per consecutive read segment.
        if not writing then overhead := overhead + cl; end if;
        cost := overhead + chunk * 4;
        if writing then cost := cost + 2; end if;
        blocked_until := t + cost;
        if recording then occupied := occupied + 1; end if;
        if bank = 1 and not writing then
          for j in 0 to chunk - 1 loop
            due(issued + j) := t + overhead + (j + 1) * 4;
          end loop;
          issued := issued + chunk;
          if recording then rd_words := rd_words + chunk; end if;
        elsif bank = 1 then
          end_write := blocked_until;
          if recording then
            wr_words := wr_words + chunk;
            wr_groups := wr_groups + 1;
          end if;
        end if;
      end loop;

      -- Two receive clocks, one word per edge. A single outstanding read burst.
      valid <= ret;
      ret := '0';
      if pending and sent < issued and ticks >= due(sent) then
        ret := '1';
        sent := sent + 1;
      end if;
      if busy = '0' and (req_read = '1' or req_write = '1') then
        assert not pending and req_read /= req_write severity failure;
        assert unsigned(addr) < 1048576 and addr(2 downto 0) = "000" severity failure;
        if req_write = '1' then
          assert count < depth and words = x"01" severity failure;
          pos := (head + count) mod depth;
          write_addr(pos) := to_integer(unsigned(addr));
          write_time(pos) := ticks + 2;
          count := count + 1;
          if recording and count > peak then peak := count; end if;
        else
          pending := true;
          req_cycle := core_cycles;
          read_addr := to_integer(unsigned(addr));
          read_len := to_integer(unsigned(words));
          assert read_len > 0 and read_len <= 128 severity failure;
          read_time := ticks + 2;
          issued := 0;
          sent := 0;
          delivered := 0;
        end if;
      end if;
      if count = depth or pending then busy <= '1'; else busy <= '0'; end if;
      if count = 0 and not pending and ticks >= end_write then drained <= '1';
      else drained <= '0'; end if;
      if finish = '1' then
        if scaler_hz > 0 then
          report "EXTRA," & integer'image(scaler_count * 64) & "," & integer'image(spu_count * 64);
        end if;
        for i in histogram'range loop
          subtotal := subtotal + histogram(i);
          if subtotal >= percentile_count(singles) then p99 := i; exit; end if;
        end loop;
        report "SDR," & integer'image(core_cycles-core_origin) & "," & integer'image(ticks-origin) &
          "," & integer'image(cpu_bytes) & "," & integer'image(max_cpu_wait) &
          "," & integer'image(rd_words) & "," & integer'image(wr_words) &
          "," & integer'image(wr_groups) & "," & integer'image(peak) &
          "," & integer'image(singles) & "," & integer'image(total_lat) &
          "," & integer'image(p99) & "," & integer'image(max_lat) &
          "," & integer'image(opens) & "," & integer'image(refreshes) & "," & integer'image(occupied);
      end if;
    end if;
  end process;
end architecture;
