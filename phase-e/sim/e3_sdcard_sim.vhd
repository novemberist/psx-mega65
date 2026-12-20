-- Behavioral FAT32-backed SD card model drop-in for M2M/QNICE/vhdl/sdcard.vhd
-- Loads a 1024-sector (512 KiB) hex image from CWD ("e3_sd.hex") and handles
-- QNICE register R/W + 512-byte sector READ/WRITE commands in simulation.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;

entity sdcard is
generic (
   HEX_FILE : string := "e3_sd.hex"
);
port (
   clk      : in  std_logic;
   reset    : in  std_logic;

   en       : in  std_logic;
   we       : in  std_logic;
   reg      : in  std_logic_vector(2 downto 0);
   data_in  : in  std_logic_vector(15 downto 0);
   data_out : out std_logic_vector(15 downto 0);

   sd_reset : out std_logic;
   sd_clk   : out std_logic;
   sd_mosi  : out std_logic;
   sd_miso  : in  std_logic
);
end entity sdcard;

architecture sim of sdcard is
   constant C_SECTORS : integer := 2048;
   type byte_vec_t is array (0 to 511) of std_logic_vector(7 downto 0);
   type disk_t     is array (0 to C_SECTORS * 512 - 1) of std_logic_vector(7 downto 0);

   signal sec_buf      : byte_vec_t := (others => (others => '0'));
   signal reg_addr_lo  : std_logic_vector(15 downto 0) := (others => '0');
   signal reg_addr_hi  : std_logic_vector(15 downto 0) := (others => '0');
   signal reg_data_pos : std_logic_vector(15 downto 0) := (others => '0');
   signal busy_cnt     : integer range 0 to 7 := 0;
   signal wr_cnt       : integer := 0;
begin
   sd_reset <= '0';
   sd_clk   <= '0';
   sd_mosi  <= '0';

   read_mux : process(all)
      variable pos_i : integer;
      variable is_b  : std_logic;
   begin
      is_b := '0';
      if busy_cnt > 0 then
         is_b := '1';
      end if;
      pos_i := to_integer(unsigned(reg_data_pos(8 downto 0)));
      if en = '1' and we = '0' then
         case reg is
            when "000"  => data_out <= reg_addr_lo;
            when "001"  => data_out <= reg_addr_hi;
            when "010"  => data_out <= reg_data_pos;
            when "011"  => data_out <= x"00" & sec_buf(pos_i);
            when "100"  => data_out <= x"0000";
            when "101"  => data_out <= is_b & '0' & "11" & x"000";
            when others => data_out <= (others => '0');
         end case;
      else
         data_out <= (others => '0');
      end if;
   end process;

   reg_proc : process(clk)
      variable disk_mem : disk_t;
      variable loaded   : boolean := false;
      file     f        : text;
      variable fstatus  : file_open_status;
      variable ln       : line;
      variable byte_v   : std_logic_vector(7 downto 0);
      variable sec      : integer;
      variable pos_i    : integer;
      variable lba_i    : integer;
   begin
      if not loaded then
         disk_mem := (others => (others => '0'));
         file_open(fstatus, f, HEX_FILE, read_mode);
         assert fstatus = open_ok
            report "Failed to open SD hex image: " & HEX_FILE severity failure;
         sec := 0;
         while (not endfile(f)) and (sec < C_SECTORS) loop
            readline(f, ln);
            for b in 0 to 511 loop
               hread(ln, byte_v);
               disk_mem(sec * 512 + b) := byte_v;
            end loop;
            sec := sec + 1;
         end loop;
         file_close(f);
         loaded := true;
      end if;

      if falling_edge(clk) then
         if reset = '1' then
            reg_addr_lo  <= (others => '0');
            reg_addr_hi  <= (others => '0');
            reg_data_pos <= (others => '0');
            busy_cnt     <= 0;
         else
            if busy_cnt > 0 then
               busy_cnt <= busy_cnt - 1;
            end if;

            if en = '1' and we = '1' then
               pos_i := to_integer(unsigned(reg_data_pos(8 downto 0)));
               case reg is
                  when "000" => reg_addr_lo  <= data_in;
                  when "001" => reg_addr_hi  <= data_in;
                  when "010" => reg_data_pos <= data_in;
                  when "011" => sec_buf(pos_i) <= data_in(7 downto 0);
                  when "101" =>
                     if data_in = x"0000" then
                        busy_cnt <= 2;
                     elsif data_in = x"0001" then
                        lba_i := to_integer(unsigned(reg_addr_hi(3 downto 0))) * 65536 + to_integer(unsigned(reg_addr_lo));
                        if lba_i < C_SECTORS then
                           for b in 0 to 511 loop
                              sec_buf(b) <= disk_mem(lba_i * 512 + b);
                           end loop;
                        end if;
                        busy_cnt <= 3;
                     elsif data_in = x"0002" then
                        lba_i := to_integer(unsigned(reg_addr_hi(3 downto 0))) * 65536 + to_integer(unsigned(reg_addr_lo));
                        if lba_i < C_SECTORS then
                           for b in 0 to 511 loop
                              disk_mem(lba_i * 512 + b) := sec_buf(b);
                           end loop;
                           if wr_cnt = 0 or wr_cnt = 255 then
                              report "E3_SD_WRITE lba=" & integer'image(lba_i) &
                                     " w0=" & integer'image(to_integer(unsigned(sec_buf(33))) * 256 + to_integer(unsigned(sec_buf(32)))) &
                                     " wr_cnt=" & integer'image(wr_cnt + 1);
                           end if;
                           wr_cnt <= wr_cnt + 1;
                        end if;
                        busy_cnt <= 3;
                     end if;
                  when others => null;
               end case;
            end if;
         end if;
      end if;
   end process;
end architecture sim;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity e3_cfg_shim is
port (
   clk_i     : in  std_logic;
   address_i : in  std_logic_vector(27 downto 0);
   data_o    : out std_logic_vector(15 downto 0)
);
end entity e3_cfg_shim;

architecture rtl of e3_cfg_shim is
begin
   u_cfg : entity work.config
      port map (
         clk_i     => clk_i,
         address_i => address_i,
         data_o    => data_o
      );
end architecture rtl;
