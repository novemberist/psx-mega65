-- Synthesizable Phase B3 wrapper around pinned M2M vga_to_hdmi (720p60 CEA-861 VIC=4).
library ieee;
use ieee.std_logic_1164.all;

library work;
use work.types_pkg.all;

entity b3_hdmi_encoder is
   port (
      hdmi_clk_i : in  std_logic;
      hdmi_rst_i : in  std_logic;
      vga_hs_i   : in  std_logic;
      vga_vs_i   : in  std_logic;
      vga_de_i   : in  std_logic;
      vga_r_i    : in  std_logic_vector(7 downto 0);
      vga_g_i    : in  std_logic_vector(7 downto 0);
      vga_b_i    : in  std_logic_vector(7 downto 0);
      tmds_ch0_o : out std_logic_vector(9 downto 0);
      tmds_ch1_o : out std_logic_vector(9 downto 0);
      tmds_ch2_o : out std_logic_vector(9 downto 0)
   );
end entity b3_hdmi_encoder;

architecture rtl of b3_hdmi_encoder is
   signal tmds_bus : slv_9_0_t(0 to 2);
begin
   i_vga_to_hdmi : entity work.vga_to_hdmi
      port map (
         select_44100 => '0',
         dvi          => '0',
         vic          => x"04", -- CEA-861 VIC=4: 1280x720p @ 60 Hz
         aspect       => "10",  -- 16:9
         pix_rep      => '0',
         vs_pol       => '1',
         hs_pol       => '1',

         vga_rst      => hdmi_rst_i,
         vga_clk      => hdmi_clk_i,
         vga_vs       => vga_vs_i,
         vga_hs       => vga_hs_i,
         vga_de       => vga_de_i,
         vga_r        => vga_r_i,
         vga_g        => vga_g_i,
         vga_b        => vga_b_i,

         pcm_rst      => hdmi_rst_i,
         pcm_clk      => hdmi_clk_i,
         pcm_clken    => '0',
         pcm_l        => (others => '0'),
         pcm_r        => (others => '0'),
         pcm_acr      => '0',
         pcm_n        => x"01800",
         pcm_cts      => x"1220A",

         tmds         => tmds_bus
      );

   tmds_ch0_o <= tmds_bus(0);
   tmds_ch1_o <= tmds_bus(1);
   tmds_ch2_o <= tmds_bus(2);
end architecture rtl;
