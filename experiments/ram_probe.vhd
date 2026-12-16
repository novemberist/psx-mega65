-- Compare the banked GHDL input and the upstream simulation architecture.
-- All enabled concurrent writes target disjoint words. CS is tied to its default.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library reference;
library candidate;

entity ram_probe is
  generic (aa, wa, ab, wb : positive);
end entity;

architecture test of ram_probe is
  signal ca, cb, ea, eb, wea, web : std_logic := '0';
  signal addra : std_logic_vector(aa-1 downto 0) := (others => '0');
  signal addrb : std_logic_vector(ab-1 downto 0) := (others => '0');
  signal da, ra, qa : std_logic_vector(wa-1 downto 0) := (others => '0');
  signal db, rb, qb : std_logic_vector(wb-1 downto 0) := (others => '0');

  function pattern(address, width, salt : natural) return std_logic_vector is
    variable value : std_logic_vector(width-1 downto 0);
    variable pos : natural;
  begin
    for i in 0 to width/8 - 1 loop
      pos := address * (width/8) + i;
      value(8*i+7 downto 8*i) :=
        std_logic_vector(to_unsigned((pos * 73 + pos/256 + salt) mod 256, 8));
    end loop;
    return value;
  end function;
begin
  assert 2**aa * wa = 2**ab * wb severity failure;
  ca <= not ca after 7 ns;
  cb <= not cb after 11 ns;

  baseline : entity reference.dpram_dif
    generic map(aa,wa,ab,wb)
    port map(ca,ea,addra,da,wea,ra,cb,eb,addrb,db,web,rb);
  banked : entity candidate.dpram_dif
    generic map(aa,wa,ab,wb)
    port map(ca,ea,addra,da,wea,qa,cb,eb,addrb,db,web,qb);

  process
    procedure access_range(
      signal clk : in std_logic;
      signal enable, wr : out std_logic;
      signal addr, data : out std_logic_vector;
      signal expected, actual : in std_logic_vector;
      constant writing : std_logic;
      constant salt : natural
    ) is
      variable target : std_logic_vector(data'range);
    begin
      for i in 0 to 2**addr'length - 1 loop
        target := pattern(i,data'length,salt);
        enable <= '1';
        addr <= std_logic_vector(to_unsigned(i,addr'length));
        data <= target;
        wr <= writing;
        wait until rising_edge(clk);
        wait for 1 ns;
        assert actual = expected and actual = target
          report "Unexpected result at word " & integer'image(i) severity failure;
        if i mod 11 = 0 then
          enable <= '0';
          wr <= '1';
          addr <= std_logic_vector(to_unsigned((i+1) mod 2**addr'length,addr'length));
          data <= not target;
          wait until rising_edge(clk);
          wait for 1 ns;
          assert actual = target and actual = expected report "CE failed" severity failure;
        end if;
      end loop;
      wr <= '0';
      enable <= '0';
    end procedure;
  begin
    -- Read power-up zeros through both ports.
    ea <= '1';
    eb <= '1';
    wait for 24 ns;
    assert unsigned(qa) = 0 and unsigned(qb) = 0 and qa = ra and qb = rb severity failure;
    ea <= '0';
    eb <= '0';
    access_range(ca, ea, wea, addra, da, ra, qa, '1', 17);
    access_range(cb, eb, web, addrb, db, rb, qb, '0', 17);
    access_range(cb, eb, web, addrb, db, rb, qb, '1', 131);
    access_range(ca, ea, wea, addra, da, ra, qa, '0', 131);
    -- Run both clocks together on opposite halves of the same memory.
    ea <= '1';
    eb <= '1';
    wea <= '1';
    web <= '1';
    for i in 0 to 63 loop
      addra <= std_logic_vector(to_unsigned(i mod 2**(aa-1),aa));
      addrb <= std_logic_vector(to_unsigned(2**(ab-1) + i mod 2**(ab-1),ab));
      da <= pattern(i,wa,81);
      db <= pattern(i,wb,93);
      wait for 44 ns;
      assert qa = ra and qa = da and qb = rb and qb = db severity failure;
    end loop;
    report "PASS," & integer'image(2**aa) & "x" & integer'image(wa) & "," &
      integer'image(2**ab) & "x" & integer'image(wb);
    std.env.finish;
  end process;
end architecture;
