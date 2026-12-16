-- PSX memory interfaces for 7-series. Each port holds its output while
-- disabled and returns its own new word on a write. No cross-port bypass.
-- Shared variables implement the two-clock Vivado inference template.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpram is
  generic (addr_width : integer := 8; data_width : integer := 8);
  port (
    clock_a   : in  std_logic;
    clken_a   : in  std_logic := '1';
    address_a : in  std_logic_vector(addr_width-1 downto 0);
    data_a    : in  std_logic_vector(data_width-1 downto 0);
    wren_a    : in  std_logic := '0';
    q_a       : out std_logic_vector(data_width-1 downto 0);
    clock_b   : in  std_logic;
    clken_b   : in  std_logic := '1';
    address_b : in  std_logic_vector(addr_width-1 downto 0);
    data_b    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
    wren_b    : in  std_logic := '0';
    q_b       : out std_logic_vector(data_width-1 downto 0)
  );
end entity;

architecture rtl of dpram is
  type words is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
  shared variable ram : words := (others => (others => '0'));
begin
  process(clock_a)
  begin
    if rising_edge(clock_a) then
      if clken_a = '1' then
        if wren_a = '1' then
          ram(to_integer(unsigned(address_a))) := data_a;
        end if;
        q_a <= ram(to_integer(unsigned(address_a)));
      end if;
    end if;
  end process;
  process(clock_b)
  begin
    if rising_edge(clock_b) then
      if clken_b = '1' then
        if wren_b = '1' then
          ram(to_integer(unsigned(address_b))) := data_b;
        end if;
        q_b <= ram(to_integer(unsigned(address_b)));
      end if;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- A wide word contains a power-of-two number of consecutive little-endian lanes.
entity b1_wide_ram is
  generic (wide_addr, wide_bits, lane_addr, lane_bits : positive);
  port (
    wc, we, ww : in std_logic;
    wa : in std_logic_vector(wide_addr-1 downto 0);
    wd : in std_logic_vector(wide_bits-1 downto 0);
    wq : out std_logic_vector(wide_bits-1 downto 0);
    lc, le, lw : in std_logic;
    la : in std_logic_vector(lane_addr-1 downto 0);
    ld : in std_logic_vector(lane_bits-1 downto 0);
    lq : out std_logic_vector(lane_bits-1 downto 0)
  );
end entity;

architecture rtl of b1_wide_ram is
  constant extra : positive := lane_addr-wide_addr;
  type lanes is array(0 to 2**lane_addr-1) of std_logic_vector(lane_bits-1 downto 0);
  shared variable ram : lanes := (others => (others => '0'));
begin
  assert wide_bits = lane_bits * (2**extra) report "Unequal port capacities" severity failure;
  process(wc)
    variable index : unsigned(lane_addr-1 downto 0);
  begin
    if rising_edge(wc) then
      if we = '1' then
        for i in 0 to 2**extra-1 loop
          index := unsigned(wa) & to_unsigned(i,extra);
          if ww = '1' then
            ram(to_integer(index)) := wd((i+1)*lane_bits-1 downto i*lane_bits);
          end if;
          wq((i+1)*lane_bits-1 downto i*lane_bits) <= ram(to_integer(index));
        end loop;
      end if;
    end if;
  end process;
  process(lc)
  begin
    if rising_edge(lc) then
      if le = '1' then
        if lw = '1' then
          ram(to_integer(unsigned(la))) := ld;
        end if;
        lq <= ram(to_integer(unsigned(la)));
      end if;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;

-- First twelve pins follow sim/system/src/mem. All hardware clients use
-- named associations. Retain the additional active-high selects of rtl/.
entity dpram_dif is
  generic (addr_width_a : integer := 8; data_width_a : integer := 8;
           addr_width_b : integer := 8; data_width_b : integer := 8);
  port (
    clock_a   : in std_logic;
    clken_a   : in std_logic := '1';
    address_a : in std_logic_vector(addr_width_a-1 downto 0);
    data_a    : in std_logic_vector(data_width_a-1 downto 0) := (others => '0');
    wren_a    : in std_logic := '0';
    q_a       : out std_logic_vector(data_width_a-1 downto 0);
    clock_b   : in std_logic;
    clken_b   : in std_logic := '1';
    address_b : in std_logic_vector(addr_width_b-1 downto 0) := (others => '0');
    data_b    : in std_logic_vector(data_width_b-1 downto 0) := (others => '0');
    wren_b    : in std_logic := '0';
    q_b       : out std_logic_vector(data_width_b-1 downto 0);
    cs_a      : in std_logic := '1';
    cs_b      : in std_logic := '1'
  );
end entity;

architecture rtl of dpram_dif is
  signal qa : std_logic_vector(data_width_a-1 downto 0);
  signal qb : std_logic_vector(data_width_b-1 downto 0);
  signal wa,wb : std_logic;
begin
  assert 2**addr_width_a*data_width_a = 2**addr_width_b*data_width_b
    report "Unequal port capacities" severity failure;
  wa <= wren_a and cs_a;
  wb <= wren_b and cs_b;
  q_a <= qa when cs_a='1' else (others => '1');
  q_b <= qb when cs_b='1' else (others => '1');

  same : if data_width_a=data_width_b generate
    mem : entity work.dpram generic map(addr_width_a,data_width_a)
      port map(clock_a,clken_a,address_a,data_a,wa,qa,clock_b,clken_b,address_b,data_b,wb,qb);
  end generate;
  wide_a : if data_width_a>data_width_b generate
    mem : entity work.b1_wide_ram generic map(addr_width_a,data_width_a,addr_width_b,data_width_b)
      port map(clock_a,clken_a,wa,address_a,data_a,qa,clock_b,clken_b,wb,address_b,data_b,qb);
  end generate;
  wide_b : if data_width_b>data_width_a generate
    mem : entity work.b1_wide_ram generic map(addr_width_b,data_width_b,addr_width_a,data_width_a)
      port map(clock_b,clken_b,wb,address_b,data_b,qb,clock_a,clken_a,wa,address_a,data_a,qa);
  end generate;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity RamMLAB is
  generic (width : natural; width_byteena : natural := 1; widthad : natural);
  port (
    inclock, wren : in std_logic;
    data : in std_logic_vector(width-1 downto 0);
    wraddress, rdaddress : in std_logic_vector(widthad-1 downto 0);
    q : out std_logic_vector(width-1 downto 0)
  );
end entity;

architecture rtl of RamMLAB is
  type words is array (0 to 2**widthad-1) of std_logic_vector(width-1 downto 0);
  signal ram : words := (others => (others => '0'));
  attribute ram_style : string;
  attribute ram_style of ram : signal is "distributed";
begin
  assert width_byteena=1 report "Only full-word writes supported" severity failure;
  process(inclock)
  begin
    if rising_edge(inclock) then
      if wren='1' then
        ram(to_integer(unsigned(wraddress))) <= data;
      end if;
    end if;
  end process;
  q <= ram(to_integer(unsigned(rdaddress)));
end architecture;
