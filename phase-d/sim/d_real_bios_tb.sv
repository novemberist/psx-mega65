// Phase D4.1b Local User-Provided Retail-BIOS + P65CD Boot Smoke Probe (XSim).
// Loads full 512 KiB BIOS into Bank 0 (0x800000..0x87FFFF) via c2_cpu_bridge and runs
// 1,200,000 clk1x cycles (~35.4 ms PSX time), logging aggregate subsystem execution counters.
`timescale 1ns/1ps
module d_real_bios_tb;
    localparam integer MHZ        = 110;
    localparam integer BANK_MODE  = 3;
    localparam integer CPU_QUOTA  = 5;
    localparam integer CD_SECTORS = 64;
    localparam integer TARGET_CYC = 1200000;

    reg clk1x   = 1'b0;
    reg clk2x   = 1'b0;
    reg clk3x   = 1'b0;
    reg clkvid  = 1'b0;
    reg clk_sdr = 1'b0;
    reg clk_aud = 1'b0;
    reg dma_clk = 1'b0;

    reg [3:0] clk_phase = 4'd11;
    always begin
        #2.460;
        clk_phase = (clk_phase == 4'd11) ? 4'd0 : (clk_phase + 4'd1);
        clk1x <= (clk_phase < 4'd6);
        clk2x <= ((clk_phase % 6) < 3);
        clk3x <= ((clk_phase % 4) < 2);
    end

    always #9.312  clkvid  = ~clkvid;
    always #4.545  clk_sdr = ~clk_sdr;
    always #40.690 clk_aud = ~clk_aud;
    always #5.000  dma_clk = ~dma_clk;

    reg        rst_sdr       = 1'b1;
    reg        rst_psx       = 1'b1;
    reg        rst_core      = 1'b1;
    reg        rst_ring_1x   = 1'b1;
    reg        rst_aud       = 1'b1;
    reg        boot_started  = 1'b0;
    reg        cd_host_ready = 1'b0;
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

    wire        mc1_changed, mc1_saving_core, mc1_load_core, mc1_save_core;
    wire        mc1_rd, mc1_wr, mc1_dirty, mc1_active_copy, mc1_save_in_prog;
    wire [6:0]  mc1_lba;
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
        .biosregion        (2'b10), // EU BIOS
        .isPal_in          (1'b1),
        .pal60_in          (1'b0),
        .isPaused          (is_paused),
        .pad1_enable       (1'b1),
        .pad_menu_lock     (1'b0),
        .pad1_buttons      (16'd0),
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
        .hasCD             (1'b1),
        .LIDopen           (1'b0),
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
        .memcard1_mounted  (1'b0),
        .memcard1_available(1'b0),
        .memcard1_rd       (mc1_rd),
        .memcard1_wr       (mc1_wr),
        .memcard1_lba      (mc1_lba),
        .memcard1_ack      (1'b0),
        .memcard1_write    (1'b0),
        .memcard1_addr     (9'd0),
        .memcard1_dataIn   (16'd0),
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
        .host_load_req    (1'b0),
        .host_save_req    (1'b0),
        .host_save_commit (1'b0),
        .host_save_abort  (1'b0),
        .export_word_valid(1'b0),
        .export_word_data (16'd0),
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

    // Counters
    reg first_bios_fetch = 1'b0;
    integer cyc = 0, bios_fetches = 0, ram_wr = 0, ram_rd = 0, icache_fills = 0, spu_wr = 0, cd_reqs = 0, vram_wr = 0, aud_valids = 0;

    always @(posedge clk1x) begin
        if (!rst_core && boot_started) begin
            cyc <= cyc + 1;
            if (ram_ena && ram_rnw && ram_Adr[23]) begin
                bios_fetches <= bios_fetches + 1;
                if (!first_bios_fetch && ram_Adr[18:0] == 19'd0) first_bios_fetch <= 1'b1;
            end
            if (ram_ena && !ram_Adr[23]) begin
                if (ram_rnw) ram_rd <= ram_rd + 1;
                else         ram_wr <= ram_wr + 1;
            end
            if (cache_wr == 4'hF) icache_fills <= icache_fills + 1;
            if (spuram_ena && !spuram_rnw) spu_wr <= spu_wr + 1;
            if (cd_hps_req && cd_hps_ack) cd_reqs <= cd_reqs + 1;
            if ((cyc % 200000 == 0) && cyc > 0) begin
                $display("[REAL_BIOS t=%0t] cyc=%0d bios=%0d ram_w=%0d ram_r=%0d ic=%0d spu_w=%0d cd=%0d",
                         $time, cyc, bios_fetches, ram_wr, ram_rd, icache_fills, spu_wr, cd_reqs);
                $fflush;
            end
        end
    end
    always @(posedge clk2x) begin
        if (!rst_core && boot_started && vram_we) vram_wr <= vram_wr + 1;
    end
    always @(posedge clk_aud) begin
        if (!rst_aud && boot_started && aud_valid) aud_valids <= aud_valids + 1;
    end
    always @(posedge clk_sdr) begin
        if (!rst_sdr && refresh_late) $fatal(1, "SDRAM refresh_late asserted");
    end

    reg [31:0] toc_rom [0:399];
    reg [15:0] cd_words [0:CD_SECTORS*1176-1];
    reg [31:0] bios_rom [0:131071];
    integer i;
    reg sim_done = 1'b0;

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

    // Host CD thread
    initial begin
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

        for (i = 0; i < 32; i = i + 1) begin
            cd_write_sector(i[4:0], 24'(150 + i), 4'd1);
        end
        cd_host_ready <= 1'b1;
        while (!sim_done) begin
            @(posedge dma_clk);
            if (cd_host_miss_valid && cd_host_miss_lba >= 24'd150 && cd_host_miss_lba < 24'(150 + CD_SECTORS)) begin
                while (cd_host_replay_busy) @(posedge dma_clk);
                cd_write_sector(5'd31, cd_host_miss_lba, 4'd1);
            end
        end
    end

    initial begin
        $readmemh("bios_512k.hex", bios_rom);
        repeat (20) @(posedge clk_sdr);
        rst_sdr <= 1'b0;
        wait (ctrl_initialized === 1'b1);
        repeat (10) @(posedge clk_sdr);

        // Preload full 512 KiB real BIOS (65,536 beats) into Bank 0 EU slot 2 (0x900000..0x97FFFF -> 21'h120000)
        for (i = 0; i < 65536; i = i + 1) begin
            loader_write64(21'h120000 + i[20:0], {bios_rom[2*i + 1], bios_rom[2*i]});
        end
        $display("[REAL_BIOS t=%0t] 512 KiB BIOS loaded via c2_cpu_bridge", $time);

        @(posedge clk_sdr);
        loader_active <= 1'b0;
        repeat (10) @(posedge clk1x);
        rst_psx     <= 1'b0;
        rst_ring_1x <= 1'b0;
        rst_core    <= 1'b0;

        wait (cd_host_ready == 1'b1);
        rst_core <= 1'b1;
        repeat (20) @(posedge clk1x);
        wait (bridge_idle === 1'b1 && vram_drained === 1'b1);
        repeat (5) @(posedge clk1x);
        boot_started <= 1'b1;
        rst_core     <= 1'b0;
        rst_aud      <= 1'b0;
        $display("[REAL_BIOS t=%0t] Clean boot after TOC+sectors preload (newCDCounter cleared)", $time);
        $fflush;

        while (cyc < TARGET_CYC) @(posedge clk1x);

        if (!first_bios_fetch || bios_fetches < 20000 || ram_wr < 4000 || ram_rd < 16 || cd_region_out !== 2'b11 || aud_valids < 1000) begin
            $fatal(1, "Real BIOS probe insufficient activity: first=%b bios=%0d ram_w=%0d ram_r=%0d ic=%0d reg=%0d aud=%0d",
                   first_bios_fetch, bios_fetches, ram_wr, ram_rd, icache_fills, cd_region_out, aud_valids);
        end
        sim_done = 1'b1;
        $display("PASS_REAL_BIOS_PROBE,cyc=%0d,bios_f=%0d,ram_w=%0d,ram_r=%0d,ic=%0d,spu_w=%0d,vram_w=%0d,cd=%0d,reg=%0d,aud=%0d,max_gap=%0d",
                 cyc, bios_fetches, ram_wr, ram_rd, icache_fills, spu_wr, vram_wr, cd_reqs, cd_region_out, aud_valids, max_refresh_gap);
        $finish;
    end
endmodule
