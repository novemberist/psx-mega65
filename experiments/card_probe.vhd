-- Exercise the original card file engine and controller-side protocol on one RAM.
-- The console side issues bytes, the host side exchanges 1 KiB blocks.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity card_probe is end entity;

architecture test of card_probe is
  subtype byte_t is std_logic_vector(7 downto 0);
  subtype word_t is std_logic_vector(63 downto 0);
  type store_t is array(0 to 16383) of word_t;
  type command_t is record
    req, we, rd : std_logic;
    addr : std_logic_vector(19 downto 0);
    data : word_t;
    be, len : byte_t;
  end record;
  signal clk1x, clk2x, load, save, paused, saving, changed, pause : std_logic := '0';
  signal reset : std_logic := '1';
  signal host, pad : command_t;
  signal grant, ready, available : std_logic := '0';
  signal read_data : word_t := (others => '0');
  signal lba : std_logic_vector(6 downto 0);
  signal file_addr : std_logic_vector(8 downto 0) := (others => '0');
  signal in_half, out_half : std_logic_vector(15 downto 0) := (others => '0');
  signal rd, wr, file_ack, file_write : std_logic := '0';
  signal selected, action, active, valid, reply_ack : std_logic := '0';
  signal tx, rx : byte_t := x"00";
  signal loaded, exported, console_reads, console_writes : natural := 0;
  signal host_reads, host_writes : natural := 0;

  function as_byte(value : natural) return byte_t is
  begin
    return std_logic_vector(to_unsigned(value mod 256, 8));
  end function;

  function pattern(i : natural; edited : boolean) return byte_t is
    variable b : byte_t;
  begin
    b := as_byte(37 * i + i / 83 + i / 257 + 19);
    if edited and (i / 128 = 0 or i / 128 = 1023) then
      b := b xor as_byte(i * 3 + 47);
    end if;
    return b;
  end function;
