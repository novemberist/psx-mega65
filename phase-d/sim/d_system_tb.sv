// Phase D4.1 Full-System End-to-End Verification Testbench (XSim).
// Exercises d_psx_core + c_spu_local + c2_cpu_bridge + b2_vram_bridge + b2_arbiter +
// u44_controller + c_sdram_model + b3_video_tap + d1_audio_path + d2_cd_ring + d3_memcard_store
// from reset vector 0xBFC00000 using open-source d_bios.hex and synth.p65.
`timescale 1ns/1ps
module d_system_tb;
    localparam integer MHZ       = 110;
    localparam integer BANK_MODE = 3;
    localparam integer CPU_QUOTA = 5;
    localparam integer CD_SECTORS = 64;

    reg clk1x   = 1'b0;
    reg clk2x   = 1'b0;
    reg clk3x   = 1'b0;
    reg clkvid  = 1'b0;
    reg clk_sdr = 1'b0;
    reg clk_aud = 1'b0;
    reg dma_clk = 1'b0;

    reg [3:0] clk_phase = 4'd11;
    always begin
        #2.460; // 203.2128 MHz half-period tick
        clk_phase = (clk_phase == 4'd11) ? 4'd0 : (clk_phase + 4'd1);
        clk1x <= (clk_phase < 4'd6);
        clk2x <= ((clk_phase % 6) < 3);
        clk3x <= ((clk_phase % 4) < 2);
    end

    always #9.312  clkvid  = ~clkvid;   // ~53.694 MHz
    always #4.545  clk_sdr = ~clk_sdr;  // ~110.01 MHz
    always #40.690 clk_aud = ~clk_aud;  // ~12.288 MHz
    always #5.000  dma_clk = ~dma_clk;  // 100.000 MHz

    reg        rst_sdr       = 1'b1;
    reg        rst_psx       = 1'b1;
    reg        rst_core      = 1'b1;
    reg        rst_ring_1x   = 1'b1;
    reg        rst_aud       = 1'b1;
    reg        clean_boot    = 1'b0;
    reg        dma_rst       = 1'b1;
    reg        loader_active = 1'b1;
    reg        loader_req_valid = 1'b0;
    reg        loader_req_write = 1'b0;
    reg        loader_req_last  = 1'b1;
    reg [23:3] loader_req_addr  = 21'd0;
    reg [63:0] loader_req_wdata = 64'd0;
    reg [7:0]  loader_req_be    = 8'hFF;
    wire       loader_req_ready, loader_rsp_valid, loader_wr_done;
    wire [63:0] loader_rsp_data;

    // Pressed digital Pad Port 1 buttons: Cross(14) | Right(5) | Start(3) = 0x4028 -> active-low 0xBFD7
    wire        pad1_enable  = 1'b1;
    reg         pad_menu_lock = 1'b0;
    wire [15:0] pad1_buttons = 16'h4028;
    reg         has_cd       = 1'b1;
    reg         lid_open     = 1'b0;

    // Core <-> bridges
    wire        is_paused;
    wire [31:0] ram_dataWrite, ram_dataRead32, ram_dmafifo_data, cache_data, dma_data;
    wire [24:0] ram_Adr;
    wire [1:0]  ram_cntDMA, cd_region_out;
    wire [3:0]  ram_be, cache_wr;
    wire        ram_rnw, ram_ena, ram_dma, ram_cache, ram_done;
    wire [22:0] ram_dmafifo_adr;
    wire        ram_dmafifo_empty, ram_dmafifo_read, dma_wr, dma_reqprocessed;
    wire [7:0]  cache_addr;

    wire        vram_busy, vram_rd, vram_we, vram_dout_ready;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_dout, vram_din;

    wire        mc_busy, mc_rd, mc_we, mc_dout_ready;
    wire [7:0]  mc_burstcnt, mc_be;
    wire [16:3] mc_addr;
    wire [63:0] mc_dout, mc_din;

    wire [31:0] spuram_dataWrite, spuram_dataRead;
    wire [18:0] spuram_Adr;
    wire [3:0]  spuram_be;
    wire        spuram_rnw, spuram_ena, spuram_done;

    wire        cd_hps_req, cd_hps_ack, cd_hps_write;
    wire [31:0] cd_hps_lba;
    wire [15:0] cd_hps_data;
    wire        trackinfo_write, reset_from_cd, cd_slow;
    wire [8:0]  trackinfo_addr;
    wire [31:0] trackinfo_data;

    reg         mc1_mounted = 1'b1;
    reg         mc1_available = 1'b0;
    reg         mc1_host_load_req = 1'b0;
    reg         mc1_host_save_req = 1'b0;
    reg         mc1_host_save_commit = 1'b0;
    reg         mc1_host_save_abort = 1'b0;
    reg         mc1_export_word_valid = 1'b0;
    reg  [15:0] mc1_export_word_data = 16'd0;
    wire        mc1_changed, mc1_saving_core, mc1_load_core, mc1_save_core;
    wire        mc1_rd, mc1_wr, mc1_dirty, mc1_active_copy, mc1_save_in_prog;
    wire [6:0]  mc1_lba;
    reg         mc1_ack = 1'b0;
    reg         mc1_write = 1'b0;
    reg  [8:0]  mc1_addr = 9'd0;
    reg  [15:0] mc1_data_in = 16'd0;
    wire [15:0] mc1_data_out;
    wire [31:0] mc1_generation, mc1_committed_crc, mc1_export_crc;
    wire [16:0] mc1_export_word_cnt;

    wire        video_hsync, video_vsync, video_hblank, video_vblank;
    wire        video_ce, video_interlace, video_pal;
    wire [7:0]  video_r, video_g, video_b;
    wire [15:0] sound_out_left, sound_out_right;

    d_psx_core #(.IS_SIMU(1)) u_psx (
        .clk1x             (clk1x),
        .clk2x             (clk2x),
        .clk3x             (clk3x),
        .clkvid            (clkvid),
        .reset             (rst_core),
        .biosregion        (2'b10),
        .isPal_in          (1'b0),
        .pal60_in          (1'b0),
        .isPaused          (is_paused),
        .pad1_enable       (pad1_enable),
        .pad_menu_lock     (pad_menu_lock),
        .pad1_buttons      (pad1_buttons),
        .ram_dataWrite     (ram_dataWrite),
        .ram_dataRead32    (ram_dataRead32),
        .ram_Adr           (ram_Adr),
        .ram_cntDMA        (ram_cntDMA),
        .ram_be            (ram_be),
        .ram_rnw           (ram_rnw),
        .ram_ena           (ram_ena),
        .ram_dma           (ram_dma),
        .ram_cache         (ram_cache),
        .ram_done          (ram_done),
        .ram_dmafifo_adr   (ram_dmafifo_adr),
        .ram_dmafifo_data  (ram_dmafifo_data),
        .ram_dmafifo_empty (ram_dmafifo_empty),
        .ram_dmafifo_read  (ram_dmafifo_read),
        .cache_wr          (cache_wr),
        .cache_data        (cache_data),
        .cache_addr        (cache_addr),
        .dma_wr            (dma_wr),
        .dma_reqprocessed  (dma_reqprocessed),
        .dma_data          (dma_data),
        .vram_busy         (vram_busy),
        .vram_burstcnt     (vram_burstcnt),
        .vram_addr         (vram_addr),
        .vram_dout         (vram_dout),
        .vram_dout_ready   (vram_dout_ready),
        .vram_rd           (vram_rd),
        .vram_din          (vram_din),
        .vram_be           (vram_be),
        .vram_we           (vram_we),
        .mc_busy           (mc_busy),
        .mc_burstcnt       (mc_burstcnt),
        .mc_addr           (mc_addr),
        .mc_dout           (mc_dout),
        .mc_dout_ready     (mc_dout_ready),
        .mc_rd             (mc_rd),
        .mc_din            (mc_din),
        .mc_be             (mc_be),
        .mc_we             (mc_we),
        .spuram_dataWrite  (spuram_dataWrite),
        .spuram_Adr        (spuram_Adr),
        .spuram_be         (spuram_be),
        .spuram_rnw        (spuram_rnw),
        .spuram_ena        (spuram_ena),
        .spuram_dataRead   (spuram_dataRead),
        .spuram_done       (spuram_done),
        .cd_region_in      (2'b11),
        .cd_region_out     (cd_region_out),
        .hasCD             (has_cd),
        .LIDopen           (lid_open),
        .fastCD            (1'b0),
        .pauseOnCDSlow     (1'b1),
        .trackinfo_data    (trackinfo_data),
        .trackinfo_addr    (trackinfo_addr),
        .trackinfo_write   (trackinfo_write),
        .resetFromCD       (reset_from_cd),
        .cd_hps_req        (cd_hps_req),
        .cd_hps_lba        (cd_hps_lba),
        .cd_hps_ack        (cd_hps_ack),
        .cd_hps_write      (cd_hps_write),
        .cd_hps_data       (cd_hps_data),
        .cd_slow           (cd_slow),
        .memcard_changed   (mc1_changed),
        .saving_memcard    (mc1_saving_core),
        .memcard1_load     (mc1_load_core),
        .memcard_save      (mc1_save_core),
        .memcard1_mounted  (mc1_mounted),
        .memcard1_available(mc1_available),
        .memcard1_rd       (mc1_rd),
        .memcard1_wr       (mc1_wr),
        .memcard1_lba      (mc1_lba),
        .memcard1_ack      (mc1_ack),
        .memcard1_write    (mc1_write),
        .memcard1_addr     (mc1_addr),
        .memcard1_dataIn   (mc1_data_in),
        .memcard1_dataOut  (mc1_data_out),
        .hsync             (video_hsync),
        .vsync             (video_vsync),
        .hblank            (video_hblank),
        .vblank            (video_vblank),
        .video_ce          (video_ce),
        .video_interlace   (video_interlace),
        .video_isPal       (video_pal),
        .video_r           (video_r),
        .video_g           (video_g),
        .video_b           (video_b),
        .sound_out_left    (sound_out_left),
        .sound_out_right   (sound_out_right)
    );

    c_spu_local u_spu_local (
        .clk1x           (clk1x),
        .reset           (rst_core),
        .spuram_Adr      (spuram_Adr),
        .spuram_dataWrite(spuram_dataWrite),
        .spuram_be       (spuram_be),
        .spuram_rnw      (spuram_rnw),
        .spuram_ena      (spuram_ena),
        .spuram_dataRead (spuram_dataRead),
        .spuram_done     (spuram_done)
    );

    // Audio Path (D1)
    wire [15:0] aud_left, aud_right;
    wire        aud_valid, aud_active;
    wire [31:0] aud_underrun_cnt, aud_overrun_cnt;
    wire [6:0]  aud_fifo_level;

    d1_audio_path #(.TAPS(112), .COEFF_FILE("audio_coeff_112.hex")) u_audio (
        .clk1x            (clk1x),
        .rst_1x           (rst_core),
        .core_paused      (is_paused),
        .sound_left       (sound_out_left),
        .sound_right      (sound_out_right),
        .sample_strobe_en (1'b0),
        .sample_strobe_ext(1'b0),
        .clk_aud          (clk_aud),
        .rst_aud          (rst_aud),
        .aud_left         (aud_left),
        .aud_right        (aud_right),
        .aud_valid        (aud_valid),
        .underrun_cnt     (aud_underrun_cnt),
        .overrun_cnt      (aud_overrun_cnt),
        .fifo_level       (aud_fifo_level),
        .active           (aud_active)
    );

    // CD Ring (D2)
    reg         cd_dma_wr_en = 1'b0;
    reg  [4:0]  cd_dma_wr_slot = 5'd0;
    reg  [10:0] cd_dma_wr_idx = 11'd0;
    reg  [15:0] cd_dma_wr_data = 16'd0;
    reg         cd_host_commit_req = 1'b0;
    reg  [4:0]  cd_host_commit_slot = 5'd0;
    reg  [23:0] cd_host_commit_lba = 24'd0;
    reg  [3:0]  cd_host_commit_gen = 4'd1;
    reg         cd_host_commit_invalidate = 1'b0;
    wire        cd_host_commit_busy;
    reg         cd_host_toc_req = 1'b0;
    reg  [8:0]  cd_host_toc_addr = 9'd0;
    reg  [31:0] cd_host_toc_data = 32'd0;
    wire        cd_host_toc_busy, cd_host_miss_valid, cd_host_consume_pulse, cd_host_replay_busy;
    wire [23:0] cd_host_miss_lba, cd_host_last_lba;
    wire [4:0]  cd_host_last_slot;

    d2_cd_ring u_cd_ring (
        .dma_clk               (dma_clk),
        .dma_rst               (dma_rst),
        .dma_wr_en             (cd_dma_wr_en),
        .dma_wr_slot           (cd_dma_wr_slot),
        .dma_wr_idx            (cd_dma_wr_idx),
        .dma_wr_data           (cd_dma_wr_data),
        .host_commit_req       (cd_host_commit_req),
        .host_commit_slot      (cd_host_commit_slot),
        .host_commit_lba       (cd_host_commit_lba),
        .host_commit_gen       (cd_host_commit_gen),
        .host_commit_invalidate(cd_host_commit_invalidate),
        .host_commit_busy      (cd_host_commit_busy),
        .host_toc_req          (cd_host_toc_req),
        .host_toc_addr         (cd_host_toc_addr),
        .host_toc_data         (cd_host_toc_data),
        .host_toc_busy         (cd_host_toc_busy),
        .host_miss_valid       (cd_host_miss_valid),
        .host_miss_lba         (cd_host_miss_lba),
        .host_consume_pulse    (cd_host_consume_pulse),
        .host_last_lba         (cd_host_last_lba),
        .host_last_slot        (cd_host_last_slot),
        .host_replay_busy      (cd_host_replay_busy),
        .clk1x                 (clk1x),
        .rst_1x                (rst_ring_1x),
        .cd_hps_req            (cd_hps_req),
        .cd_hps_lba            (cd_hps_lba),
        .cd_hps_ack            (cd_hps_ack),
        .cd_hps_write          (cd_hps_write),
        .cd_hps_data           (cd_hps_data),
        .trackinfo_write       (trackinfo_write),
        .trackinfo_addr        (trackinfo_addr),
        .trackinfo_data        (trackinfo_data)
    );

    // MemCard 1 store (D3)
    d3_memcard_store u_memcard_store (
        .clk2x            (clk2x),
        .rst_2x           (rst_psx),
        .mc_we            (mc_we),
        .mc_rd            (mc_rd),
        .mc_addr          (mc_addr),
        .mc_burstcnt      (mc_burstcnt),
        .mc_din           (mc_din),
        .mc_be            (mc_be),
        .mc_busy          (mc_busy),
        .mc_dout          (mc_dout),
        .mc_dout_ready    (mc_dout_ready),
        .memcard_changed  (mc1_changed),
        .saving_memcard   (mc1_saving_core),
        .host_load_req    (mc1_host_load_req),
        .host_save_req    (mc1_host_save_req),
        .host_save_commit (mc1_host_save_commit),
        .host_save_abort  (mc1_host_save_abort),
        .export_word_valid(mc1_export_word_valid),
        .export_word_data (mc1_export_word_data),
        .core_memcard_load(mc1_load_core),
        .core_memcard_save(mc1_save_core),
        .dirty_latched    (mc1_dirty),
        .active_copy      (mc1_active_copy),
        .generation       (mc1_generation),
        .committed_crc    (mc1_committed_crc),
        .export_crc       (mc1_export_crc),
        .export_word_cnt  (mc1_export_word_cnt),
        .save_in_progress (mc1_save_in_prog)
    );

    // SDRAM Subsystem (C2/B2/U44/c_sdram_model)
    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done, bridge_idle;

    c2_cpu_bridge u_cpu_bridge (
        .clk1x            (clk1x),
        .clk3x            (clk3x),
        .rst_psx          (rst_psx),
        .ram_ena          (ram_ena),
        .ram_rnw          (ram_rnw),
        .ram_dma          (ram_dma),
        .ram_cache        (ram_cache),
        .ram_cntDMA       (ram_cntDMA),
        .ram_Adr          (ram_Adr),
        .ram_be           (ram_be),
        .ram_dataWrite    (ram_dataWrite),
        .ram_done         (ram_done),
        .ram_dataRead32   (ram_dataRead32),
        .cache_wr         (cache_wr),
        .cache_data       (cache_data),
        .cache_addr       (cache_addr),
        .ram_dmafifo_adr  (ram_dmafifo_adr),
        .ram_dmafifo_data (ram_dmafifo_data),
        .ram_dmafifo_empty(ram_dmafifo_empty),
        .ram_dmafifo_read (ram_dmafifo_read),
        .dma_wr           (dma_wr),
        .dma_reqprocessed (dma_reqprocessed),
        .dma_data         (dma_data),
        .loader_active    (loader_active),
        .loader_req_valid (loader_req_valid),
        .loader_req_write (loader_req_write),
        .loader_req_last  (loader_req_last),
        .loader_req_addr  (loader_req_addr),
        .loader_req_wdata (loader_req_wdata),
        .loader_req_be    (loader_req_be),
        .loader_req_ready (loader_req_ready),
        .loader_rsp_valid (loader_rsp_valid),
        .loader_rsp_data  (loader_rsp_data),
        .loader_wr_done   (loader_wr_done),
        .clk_sdr          (clk_sdr),
        .rst_sdr          (rst_sdr),
        .cpu_req_valid    (cpu_req_valid),
        .cpu_req_write    (cpu_req_write),
        .cpu_req_last     (cpu_req_last),
        .cpu_req_addr     (cpu_req_addr),
        .cpu_req_wdata    (cpu_req_wdata),
        .cpu_req_be       (cpu_req_be),
        .cpu_req_ready    (cpu_req_ready),
        .cpu_rsp_valid    (cpu_rsp_valid),
        .cpu_rsp_data     (cpu_rsp_data),
        .cpu_wr_done      (cpu_wr_done),
        .bridge_idle      (bridge_idle)
    );

    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done, vram_drained;

    b2_vram_bridge u_bridge (
        .clk2x          (clk2x),
        .rst2x          (rst_psx),
        .vram_rd        (vram_rd),
        .vram_we        (vram_we),
        .vram_addr      (vram_addr),
        .vram_burstcnt  (vram_burstcnt),
        .vram_be        (vram_be),
        .vram_din       (vram_din),
        .vram_busy      (vram_busy),
        .vram_dout      (vram_dout),
        .vram_dout_ready(vram_dout_ready),
        .bridge_drained (vram_drained),
        .clk_sdr        (clk_sdr),
        .rst_sdr        (rst_sdr),
        .req_valid      (vram_req_valid),
        .req_write      (vram_req_write),
        .req_is_short   (vram_req_is_short),
        .req_addr       (vram_req_addr),
        .req_wdata      (vram_req_wdata),
        .req_be         (vram_req_be),
        .req_ready      (vram_req_ready),
        .rsp_valid      (vram_rsp_valid),
        .rsp_data       (vram_rsp_data),
        .wr_done        (vram_wr_done)
    );

    wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done, ctrl_initialized;
    wire [25:3] ctrl_addr;
    wire [63:0] ctrl_wdata, ctrl_rdata;
    wire [7:0]  ctrl_enables;

    b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(CPU_QUOTA)) u_arbiter (
        .clk_sdr          (clk_sdr),
        .rst_sdr          (rst_sdr),
        .vram_req_valid   (vram_req_valid),
        .vram_req_write   (vram_req_write),
        .vram_req_is_short(vram_req_is_short),
        .vram_req_addr    (vram_req_addr),
        .vram_req_wdata   (vram_req_wdata),
        .vram_req_be      (vram_req_be),
        .vram_req_ready   (vram_req_ready),
        .vram_rsp_valid   (vram_rsp_valid),
        .vram_rsp_data    (vram_rsp_data),
        .vram_wr_done     (vram_wr_done),
        .cpu_req_valid    (cpu_req_valid),
        .cpu_req_write    (cpu_req_write),
        .cpu_req_last     (cpu_req_last),
        .cpu_req_addr     (cpu_req_addr),
        .cpu_req_wdata    (cpu_req_wdata),
        .cpu_req_be       (cpu_req_be),
        .cpu_req_ready    (cpu_req_ready),
        .cpu_rsp_valid    (cpu_rsp_valid),
        .cpu_rsp_data     (cpu_rsp_data),
        .cpu_wr_done      (cpu_wr_done),
        .ctrl_valid       (ctrl_valid),
        .ctrl_ready       (ctrl_ready),
        .ctrl_addr        (ctrl_addr),
        .ctrl_write       (ctrl_write),
        .ctrl_wdata       (ctrl_wdata),
        .ctrl_enables     (ctrl_enables),
        .ctrl_read_done   (ctrl_read_done),
        .ctrl_rdata       (ctrl_rdata),
        .ctrl_initialized (ctrl_initialized)
    );

    wire        refresh_late;
    wire [10:0] max_refresh_gap;
    wire [12:0] sdr_a;
    wire [1:0]  sdr_ba, sdr_dqm;
    wire        sdr_cke, sdr_cs_n;
    wire [2:0]  sdr_command;
    wire [15:0] sdr_dq_out, sdr_dq_oe, sdr_dq_in;

    u44_controller #(.MHZ(MHZ)) u_ctrl (
        .clk            (clk_sdr),
        .rst            (rst_sdr),
        .valid          (ctrl_valid),
        .ready          (ctrl_ready),
        .addr           (ctrl_addr),
        .write          (ctrl_write),
        .wdata          (ctrl_wdata),
        .enables        (ctrl_enables),
        .done           (),
        .read_done      (ctrl_read_done),
        .rdata          (ctrl_rdata),
        .initialized    (ctrl_initialized),
        .refresh        (),
        .activate       (),
        .precharge      (),
        .refresh_late   (refresh_late),
        .max_refresh_gap(max_refresh_gap),
        .a              (sdr_a),
        .ba             (sdr_ba),
        .cke            (sdr_cke),
        .cs_n           (sdr_cs_n),
        .command        (sdr_command),
        .dqm            (sdr_dqm),
        .dq_out         (sdr_dq_out),
        .dq_oe          (sdr_dq_oe),
        .dq_in          (sdr_dq_in)
    );

    c_sdram_model #(.MHZ(MHZ), .GSR_SKIP_CYC(0)) u_sdram (
        .clk    (clk_sdr),
        .a      (sdr_a),
        .ba     (sdr_ba),
        .cke    (sdr_cke),
        .cs_n   (sdr_cs_n),
        .command(sdr_command),
        .dqm    (sdr_dqm),
        .dq_out (sdr_dq_out),
        .dq_oe  (sdr_dq_oe),
        .dq_in  (sdr_dq_in)
    );

    wire        tap_frame_valid, tap_frame_field, tap_frame_pal;
    wire [15:0] tap_frame_count, tap_frame_h_offset;
    wire [31:0] tap_frame_crc32, tap_frame_pixels;
    wire [11:0] tap_frame_lines, tap_min_w, tap_max_w;

    b3_video_tap u_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_core),
        .video_ce         (video_ce),
        .video_hsync      (video_hsync),
        .video_vsync      (video_vsync),
        .video_hblank     (video_hblank),
        .video_vblank     (video_vblank),
        .video_interlace  (video_interlace),
        .video_pal        (video_pal),
        .video_r          (video_r),
        .video_g          (video_g),
        .video_b          (video_b),
        .frame_valid      (tap_frame_valid),
        .frame_count      (tap_frame_count),
        .frame_crc32      (tap_frame_crc32),
        .frame_pixels     (tap_frame_pixels),
        .frame_lines      (tap_frame_lines),
        .frame_line_min_px(tap_min_w),
        .frame_line_max_px(tap_max_w),
        .frame_field      (tap_frame_field),
        .frame_pal        (tap_frame_pal),
        .frame_vsync_clks (),
        .frame_h_offset   (tap_frame_h_offset)
    );

    // Monitors (audio, pad lock mailbox, refresh)
    integer aud_valid_cnt = 0;
    integer aud_nonzero_cnt = 0;
    always @(posedge clk_aud) begin
        if (!rst_aud && aud_valid) begin
            aud_valid_cnt = aud_valid_cnt + 1;
            if (aud_left != 16'd0 || aud_right != 16'd0) begin
                aud_nonzero_cnt = aud_nonzero_cnt + 1;
            end
        end
    end

    reg [31:0] last_flags = 32'd0;
    always @(posedge clk1x) begin
        if (rst_core) begin
            pad_menu_lock <= 1'b0;
            last_flags    <= 32'd0;
        end else if (clean_boot) begin
            if ({u_sdram.mem0[9], u_sdram.mem0[8]} == 32'd1) begin
                pad_menu_lock <= 1'b1;
            end else if ({u_sdram.mem0[9], u_sdram.mem0[8]} == 32'd2) begin
                pad_menu_lock <= 1'b0;
            end
            if ({u_sdram.mem0[3], u_sdram.mem0[2]} !== last_flags) begin
                last_flags <= {u_sdram.mem0[3], u_sdram.mem0[2]};
                $display("[D4_SYS t=%0t] flags=0x%02x", $time, u_sdram.mem0[2][7:0]);
                $fflush;
            end
        end
    end

    always @(posedge clk_sdr) begin
        if (!rst_sdr && refresh_late) $fatal(1, "SDRAM refresh_late asserted");
    end

    // Memory card 1 preload / save block handler (clk2x)
    reg [7:0] flash_mc0 [0:131071];
    reg [7:0] flash_mc1 [0:131071];
    reg [7:0] mc_stage  [0:131071];
    integer mc_loads = 0;
    integer mc_saves = 0;

    function automatic [7:0] mc_pattern(input integer idx);
        integer v;
    begin
        v = (37 * idx + (idx / 83) + (idx / 257) + 19) & 255;
        mc_pattern = v[7:0];
    end
    endfunction

    always begin
        integer blk, j, base_b;
        reg is_read;
        reg [15:0] w16;
        @(posedge clk2x);
        if (mc1_rd || mc1_wr) begin
            is_read = mc1_rd;
            blk = mc1_lba;
            @(negedge clk2x);
            mc1_ack <= 1'b1;
            for (j = 0; j < 512; j = j + 1) begin
                base_b = blk * 1024 + j * 2;
                mc1_addr <= j[8:0];
                if (is_read) begin
                    mc1_data_in <= {flash_mc0[base_b + 1], flash_mc0[base_b]};
                    mc1_write   <= 1'b1;
                    @(negedge clk2x);
                end else begin
                    @(negedge clk2x);
                    w16 = mc1_data_out;
                    mc_stage[base_b]     = w16[7:0];
                    mc_stage[base_b + 1] = w16[15:8];
                    @(posedge clk2x);
                    mc1_export_word_valid <= 1'b1;
                    mc1_export_word_data  <= w16;
                    @(posedge clk2x);
                    mc1_export_word_valid <= 1'b0;
                    @(negedge clk2x);
                end
            end
            mc1_write <= 1'b0;
            mc1_ack   <= 1'b0;
            if (is_read) mc_loads = mc_loads + 1;
            else         mc_saves = mc_saves + 1;
        end
    end

    // CD ROM data + host manager (dma_clk)
    reg [31:0] toc_rom [0:399];
    reg [15:0] cd_words [0:CD_SECTORS*1176-1];
    reg [31:0] bios_rom [0:1023];

    task automatic loader_write64(input [23:3] addr, input [63:0] data);
        begin
            @(negedge clk_sdr);
            loader_req_valid <= 1'b1;
            loader_req_write <= 1'b1;
            loader_req_last  <= 1'b1;
            loader_req_addr  <= addr;
            loader_req_wdata <= data;
            loader_req_be    <= 8'hFF;
            @(posedge clk_sdr);
            while (!loader_req_ready) @(posedge clk_sdr);
            @(negedge clk_sdr);
            loader_req_valid <= 1'b0;
            while (!loader_wr_done) @(posedge clk_sdr);
        end
    endtask

    task automatic cd_write_sector(input [4:0] slot, input [23:0] lba, input [3:0] gen);
        integer w, off;
        begin
            off = (lba - 24'd150) * 1176;
            for (w = 0; w < 1176; w = w + 1) begin
                @(posedge dma_clk);
                cd_dma_wr_en   <= 1'b1;
                cd_dma_wr_slot <= slot;
                cd_dma_wr_idx  <= w[10:0];
                cd_dma_wr_data <= cd_words[off + w];
            end
            @(posedge dma_clk);
            cd_dma_wr_en <= 1'b0;
            while (cd_host_commit_busy) @(posedge dma_clk);
            cd_host_commit_req        <= 1'b1;
            cd_host_commit_slot       <= slot;
            cd_host_commit_lba        <= lba;
            cd_host_commit_gen        <= gen;
            cd_host_commit_invalidate <= 1'b0;
            @(posedge dma_clk);
            cd_host_commit_req <= 1'b0;
            while (cd_host_commit_busy) @(posedge dma_clk);
        end
    endtask

    // Video frame probe
    reg prev_vs = 1'b0, prev_hb = 1'b0;
    reg [11:0] px_x = 12'd0, px_y = 12'd0;
    reg [31:0] cur_nonblack = 32'd0, last_nonblack = 32'd0;
    always @(posedge clkvid) begin
        if (rst_core) begin
            prev_vs <= 1'b0; prev_hb <= 1'b0;
            px_x <= 12'd0; px_y <= 12'd0;
            cur_nonblack <= 32'd0; last_nonblack <= 32'd0;
        end else begin
            prev_vs <= video_vsync;
            prev_hb <= video_hblank;
            if (video_ce && !video_hblank && !video_vblank) begin
                if ({video_r, video_g, video_b} != 24'd0) cur_nonblack <= cur_nonblack + 32'd1;
                px_x <= px_x + 12'd1;
            end else if (video_hblank && !prev_hb && px_x != 12'd0) begin
                px_x <= 12'd0; px_y <= px_y + 12'd1;
            end
            if (video_vsync && !prev_vs) begin
                last_nonblack <= cur_nonblack;
                cur_nonblack <= 32'd0;
                px_x <= 12'd0; px_y <= 12'd0;
            end
        end
    end

    integer i;
    reg cd_host_ready = 1'b0;
    reg sim_done = 1'b0;

    // Host CD thread on dma_clk
    initial begin
        for (i = 0; i < 400; i = i + 1) toc_rom[i] = 32'd0;
        $readmemh("toc.hex", toc_rom);
        $readmemh("cd_words.hex", cd_words);
        wait (rst_ring_1x == 1'b0);
        @(posedge dma_clk);
        dma_rst <= 1'b0;
        @(posedge dma_clk);

        for (i = 0; i < 400; i = i + 1) begin
            @(posedge dma_clk);
            while (cd_host_toc_busy) @(posedge dma_clk);
            cd_host_toc_addr <= i[8:0];
            cd_host_toc_data <= toc_rom[i];
            cd_host_toc_req  <= 1'b1;
            @(posedge dma_clk);
            cd_host_toc_req  <= 1'b0;
            while (cd_host_toc_busy) @(posedge dma_clk);
        end

        @(posedge dma_clk);
        while (cd_host_commit_busy) @(posedge dma_clk);
        cd_host_commit_req        <= 1'b1;
        cd_host_commit_slot       <= 5'd0;
        cd_host_commit_lba        <= 24'd0;
        cd_host_commit_gen        <= 4'd1;
        cd_host_commit_invalidate <= 1'b1;
        @(posedge dma_clk);
        cd_host_commit_req <= 1'b0;
        while (cd_host_commit_busy) @(posedge dma_clk);

        // Preload frames 160..175 into slots 0..15 so frame 166 hits immediately
        for (i = 0; i < 16; i = i + 1) begin
            cd_write_sector(i[4:0], 24'(160 + i), 4'd1);
        end
        cd_host_ready <= 1'b1;
        $display("[D4_SYS t=%0t] CD TOC + frames 160..175 preloaded", $time);

        while (!sim_done) begin
            @(posedge dma_clk);
            if (cd_host_miss_valid && cd_host_miss_lba >= 24'd150 && cd_host_miss_lba < 24'(150 + CD_SECTORS)) begin
                while (cd_host_replay_busy) @(posedge dma_clk);
                cd_write_sector(5'd31, cd_host_miss_lba, 4'd1);
            end
        end
    end

    reg [31:0] sig_magic, sig_flags, sig_pad, sig_gte, sig_cd, sig_mc;
    reg [31:0] crc_a, px_a, nonblack_a;
    reg [11:0] lines_a, minw_a, maxw_a;

    initial begin
        for (i = 0; i < 1024; i = i + 1) bios_rom[i] = 32'd0;
        for (i = 0; i < 131072; i = i + 1) begin
            flash_mc0[i] = mc_pattern(i);
            flash_mc1[i] = 8'hFF;
            mc_stage[i]  = 8'h00;
        end
        $readmemh("d_bios.hex", bios_rom);
        if (bios_rom[0] == 32'd0) $fatal(1, "Failed to load d_bios.hex");

        repeat (20) @(posedge clk_sdr);
        rst_sdr <= 1'b0;
        wait (ctrl_initialized === 1'b1);
        repeat (10) @(posedge clk_sdr);

        for (i = 0; i < 512; i = i + 1) begin
            loader_write64(21'h120000 + i[20:0], {bios_rom[2*i + 1], bios_rom[2*i]});
        end
        $display("[D4_SYS t=%0t] Phase D BIOS preloaded (1024 words)", $time);

        @(posedge clk_sdr);
        loader_active <= 1'b0;
        repeat (10) @(posedge clk1x);
        rst_psx     <= 1'b0;
        rst_ring_1x <= 1'b0;
        rst_core    <= 1'b0;

        // Wait CD TOC & preload, then load 128 KiB MemCard 1 image into BRAM
        wait (cd_host_ready == 1'b1);
        @(posedge clk2x);
        mc1_host_load_req <= 1'b1;
        @(posedge clk2x);
        mc1_host_load_req <= 1'b0;
        wait (is_paused == 1'b1);
        wait (is_paused == 1'b0);
        repeat (16) @(posedge clk2x);
        if (mc_loads !== 128 || mc1_dirty !== 1'b0) begin
            $fatal(1, "MemCard 1 load failed loads=%0d dirty=%b", mc_loads, mc1_dirty);
        end
        $display("[D4_SYS t=%0t] MemCard 1 loaded (128 blocks)", $time);

        // Clean core reset after TOC & MemCard preload: clears cd_top newCDCounter
        // while preserving TOC BRAM, d2_cd_ring sectors, and d3_memcard_store BRAM.
        rst_core      <= 1'b1;
        mc1_available <= 1'b1;
        repeat (20) @(posedge clk1x);
        wait (bridge_idle === 1'b1 && vram_drained === 1'b1);
        for (i = 0; i < 16; i = i + 1) u_sdram.mem0[i] = 16'd0;
        repeat (5) @(posedge clk1x);
        clean_boot <= 1'b1;
        rst_core   <= 1'b0;
        rst_aud    <= 1'b0;
        $display("[D4_SYS t=%0t] Clean boot after TOC+MC1 preload (newCDCounter cleared)", $time);
        $fflush;

        // Wait for Phase D BIOS completion signature
        fork : wait_sig
            begin
                while ({u_sdram.mem0[1], u_sdram.mem0[0]} !== 32'hD4505001) begin
                    @(posedge clk1x);
                end
                disable wait_sig;
            end
            begin
                #75_000_000;
                $fatal(1, "TIMEOUT waiting for Phase D BIOS signature");
            end
        join

        sig_magic = {u_sdram.mem0[1], u_sdram.mem0[0]};
        sig_flags = {u_sdram.mem0[3], u_sdram.mem0[2]};
        sig_pad   = {u_sdram.mem0[5], u_sdram.mem0[4]};
        sig_gte   = {u_sdram.mem0[7], u_sdram.mem0[6]};
        sig_cd    = {u_sdram.mem0[11], u_sdram.mem0[10]};
        sig_mc    = {u_sdram.mem0[13], u_sdram.mem0[12]};
        $display("[D4_SYS t=%0t] Signature magic=%08x flags=%02x pad=%04x gte=%0d cd=%08x mc=%08x",
                 $time, sig_magic, sig_flags[7:0], sig_pad[15:0], sig_gte, sig_cd, sig_mc);

        if (sig_flags !== 32'h000000FF) $fatal(1, "Phase D BIOS failed flags=0x%08x", sig_flags);
        if (sig_pad !== 32'h0000BFD7)   $fatal(1, "Pad mismatch: 0x%08x", sig_pad);
        if (sig_gte !== 32'd1400)       $fatal(1, "GTE mismatch: %0d", sig_gte);
        if (sig_cd !== 32'h30444301)    $fatal(1, "CD word mismatch: 0x%08x", sig_cd);
        if (sig_mc !== 32'hA6A7A4A5)    $fatal(1, "MC word mismatch: 0x%08x", sig_mc);
        if (!mc1_dirty)                 $fatal(1, "Expected mc1_dirty=1 after SPI write");

        // Flush partial frame and verify full 320x240 frame
        fork : wait_frame
            begin
                @(posedge clkvid); while (!tap_frame_valid) @(posedge clkvid);
                @(posedge clkvid); while (!tap_frame_valid) @(posedge clkvid);
                crc_a = tap_frame_crc32; px_a = tap_frame_pixels; lines_a = tap_frame_lines;
                minw_a = tap_min_w; maxw_a = tap_max_w; nonblack_a = last_nonblack;
                disable wait_frame;
            end
            begin
                #45_000_000;
                $fatal(1, "TIMEOUT waiting for Phase D RGB frame");
            end
        join

        if (px_a !== 32'd76800 || lines_a !== 12'd240 || minw_a !== 12'd320 || maxw_a !== 12'd320) begin
            $fatal(1, "Video geometry mismatch %0dx%0d (%0d..%0d)", px_a, lines_a, minw_a, maxw_a);
        end
        if (aud_active !== 1'b1 || aud_valid_cnt < 300 || aud_nonzero_cnt < 50 || aud_underrun_cnt != 0) begin
            $fatal(1, "Audio path check failed active=%b valid=%0d nz=%0d under=%0d",
                   aud_active, aud_valid_cnt, aud_nonzero_cnt, aud_underrun_cnt);
        end
        $display("[D4_SYS t=%0t] Frame %0dx%0d crc=%08x Audio valid=%0d nz=%0d under=%0d -> starting MemCard save",
                 $time, px_a, lines_a, crc_a, aud_valid_cnt, aud_nonzero_cnt, aud_underrun_cnt);
        $fflush;

        // Trigger MemCard 1 export + commit (copy 1, gen 1, dirty=0)
        mc_saves = 0;
        @(posedge clk2x);
        mc1_host_save_req <= 1'b1;
        @(posedge clk2x);
        mc1_host_save_req <= 1'b0;
        fork : wait_mc_save
            begin
                wait (is_paused == 1'b1);
                wait (is_paused == 1'b0);
                disable wait_mc_save;
            end
            begin
                #35_000_000;
                $fatal(1, "TIMEOUT waiting for MemCard save pause/unpause (is_paused=%b saves=%0d)", is_paused, mc_saves);
            end
        join
        repeat (16) @(posedge clk2x);
        if (mc_saves !== 128 || mc1_export_word_cnt !== 17'd65536) begin
            $fatal(1, "MemCard save incomplete saves=%0d words=%0d", mc_saves, mc1_export_word_cnt);
        end
        if (mc_stage[0] !== 8'hA5 || mc_stage[127] !== (8'd127 ^ 8'hA5)) begin
            $fatal(1, "Exported MemCard modified bytes wrong: [0]=%02x [127]=%02x", mc_stage[0], mc_stage[127]);
        end
        @(posedge clk2x);
        mc1_host_save_commit <= 1'b1;
        @(posedge clk2x);
        mc1_host_save_commit <= 1'b0;
        repeat (4) @(posedge clk2x);
        if (mc1_dirty !== 1'b0 || mc1_active_copy !== 1'b1 || mc1_generation !== 32'd1) begin
            $fatal(1, "MemCard commit failed dirty=%b copy=%b gen=%0d", mc1_dirty, mc1_active_copy, mc1_generation);
        end

        sim_done = 1'b1;
        $display("PASS_D_SYSTEM,magic=%08x,flags=%02x,pad=%04x,gte=%0d,cd=%08x,mc=%08x,aud_valid=%0d,aud_nz=%0d,aud_under=%0d,mc_gen=%0d,mc_crc=%08x,px=%0d,lines=%0d,crc=%08x,max_gap=%0d",
                 sig_magic, sig_flags[7:0], sig_pad[15:0], sig_gte, sig_cd, sig_mc,
                 aud_valid_cnt, aud_nonzero_cnt, aud_underrun_cnt,
                 mc1_generation, mc1_committed_crc, px_a, lines_a, crc_a, max_refresh_gap);
        $finish;
    end
endmodule
