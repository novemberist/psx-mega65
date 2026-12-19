-- Synthesizable VHDL wrapper connecting PSX RGB input (clkvid) -> pinned M2M ascal -> avm_decrease (16-bit HyperRAM).
-- Configures 720p60 pillarboxed 4:3 (960x720 centered inside 1280x720) with configurable format (24bpp/16bpp) and mode.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity b3_scaler_wrapper is
   port (
      -- PSX Native RGB Input (clkvid domain)
      video_clk_i     : in  std_logic;
      video_ce_i      : in  std_logic;
      video_r_i       : in  std_logic_vector(7 downto 0);
      video_g_i       : in  std_logic_vector(7 downto 0);
      video_b_i       : in  std_logic_vector(7 downto 0);
      video_hs_i      : in  std_logic;
      video_vs_i      : in  std_logic;
      video_fl_i      : in  std_logic;
      video_de_i      : in  std_logic;

      -- Scaler Controls
      reset_n_i       : in  std_logic;
      scaler_mode_i   : in  std_logic_vector(4 downto 0); -- e.g. 01001 = bilinear + triple-buffer
      scaler_fmt_i    : in  std_logic_vector(1 downto 0); -- 01=24bpp, 00=16bpp

      -- Detected input image dimensions
      i_hdmax_o       : out std_logic_vector(11 downto 0);
      i_vdmax_o       : out std_logic_vector(11 downto 0);

      -- HDMI Output Video (hdmi_clk domain, 720p60 = 74.25 MHz)
      hdmi_clk_i      : in  std_logic;
      hdmi_r_o        : out std_logic_vector(7 downto 0);
      hdmi_g_o        : out std_logic_vector(7 downto 0);
      hdmi_b_o        : out std_logic_vector(7 downto 0);
      hdmi_hs_o       : out std_logic;
      hdmi_vs_o       : out std_logic;
      hdmi_de_o       : out std_logic;
      hdmi_vbl_o      : out std_logic;

      -- 16-bit Avalon-MM HyperRAM Interface (hr_clk domain)
      hr_clk_i           : in  std_logic;
      hr_rst_i           : in  std_logic;
      hr_write_o         : out std_logic;
      hr_read_o          : out std_logic;
      hr_address_o       : out std_logic_vector(21 downto 0);
      hr_writedata_o     : out std_logic_vector(15 downto 0);
      hr_byteenable_o    : out std_logic_vector(1 downto 0);
      hr_burstcount_o    : out std_logic_vector(7 downto 0);
      hr_readdata_i      : in  std_logic_vector(15 downto 0);
      hr_readdatavalid_i : in  std_logic;
      hr_waitrequest_i   : in  std_logic
   );
end entity b3_scaler_wrapper;

architecture rtl of b3_scaler_wrapper is
   constant C_AVM_ADDRESS_SIZE : integer := 19;
   constant C_AVM_DATA_SIZE    : integer := 128;

   signal hr_wide_write         : std_logic;
   signal hr_wide_read          : std_logic;
   signal hr_wide_address       : std_logic_vector(C_AVM_ADDRESS_SIZE-1 downto 0);
   signal hr_wide_writedata     : std_logic_vector(C_AVM_DATA_SIZE-1 downto 0);
   signal hr_wide_byteenable    : std_logic_vector(C_AVM_DATA_SIZE/8-1 downto 0);
   signal hr_wide_burstcount    : std_logic_vector(7 downto 0);
   signal hr_wide_readdata      : std_logic_vector(C_AVM_DATA_SIZE-1 downto 0);
   signal hr_wide_readdatavalid : std_logic;
   signal hr_wide_waitrequest   : std_logic;

   signal hdmax_int : natural range 0 to 4095;
   signal vdmax_int : natural range 0 to 4095;
   signal o_r_u, o_g_u, o_b_u : unsigned(7 downto 0);