begin
  clk2x <= not clk2x after 5 ns;
  clk1x <= not clk1x after 10 ns;
  paused <= transport pause after 77 ns;

  files : entity work.memcard port map(
    clk2x => clk2x, ce => not paused, reset => reset, save => save, load => load,
    pause => pause, system_paused => paused, mounted => '1', anyChange => pad.we,
    changePending => changed, saving_memcard => saving,
    mem_request => host.req, mem_BURSTCNT => host.len, mem_ADDR => host.addr,
    mem_DIN => host.data, mem_BE => host.be, mem_WE => host.we, mem_RD => host.rd,
    mem_ack => grant, mem_DOUT => read_data, mem_DOUT_READY => ready,
    memcard_rd => rd, memcard_wr => wr, memcard_lba => lba, memcard_ack => file_ack,
    memcard_write => file_write, memcard_addr => file_addr,
    memcard_dataIn => in_half, memcard_dataOut => out_half);

  card : entity work.joypad_mem port map(
    clk1x => clk1x, clk2x => clk2x, clk2xIndex => '0', ce => not paused, reset => reset,
    memcard_available => available, mem_request => pad.req, mem_BURSTCNT => pad.len,
    mem_ADDR => pad.addr, mem_DIN => pad.data, mem_BE => pad.be, mem_WE => pad.we,
    mem_RD => pad.rd, mem_ack => grant, mem_DOUT => read_data, mem_DOUT_READY => ready,
    selected => selected, actionNext => action, transmitting => '1', transmitValue => tx,
    isActive => active, slotIdle => '1', receiveValid => valid, receiveBuffer => rx,
    ack => reply_ack);

  -- Pause separates the two memory clients. Test variable response latency and gaps.
  process
    variable ram : store_t;
    variable cmd : command_t;
    variable base : natural;
  begin
    wait until rising_edge(clk2x) and (host.req = '1' or pad.req = '1');
    assert (host.req xor pad.req) = '1' and host.req = paused severity failure;
    if paused = '1' then cmd := host; else cmd := pad; end if;
    base := to_integer(unsigned(cmd.addr)) / 8;
    assert cmd.addr(2 downto 0) = "000" and cmd.be = x"FF" and
      (cmd.we xor cmd.rd) = '1' severity failure;
    for i in 0 to base mod 3 loop wait until rising_edge(clk2x); end loop;
    grant <= '1';
    wait until rising_edge(clk2x);
    grant <= '0';
    if cmd.we = '1' then
      assert cmd.len = x"01" severity failure;
      ram(base) := cmd.data;
      if paused = '1' then
        assert base = host_writes severity failure;
        for i in 0 to 7 loop
          assert cmd.data(8*i+7 downto 8*i) = pattern(8*base+i, false) severity failure;
        end loop;
        host_writes <= host_writes + 1;
      else
        console_writes <= console_writes + 1;
      end if;
    else
      if paused = '1' then
        assert cmd.len = x"80" and base = 128 * host_reads severity failure;
        host_reads <= host_reads + 1;
      else
        assert cmd.len = x"10" severity failure;
        console_reads <= console_reads + 1;
      end if;
      for i in 0 to to_integer(unsigned(cmd.len)) - 1 loop
        if i mod 5 = 0 then
          ready <= '0';
          wait until rising_edge(clk2x);
        end if;
        read_data <= ram(base+i);
        ready <= '1';
        wait until rising_edge(clk2x);
      end loop;
      ready <= '0';
    end if;
  end process;

  -- Host buffer B reads synchronously. Inspect each output after the clock edge.
  process
    variable importing : boolean;
    variable block_id, i : natural;
  begin
    wait until rising_edge(clk2x) and (rd = '1' or wr = '1');
    assert paused = '1' and (rd xor wr) = '1' severity failure;
    importing := rd = '1';
    block_id := to_integer(unsigned(lba));
    if importing then
      assert block_id = loaded severity failure;
    else
      assert block_id = exported and saving = '1' and changed = '0' severity failure;
    end if;
    for gap in 0 to block_id mod 11 loop wait until falling_edge(clk2x); end loop;
    file_ack <= '1';
    for j in 0 to 511 loop
      i := block_id * 1024 + j * 2;
      file_addr <= std_logic_vector(to_unsigned(j, 9));
      if importing then
        in_half <= pattern(i+1, false) & pattern(i, false);
        file_write <= '1';
      end if;
      wait until falling_edge(clk2x);
      if not importing then
        assert out_half = pattern(i+1, true) & pattern(i, true)
          report "Export mismatch at byte " & integer'image(i) severity failure;
      end if;
    end loop;
    file_write <= '0';
    file_ack <= '0';
    if importing then loaded <= loaded + 1; else exported <= exported + 1; end if;
  end process;

  process
    procedure exchange(send, expected : byte_t; acknowledge : std_logic := '1') is
    begin
      wait until falling_edge(clk1x);
      tx <= send;
      action <= '1';
      wait until falling_edge(clk1x);
      action <= '0';
      assert valid = '1' and rx = expected and reply_ack = acknowledge
        report "Sent " & to_hstring(send) & ", got " & to_hstring(rx) &
          ", expected " & to_hstring(expected) severity failure;
      for gap in 1 to 48 loop wait until falling_edge(clk1x); end loop;
    end procedure;

    procedure access_card(n : natural; writing, edited : boolean; flags : byte_t) is
      variable hi, lo, crc, last, b : byte_t;
    begin
      hi := as_byte(n / 256);
      lo := as_byte(n);
      crc := hi xor lo;
      selected <= '1';
      exchange(x"81", x"FF");
      if writing then exchange(x"57", flags); else exchange(x"52", flags); end if;
      exchange(x"00", x"5A");
      exchange(x"00", x"5D");
      exchange(hi, x"00");
      exchange(lo, hi);
      if not writing then
        exchange(x"00", x"5C");
        exchange(x"00", x"5D");
        exchange(x"00", hi);
        exchange(x"00", lo);
      end if;
      last := lo;
      for i in 0 to 127 loop
        b := pattern(n * 128 + i, edited);
        crc := crc xor b;
        if writing then exchange(b, last); else exchange(x"00", b); end if;
        last := b;
      end loop;
      if writing then
        exchange(crc, crc);
        exchange(x"00", x"5C");
        exchange(x"00", x"5D");
        exchange(x"00", x"47", '0');
      else
        exchange(x"00", crc);
        exchange(x"00", x"47");
      end if;
      selected <= '0';
      wait for 200 ns;
    end procedure;
  begin
    wait for 200 ns;
    reset <= '0';
    load <= '1';
    wait for 10 ns;
    load <= '0';
    wait until paused = '1';
    wait until paused = '0';
    assert loaded = 128 and host_writes = 16384 and changed = '0' severity failure;
    report "Imported 128 blocks, verified 16384 writes to the card copy";
    available <= '1';
    access_card(0, false, false, x"08");
    access_card(1023, false, false, x"08");
    access_card(0, true, true, x"08");
    access_card(1023, true, true, x"00");
    access_card(0, false, true, x"00");
    access_card(1023, false, true, x"00");
    assert console_reads = 4 and console_writes = 32 and changed = '1' severity failure;
    report "Read, changed and re-read card sectors 0 and 1023 through 0x81";
    wait until falling_edge(clk2x);
    save <= '1';
    wait until falling_edge(clk2x);
    save <= '0';
    wait until saving = '1';
    wait until falling_edge(clk2x);
    assert changed = '0' and exported = 0 and pause = '1' severity failure;
    report "changePending cleared before the first host block was exported";
    wait until paused = '1';
    wait until paused = '0';
    assert exported = 128 and host_reads = 128 and saving = '0' severity failure;
    report "Compared all 131072 exported bytes against the modified reference";
    save <= '1';
    wait for 10 ns;
    save <= '0';
    for i in 1 to 64 loop
      wait until rising_edge(clk2x);
      assert pause = '0' and saving = '0' and wr = '0' severity failure;
    end loop;
    report "Unmodified card did not trigger a second save";
    std.env.finish;
  end process;
  process
  begin
    wait for 10 ms;
    assert false report "Card probe timeout" severity failure;
  end process;
end architecture;
