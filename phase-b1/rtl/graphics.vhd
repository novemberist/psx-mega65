-- Out-of-context GPU boundary. No memory controller or board I/O.
-- Bus inputs are launched on clk1x. The VRAM interface is in clk2x.
-- Pixel outputs belong to clkvid. Blanking is active high.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity b1_gpu is
  generic (PAL : integer := 0);
  port (
    clk100, reset_request : in std_logic;
    clk1x, clk2x, clk3x, clkvid, reset_out : out std_logic;
    video_enable : in std_logic;
    bus_addr : in unsigned(3 downto 0);
    bus_read, bus_write : in std_logic;
    bus_data_write : in std_logic_vector(31 downto 0);
    bus_data_read : out std_logic_vector(31 downto 0);
    bus_stall, irq_vblank, irq_gpu, idle : out std_logic;
    errors : out std_logic_vector(5 downto 0);
    vram_busy, vram_dout_ready : in std_logic;
    vram_dout : in std_logic_vector(63 downto 0);
    vram_burstcnt, vram_be : out std_logic_vector(7 downto 0);
    vram_addr : out std_logic_vector(27 downto 0);
    vram_din : out std_logic_vector(63 downto 0);
    vram_we, vram_rd : out std_logic;
    video_ce, video_hsync, video_vsync, video_hblank, video_vblank : out std_logic;
    video_interlace, video_pal : out std_logic;
    video_r, video_g, video_b : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of b1_gpu is
  component b1_clocks is
    generic (PAL : integer; BUFFER_INPUT : integer);
    port (
      clk100, reset_request : in std_logic;
      clk1x, clk2x, clk3x, clkvid, reset, clk2x_index : out std_logic
    );
  end component;
  signal clk2x_index : std_logic;
  constant region : std_logic := std_logic'val(2+PAL);
begin
  assert PAL=0 or PAL=1 severity failure;
  clocks : b1_clocks
    generic map (PAL => PAL, BUFFER_INPUT => 1)
    port map (clk100, reset_request, clk1x, clk2x, clk3x, clkvid, reset_out, clk2x_index);

  core : entity work.gpu
    port map (
      clk1x => clk1x, clk2x => clk2x, clk2xIndex => clk2x_index, clkvid => clkvid,
      reset => reset_out, ce => '1', savestate_busy => '0', system_paused => '0',
      ditherOff => '0', interlaced480pHack => '0', REPRODUCIBLEGPUTIMING => '0',
      videoout_on => video_enable, isPal => region, pal60 => '0', fpscountOn => '0',
      noTexture => '0', textureFilter => "00", textureFilterStrength => "00",
      textureFilter2DOff => '0', dither24 => '0', render24 => '0', drawSlow => '0',
      debugmodeOn => '0', syncVideoOut => '0', syncInterlace => '0', rotate180 => '0',
      fixedVBlank => '0', vCrop => "00", hCrop => '0', oldGPU => '0',
      Gun1CrosshairOn => '0', Gun1X => x"00", Gun1Y_scanlines => (others => '0'),
      Gun1offscreen => '1', Gun2CrosshairOn => '0', Gun2X => x"00",
      Gun2Y_scanlines => (others => '0'), Gun2offscreen => '1',
      cdSlow => '0', errorOn => '0', errorEna => '0', errorCode => x"0",
      LBAOn => '0', LBAdisplay => (others => '0'),
      errorFIFO => errors(0), errorGPU => errors(1), errorRECT => errors(2),
      errorPOLY => errors(3), errorLINE => errors(4), errorMASK => errors(5),
      bus_addr => bus_addr, bus_dataWrite => bus_data_write, bus_read => bus_read,
      bus_write => bus_write, bus_dataRead => bus_data_read, bus_stall => bus_stall,
      dmaOn => '0', DMA_GPU_waiting => '0', DMA_GPU_writeEna => '0', DMA_GPU_readEna => '0',
      DMA_GPU_write => (others => '0'), irq_VBLANK => irq_vblank, irq_GPU => irq_gpu,
      vram_pause => '0', vram_BUSY => vram_busy, vram_DOUT => vram_dout,
      vram_DOUT_READY => vram_dout_ready, vram_BURSTCNT => vram_burstcnt,
      vram_ADDR => vram_addr, vram_DIN => vram_din, vram_BE => vram_be,
      vram_WE => vram_we, vram_RD => vram_rd,
      video_ce => video_ce, video_r => video_r, video_g => video_g, video_b => video_b,
      video_hsync => video_hsync, video_vsync => video_vsync, video_hblank => video_hblank,
      video_vblank => video_vblank, video_interlace => video_interlace, video_isPal => video_pal,
      loading_savestate => '0', SS_reset => reset_out, SS_DataWrite => (others => '0'),
      SS_Adr => (others => '0'), SS_wren_GPU => '0', SS_wren_Timing => '0',
      SS_rden_GPU => '0', SS_rden_Timing => '0', SS_Idle => idle
    );
end architecture;
