----------------------------------------------------------------------------------
-- PSX-MEGA65 (Phase E) MEGA65_Core Wrapper
-- Instantiates e1_psx_m2m_core and connects M2M QNICE, Audio, Video, Pad,
-- LEDs, and Physical R6 U44 SDRAM pins.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.globals.all;
use work.types_pkg.all;
use work.video_modes_pkg.all;

entity MEGA65_Core is
generic (
   G_BOARD : string
);
port (
   -- QNICE Clock Domain
   qnice_clk_i             : in  std_logic;
   qnice_rst_i             : in  std_logic;

   -- Video and audio mode control
   qnice_dvi_o             : out std_logic;
   qnice_video_mode_o      : out video_mode_type;
   qnice_osm_cfg_scaling_o : out std_logic_vector(8 downto 0);
   qnice_scandoubler_o     : out std_logic;
   qnice_audio_mute_o      : out std_logic;
   qnice_audio_filter_o    : out std_logic;
   qnice_zoom_crop_o       : out std_logic;
   qnice_ascal_mode_o      : out std_logic_vector(1 downto 0);
   qnice_ascal_polyphase_o : out std_logic;
   qnice_ascal_triplebuf_o : out std_logic;
   qnice_retro15kHz_o      : out std_logic;
   qnice_csync_o           : out std_logic;
   qnice_flip_joyports_o   : out std_logic;
   qnice_osm_control_i     : in  std_logic_vector(255 downto 0);
   qnice_gp_reg_i          : in  std_logic_vector(255 downto 0);

   -- Core-specific QNICE devices
   qnice_dev_id_i          : in  std_logic_vector(15 downto 0);
   qnice_dev_addr_i        : in  std_logic_vector(27 downto 0);
   qnice_dev_data_i        : in  std_logic_vector(15 downto 0);
   qnice_dev_data_o        : out std_logic_vector(15 downto 0);
   qnice_dev_ce_i          : in  std_logic;
   qnice_dev_we_i          : in  std_logic;
   qnice_dev_wait_o        : out std_logic;

   -- HyperRAM Clock Domain (unused by PSX core; M2M ascal owns HyperRAM)
   hr_clk_i                : in  std_logic;
   hr_rst_i                : in  std_logic;
   hr_core_write_o         : out std_logic;
   hr_core_read_o          : out std_logic;
   hr_core_address_o       : out std_logic_vector(31 downto 0);
   hr_core_writedata_o     : out std_logic_vector(15 downto 0);
   hr_core_byteenable_o    : out std_logic_vector( 1 downto 0);
   hr_core_burstcount_o    : out std_logic_vector( 7 downto 0);
   hr_core_readdata_i      : in  std_logic_vector(15 downto 0);
   hr_core_readdatavalid_i : in  std_logic;
   hr_core_waitrequest_i   : in  std_logic;
   hr_high_i               : in  std_logic;
   hr_low_i                : in  std_logic;

   -- Video Clock Domain
   video_clk_o             : out std_logic;
   video_rst_o             : out std_logic;
   video_ce_o              : out std_logic;
   video_ce_ovl_o          : out std_logic;
   video_field_o           : out std_logic;
   video_red_o             : out std_logic_vector(7 downto 0);
   video_green_o           : out std_logic_vector(7 downto 0);
   video_blue_o            : out std_logic_vector(7 downto 0);
   video_vs_o              : out std_logic;
   video_hs_o              : out std_logic;
   video_hblank_o          : out std_logic;
   video_vblank_o          : out std_logic;

   -- 48 kHz Audio Output (audio_clk domain = 12.288 MHz)
   audio_clk_i             : in  std_logic;
   audio_rst_i             : in  std_logic;
   audio_pcm_left_o        : out signed(15 downto 0);
   audio_pcm_right_o       : out signed(15 downto 0);
   audio_pcm_en_o          : out std_logic;

   -- Core Clock Domain
   clk_i                   : in  std_logic;
   main_clk_o              : out std_logic;
   main_rst_o              : out std_logic;
   main_reset_m2m_i        : in  std_logic;
   main_reset_core_i       : in  std_logic;
   main_pause_core_i       : in  std_logic;
   main_osd_open_i         : in  std_logic;
   db9_5v_disable_o        : out std_logic;
   main_osm_control_i      : in  std_logic_vector(255 downto 0);
   main_qnice_gp_reg_i     : in  std_logic_vector(255 downto 0);
   main_audio_left_o       : out signed(15 downto 0);
   main_audio_right_o      : out signed(15 downto 0);

   -- M2M Keyboard & LEDs
   main_kb_key_num_i       : in  integer range 0 to 79;
   main_kb_key_pressed_n_i : in  std_logic;
   main_power_led_o        : out std_logic;
   main_power_led_col_o    : out std_logic_vector(23 downto 0);
   main_drive_led_o        : out std_logic;
   main_drive_led_col_o    : out std_logic_vector(23 downto 0);

   -- Joysticks & Paddles
   main_joy_1_up_n_i       : in  std_logic;
   main_joy_1_down_n_i     : in  std_logic;
   main_joy_1_left_n_i     : in  std_logic;
   main_joy_1_right_n_i    : in  std_logic;
   main_joy_1_fire_n_i     : in  std_logic;
   main_joy_1_up_n_o       : out std_logic;
   main_joy_1_down_n_o     : out std_logic;
   main_joy_1_left_n_o     : out std_logic;
   main_joy_1_right_n_o    : out std_logic;
   main_joy_1_fire_n_o     : out std_logic;
   main_joy_2_up_n_i       : in  std_logic;
   main_joy_2_down_n_i     : in  std_logic;
   main_joy_2_left_n_i     : in  std_logic;
   main_joy_2_right_n_i    : in  std_logic;
   main_joy_2_fire_n_i     : in  std_logic;
   main_joy_2_up_n_o       : out std_logic;
   main_joy_2_down_n_o     : out std_logic;
   main_joy_2_left_n_o     : out std_logic;
   main_joy_2_right_n_o    : out std_logic;
   main_joy_2_fire_n_o     : out std_logic;
   main_pot1_x_i           : in  std_logic_vector(7 downto 0);
   main_pot1_y_i           : in  std_logic_vector(7 downto 0);
   main_pot2_x_i           : in  std_logic_vector(7 downto 0);
   main_pot2_y_i           : in  std_logic_vector(7 downto 0);
   main_rtc_i              : in  std_logic_vector(64 downto 0);

   -- Physical R6 U44 SDRAM pins
   sdram_clk_o             : out   std_logic;
   sdram_cke_o             : out   std_logic;
   sdram_ras_n_o           : out   std_logic;
   sdram_cas_n_o           : out   std_logic;
   sdram_we_n_o            : out   std_logic;
   sdram_cs_n_o            : out   std_logic;
   sdram_ba_o              : out   std_logic_vector(1 downto 0);
   sdram_a_o               : out   std_logic_vector(12 downto 0);
   sdram_dqml_o            : out   std_logic;
   sdram_dqmh_o            : out   std_logic;
   sdram_dq_io             : inout std_logic_vector(15 downto 0);

   -- Legacy C64 Expansion/IEC ports tied safely idle
   iec_reset_n_o           : out std_logic;
   iec_atn_n_o             : out std_logic;
   iec_clk_en_o            : out std_logic;
   iec_clk_n_i             : in  std_logic;
   iec_clk_n_o             : out std_logic;
   iec_data_en_o           : out std_logic;
   iec_data_n_i            : in  std_logic;
   iec_data_n_o            : out std_logic;
   iec_srq_en_o            : out std_logic;
   iec_srq_n_i             : in  std_logic;
   iec_srq_n_o             : out std_logic;
   cart_en_o               : out std_logic;
   cart_phi2_o             : out std_logic;
   cart_dotclock_o         : out std_logic;
   cart_dma_i              : in  std_logic;
   cart_reset_oe_o         : out std_logic;
   cart_reset_i            : in  std_logic;
   cart_reset_o            : out std_logic;
   cart_game_oe_o          : out std_logic;
   cart_game_i             : in  std_logic;
   cart_game_o             : out std_logic;
   cart_exrom_oe_o         : out std_logic;
   cart_exrom_i            : in  std_logic;
   cart_exrom_o            : out std_logic;
   cart_nmi_oe_o           : out std_logic;
   cart_nmi_i              : in  std_logic;
   cart_nmi_o              : out std_logic;
   cart_irq_oe_o           : out std_logic;
   cart_irq_i              : in  std_logic;
   cart_irq_o              : out std_logic;
   cart_roml_oe_o          : out std_logic;
   cart_roml_i             : in  std_logic;
   cart_roml_o             : out std_logic;
   cart_romh_oe_o          : out std_logic;
   cart_romh_i             : in  std_logic;
   cart_romh_o             : out std_logic;
   cart_ctrl_oe_o          : out std_logic;
   cart_ba_i               : in  std_logic;
   cart_rw_i               : in  std_logic;
   cart_io1_i              : in  std_logic;
   cart_io2_i              : in  std_logic;
   cart_ba_o               : out std_logic;
   cart_rw_o               : out std_logic;
   cart_io1_o              : out std_logic;
   cart_io2_o              : out std_logic;
   cart_addr_oe_o          : out std_logic;
   cart_a_i                : in  unsigned(15 downto 0);
   cart_a_o                : out unsigned(15 downto 0);
   cart_data_oe_o          : out std_logic;
   cart_d_i                : in  unsigned( 7 downto 0);
   cart_d_o                : out unsigned( 7 downto 0)
);
end entity MEGA65_Core;

