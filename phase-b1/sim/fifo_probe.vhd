-- Compare the original and native FIFO at every edge against a queue model.
-- mode 0 registered read, 1 synchronous prefetch, 2 asynchronous MLAB head.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library reference;
library candidate;

entity fifo_probe is
  generic (mode, depth, bits, hi, lo : natural);
end entity;

architecture test of fifo_probe is
  subtype word is std_logic_vector(bits-1 downto 0);
  signal clk, rst, wr, rd : std_logic := '0';
  signal data, ref_data, got_data : word;
  signal full, nf, empty, ne, ref_full, ref_nf, ref_empty, ref_ne : std_logic;

  function bit_of(test : boolean) return std_logic is
  begin
    if test then return '1'; else return '0'; end if;
  end function;
begin
  clk <= not clk after 5 ns;
  direct : if mode=0 generate
    a : entity reference.SyncFifo generic map(depth,bits,hi)
      port map(clk,rst,data,wr,ref_full,ref_nf,ref_data,rd,ref_empty);
    b : entity candidate.SyncFifo generic map(depth,bits,hi)
      port map(clk,rst,data,wr,full,nf,got_data,rd,empty);
  end generate;
  prefetched : if mode=1 generate
    a : entity reference.SyncFifoFallThrough generic map(depth,bits,hi,lo)
      port map(clk,rst,data,wr,ref_full,ref_nf,ref_data,rd,ref_empty,ref_ne);
    b : entity candidate.SyncFifoFallThrough generic map(depth,bits,hi,lo)
      port map(clk,rst,data,wr,full,nf,got_data,rd,empty,ne);
  end generate;
  lut : if mode=2 generate
    a : entity reference.SyncFifoFallThroughMLAB generic map(depth,bits,hi,lo)
      port map(clk,rst,data,wr,ref_full,ref_nf,ref_data,rd,ref_empty,ref_ne);
    b : entity candidate.SyncFifoFallThroughMLAB generic map(depth,bits,hi,lo)
      port map(clk,rst,data,wr,full,nf,got_data,rd,empty,ne);
  end generate;

  process
    type queue_t is array(0 to depth-1) of word;
    variable queue : queue_t;
    variable sent, taken, tick, checked, wraps, simultaneous : natural := 0;
    variable lfsr : unsigned(31 downto 0) := x"8f53cb7b";
    variable expected : word;
    variable valid, was_near_full, was_near_empty : boolean := false;
    procedure step(w, r : boolean; clear : boolean := false) is
      variable before : natural := sent - taken;
      variable after_count : natural;
      variable push : boolean := w and before<depth-1;
      variable pop : boolean := r and before>0;
      variable at_end, at_start : boolean;
      variable value : word;
    begin
      lfsr := lfsr(30 downto 0) & (lfsr(31) xor lfsr(21) xor lfsr(1) xor lfsr(0));
      for k in value'range loop
        value(k) := lfsr(k mod 32) xor lfsr((k/7+tick) mod 32);
      end loop;
      data <= value;
      rst <= bit_of(clear);
      -- The original MLAB controller advances the pointer on every strobe.
      -- Only supply legal requests on that port. Test rejected requests on both GPU protocols.
      wr <= bit_of(w and (mode/=2 or push));
      rd <= bit_of(r and (mode/=2 or pop));
      wait until rising_edge(clk);
      wait for 1 ns;
      tick := tick+1;
      if clear then
        sent := 0;
        taken := 0;
        valid := false;
      else
        if pop then
          expected := queue(taken mod depth);
          valid := true;
          taken := taken+1;
        end if;
        if push then
          queue(sent mod depth) := value;
          sent := sent+1;
          if sent mod depth=0 then wraps := wraps+1; end if;
        end if;
        if push and pop then simultaneous := simultaneous+1; end if;
        if mode=2 then
          was_near_full := sent-taken>=hi;
          was_near_empty := sent-taken<lo;
        else
          was_near_full := before>=hi;
          was_near_empty := before<lo;
        end if;
      end if;
      after_count := sent-taken;
      at_end := after_count=depth-1 or (not clear and mode/=0 and before=depth-1);
      at_start := after_count=0 or (mode=1 and (before=0 or (before=1 and pop)));
      assert full=ref_full and full=bit_of(at_end) report "Full at " & integer'image(tick) severity failure;
      assert empty=ref_empty and empty=bit_of(at_start) report "Empty at " & integer'image(tick) severity failure;
      if mode/=0 or tick>1 then
        assert nf=ref_nf and nf=bit_of(was_near_full) report "NearFull at " & integer'image(tick) severity failure;
      end if;
      if mode/=0 then
        assert ne=ref_ne and ne=bit_of(was_near_empty) report "NearEmpty at " & integer'image(tick) severity failure;
        valid := not at_start;
        expected := queue(taken mod depth);
      end if;
      if valid then
        assert got_data=ref_data and got_data=expected and not is_x(got_data)
          report "Data mismatch at " & integer'image(tick) severity failure;
        checked := checked+1;
      end if;
    end procedure;
  begin
    step(false,false,true);
    step(false,false);
    step(false,true);
    step(true,false);
    step(false,false);
    step(true,true);
    step(false,false);
    step(false,true);
    for pass in 1 to 3 loop
      for k in 0 to depth+1 loop step(true,false); end loop;
      for k in 0 to depth+1 loop step(true,true); end loop;
      for k in 0 to depth+1 loop step(false,true); end loop;
    end loop;
    for k in 1 to 4096 loop
      step(lfsr(2)='1',lfsr(13)='1',k mod 631=0);
    end loop;
    assert checked>depth and wraps>=3 and simultaneous>=depth severity failure;
    report "PASS,FIFO," & integer'image(mode) & "," & integer'image(depth) & "," &
      integer'image(bits) & "," & integer'image(hi) & "," & integer'image(lo) & "," &
      integer'image(tick) & "," & integer'image(checked) & "," & integer'image(wraps) &
      "," & integer'image(simultaneous);
    std.env.finish;
  end process;
end architecture;
