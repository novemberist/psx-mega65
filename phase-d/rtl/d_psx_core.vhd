library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

-- Full Phase D wrapper around PSX_MiSTer (psx_mister) exposing:
--   - Bank-0 RAM/BIOS/Cache/DMA -> c2_cpu_bridge
--   - DDRAM window 0x0000000..0x00FFFFF -> b2_vram_bridge
--   - DDRAM window 0x0100000..0x011FFFF -> d3_memcard_store
--   - SPU local BRAM -> c_spu_local
--   - CD-ROM HPS/TOC interface -> d2_cd_ring
--   - Memory Card 1 block/status interface -> d3_memcard_store
--   - Native RGB video + 44.1 kHz audio + Pad Port 1 with menu lock
entity d_psx_core is
    generic (
        IS_SIMU : integer := 0
    );
    port (
        clk1x              : in  std_logic;
        clk2x              : in  std_logic;
        clk3x              : in  std_logic;
        clkvid             : in  std_logic;
        reset              : in  std_logic;
        biosregion         : in  std_logic_vector(1 downto 0);
        isPal_in           : in  std_logic;
        pal60_in           : in  std_logic := '0';
        isPaused           : out std_logic;

        -- Digital Joypad Port 1 + OSD menu lock + PSX Mouse (SCPH-1030)
        pad1_enable        : in  std_logic;
        pad_menu_lock      : in  std_logic;
        pad1_buttons       : in  std_logic_vector(15 downto 0);
        mouse_port1_en     : in  std_logic := '0';
        mouse_port2_en     : in  std_logic := '0';
        mouse_event        : in  std_logic := '0';
        mouse_left         : in  std_logic := '0';
        mouse_right        : in  std_logic := '0';
        mouse_x            : in  std_logic_vector(8 downto 0) := (others => '0');
        mouse_y            : in  std_logic_vector(8 downto 0) := (others => '0');

        -- RAM/BIOS/Cache/DMA interface <-> c2_cpu_bridge
        ram_dataWrite      : out std_logic_vector(31 downto 0);
        ram_dataRead32     : in  std_logic_vector(31 downto 0);
        ram_Adr            : out std_logic_vector(24 downto 0);
        ram_cntDMA         : out std_logic_vector(1 downto 0);
        ram_be             : out std_logic_vector(3 downto 0);
        ram_rnw            : out std_logic;
        ram_ena            : out std_logic;
        ram_dma            : out std_logic;
        ram_cache          : out std_logic;
        ram_done           : in  std_logic;
        ram_dmafifo_adr    : out std_logic_vector(22 downto 0);
        ram_dmafifo_data   : out std_logic_vector(31 downto 0);
        ram_dmafifo_empty  : out std_logic;
        ram_dmafifo_read   : in  std_logic;
        cache_wr           : in  std_logic_vector(3 downto 0);
        cache_data         : in  std_logic_vector(31 downto 0);
        cache_addr         : in  std_logic_vector(7 downto 0);
        dma_wr             : in  std_logic;
        dma_reqprocessed   : in  std_logic;
        dma_data           : in  std_logic_vector(31 downto 0);

        -- VRAM interface <-> b2_vram_bridge (vram_addr is byte address)
        vram_busy          : in  std_logic;
        vram_burstcnt      : out std_logic_vector(7 downto 0);
        vram_addr          : out std_logic_vector(27 downto 0);
        vram_dout          : in  std_logic_vector(63 downto 0);
        vram_dout_ready    : in  std_logic;
        vram_rd            : out std_logic;
        vram_din           : out std_logic_vector(63 downto 0);
        vram_be            : out std_logic_vector(7 downto 0);
        vram_we            : out std_logic;

        -- Memory Card 1 DDRAM window 0x0100000..0x011FFFF <-> d3_memcard_store (clk2x)
        mc_busy            : in  std_logic;
        mc_burstcnt        : out std_logic_vector(7 downto 0);
        mc_addr            : out std_logic_vector(16 downto 3);
        mc_dout            : in  std_logic_vector(63 downto 0);
        mc_dout_ready      : in  std_logic;
        mc_rd              : out std_logic;
        mc_din             : out std_logic_vector(63 downto 0);
        mc_be              : out std_logic_vector(7 downto 0);
        mc_we              : out std_logic;

        -- SPU auxiliary RAM <-> c_spu_local
        spuram_dataWrite   : out std_logic_vector(31 downto 0);
        spuram_Adr         : out std_logic_vector(18 downto 0);
        spuram_be          : out std_logic_vector(3 downto 0);
        spuram_rnw         : out std_logic;
        spuram_ena         : out std_logic;
        spuram_dataRead    : in  std_logic_vector(31 downto 0);
        spuram_done        : in  std_logic;

        -- CD-ROM interface <-> d2_cd_ring (clk1x)
        cd_region_in       : in  std_logic_vector(1 downto 0);
        cd_region_out      : out std_logic_vector(1 downto 0);
        hasCD              : in  std_logic;
        LIDopen            : in  std_logic;
        fastCD             : in  std_logic;
        pauseOnCDSlow      : in  std_logic;
        trackinfo_data     : in  std_logic_vector(31 downto 0);
        trackinfo_addr     : in  std_logic_vector(8 downto 0);
        trackinfo_write    : in  std_logic;
        resetFromCD        : out std_logic;
        cd_hps_req         : out std_logic;
        cd_hps_lba         : out std_logic_vector(31 downto 0);
        cd_hps_ack         : in  std_logic;
        cd_hps_write       : in  std_logic;
        cd_hps_data        : in  std_logic_vector(15 downto 0);
        cd_slow            : out std_logic;

        -- Memory Card 1 block/persistence interface (clk2x)
        memcard_changed    : out std_logic;
        saving_memcard     : out std_logic;
        memcard1_load      : in  std_logic;
        memcard_save       : in  std_logic;
        memcard1_mounted   : in  std_logic;
        memcard1_available : in  std_logic;
        memcard1_rd        : out std_logic;
        memcard1_wr        : out std_logic;
        memcard1_lba       : out std_logic_vector(6 downto 0);
        memcard1_ack       : in  std_logic;
        memcard1_write     : in  std_logic;
        memcard1_addr      : in  std_logic_vector(8 downto 0);
        memcard1_dataIn    : in  std_logic_vector(15 downto 0);
        memcard1_dataOut   : out std_logic_vector(15 downto 0);

        -- Native RGB video output (clkvid)
        hsync              : out std_logic;
        vsync              : out std_logic;
        hblank             : out std_logic;
        vblank             : out std_logic;
        video_ce           : out std_logic;
        video_interlace    : out std_logic;
        video_isPal        : out std_logic;
        video_r            : out std_logic_vector(7 downto 0);
        video_g            : out std_logic_vector(7 downto 0);
        video_b            : out std_logic_vector(7 downto 0);

        -- Audio output (clk1x)
        sound_out_left     : out std_logic_vector(15 downto 0);
        sound_out_right    : out std_logic_vector(15 downto 0)
    );