architecture synthesis of MEGA65_Core is

   constant C_MENU_HDMI_16_9_50   : natural := 5;
   constant C_MENU_HDMI_16_9_60   : natural := 6;
   constant C_MENU_HDMI_4_3_50    : natural := 7;
   constant C_MENU_HDMI_5_4_50    : natural := 8;
   constant C_MENU_HDMI_640_60    : natural := 9;
   constant C_MENU_HDMI_720_5994  : natural := 10;
   constant C_MENU_SVGA_800_60    : natural := 11;
   constant C_MENU_CRT_EMULATION  : natural := 17;
   constant C_MENU_HDMI_ZOOM      : natural := 18;
   constant C_MENU_IMPROVE_AUDIO  : natural := 19;
   constant C_MENU_FLIP_JOYPORTS  : natural := 20;
   constant C_MENU_HDMI_SHARP     : natural := 25;
   constant C_MENU_MOUSE_SPD_15   : natural := 53;
   constant C_MENU_MOUSE_SPD_20   : natural := 54;

   component e1_psx_m2m_core is
      generic (
         PAL             : integer := 0;
         MHZ             : integer := 110;
         BANK_MODE       : integer := 3;
         CPU_QUOTA       : integer := 5;
         IS_SIMU         : integer := 0;
         PHY_SIM_BYPASS  : integer := 0;
         QNICE_DEV_ID    : std_logic_vector(15 downto 0) := x"0110";
         AUDIO_COEFF_HEX : string := "audio_coeff_112.hex"
      );
      port (
         clk100_i           : in    std_logic;
         reset_hard_i       : in    std_logic;
         reset_soft_i       : in    std_logic;
         pause_i            : in    std_logic;
         clk1x_o            : out   std_logic;
         rst1x_o            : out   std_logic;
         clk2x_o            : out   std_logic;
         clk3x_o            : out   std_logic;
         clkvid_o           : out   std_logic;
         rstvid_o           : out   std_logic;
         clk_sdr_o          : out   std_logic;
         rst_sdr_o          : out   std_logic;
         qnice_clk_i        : in    std_logic;
         qnice_rst_i        : in    std_logic;
         qnice_dev_id_i     : in    std_logic_vector(15 downto 0);
         qnice_dev_addr_i   : in    std_logic_vector(27 downto 0);
         qnice_dev_data_i   : in    std_logic_vector(15 downto 0);
         qnice_dev_data_o   : out   std_logic_vector(15 downto 0);
         qnice_dev_ce_i     : in    std_logic;
         qnice_dev_we_i     : in    std_logic;
         qnice_dev_wait_o   : out   std_logic;
         video_ce_o         : out   std_logic;
         video_field_o      : out   std_logic;
         video_hsync_o      : out   std_logic;
         video_vsync_o      : out   std_logic;
         video_hblank_o     : out   std_logic;
         video_vblank_o     : out   std_logic;
         video_r_o          : out   std_logic_vector(7 downto 0);
         video_g_o          : out   std_logic_vector(7 downto 0);
         video_b_o          : out   std_logic_vector(7 downto 0);
         audio_clk_i        : in    std_logic;
         audio_rst_i        : in    std_logic;
         audio_left_o       : out   std_logic_vector(15 downto 0);
         audio_right_o      : out   std_logic_vector(15 downto 0);
         audio_valid_o      : out   std_logic;
         osd_open_i         : in    std_logic;
         pal60_i            : in    std_logic;
         kb_key_num_i       : in    std_logic_vector(6 downto 0);
         kb_key_pressed_n_i : in    std_logic;
         joy1_up_n_i        : in    std_logic;
         joy1_down_n_i      : in    std_logic;
         joy1_left_n_i      : in    std_logic;
         joy1_right_n_i     : in    std_logic;
         joy1_fire_n_i      : in    std_logic;
         joy2_up_n_i        : in    std_logic;
         joy2_down_n_i      : in    std_logic;
         joy2_left_n_i      : in    std_logic;
         joy2_right_n_i     : in    std_logic;
         joy2_fire_n_i      : in    std_logic;
         pot1_x_i           : in    std_logic_vector(7 downto 0);
         pot1_y_i           : in    std_logic_vector(7 downto 0);
         pot2_x_i           : in    std_logic_vector(7 downto 0);
         pot2_y_i           : in    std_logic_vector(7 downto 0);
         mouse_speed_i      : in    std_logic_vector(1 downto 0);
         activity_led_o     : out   std_logic;
         ctrl_initialized_o : out   std_logic;
         db9_5v_disable_o   : out   std_logic;
         sdram_clk_o        : out   std_logic;
         sdram_cke_o        : out   std_logic;
         sdram_ras_n_o      : out   std_logic;
         sdram_cas_n_o      : out   std_logic;
         sdram_we_n_o       : out   std_logic;
         sdram_cs_n_o       : out   std_logic;
         sdram_ba_o         : out   std_logic_vector(1 downto 0);
         sdram_a_o          : out   std_logic_vector(12 downto 0);
         sdram_dqml_o       : out   std_logic;
         sdram_dqmh_o       : out   std_logic;
         sdram_dq_io        : inout std_logic_vector(15 downto 0);
         sim_clk_sdr_i      : in    std_logic;
         sim_rst_sdr_i      : in    std_logic;
         sim_clk1x_i        : in    std_logic;
         sim_clk2x_i        : in    std_logic;
         sim_clk3x_i        : in    std_logic;
         sim_clkvid_i       : in    std_logic;
         sim_rst1x_i        : in    std_logic;
         sim_dq_in_i        : in    std_logic_vector(15 downto 0);
         sim_dq_out_o       : out   std_logic_vector(15 downto 0);
         sim_dq_oe_o        : out   std_logic_vector(15 downto 0)
      );
   end component e1_psx_m2m_core;

   signal main_clk         : std_logic;
   signal main_rst         : std_logic;
   signal video_clk_s      : std_logic;
   signal video_rst_s      : std_logic;
   signal video_ce_ovl_r   : std_logic := '0';
   signal activity_led     : std_logic;
   signal mouse_speed_s    : std_logic_vector(1 downto 0);
   signal ctrl_init_unused : std_logic;
   signal aud_l_slv        : std_logic_vector(15 downto 0);
   signal aud_r_slv        : std_logic_vector(15 downto 0);
   signal aud_valid        : std_logic;
   signal kb_num_slv       : std_logic_vector(6 downto 0);
   signal qnice_psx_ce     : std_logic;
   signal qnice_psx_we     : std_logic;
   signal qnice_psx_data_o : std_logic_vector(15 downto 0);
   signal qnice_psx_wait_o : std_logic;

