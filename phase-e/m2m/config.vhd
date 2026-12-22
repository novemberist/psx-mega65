----------------------------------------------------------------------------------
-- PSX-MEGA65 (Phase E) M2M On-Screen-Menu Configuration
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity config is
port (
   clk_i       : in std_logic;
   address_i   : in std_logic_vector(27 downto 0);
   data_o      : out std_logic_vector(15 downto 0)
);
end entity config;

architecture beh of config is

constant CHR_LINE_1  : character := character'val(196);
constant CHR_LINE_5  : string := CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1;
constant CHR_LINE_10 : string := CHR_LINE_5 & CHR_LINE_5;

constant WHS_RECORDS   : natural := 2;
constant WHS_MAX_PAGES : natural := 1;

constant SEL_WHS       : std_logic_vector(15 downto 0) := x"1000";
type WHS_INDEX_TYPE is array (0 to WHS_MAX_PAGES - 1) of natural;
type WHS_RECORD_TYPE is record
   page_count  : natural;
   page_start  : WHS_INDEX_TYPE;
   page_length : WHS_INDEX_TYPE;
end record;
type WHS_RECORD_ARRAY_TYPE is array (0 to WHS_RECORDS - 1) of WHS_RECORD_TYPE;

constant SCR_WELCOME : string :=
   "PSX-MEGA65 R6\n" &
   "Phase E / U44 110 MHz SDRAM Build\n\n" &
   "  Key / Joy1       PSX Pad 1\n" &
   "  " & CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_1 & CHR_LINE_1 & "\n" &
   "  Cursor / Joy1    D-Pad\n" &
   "  Z / Joy1 Fire    Cross (X)\n" &
   "  X / C / V        Circle/Sq/Tri\n" &
   "  Q / E / 1 / 3    L1/R1/L2/R2\n" &
   "  Return / R-Shf   Start / Select\n" &
   "  Help             Options Menu\n\n" &
   "  Press Space to continue.\n";

constant HELP_1 : string :=
   "\n PSX-MEGA65 R6 Quick Reference\n\n" &
   " D-Pad: Arrows / W A S D / Joy 1\n" &
   " X/O/Sq/Tri: Z/X/C/V or K/L/J/I\n" &
   " L1/R1: Q/E  L2/R2: 1/3  Fire=X\n" &
   " Start/Sel: Return / R-Shift\n" &
   " Menu: HELP | Remap & Mouse:\n" &
   "   HELP -> Input & Mouse\n" &
   " SD: /psx/bios.bin & .p65\n\n" &
   " Press Space to close this screen.\n";

constant WHS_DATA : string := SCR_WELCOME & HELP_1;
constant SCR_WELCOME_START : natural := 0;
constant HELP_1_START      : natural := SCR_WELCOME'length;

