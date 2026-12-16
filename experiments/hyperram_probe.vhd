-- Avalon transfer costs for the unmodified M2M controller at 100 MHz.
-- No arbiter or pin model. The receive path is an explicit latency parameter.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity hyperram_probe is
  generic (rx_delay : natural := 0);
end entity;

architecture test of hyperram_probe is
  constant period : time := 10 ns;
  signal clk : std_logic := '0';
  signal rst : std_logic := '1';
  type channel is record
    wr, rd, stall, valid : std_logic;
    addr : std_logic_vector(31 downto 0);
    data, result : std_logic_vector(15 downto 0);
    be : std_logic_vector(1 downto 0);
    burst : std_logic_vector(7 downto 0);
  end record;
  signal a, b, c : channel;
  signal csn, rx, ie : std_logic;
  signal rwds : std_logic := '0';
  signal count_short, count_long : unsigned(31 downto 0);
begin
  clk <= not clk after period/2;
  a.addr <= x"00200010";
  a.data <= x"AAAA";
  a.be <= "11";
  guard : entity work.hyperram_errata port map (
    clk, rst, a.stall, a.wr, a.rd, a.addr, a.data, a.be, a.burst, a.result, a.valid,
    b.stall, b.wr, b.rd, b.addr, b.data, b.be, b.burst, b.result, b.valid);
  config : entity work.hyperram_config generic map (4) port map (
    clk, rst, b.wr, b.rd, b.addr, b.data, b.be, b.burst, b.result, b.valid, b.stall,
    c.wr, c.rd, c.addr, c.data, c.be, c.burst, c.result, c.valid, c.stall);
  ctrl : entity work.hyperram_ctrl generic map (4) port map (
    clk, rst, c.stall, c.wr, c.rd, c.addr, c.data, c.be, c.burst, c.result, c.valid,
    count_long, count_short, open, csn, open, x"5555", open, open, ie, open, open, rwds, rx);

  -- One 16-bit return word per clock after RX becomes active and the specified delay.
  process
  begin
    ie <= '0';
    wait until rx = '1';
    for i in 1 to rx_delay loop wait until rising_edge(clk); end loop;
    ie <= '1';
    wait until csn = '1';
  end process;

  process
    type sizes is array(natural range <>) of positive;
    constant lengths : sizes := (1, 2, 4, 8, 16, 32, 64, 128, 255);
    variable start : time;
    variable first, duration, returns : natural;
    variable old_short, old_long : unsigned(31 downto 0);
  begin
    a.wr <= '0';
    a.rd <= '0';
    a.burst <= x"01";
    wait for 5*period;
    rst <= '0';
    wait until rising_edge(clk) and a.stall = '0';
    for latency in 0 to 1 loop
      if latency = 1 then rwds <= '1'; end if;
      for writing in 0 to 1 loop
        for n in lengths'range loop
          first := 0;
          returns := 0;
          old_short := count_short;
          old_long := count_long;
          a.burst <= std_logic_vector(to_unsigned(lengths(n),8));
          if writing = 1 then a.wr <= '1'; else a.rd <= '1'; end if;
          wait until rising_edge(clk);
          assert a.stall = '0' severity failure;
          start := now;
          a.rd <= '0';
          if writing = 1 then
            for i in 2 to lengths(n) loop
              wait until rising_edge(clk) and a.stall = '0';
            end loop;
          end if;
          a.wr <= '0';
          loop
            wait until rising_edge(clk);
            if a.valid='1' then
              if returns = 0 then first := (now-start)/period; end if;
              returns := returns+1;
              assert a.result=x"5555" severity failure;
            end if;
            exit when a.stall='0';
          end loop;
          assert returns = (1-writing)*lengths(n) severity failure;
          assert count_short = old_short + 1 - latency and count_long = old_long + latency severity failure;
          duration := (now-start)/period;
          report "COST," & integer'image(rx_delay) & "," & integer'image(latency) & "," &
            integer'image(writing) & "," & integer'image(lengths(n)) & "," &
            integer'image(first) & "," & integer'image(duration);
        end loop;
      end loop;
    end loop;
    std.env.finish;
  end process;

  process
  begin
    wait for 500 us;
    report "Probe timed out" severity failure;
  end process;
end architecture;