begin

   -- Unused HyperRAM core master port (M2M ascal owns HyperRAM)
   hr_core_write_o      <= '0';
   hr_core_read_o       <= '0';
   hr_core_address_o    <= (others => '0');
   hr_core_writedata_o  <= (others => '0');
   hr_core_byteenable_o <= (others => '0');
   hr_core_burstcount_o <= (others => '0');

   -- Keep C64 expansion/IEC interfaces tristate/idle; enable cart_en_o for R6 Joy2 hardware
   iec_reset_n_o        <= '1';
   iec_atn_n_o          <= '1';
   iec_clk_en_o         <= '0';
   iec_clk_n_o          <= '1';
   iec_data_en_o        <= '0';
   iec_data_n_o         <= '1';
   iec_srq_en_o         <= '0';
   iec_srq_n_o          <= '1';

   cart_en_o            <= '1';
   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';
   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');

   main_joy_1_up_n_o    <= '1';
   main_joy_1_down_n_o  <= '1';
   main_joy_1_left_n_o  <= '1';
   main_joy_1_right_n_o <= '1';
   main_joy_1_fire_n_o  <= '1';
   main_joy_2_up_n_o    <= '1';
   main_joy_2_down_n_o  <= '1';
   main_joy_2_left_n_o  <= '1';
   main_joy_2_right_n_o <= '1';
   main_joy_2_fire_n_o  <= '1';

   kb_num_slv           <= std_logic_vector(to_unsigned(main_kb_key_num_i, 7));

   mouse_speed_s <= "10" when main_osm_control_i(C_MENU_MOUSE_SPD_20) = '1' else
                    "01" when main_osm_control_i(C_MENU_MOUSE_SPD_15) = '1' else
                    "00";

   u_psx_m2m : e1_psx_m2m_core
      generic map (
         PAL             => 0,
         MHZ             => 110,
         BANK_MODE       => 3,
         CPU_QUOTA       => 5,
         IS_SIMU         => 0,
         PHY_SIM_BYPASS  => 0,
         QNICE_DEV_ID    => C_DEV_PSX_CTRL,
         AUDIO_COEFF_HEX => "audio_coeff_112.hex"
      )
      port map (
         clk100_i           => clk_i,
         reset_hard_i       => main_reset_m2m_i,
         reset_soft_i       => main_reset_core_i,
         pause_i            => main_pause_core_i,
         clk1x_o            => main_clk,
         rst1x_o            => main_rst,
         clk2x_o            => open,
         clk3x_o            => open,
         clkvid_o           => video_clk_s,
         rstvid_o           => video_rst_s,
         clk_sdr_o          => open,
         rst_sdr_o          => open,
         qnice_clk_i        => qnice_clk_i,
         qnice_rst_i        => qnice_rst_i,
         qnice_dev_id_i     => qnice_dev_id_i,
         qnice_dev_addr_i   => qnice_dev_addr_i,
         qnice_dev_data_i   => qnice_dev_data_i,
         qnice_dev_data_o   => qnice_psx_data_o,
         qnice_dev_ce_i     => qnice_psx_ce,
         qnice_dev_we_i     => qnice_psx_we,
         qnice_dev_wait_o   => qnice_psx_wait_o,
         video_ce_o         => video_ce_o,
         video_field_o      => video_field_o,
         video_hsync_o      => video_hs_o,
         video_vsync_o      => video_vs_o,
         video_hblank_o     => video_hblank_o,
         video_vblank_o     => video_vblank_o,
         video_r_o          => video_red_o,
         video_g_o          => video_green_o,
         video_b_o          => video_blue_o,
         audio_clk_i        => audio_clk_i,
         audio_rst_i        => audio_rst_i,
         audio_left_o       => aud_l_slv,
         audio_right_o      => aud_r_slv,
         audio_valid_o      => aud_valid,
         osd_open_i         => main_osd_open_i,
         -- Force 60 Hz + syncInterlace=1 + fixedVBlank=1 for analog VGA safety (without touching d_psx_core.vhd)
         pal60_i            => '1',
         kb_key_num_i       => kb_num_slv,
         kb_key_pressed_n_i => main_kb_key_pressed_n_i,
         joy1_up_n_i        => main_joy_1_up_n_i,
         joy1_down_n_i      => main_joy_1_down_n_i,
         joy1_left_n_i      => main_joy_1_left_n_i,
         joy1_right_n_i     => main_joy_1_right_n_i,
         joy1_fire_n_i      => main_joy_1_fire_n_i,
         joy2_up_n_i        => main_joy_2_up_n_i,
         joy2_down_n_i      => main_joy_2_down_n_i,
         joy2_left_n_i      => main_joy_2_left_n_i,
         joy2_right_n_i     => main_joy_2_right_n_i,
         joy2_fire_n_i      => main_joy_2_fire_n_i,
         pot1_x_i           => main_pot1_x_i,
         pot1_y_i           => main_pot1_y_i,
         pot2_x_i           => main_pot2_x_i,
         pot2_y_i           => main_pot2_y_i,
         mouse_speed_i      => mouse_speed_s,
         activity_led_o     => activity_led,
         ctrl_initialized_o => ctrl_init_unused,
         db9_5v_disable_o   => db9_5v_disable_o,
         sdram_clk_o        => sdram_clk_o,
         sdram_cke_o        => sdram_cke_o,
         sdram_ras_n_o      => sdram_ras_n_o,
         sdram_cas_n_o      => sdram_cas_n_o,
         sdram_we_n_o       => sdram_we_n_o,
         sdram_cs_n_o       => sdram_cs_n_o,
         sdram_ba_o         => sdram_ba_o,
         sdram_a_o          => sdram_a_o,
         sdram_dqml_o       => sdram_dqml_o,
         sdram_dqmh_o       => sdram_dqmh_o,
         sdram_dq_io        => sdram_dq_io,
         sim_clk_sdr_i      => '0',
         sim_rst_sdr_i      => '1',
         sim_clk1x_i        => '0',
         sim_clk2x_i        => '0',
         sim_clk3x_i        => '0',
         sim_clkvid_i       => '0',
         sim_rst1x_i        => '1',
         sim_dq_in_i        => (others => '0'),
         sim_dq_out_o       => open,
         sim_dq_oe_o        => open
      );

   main_clk_o        <= main_clk;
   main_rst_o        <= main_rst;
   video_clk_o       <= video_clk_s;
   video_rst_o       <= video_rst_s;

   p_video_ce_ovl : process(video_clk_s)
   begin
      if rising_edge(video_clk_s) then
         if video_rst_s = '1' then
            video_ce_ovl_r <= '0';
         else
            video_ce_ovl_r <= not video_ce_ovl_r;
         end if;
      end if;
   end process p_video_ce_ovl;

   video_ce_ovl_o    <= video_ce_ovl_r;

   -- Route 48 kHz FIR resampled PCM directly in audio_clk domain into M2M av_pipeline
   audio_pcm_left_o  <= signed(aud_l_slv);
   audio_pcm_right_o <= signed(aud_r_slv);
   audio_pcm_en_o    <= '1';
   main_audio_left_o  <= (others => '0');
   main_audio_right_o <= (others => '0');

   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i = '1' else x"00FF00";
   main_drive_led_o     <= activity_led;
   main_drive_led_col_o <= x"FF8000";

   qnice_video_mode_o <= C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_SVGA_800_60)    = '1' else
                         C_VIDEO_HDMI_720_5994 when qnice_osm_control_i(C_MENU_HDMI_720_5994)  = '1' else
                         C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640_60)    = '1' else
                         C_VIDEO_HDMI_5_4_50   when qnice_osm_control_i(C_MENU_HDMI_5_4_50)    = '1' else
                         C_VIDEO_HDMI_4_3_50   when qnice_osm_control_i(C_MENU_HDMI_4_3_50)    = '1' else
                         C_VIDEO_HDMI_16_9_50  when qnice_osm_control_i(C_MENU_HDMI_16_9_50)   = '1' else
                         C_VIDEO_HDMI_16_9_60;

   qnice_dvi_o             <= '0';
   qnice_scandoubler_o     <= '1';
   qnice_audio_mute_o      <= '0';
   qnice_audio_filter_o    <= qnice_osm_control_i(C_MENU_IMPROVE_AUDIO);
   qnice_zoom_crop_o       <= qnice_osm_control_i(C_MENU_HDMI_ZOOM);
   qnice_retro15kHz_o      <= '0';
   qnice_csync_o           <= '0';
   qnice_osm_cfg_scaling_o <= (others => '1');
   qnice_ascal_mode_o      <= "10" when qnice_osm_control_i(C_MENU_HDMI_SHARP) = '1' else "00";
   qnice_ascal_polyphase_o <= qnice_osm_control_i(C_MENU_CRT_EMULATION);
   qnice_ascal_triplebuf_o <= '1';
   qnice_flip_joyports_o   <= qnice_osm_control_i(C_MENU_FLIP_JOYPORTS);

   core_specific_devices : process(all)
   begin
      qnice_dev_data_o <= x"EEEE";
      qnice_dev_wait_o <= '0';
      qnice_psx_ce     <= '0';
      qnice_psx_we     <= '0';

      case qnice_dev_id_i is
         when C_DEV_PSX_CTRL =>
            qnice_psx_ce     <= qnice_dev_ce_i;
            qnice_psx_we     <= qnice_dev_we_i;
            qnice_dev_data_o <= qnice_psx_data_o;
            qnice_dev_wait_o <= qnice_psx_wait_o;
         when others => null;
      end case;
   end process core_specific_devices;

end architecture synthesis;