constant WHS : WHS_RECORD_ARRAY_TYPE := (
   (page_count => 1, page_start => (0 => SCR_WELCOME_START), page_length => (0 => SCR_WELCOME'length)),
   (page_count => 1, page_start => (0 => HELP_1_START),      page_length => (0 => HELP_1'length))
);

constant SEL_DIR_START     : std_logic_vector(15 downto 0) := x"0100";
constant SEL_CFG_FILE      : std_logic_vector(15 downto 0) := x"0101";
constant DIR_START         : string := "/psx";
constant CFG_FILE          : string := "/psx/psxcfg";

constant SEL_GENERAL       : std_logic_vector(15 downto 0) := x"0110";
constant RESET_COUNTER     : natural := 100;
constant OPTM_PAUSE        : boolean := false;
constant WELCOME_ACTIVE    : boolean := false;
constant WELCOME_AT_RESET  : boolean := false;
constant KEYBOARD_AT_RESET : boolean := false;
constant JOY_1_AT_RESET    : boolean := false;
constant JOY_2_AT_RESET    : boolean := false;
constant KEYBOARD_AT_OSD   : boolean := false;
constant JOY_1_AT_OSD      : boolean := false;
constant JOY_2_AT_OSD      : boolean := false;
constant ASCAL_USAGE       : natural := 2;
constant ASCAL_MODE        : natural := 0;
constant SAVE_SETTINGS     : boolean := true;
constant VD_ANTI_THRASHING_DELAY : natural := 2000;
constant VD_ITERATION_SIZE       : natural := 100;

constant SEL_CORENAME      : std_logic_vector(15 downto 0) := x"0200";
constant CORENAME          : string := "PSX-MEGA65 R6 beta.3";

constant SEL_OPTM_ITEMS       : std_logic_vector(15 downto 0) := x"0300";
constant SEL_OPTM_GROUPS      : std_logic_vector(15 downto 0) := x"0301";
constant SEL_OPTM_STDSEL      : std_logic_vector(15 downto 0) := x"0302";
constant SEL_OPTM_LINES       : std_logic_vector(15 downto 0) := x"0303";
constant SEL_OPTM_START       : std_logic_vector(15 downto 0) := x"0304";
constant SEL_OPTM_ICOUNT      : std_logic_vector(15 downto 0) := x"0305";
constant SEL_OPTM_MOUNT_DRV   : std_logic_vector(15 downto 0) := x"0306";
constant SEL_OPTM_SINGLESEL   : std_logic_vector(15 downto 0) := x"0307";
constant SEL_OPTM_MOUNT_STR   : std_logic_vector(15 downto 0) := x"0308";
constant SEL_OPTM_DIMENSIONS  : std_logic_vector(15 downto 0) := x"0309";
constant SEL_OPTM_SAVING_STR  : std_logic_vector(15 downto 0) := x"030A";
constant SEL_OPTM_HELP        : std_logic_vector(15 downto 0) := x"0310";
constant SEL_OPTM_CRTROM      : std_logic_vector(15 downto 0) := x"0311";
constant SEL_OPTM_CRTROM_STR  : std_logic_vector(15 downto 0) := x"0312";

constant OPTM_G_TEXT       : integer := 16#00000#;
constant OPTM_G_CLOSE      : integer := 16#000FF#;
constant OPTM_G_STDSEL     : integer := 16#00100#;
constant OPTM_G_LINE       : integer := 16#00200#;
constant OPTM_G_START      : integer := 16#00400#;
constant OPTM_G_HEADLINE   : integer := 16#01000#;
constant OPTM_G_SINGLESEL  : integer := 16#08000#;
constant OPTM_G_MOUNT_DRV  : integer := 16#08800#;
constant OPTM_G_HELP       : integer := 16#0A000#;
constant OPTM_G_SUBMENU    : integer := 16#0C000#;
constant OPTM_G_LOAD_ROM   : integer := 16#18000#;
constant OPTM_GTC          : natural := 17;

constant OPTM_S_MOUNT      : string := "<Mount>";
constant OPTM_S_CRTROM     : string := "<Load>";
constant OPTM_S_SAVING     : string := "<Saving>";

constant OPTM_SIZE         : natural := 59;
constant OPTM_DX           : natural := 23;
constant OPTM_DY           : natural := 28;

constant OPTM_ITEMS        : string :=
   " PSX-MEGA65 R6\n"       &
   "\n"                     &
   " HDMI: %s\n"            &
   " HDMI Settings\n"       &
   "\n"                     &
   " 720p 50 Hz 16:9\n"     &
   " 720p 60 Hz 16:9\n"     &
   " 576p 50 Hz 4:3\n"      &
   " 576p 50 Hz 5:4\n"      &
   " 640x480 60 Hz\n"       &
   " 720x480 59.94 Hz\n"    &
   " 800x600 60 Hz\n"       &
   "\n"                     &
   " Back to main menu\n"   &
   "\n"                     &
   " Display & Audio\n"     &
   "\n"                     &
   " HDMI: CRT emulation\n" &
   " HDMI: Zoom-in\n"       &
   " Audio improvements\n"  &
   " Flip Joystick Ports\n" &
   "\n"                     &
   " System\n"              &
   "\n"                     &
   " Controls & Help\n"     &
   " HDMI: Sharp Scaling\n" &
   "\n"                     &
   " PSX Control\n"         &
   "\n"                     &
   " Load CD (.p65)\n"      &
   " Eject / Swap Disc\n"   &
   " Save MemCard 1\n"      &
   " BIOS Region: EU\n"     &
   " BIOS Region: US\n"     &
   " BIOS Region: JP\n"     &
   " Reset PSX\n"           &
   " Input & Mouse\n"       &
   " Input & Mouse\n"       &
   "\n"                     &
   " Mouse: Off\n"          &
   " Mouse: PSX Port 1\n"   &
   " Mouse: PSX Port 2\n"   &
   "\n"                     &
   " Type: 1351 (POT)\n"    &
   " Type: Amiga (Quad)\n"  &
   "\n"                     &
   " DB9 Port: Port 1\n"    &
   " DB9 Port: Port 2\n"    &
   "\n"                     &
   " Remap Controls...\n"   &
   " Reset Default Keys\n"  &
   "\n"                     &
   " Mouse Speed: 1.0x\n"   &
   " Mouse Speed: 1.5x\n"   &
   " Mouse Speed: 2.0x\n"   &
   "\n"                     &
   " Back to main menu\n"   &
   "\n"                     &
   " Close Menu\n";

constant OPTM_G_HDMI       : integer := 1;
constant OPTM_G_CRT        : integer := 2;
constant OPTM_G_Zoom       : integer := 3;
constant OPTM_G_Audio      : integer := 4;
constant OPTM_G_FlipJoy    : integer := 5;
constant OPTM_G_HelpMenu   : integer := 6;
constant OPTM_G_HDMI_SHARP : integer := 7;
constant OPTM_G_PSX_LOAD   : integer := 8;
constant OPTM_G_PSX_EJECT  : integer := 9;
constant OPTM_G_PSX_SAVE   : integer := 10;
constant OPTM_G_PSX_REG    : integer := 11;
constant OPTM_G_PSX_RST    : integer := 12;
constant OPTM_G_PSX_MOUSE  : integer := 13;
constant OPTM_G_MOUSE_TYPE : integer := 14;
constant OPTM_G_MOUSE_DB9  : integer := 15;
constant OPTM_G_REMAP      : integer := 16;
constant OPTM_G_RESET_KEYS : integer := 17;
constant OPTM_G_MOUSE_SPD  : integer := 18;

type OPTM_GTYPE is array (0 to OPTM_SIZE - 1) of integer range 0 to 2**OPTM_GTC - 1;

constant OPTM_GROUPS       : OPTM_GTYPE := (
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 0: PSX-MEGA65 R6
   OPTM_G_LINE,                            -- 1
   OPTM_G_SUBMENU + OPTM_G_START,          -- 2: HDMI: %s (start cursor)
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 3: HDMI Settings
   OPTM_G_LINE,                            -- 4
   OPTM_G_HDMI,                            -- 5: 720p 50
   OPTM_G_HDMI + OPTM_G_STDSEL,            -- 6: 720p 60 (default)
   OPTM_G_HDMI,                            -- 7: 576p 4:3
   OPTM_G_HDMI,                            -- 8: 576p 5:4
   OPTM_G_HDMI,                            -- 9: 640x480
   OPTM_G_HDMI,                            -- 10: 720x480
   OPTM_G_HDMI,                            -- 11: 800x600
   OPTM_G_LINE,                            -- 12
   OPTM_G_CLOSE + OPTM_G_SUBMENU,          -- 13: Back
   OPTM_G_LINE,                            -- 14
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 15: Display & Audio
   OPTM_G_LINE,                            -- 16
   OPTM_G_CRT     + OPTM_G_SINGLESEL,      -- 17
   OPTM_G_Zoom    + OPTM_G_SINGLESEL,      -- 18
   OPTM_G_Audio   + OPTM_G_SINGLESEL,      -- 19
   OPTM_G_FlipJoy + OPTM_G_SINGLESEL,      -- 20
   OPTM_G_LINE,                            -- 21
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 22: System
   OPTM_G_LINE,                            -- 23
   OPTM_G_HelpMenu + OPTM_G_HELP,                          -- 24: Controls & Help
   OPTM_G_HDMI_SHARP + OPTM_G_SINGLESEL + OPTM_G_STDSEL,   -- 25: HDMI: Sharp Scaling
   OPTM_G_LINE,                            -- 26
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 27: PSX Control
   OPTM_G_LINE,                            -- 28
   OPTM_G_PSX_LOAD  + OPTM_G_SINGLESEL,    -- 29: Load CD (.p65)
   OPTM_G_PSX_EJECT + OPTM_G_SINGLESEL,    -- 30: Eject / Swap Disc
   OPTM_G_PSX_SAVE  + OPTM_G_SINGLESEL,    -- 31: Save MemCard 1
   OPTM_G_PSX_REG   + OPTM_G_STDSEL,       -- 32: BIOS Region: EU
   OPTM_G_PSX_REG,                         -- 33: BIOS Region: US
   OPTM_G_PSX_REG,                         -- 34: BIOS Region: JP
   OPTM_G_PSX_RST   + OPTM_G_SINGLESEL,    -- 35: Reset PSX
   OPTM_G_SUBMENU,                         -- 36: Input & Mouse (submenu entry)
   OPTM_G_TEXT + OPTM_G_HEADLINE,          -- 37: Input & Mouse (submenu title)
   OPTM_G_LINE,                            -- 38
   OPTM_G_PSX_MOUSE  + OPTM_G_STDSEL,      -- 39: Mouse: Off
   OPTM_G_PSX_MOUSE,                       -- 40: Mouse: PSX Port 1
   OPTM_G_PSX_MOUSE,                       -- 41: Mouse: PSX Port 2
   OPTM_G_LINE,                            -- 42
   OPTM_G_MOUSE_TYPE + OPTM_G_STDSEL,      -- 43: Type: 1351 (POT)
   OPTM_G_MOUSE_TYPE,                      -- 44: Type: Amiga (Quad)
   OPTM_G_LINE,                            -- 45
   OPTM_G_MOUSE_DB9  + OPTM_G_STDSEL,      -- 46: DB9 Port: Port 1
   OPTM_G_MOUSE_DB9,                       -- 47: DB9 Port: Port 2
   OPTM_G_LINE,                            -- 48
   OPTM_G_REMAP      + OPTM_G_SINGLESEL,   -- 49: Remap Controls...
   OPTM_G_RESET_KEYS + OPTM_G_SINGLESEL,   -- 50: Reset Default Keys
   OPTM_G_LINE,                            -- 51
   OPTM_G_MOUSE_SPD  + OPTM_G_STDSEL,      -- 52: Mouse Speed: 1.0x
   OPTM_G_MOUSE_SPD,                       -- 53: Mouse Speed: 1.5x
   OPTM_G_MOUSE_SPD,                       -- 54: Mouse Speed: 2.0x
   OPTM_G_LINE,                            -- 55
   OPTM_G_CLOSE + OPTM_G_SUBMENU,          -- 56: Back
   OPTM_G_LINE,                            -- 57
   OPTM_G_CLOSE                            -- 58: Close Menu
);

begin

addr_decode : process(clk_i)
   pure function str2data(str : string; index : integer) return std_logic_vector is
   variable strpos : integer;
   begin
      strpos := index + 1;
      if strpos <= str'length then
         return std_logic_vector(to_unsigned(character'pos(str(strpos)), 16));
      else
         return X"0000";
      end if;
   end function str2data;

   pure function getDXDY(dx, dy, index: natural) return std_logic_vector is
   begin
      case index is
         when 0 => return std_logic_vector(to_unsigned(dx + 2, 16));
         when 1 => return std_logic_vector(to_unsigned(dy + 2, 16));
         when others => return X"0000";
      end case;
   end function getDXDY;

   pure function bool2slv(b: boolean) return std_logic_vector is
   begin
      if b then return x"0001"; else return x"0000"; end if;
   end function bool2slv;

   function getGenConf(index: natural) return std_logic_vector is
   begin
      case index is
         when 1      => return std_logic_vector(to_unsigned(RESET_COUNTER, 16));
         when 2      => return bool2slv(OPTM_PAUSE);
         when 3      => return bool2slv(WELCOME_ACTIVE);
         when 4      => return bool2slv(WELCOME_AT_RESET);
         when 5      => return bool2slv(KEYBOARD_AT_RESET);
         when 6      => return bool2slv(JOY_1_AT_RESET);
         when 7      => return bool2slv(JOY_2_AT_RESET);
         when 8      => return bool2slv(KEYBOARD_AT_OSD);
         when 9      => return bool2slv(JOY_1_AT_OSD);
         when 10     => return bool2slv(JOY_2_AT_OSD);
         when 11     => return std_logic_vector(to_unsigned(ASCAL_USAGE, 16));
         when 12     => return std_logic_vector(to_unsigned(ASCAL_MODE, 16));
         when 13     => return std_logic_vector(to_unsigned(VD_ANTI_THRASHING_DELAY, 16));
         when 14     => return std_logic_vector(to_unsigned(VD_ITERATION_SIZE, 16));
         when 15     => return bool2slv(SAVE_SETTINGS);
         when others => return x"0000";
      end case;
   end function getGenConf;

   variable index           : integer;
   variable whs_page_index  : integer;
   variable whs_array_index : integer;
   variable grp_v           : unsigned(OPTM_GTC - 1 downto 0);
begin
   if falling_edge(clk_i) then
      index := to_integer(unsigned(address_i(11 downto 0)));
      whs_page_index  := to_integer(unsigned(address_i(19 downto 12)));
      whs_array_index := to_integer(unsigned(address_i(23 downto 20)));
      if index < OPTM_SIZE then
         grp_v := to_unsigned(OPTM_GROUPS(index), OPTM_GTC);
      else
         grp_v := (others => '0');
      end if;
      data_o <= x"EEEE";

      if address_i(27 downto 24) = SEL_WHS(15 downto 12) then
         if whs_array_index < WHS_RECORDS then
            if index = 4095 then
               data_o <= std_logic_vector(to_unsigned(WHS(whs_array_index).page_count, 16));
            else
               if whs_page_index < WHS_MAX_PAGES and index < WHS(whs_array_index).page_length(whs_page_index) then
                  data_o <= str2data(WHS_DATA, WHS(whs_array_index).page_start(whs_page_index) + index);
               else
                  data_o <= (others => '0');
               end if;
            end if;
         end if;
      else
         case address_i(27 downto 12) is
            when SEL_GENERAL           => data_o <= getGenConf(index);
            when SEL_DIR_START         => data_o <= str2data(DIR_START, index);
            when SEL_CFG_FILE          => data_o <= str2data(CFG_FILE, index);
            when SEL_CORENAME          => data_o <= str2data(CORENAME, index);
            when SEL_OPTM_ITEMS        => data_o <= str2data(OPTM_ITEMS, index);
            when SEL_OPTM_MOUNT_STR    => data_o <= str2data(OPTM_S_MOUNT, index);
            when SEL_OPTM_CRTROM_STR   => data_o <= str2data(OPTM_S_CRTROM, index);
            when SEL_OPTM_SAVING_STR   => data_o <= str2data(OPTM_S_SAVING, index);
            when SEL_OPTM_GROUPS       => data_o <= std_logic(grp_v(15)) &
                                                    std_logic(grp_v(14)) & "0" &
                                                    std_logic(grp_v(12)) & "0000" &
                                                    std_logic_vector(grp_v(7 downto 0));
            when SEL_OPTM_STDSEL       => data_o <= x"000" & "000" & std_logic(grp_v(8));
            when SEL_OPTM_LINES        => data_o <= x"000" & "000" & std_logic(grp_v(9));
            when SEL_OPTM_START        => data_o <= x"000" & "000" & std_logic(grp_v(10));
            when SEL_OPTM_MOUNT_DRV    => data_o <= x"000" & "000" & std_logic(grp_v(11));
            when SEL_OPTM_HELP         => data_o <= x"000" & "000" & std_logic(grp_v(13));
            when SEL_OPTM_SINGLESEL    => data_o <= x"000" & "000" & std_logic(grp_v(15));
            when SEL_OPTM_CRTROM       => data_o <= x"000" & "000" & std_logic(grp_v(16));
            when SEL_OPTM_ICOUNT       => data_o <= x"00" & std_logic_vector(to_unsigned(OPTM_SIZE, 8));
            when SEL_OPTM_DIMENSIONS   => data_o <= getDXDY(OPTM_DX, OPTM_DY, index);
            when others                => null;
         end case;
      end if;
   end if;
end process;

end architecture beh;
