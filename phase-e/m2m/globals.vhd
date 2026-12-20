----------------------------------------------------------------------------------
-- PSX-MEGA65 (Phase E) M2M Globals Configuration
----------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library work;
use work.qnice_tools.all;
use work.video_modes_pkg.all;

package globals is

   constant QNICE_FIRMWARE_MONITOR   : string := "../../../M2M/QNICE/monitor/monitor.rom";
   constant QNICE_FIRMWARE_M2M       : string := "../../../CORE/m2m-rom/m2m-rom.rom";
   constant QNICE_FIRMWARE           : string := QNICE_FIRMWARE_M2M;

   -- PSX clk1x main system frequency (NTSC/PAL base 33.8688 MHz)
   constant CORE_CLK_SPEED       : natural := 33_868_800;

   -- System crystal and QNICE clock speed
   constant BOARD_CLK_SPEED      : natural := 100_000_000;
   constant QNICE_CLK_SPEED      : natural := 50_000_000;

   -- Video & OSM sizing
   constant VGA_DX               : natural := 720;
   constant VGA_DY               : natural := 576;
   constant FONT_FILE            : string  := "../font/Anikki-16x16-m2m.rom";
   constant FONT_DX              : natural := 16;
   constant FONT_DY              : natural := 16;
   constant CHARS_DX             : natural := VGA_DX / FONT_DX;
   constant CHARS_DY             : natural := VGA_DY / FONT_DY;
   constant CHAR_MEM_SIZE        : natural := CHARS_DX * CHARS_DY;
   constant VRAM_ADDR_WIDTH      : natural := f_log2(CHAR_MEM_SIZE);

   -- HyperRAM reserved for M2M framework (ascal framebuffer)
   constant C_HMAP_M2M           : std_logic_vector(15 downto 0) := x"0000";
   constant C_HMAP_DEMO          : std_logic_vector(15 downto 0) := x"0200";

   -- PSX QNICE control/streamer MMIO device ID (>= 0x0100)
   constant C_DEV_PSX_CTRL       : std_logic_vector(15 downto 0) := x"0110";

   -- Legacy MiSTer vdrives disabled (PSX CD-Ring + BIOS + MemCard use C_DEV_PSX_CTRL)
   type vd_buf_array is array(natural range <>) of std_logic_vector;
   constant C_VDNUM              : natural := 0;
   constant C_VD_DEVICE          : std_logic_vector(15 downto 0) := x"EEEE";
   constant C_VD_BUFFER          : vd_buf_array := (x"EEEE", x"EEEE");

   -- Auto/manual CRT/ROM loader disabled (handled via PSX QNICE bridge)
   type crtrom_buf_array is array(natural range<>) of std_logic_vector;
   constant ENDSTR : character := character'val(0);

   constant C_CRTROMTYPE_DEVICE     : std_logic_vector(15 downto 0) := x"0000";
   constant C_CRTROMTYPE_HYPERRAM   : std_logic_vector(15 downto 0) := x"0001";
   constant C_CRTROMTYPE_SDRAM      : std_logic_vector(15 downto 0) := x"0002";
   constant C_CRTROMTYPE_MANDATORY  : std_logic_vector(15 downto 0) := x"0003";
   constant C_CRTROMTYPE_OPTIONAL   : std_logic_vector(15 downto 0) := x"0004";

   constant C_CRTROMS_MAN_NUM       : natural := 0;
   constant C_CRTROMS_MAN           : crtrom_buf_array := (x"EEEE", x"EEEE", x"EEEE");

   constant C_CRTROMS_AUTO_NUM      : natural := 0;
   constant C_CRTROMS_AUTO_NAMES    : string  := "" & ENDSTR;
   constant C_CRTROMS_AUTO          : crtrom_buf_array := (x"EEEE", x"EEEE", x"EEEE", x"EEEE", x"EEEE");

   -- Audio filter defaults (bypassed when OPTM audio filter = 0; 12.288 MHz / 48 kHz)
   constant audio_flt_rate : std_logic_vector(31 downto 0) := std_logic_vector(to_signed(12288000, 32));
   constant audio_cx       : std_logic_vector(39 downto 0) := std_logic_vector(to_signed(4258969, 40));
   constant audio_cx0      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(3, 8));
   constant audio_cx1      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(2, 8));
   constant audio_cx2      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(1, 8));
   constant audio_cy0      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-6216759, 24));
   constant audio_cy1      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed( 6143386, 24));
   constant audio_cy2      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-2023767, 24));
   constant audio_att      : std_logic_vector( 4 downto 0) := "00000";
   constant audio_mix      : std_logic_vector( 1 downto 0) := "00";

end package globals;