begin
   i_hdmax_o <= std_logic_vector(to_unsigned(hdmax_int, 12));
   i_vdmax_o <= std_logic_vector(to_unsigned(vdmax_int, 12));
   hdmi_r_o  <= std_logic_vector(o_r_u);
   hdmi_g_o  <= std_logic_vector(o_g_u);
   hdmi_b_o  <= std_logic_vector(o_b_u);

   i_ascal : entity work.ascal
      generic map (
         MASK         => x"ff",
         RAMBASE      => (others => '0'),
         RAMSIZE      => x"0020_0000", -- 2 MiB per framebuffer (3x = 6 MiB <= 8 MiB HyperRAM)
         INTER        => true,
         HEADER       => false,
         DOWNSCALE    => false,
         DOWNSCALE_NN => true,
         BYTESWAP     => true,
         ADAPTIVE     => true,
         PALETTE      => false,
         PALETTE2     => false,
         FRAC         => 6,
         OHRES        => 2048,
         IHRES        => 1024,
         N_DW         => C_AVM_DATA_SIZE,
         N_AW         => C_AVM_ADDRESS_SIZE,
         N_BURST      => 128
      )
      port map (
         i_r               => unsigned(video_r_i),
         i_g               => unsigned(video_g_i),
         i_b               => unsigned(video_b_i),
         i_hs              => video_hs_i,
         i_vs              => video_vs_i,
         i_fl              => video_fl_i,
         i_de              => video_de_i,
         i_ce              => video_ce_i,
         i_clk             => video_clk_i,

         o_r               => o_r_u,
         o_g               => o_g_u,
         o_b               => o_b_u,
         o_hs              => hdmi_hs_o,
         o_vs              => hdmi_vs_o,
         o_de              => hdmi_de_o,
         o_vbl             => hdmi_vbl_o,
         o_brd             => open,
         o_ce              => '1',
         o_clk             => hdmi_clk_i,

         o_border          => x"000000",
         o_fb_ena          => '0',
         o_fb_hsize        => 0,
         o_fb_vsize        => 0,
         o_fb_format       => "000101",
         o_fb_base         => x"0000_0000",
         o_fb_stride       => (others => '0'),

         pal1_clk          => '0',
         pal1_dw           => (others => '0'),
         pal1_dr           => open,
         pal1_a            => (others => '0'),
         pal1_wr           => '0',
         pal_n             => '0',
         pal2_clk          => '0',
         pal2_dw           => (others => '0'),
         pal2_dr           => open,
         pal2_a            => (others => '0'),
         pal2_wr           => '0',
         o_lltune          => open,

         iauto             => '1',
         himin             => 0,
         himax             => 0,
         vimin             => 0,
         vimax             => 0,
         i_hdmax           => hdmax_int,
         i_vdmax           => vdmax_int,

         run               => '1',
         freeze            => '0',
         mode              => unsigned(scaler_mode_i),
         -- 720p60 (1280x720 active, 1650x750 total, 4:3 pillarboxed 960x720)
         htotal            => 1650,
         hsstart           => 1390,
         hsend             => 1430,
         hdisp             => 1280,
         vtotal            => 750,
         vsstart           => 725,
         vsend             => 730,
         vdisp             => 720,
         hmin              => 160,
         hmax              => 1119,
         vmin              => 0,
         vmax              => 719,

         format            => unsigned(scaler_fmt_i),
         poly_clk          => '0',
         poly_dw           => (others => '0'),
         poly_a            => (others => '0'),
         poly_wr           => '0',

         avl_clk           => hr_clk_i,
         avl_waitrequest   => hr_wide_waitrequest,
         avl_readdata      => hr_wide_readdata,
         avl_readdatavalid => hr_wide_readdatavalid,
         avl_burstcount    => hr_wide_burstcount,
         avl_writedata     => hr_wide_writedata,
         avl_address       => hr_wide_address,
         avl_write         => hr_wide_write,
         avl_read          => hr_wide_read,
         avl_byteenable    => hr_wide_byteenable,

         reset_na          => reset_n_i
      );

   i_avm_decrease : entity work.avm_decrease
      generic map (
         G_SLAVE_ADDRESS_SIZE  => C_AVM_ADDRESS_SIZE,
         G_SLAVE_DATA_SIZE     => C_AVM_DATA_SIZE,
         G_MASTER_ADDRESS_SIZE => 22,
         G_MASTER_DATA_SIZE    => 16
      )
      port map (
         clk_i                 => hr_clk_i,
         rst_i                 => hr_rst_i,
         s_avm_write_i         => hr_wide_write,
         s_avm_read_i          => hr_wide_read,
         s_avm_address_i       => hr_wide_address,
         s_avm_writedata_i     => hr_wide_writedata,
         s_avm_byteenable_i    => hr_wide_byteenable,
         s_avm_burstcount_i    => hr_wide_burstcount,
         s_avm_readdata_o      => hr_wide_readdata,
         s_avm_readdatavalid_o => hr_wide_readdatavalid,
         s_avm_waitrequest_o   => hr_wide_waitrequest,

         m_avm_write_o         => hr_write_o,
         m_avm_read_o          => hr_read_o,
         m_avm_address_o       => hr_address_o,
         m_avm_writedata_o     => hr_writedata_o,
         m_avm_byteenable_o    => hr_byteenable_o,
         m_avm_burstcount_o    => hr_burstcount_o,
         m_avm_readdata_i      => hr_readdata_i,
         m_avm_readdatavalid_i => hr_readdatavalid_i,
         m_avm_waitrequest_i   => hr_waitrequest_i
      );
end architecture rtl;