end entity;

architecture arch of d_psx_core is
    function bool_to_sl(v : integer) return std_logic is
    begin
        if v /= 0 then
            return '1';
        else
            return '0';
        end if;
    end function;

    signal ddram_addr_i       : std_logic_vector(28 downto 0);
    signal ddram_burstcnt_i   : std_logic_vector(7 downto 0);
    signal ddram_din_i        : std_logic_vector(63 downto 0);
    signal ddram_be_i         : std_logic_vector(7 downto 0);
    signal ddram_rd_i         : std_logic;
    signal ddram_we_i         : std_logic;
    signal ddram_busy_i       : std_logic;
    signal ddram_dout_i       : std_logic_vector(63 downto 0);
    signal ddram_dout_ready_i : std_logic;
    signal is_vram_addr       : std_logic;
    signal is_mc1_addr        : std_logic;
    signal non_vram_rd_pend   : std_logic := '0';
    signal pad1_masked        : std_logic_vector(15 downto 0);
    signal cheats_addr_unused : std_logic_vector(20 downto 0);
begin
    -- DDRAM_ADDR(24 downto 0) is a 64-bit QWORD address.
    -- 0x0000000..0x00FFFFF -> VRAM bridge
    -- 0x0100000..0x011FFFF -> Memory Card 1 BRAM (16,384 QWORDs = 128 KiB)
    -- Other ranges (e.g. savestates reset scan) -> safe non_vram_rd_pend zero response
    is_vram_addr       <= '1' when ddram_addr_i(24 downto 17) = "00000000" else '0';
    is_mc1_addr        <= '1' when (ddram_addr_i(24 downto 17) = "00000001" and ddram_addr_i(16 downto 14) = "000") else '0';

    vram_addr          <= ddram_addr_i(24 downto 0) & "000";
    vram_burstcnt      <= ddram_burstcnt_i;
    vram_din           <= ddram_din_i;
    vram_be            <= ddram_be_i;
    vram_rd            <= ddram_rd_i and is_vram_addr and (not mc_busy) and (not non_vram_rd_pend);
    vram_we            <= ddram_we_i and is_vram_addr and (not mc_busy) and (not non_vram_rd_pend);

    mc_addr            <= ddram_addr_i(13 downto 0);
    mc_burstcnt        <= ddram_burstcnt_i;
    mc_din             <= ddram_din_i;
    mc_be              <= ddram_be_i;
    mc_rd              <= ddram_rd_i and is_mc1_addr and (not vram_busy) and (not non_vram_rd_pend);
    mc_we              <= ddram_we_i and is_mc1_addr and (not vram_busy) and (not non_vram_rd_pend);

    ddram_busy_i       <= vram_busy or mc_busy or non_vram_rd_pend;
    ddram_dout_ready_i <= '1' when (vram_dout_ready = '1' or mc_dout_ready = '1' or
                                    (non_vram_rd_pend = '1' and vram_dout_ready = '0' and mc_dout_ready = '0')) else '0';
    ddram_dout_i       <= vram_dout when vram_dout_ready = '1' else
                          mc_dout   when mc_dout_ready = '1'   else
                          (others => '0');

    process (clk2x)
    begin
        if rising_edge(clk2x) then
            if reset = '1' then
                non_vram_rd_pend <= '0';
            else
                if (non_vram_rd_pend = '1' and vram_dout_ready = '0' and mc_dout_ready = '0') then
                    non_vram_rd_pend <= '0';
                elsif (ddram_rd_i = '1' and is_vram_addr = '0' and is_mc1_addr = '0' and ddram_busy_i = '0') then
                    non_vram_rd_pend <= '1';
                end if;
            end if;
        end if;
    end process;

    pad1_masked <= (others => '0') when pad_menu_lock = '1' else pad1_buttons;

    u_psx_mister : entity work.psx_mister
    generic map (
        is_simu => bool_to_sl(IS_SIMU)
    )
    port map (
        clk1x                 => clk1x,
        clk2x                 => clk2x,
        clk3x                 => clk3x,
        clkvid                => clkvid,
        reset                 => reset,
        isPaused              => isPaused,

        pause                 => '0',
        hps_busy              => '0',
        loadExe               => '0',
        exe_initial_pc        => (others => '0'),
        exe_initial_gp        => (others => '0'),
        exe_load_address      => (others => '0'),
        exe_file_size         => (others => '0'),
        exe_stackpointer      => (others => '0'),
        fastboot              => '0',
        ram8mb                => '0',
        TURBO_MEM             => '0',
        TURBO_COMP            => '0',
        TURBO_CACHE           => '0',
        TURBO_CACHE50         => '0',
        REPRODUCIBLEGPUTIMING => '0',
        INSTANTSEEK           => bool_to_sl(IS_SIMU),
        FORCECDSPEED          => (others => '0'),
        LIMITREADSPEED        => '0',
        IGNORECDDMATIMING     => '0',
        ditherOff             => '0',
        interlaced480pHack    => '0',
        showGunCrosshairs     => '0',
        enableNeGconRumble    => '0',
        fpscountOn            => '0',
        cdslowOn              => '0',
        testSeek              => '0',
        pauseOnCDSlow         => pauseOnCDSlow,
        errorOn               => '0',
        LBAOn                 => '0',
        PATCHSERIAL           => '0',
        noTexture             => '0',
        textureFilter         => (others => '0'),
        textureFilterStrength => (others => '0'),
        textureFilter2DOff    => '0',
        dither24              => '0',
        render24              => '0',
        drawSlow              => '0',
        syncVideoOut          => '0',
        syncInterlace         => pal60_in,
        rotate180             => '0',
        fixedVBlank           => pal60_in,
        vCrop                 => (others => '0'),
        hCrop                 => '0',
        SPUon                 => '1',
        SPUIRQTrigger         => '0', -- MiSTer OSD debug button (status[2]), idle low
        SPUSDRAM              => '1',
        REVERBOFF             => '0',
        REPRODUCIBLESPUDMA    => '0',
        WIDESCREEN            => (others => '0'),
        oldGPU                => '0',

        biosregion            => biosregion,
        ram_refresh           => open,
        ram_dataWrite         => ram_dataWrite,
        ram_dataRead32        => ram_dataRead32,
        ram_Adr               => ram_Adr,
        ram_cntDMA            => ram_cntDMA,
        ram_be                => ram_be,
        ram_rnw               => ram_rnw,
        ram_ena               => ram_ena,
        ram_dma               => ram_dma,
        ram_cache             => ram_cache,
        ram_done              => ram_done,
        ram_dmafifo_adr       => ram_dmafifo_adr,
        ram_dmafifo_data      => ram_dmafifo_data,
        ram_dmafifo_empty     => ram_dmafifo_empty,
        ram_dmafifo_read      => ram_dmafifo_read,
        cache_wr              => cache_wr,
        cache_data            => cache_data,
        cache_addr            => cache_addr,
        dma_wr                => dma_wr,
        dma_reqprocessed      => dma_reqprocessed,
        dma_data              => dma_data,

        DDRAM_BUSY            => ddram_busy_i,
        DDRAM_BURSTCNT        => ddram_burstcnt_i,
        DDRAM_ADDR            => ddram_addr_i,
        DDRAM_DOUT            => ddram_dout_i,
        DDRAM_DOUT_READY      => ddram_dout_ready_i,
        DDRAM_RD              => ddram_rd_i,
        DDRAM_DIN             => ddram_din_i,
        DDRAM_BE              => ddram_be_i,
        DDRAM_WE              => ddram_we_i,

        region                => cd_region_in,
        region_out            => cd_region_out,
        hasCD                 => hasCD,
        LIDopen               => LIDopen,
        fastCD                => fastCD,
        trackinfo_data        => trackinfo_data,
        trackinfo_addr        => trackinfo_addr,
        trackinfo_write       => trackinfo_write,
        resetFromCD           => resetFromCD,
        cd_hps_req            => cd_hps_req,
        cd_hps_lba            => cd_hps_lba,
        cd_hps_lba_sim        => open,
        cd_hps_ack            => cd_hps_ack,
        cd_hps_write          => cd_hps_write,
        cd_hps_data           => cd_hps_data,

        spuram_dataWrite      => spuram_dataWrite,
        spuram_Adr            => spuram_Adr,
        spuram_be             => spuram_be,
        spuram_rnw            => spuram_rnw,
        spuram_ena            => spuram_ena,
        spuram_dataRead       => spuram_dataRead,
        spuram_done           => spuram_done,

        memcard_changed       => memcard_changed,
        saving_memcard        => saving_memcard,
        memcard1_load         => memcard1_load,
        memcard2_load         => '0',
        memcard_save          => memcard_save,
        memcard1_mounted      => memcard1_mounted,
        memcard1_available    => memcard1_available,
        memcard1_rd           => memcard1_rd,
        memcard1_wr           => memcard1_wr,
        memcard1_lba          => memcard1_lba,
        memcard1_ack          => memcard1_ack,
        memcard1_write        => memcard1_write,
        memcard1_addr         => memcard1_addr,
        memcard1_dataIn       => memcard1_dataIn,
        memcard1_dataOut      => memcard1_dataOut,
        memcard2_mounted      => '0',
        memcard2_available    => '0',
        memcard2_rd           => open,
        memcard2_wr           => open,
        memcard2_lba          => open,
        memcard2_ack          => '0',
        memcard2_write        => '0',
        memcard2_addr         => (others => '0'),
        memcard2_dataIn       => (others => '0'),
        memcard2_dataOut      => open,

        videoout_on           => '1',
        isPal                 => isPal_in,
        pal60                 => pal60_in,
        hsync                 => hsync,
        vsync                 => vsync,
        hblank                => hblank,
        vblank                => vblank,
        DisplayWidth          => open,
        DisplayHeight         => open,
        DisplayOffsetX        => open,
        DisplayOffsetY        => open,
        video_ce              => video_ce,
        video_interlace       => video_interlace,
        video_r               => video_r,
        video_g               => video_g,
        video_b               => video_b,
        video_isPal           => video_isPal,
        video_fbmode          => open,
        video_fb24            => open,
        video_hResMode        => open,
        video_frameindex      => open,

        DSAltSwitchMode       => '0',
        PadPortEnable1        => pad1_enable or mouse_port1_en,
        PadPortDigital1       => pad1_enable and (not mouse_port1_en),
        PadPortAnalog1        => '0',
        PadPortMouse1         => mouse_port1_en,
        PadPortGunCon1        => '0',
        PadPortneGcon1        => '0',
        PadPortWheel1         => '0',
        PadPortDS1            => '0',
        PadPortJustif1        => '0',
        PadPortStick1         => '0',
        PadPortPopn1          => '0',
        PadPortEnable2        => mouse_port2_en,
        PadPortDigital2       => '0',
        PadPortAnalog2        => '0',
        PadPortMouse2         => mouse_port2_en,
        PadPortGunCon2        => '0',
        PadPortneGcon2        => '0',
        PadPortWheel2         => '0',
        PadPortDS2            => '0',
        PadPortJustif2        => '0',
        PadPortStick2         => '0',
        PadPortPopn2          => '0',

        KeySelect             => "000" & pad1_masked(0),
        KeyL3                 => "000" & pad1_masked(1),
        KeyR3                 => "000" & pad1_masked(2),
        KeyStart              => "000" & pad1_masked(3),
        KeyUp                 => "000" & pad1_masked(4),
        KeyRight              => "000" & pad1_masked(5),
        KeyDown               => "000" & pad1_masked(6),
        KeyLeft               => "000" & pad1_masked(7),
        KeyL2                 => "000" & pad1_masked(8),
        KeyR2                 => "000" & pad1_masked(9),
        KeyL1                 => "000" & pad1_masked(10),
        KeyR1                 => "000" & pad1_masked(11),
        KeyTriangle           => "000" & pad1_masked(12),
        KeyCircle             => "000" & pad1_masked(13),
        KeyCross              => "000" & pad1_masked(14),
        KeySquare             => "000" & pad1_masked(15),

        ToggleDS              => (others => '0'),
        Analog1XP1            => (others => '0'),
        Analog1YP1            => (others => '0'),
        Analog2XP1            => (others => '0'),
        Analog2YP1            => (others => '0'),
        Analog1XP2            => (others => '0'),
        Analog1YP2            => (others => '0'),
        Analog2XP2            => (others => '0'),
        Analog2YP2            => (others => '0'),
        Analog1XP3            => (others => '0'),
        Analog1YP3            => (others => '0'),
        Analog2XP3            => (others => '0'),
        Analog2YP3            => (others => '0'),
        Analog1XP4            => (others => '0'),
        Analog1YP4            => (others => '0'),
        Analog2XP4            => (others => '0'),
        Analog2YP4            => (others => '0'),
        multitap              => '0',
        multitapDigital       => '0',
        multitapAnalog        => '0',

        MouseEvent            => mouse_event,
        MouseLeft             => mouse_left,
        MouseRight            => mouse_right,
        MouseX                => signed(mouse_x),
        MouseY                => signed(mouse_y),
        RumbleDataP1          => open,
        RumbleDataP2          => open,
        RumbleDataP3          => open,
        RumbleDataP4          => open,
        padMode               => open,

        snacPort1             => '0',
        snacPort2             => '0',
        irq10Snac             => '0',
        actionNextSnac        => '0',
        receiveValidSnac      => '0',
        ackSnac               => '0',
        snacMC                => '0',
        receiveBufferSnac     => (others => '0'),
        transmitValueSnac     => open,
        selectedPort1Snac     => open,
        selectedPort2Snac     => open,
        clk9Snac              => open,
        beginTransferSnac     => open,

        sound_out_left        => sound_out_left,
        sound_out_right       => sound_out_right,

        increaseSSHeaderCount => '0',
        save_state            => '0',
        load_state            => '0',
        savestate_number      => 0,
        state_loaded          => open,
        validSStates          => open,
        rewind_on             => '0',
        rewind_active         => '0',

        cheat_clear           => '0',
        cheats_enabled        => '0',
        cheat_on              => '0',
        cheat_in              => (others => '0'),
        cheats_active         => open,
        Cheats_BusAddr        => cheats_addr_unused,
        Cheats_BusRnW         => open,
        Cheats_BusByteEnable  => open,
        Cheats_BusWriteData   => open,
        Cheats_Bus_ena        => open,
        Cheats_BusReadData    => (others => '0'),
        Cheats_BusDone        => '0'
    );

    -- cdSlow output is exposed internally inside psx_top -> keep clean status tie if not brought out from psx_mister
    cd_slow <= '0';
end architecture;
