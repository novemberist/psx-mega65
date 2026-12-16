-- Native synchronous storage for the two GPU FIFO protocols.
-- The output buffer of the prefetch version needs one edge to become
-- valid after the first push or after replacing the last word in place.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity b1_queue is
  generic (depth, bits : positive; high_mark, low_mark : natural; prefetch : boolean);
  port (
    clk, reset : in std_logic;
    data_in : in std_logic_vector(bits-1 downto 0);
    push_request : in std_logic;
    full : out std_logic;
    near_full : out std_logic := '0';
    data_out : out std_logic_vector(bits-1 downto 0) := (others => '0');
    pop_request : in std_logic;
    empty : out std_logic;
    near_empty : out std_logic := '0'
  );
end entity;

architecture rtl of b1_queue is
  function addr_bits(n : positive) return positive is
    variable b : positive := 1;
  begin
    while 2**b<n loop b := b+1; end loop;
    return b;
  end function;
  constant ab : positive := addr_bits(depth);
  subtype pointer is unsigned(ab-1 downto 0);
  type words is array (0 to depth-1) of std_logic_vector(bits-1 downto 0);
  signal ram : words := (others => (others => '0'));
  signal head, tail, count, fetch_addr : pointer := (others => '0');
  signal early_full : std_logic := '0';
  signal early_empty : std_logic := '1';
  signal pop, push : std_logic;
begin
  assert depth = 2**ab report "FIFO needs a power-of-two depth" severity failure;
  -- Reserve one word. Full and Empty in prefetch mode are *reported*
  -- flags with an extra hold cycle. Requests use the actual occupancy.
  push <= push_request when count/=depth-1 else '0';
  pop <= pop_request when count/=0 else '0';
  fetch_addr <= head+1 when prefetch and pop='1' else head;
  full <= early_full when prefetch else '1' when count=depth-1 else '0';
  empty <= early_empty when prefetch else '1' when count=0 else '0';

  process(clk)
  begin
    if rising_edge(clk) then
      if reset='0' then
        if push='1' then ram(to_integer(tail)) <= data_in; end if;
        if prefetch or pop='1' then data_out <= ram(to_integer(fetch_addr)); end if;
      end if;
    end if;
  end process;

  process(clk)
    variable after_edge : pointer;
  begin
    if rising_edge(clk) then
      if reset='1' then
        head <= (others => '0');
        tail <= (others => '0');
        count <= (others => '0');
        early_empty <= '1';
        early_full <= '0';
      else
        after_edge := count;
        if push='1' then tail <= tail+1; after_edge := after_edge+1; end if;
        if pop='1' then head <= head+1; after_edge := after_edge-1; end if;
        count <= after_edge;
        -- Both near flags in these two interfaces observe the old count.
        if count>=high_mark then near_full <= '1'; else near_full <= '0'; end if;
        if count<low_mark then near_empty <= '1'; else near_empty <= '0'; end if;
        if count=depth-1 or after_edge=depth-1 then
          early_full <= '1';
        else
          early_full <= '0';
        end if;
        if count=0 or after_edge=0 or (count=1 and pop='1') then
          early_empty <= '1';
        else
          early_empty <= '0';
        end if;
      end if;
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;

entity SyncFifo is
  generic (SIZE, DATAWIDTH, NEARFULLDISTANCE : integer);
  port (clk, reset : in std_logic;
        Din : in std_logic_vector(DATAWIDTH-1 downto 0);
        Wr : in std_logic;
        Full, NearFull : out std_logic;
        Dout : out std_logic_vector(DATAWIDTH-1 downto 0);
        Rd : in std_logic;
        Empty : out std_logic);
end entity;

architecture rtl of SyncFifo is
begin
  queue : entity work.b1_queue generic map(SIZE, DATAWIDTH, NEARFULLDISTANCE, 0, false)
    port map(clk, reset, Din, Wr, Full, NearFull, Dout, Rd, Empty, open);
end architecture;

library ieee;
use ieee.std_logic_1164.all;

entity SyncFifoFallThrough is
  generic (SIZE, DATAWIDTH, NEARFULLDISTANCE : integer; NEAREMPTYDISTANCE : integer := 0);
  port (clk, reset : in std_logic;
        Din : in std_logic_vector(DATAWIDTH-1 downto 0);
        Wr : in std_logic;
        Full, NearFull : out std_logic := '0';
        Dout : out std_logic_vector(DATAWIDTH-1 downto 0) := (others=>'0');
        Rd : in std_logic;
        Empty : out std_logic := '1';
        NearEmpty : out std_logic := '0');
end entity;

architecture rtl of SyncFifoFallThrough is
begin
  queue : entity work.b1_queue generic map(SIZE, DATAWIDTH, NEARFULLDISTANCE, NEAREMPTYDISTANCE, true)
    port map(clk, reset, Din, Wr, Full, NearFull, Dout, Rd, Empty, NearEmpty);
end architecture;
