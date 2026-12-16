-- Cover the equal-width cache, asynchronous tag read and chip selects.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library reference;
library candidate;

entity port_probe is end entity;
architecture test of port_probe is
  signal clk, we_a, we_b, sel_a, sel_b, ce_a, ce_b : std_logic := '0';
  signal a, b : std_logic_vector(7 downto 0) := (others => '0');
  signal da, db, qa, qb, ra, rb : std_logic_vector(63 downto 0);
  signal tag, ref_tag : std_logic_vector(9 downto 0);
  signal wa, xa : std_logic_vector(63 downto 0);
  signal wb, xb : std_logic_vector(15 downto 0);
begin
  clk <= not clk after 5 ns;
  ctrl : entity candidate.dpram_dif generic map(8,64,10,16)
    port map(clk,ce_a,a,wa,we_a,xa,clk,ce_b,b & "01",wb,we_b,xb,sel_a,sel_b);
  cache : entity candidate.dpram generic map(8,64)
    port map(clk,ce_a,a,da,we_a,qa,clk,ce_b,b,db,we_b,qb);
  base : entity reference.dpram generic map(8,64)
    port map(clk,ce_a,a,da,we_a,ra,clk,ce_b,b,db,we_b,rb);
  tags : entity candidate.RamMLAB generic map(10,1,8)
    port map(clk,we_a,da(9 downto 0),a,b,tag);
  original : entity reference.RamMLAB generic map(10,1,8)
    port map(clk,we_a,da(9 downto 0),a,b,ref_tag);

  process
    procedure edge is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
      assert qa=ra and qb=rb and tag=ref_tag report "Cache differs" severity failure;
    end procedure;
  begin
    a <= x"00"; b <= x"80";
    wa <= x"1122334455667788"; wb <= x"03cd";
    da <= x"8877665544332211"; db <= x"1002030405060708";
    we_a <= '1'; we_b <= '1'; ce_a <= '1'; ce_b <= '1';
    sel_a <= '1'; sel_b <= '1';
    edge;
    assert xa=wa and xb=wb and qa=da and qb=db severity failure;
    sel_a <= '0'; sel_b <= '0';
    wa <= (others=>'0'); wb <= (others=>'0');
    wait for 1 ns;
    assert xa=x"ffffffffffffffff" and xb=x"ffff" severity failure;
    edge;
    assert xa=x"ffffffffffffffff" and xb=x"ffff" severity failure;
    sel_a <= '1'; sel_b <= '1';
    wait for 1 ns;
    assert xa=x"1122334455667788" and xb=x"03cd" severity failure;
    a <= x"80"; b <= x"00";
    ce_a <= '0'; ce_b <= '0';
    wait for 1 ns;
    assert tag=da(9 downto 0) and tag=ref_tag report "Tag read must be asynchronous" severity failure;
    edge;
    assert xa=x"1122334455667788" and xb=x"03cd" and qa=da and qb=db severity failure;
    ce_a <= '1'; ce_b <= '1'; we_a <= '0'; we_b <= '0';
    edge;
    assert xa=x"0000000003cd0000" and xb=x"5566" and qa=db and qb=da severity failure;
    -- Disabled chip output must not prevent the registered read address from changing.
    sel_a <= '0'; sel_b <= '0'; a <= x"00"; b <= x"80";
    we_a <= '1'; we_b <= '1';
    edge;
    sel_a <= '1'; sel_b <= '1';
    wait for 1 ns;
    assert xa=x"1122334455667788" and xb=x"03cd" severity failure;

    for n in 0 to 255 loop
      a <= std_logic_vector(to_unsigned(n,8));
      b <= std_logic_vector(to_unsigned(255-n,8));
      da <= std_logic_vector(to_unsigned(n+300,64));
      db <= not std_logic_vector(to_unsigned(n,64));
      we_a <= '1'; we_b <= '0';
      edge;
      assert qa=da severity failure;
    end loop;
    we_a <= '0';
    for n in 0 to 255 loop
      b <= std_logic_vector(to_unsigned(n,8));
      wait for 1 ns;
      assert unsigned(tag)=n+300 and tag=ref_tag severity failure;
      edge;
      assert unsigned(qb)=n+300 severity failure;
    end loop;
    report "PASS,PORTS,256x64,256x10,CS,CE,WRITE_FIRST";
    std.env.finish;
  end process;
end architecture;
