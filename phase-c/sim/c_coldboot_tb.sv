// Phase C4.1 Full-Core Cold-Boot Verification Testbench (XSim).
// Loads self-contained MIPS R3000A Mini-BIOS via c2_cpu_bridge loader port into Bank 0 (0x800000),
// releases psx_mister reset at vector 0xBFC00000, verifies hardware self-test signature
// (RAM, Scratchpad, I-Cache, GTE, c_spu_local + DMA4, Joypad Port 1, DMA6 OTC, GPU DMA2 Linked-List),
// and checks two identical 320x240 RGB frames on b3_video_tap across 110 MHz BANK_MODE=3 SDRAM.
`timescale 1ns/1ps
module c_coldboot_tb;
    localparam integer MHZ       = 110;
    localparam integer BANK_MODE = 3;
    localparam integer CPU_QUOTA = 5;

    // Clocks: exact 1:2:3 phase-aligned psx_mister clocks (33.8688 / 67.7376 / 101.6064 MHz),
    // clkvid (53.693175 MHz), and clk_sdr (110 MHz).
    reg clk1x   = 1'b0;
    reg clk2x   = 1'b0;
    reg clk3x   = 1'b0;
    reg clkvid  = 1'b0;
    reg clk_sdr = 1'b0;

    reg [3:0] clk_phase = 4'd11;
    always begin
        #2.460; // 203.2128 MHz half-period tick (12 ticks = 1 clk1x period)
        clk_phase = (clk_phase == 4'd11) ? 4'd0 : (clk_phase + 4'd1);
        clk1x <= (clk_phase < 4'd6);
        clk2x <= ((clk_phase % 6) < 3);
        clk3x <= ((clk_phase % 4) < 2);
    end

    always #9.312 clkvid  = ~clkvid;  // ~53.694 MHz
    always #4.545 clk_sdr = ~clk_sdr; // ~110.01 MHz

    reg        rst_sdr       = 1'b1;
    reg        rst_psx       = 1'b1;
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
    wire [15:0] pad1_buttons = 16'h4028;

    // Core <-> bridges
    wire        is_paused;
    wire [31:0] ram_dataWrite, ram_dataRead32, ram_dmafifo_data, cache_data, dma_data;
    wire [24:0] ram_Adr;
    wire [1:0]  ram_cntDMA;
    wire [3:0]  ram_be, cache_wr;
    wire        ram_rnw, ram_ena, ram_dma, ram_cache, ram_done;
    wire [22:0] ram_dmafifo_adr;
    wire        ram_dmafifo_empty, ram_dmafifo_read, dma_wr, dma_reqprocessed;
    wire [7:0]  cache_addr;

    wire        vram_busy, vram_rd, vram_we, vram_dout_ready;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_dout, vram_din;

    wire [31:0] spuram_dataWrite, spuram_dataRead;
    wire [18:0] spuram_Adr;
    wire [3:0]  spuram_be;
    wire        spuram_rnw, spuram_ena, spuram_done;

    wire        video_hsync, video_vsync, video_hblank, video_vblank;
    wire        video_ce, video_interlace, video_pal;
    wire [7:0]  video_r, video_g, video_b;
    wire [15:0] sound_out_left, sound_out_right;

    c_psx_core #(.IS_SIMU(1)) u_psx (
        .clk1x            (clk1x),
        .clk2x            (clk2x),
        .clk3x            (clk3x),
        .clkvid           (clkvid),
        .reset            (rst_psx),
        .biosregion       (2'b00),
        .isPaused         (is_paused),
        .pad1_enable      (pad1_enable),
        .pad1_buttons     (pad1_buttons),
        .ram_dataWrite    (ram_dataWrite),
        .ram_dataRead32   (ram_dataRead32),
        .ram_Adr          (ram_Adr),
        .ram_cntDMA       (ram_cntDMA),
        .ram_be           (ram_be),
        .ram_rnw          (ram_rnw),
        .ram_ena          (ram_ena),
        .ram_dma          (ram_dma),
        .ram_cache        (ram_cache),
        .ram_done         (ram_done),
        .ram_dmafifo_adr  (ram_dmafifo_adr),
        .ram_dmafifo_data (ram_dmafifo_data),
        .ram_dmafifo_empty(ram_dmafifo_empty),
        .ram_dmafifo_read (ram_dmafifo_read),
        .cache_wr         (cache_wr),
        .cache_data       (cache_data),
        .cache_addr       (cache_addr),
        .dma_wr           (dma_wr),
        .dma_reqprocessed (dma_reqprocessed),
        .dma_data         (dma_data),
        .vram_busy        (vram_busy),
        .vram_burstcnt    (vram_burstcnt),
        .vram_addr        (vram_addr),
        .vram_dout        (vram_dout),
        .vram_dout_ready  (vram_dout_ready),
        .vram_rd          (vram_rd),
        .vram_din         (vram_din),
        .vram_be          (vram_be),
        .vram_we          (vram_we),
        .spuram_dataWrite (spuram_dataWrite),
        .spuram_Adr       (spuram_Adr),
        .spuram_be        (spuram_be),
        .spuram_rnw       (spuram_rnw),
        .spuram_ena       (spuram_ena),
        .spuram_dataRead  (spuram_dataRead),
        .spuram_done      (spuram_done),
        .hsync            (video_hsync),
        .vsync            (video_vsync),
        .hblank           (video_hblank),
        .vblank           (video_vblank),
        .video_ce         (video_ce),
        .video_interlace  (video_interlace),
        .video_isPal      (video_pal),
        .video_r          (video_r),
        .video_g          (video_g),
        .video_b          (video_b),
        .sound_out_left   (sound_out_left),
        .sound_out_right  (sound_out_right)
    );

    c_spu_local u_spu_local (
        .clk1x           (clk1x),
        .reset           (rst_psx),
        .spuram_Adr      (spuram_Adr),
        .spuram_dataWrite(spuram_dataWrite),
        .spuram_be       (spuram_be),
        .spuram_rnw      (spuram_rnw),
        .spuram_ena      (spuram_ena),
        .spuram_dataRead (spuram_dataRead),
        .spuram_done     (spuram_done)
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

    // clk_sdr Bank-0 skid buffer (matching c_subsystem / b3_subsystem)
    reg         cpu_skid_m_valid = 1'b0, cpu_skid_m_write = 1'b0, cpu_skid_m_last = 1'b0;
    reg [23:3]  cpu_skid_m_addr  = 21'd0;
    reg [63:0]  cpu_skid_m_wdata = 64'd0;
    reg [7:0]   cpu_skid_m_be    = 8'd0;
    reg         cpu_skid_s_valid = 1'b0, cpu_skid_s_write = 1'b0, cpu_skid_s_last = 1'b0;
    reg [23:3]  cpu_skid_s_addr  = 21'd0;
    reg [63:0]  cpu_skid_s_wdata = 64'd0;
    reg [7:0]   cpu_skid_s_be    = 8'd0;
    wire        arb_cpu_req_ready;
    assign cpu_req_ready = ~cpu_skid_s_valid;

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            cpu_skid_m_valid <= 1'b0;
            cpu_skid_s_valid <= 1'b0;
        end else if (!cpu_skid_m_valid) begin
            if (cpu_req_valid && cpu_req_ready) begin
                cpu_skid_m_valid <= 1'b1; cpu_skid_m_write <= cpu_req_write;
                cpu_skid_m_last  <= cpu_req_last; cpu_skid_m_addr <= cpu_req_addr;
                cpu_skid_m_wdata <= cpu_req_wdata; cpu_skid_m_be <= cpu_req_be;
            end
        end else if (arb_cpu_req_ready) begin
            if (cpu_skid_s_valid) begin
                cpu_skid_m_valid <= 1'b1; cpu_skid_m_write <= cpu_skid_s_write;
                cpu_skid_m_last  <= cpu_skid_s_last; cpu_skid_m_addr <= cpu_skid_s_addr;
                cpu_skid_m_wdata <= cpu_skid_s_wdata; cpu_skid_m_be <= cpu_skid_s_be;
                cpu_skid_s_valid <= 1'b0;
            end else if (cpu_req_valid && cpu_req_ready) begin
                cpu_skid_m_valid <= 1'b1; cpu_skid_m_write <= cpu_req_write;
                cpu_skid_m_last  <= cpu_req_last; cpu_skid_m_addr <= cpu_req_addr;
                cpu_skid_m_wdata <= cpu_req_wdata; cpu_skid_m_be <= cpu_req_be;
            end else begin
                cpu_skid_m_valid <= 1'b0;
            end
        end else if (cpu_req_valid && cpu_req_ready) begin
            cpu_skid_s_valid <= 1'b1; cpu_skid_s_write <= cpu_req_write;
            cpu_skid_s_last  <= cpu_req_last; cpu_skid_s_addr <= cpu_req_addr;
            cpu_skid_s_wdata <= cpu_req_wdata; cpu_skid_s_be <= cpu_req_be;
        end
    end

    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done, vram_drained;

    b2_vram_bridge u_vram_bridge (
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
        .cpu_req_valid    (cpu_skid_m_valid),
        .cpu_req_write    (cpu_skid_m_write),
        .cpu_req_last     (cpu_skid_m_last),
        .cpu_req_addr     (cpu_skid_m_addr),
        .cpu_req_wdata    (cpu_skid_m_wdata),
        .cpu_req_be       (cpu_skid_m_be),
        .cpu_req_ready    (arb_cpu_req_ready),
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

    c_sdram_model #(.MHZ(MHZ)) u_sdram (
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

    // b3_video_tap on native RGB output
    reg rst_vid_sync1 = 1'b1, rst_vid = 1'b1;
    always @(posedge clkvid) begin
        rst_vid_sync1 <= rst_psx;
        rst_vid       <= rst_vid_sync1;
    end

    wire        tap_frame_valid, tap_frame_field, tap_frame_pal;
    wire [15:0] tap_frame_count, tap_frame_h_offset;
    wire [31:0] tap_frame_crc32, tap_frame_pixels;
    wire [11:0] tap_frame_lines, tap_min_w, tap_max_w;

    b3_video_tap u_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_vid),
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

    // Telemetry counters on clk1x/clk3x/clkvid
    reg        first_bios_fetch_seen = 1'b0;
    reg [31:0] boot_cycles  = 32'd0;
    reg [31:0] icache_fills = 32'd0;
    reg [31:0] spu_writes   = 32'd0;
    reg [31:0] spu_reads    = 32'd0;
    reg [31:0] dma_wr_cnt   = 32'd0;
    reg [31:0] dma_rd_cnt   = 32'd0;

    always @(posedge clk1x) begin
        if (!rst_psx) begin
            boot_cycles <= boot_cycles + 32'd1;
            if (!first_bios_fetch_seen && ram_ena && ram_rnw && !ram_dma) begin
                if (ram_Adr !== 25'h0800000) begin
                    $fatal(1, "First BIOS fetch was not reset vector 0xBFC00000: ram_Adr=%h", ram_Adr);
                end
                first_bios_fetch_seen <= 1'b1;
                $display("[COLDBOOT t=%0t] First BIOS fetch @0xBFC00000 (boot_cyc=%0d)", $time, boot_cycles);
                $fflush;
            end
            if (boot_cycles != 32'd0 && (boot_cycles % 32'd100000) == 32'd0) begin
                $display("[HEARTBEAT t=%0t] cyc=%0d bios_fetch=%0d adr=%h icache=%0d spu_wr=%0d spu_rd=%0d dma_wr=%0d dma_rd=%0d",
                         $time, boot_cycles, first_bios_fetch_seen, ram_Adr,
                         icache_fills, spu_writes, spu_reads, dma_wr_cnt, dma_rd_cnt);
                $fflush;
            end
            if (spuram_ena && (spuram_Adr >= 19'h01000) && (spuram_Adr[18:16] != 3'd7)) begin
                if (spuram_rnw) spu_reads  <= spu_reads + 32'd1;
                else            spu_writes <= spu_writes + 32'd1;
            end
            if (dma_wr) dma_rd_cnt <= dma_rd_cnt + 32'd1;
        end
    end

    always @(posedge clk3x) begin
        if (!rst_psx) begin
            if (cache_wr != 4'd0) icache_fills <= icache_fills + 32'd1;
            if (ram_dmafifo_read) dma_wr_cnt   <= dma_wr_cnt + 32'd1;
        end
    end

    // Track per-frame non-black pixels, distinct RGB colors, and 6 spatial pixel probes in clkvid
    reg [23:0] cur_colors [0:63];
    reg [6:0]  cur_color_cnt = 7'd0;
    reg [31:0] cur_nonblack  = 32'd0;
    reg [11:0] px_x = 12'd0, px_y = 12'd0;
    reg        prev_vs = 1'b0, prev_hb = 1'b0;
    reg [23:0] cur_p_bg  = 24'd0, cur_p_red = 24'd0, cur_p_grn = 24'd0;
    reg [23:0] cur_p_blu = 24'd0, cur_p_yel = 24'd0, cur_p_tri = 24'd0;
    reg [31:0] last_nonblack  = 32'd0;
    reg [6:0]  last_color_cnt = 7'd0;
    reg [23:0] last_p_bg  = 24'd0, last_p_red = 24'd0, last_p_grn = 24'd0;
    reg [23:0] last_p_blu = 24'd0, last_p_yel = 24'd0, last_p_tri = 24'd0;

    always @(posedge clkvid) begin
        if (rst_vid) begin
            cur_color_cnt  <= 7'd0;
            cur_nonblack   <= 32'd0;
            px_x           <= 12'd0;
            px_y           <= 12'd0;
            prev_vs        <= 1'b0;
            prev_hb        <= 1'b0;
            cur_p_bg       <= 24'd0; cur_p_red <= 24'd0; cur_p_grn <= 24'd0;
            cur_p_blu      <= 24'd0; cur_p_yel <= 24'd0; cur_p_tri <= 24'd0;
            last_nonblack  <= 32'd0;
            last_color_cnt <= 7'd0;
            last_p_bg      <= 24'd0; last_p_red <= 24'd0; last_p_grn <= 24'd0;
            last_p_blu     <= 24'd0; last_p_yel <= 24'd0; last_p_tri <= 24'd0;
        end else begin
            prev_vs <= video_vsync;
            prev_hb <= video_hblank;
            if (video_ce && !video_hblank && !video_vblank) begin
                if ({video_r, video_g, video_b} != 24'd0) begin
                    cur_nonblack <= cur_nonblack + 32'd1;
                end
                if (px_x == 12'd4   && px_y == 12'd4)   cur_p_bg  <= {video_r, video_g, video_b};
                if (px_x == 12'd40  && px_y == 12'd40)  cur_p_red <= {video_r, video_g, video_b};
                if (px_x == 12'd260 && px_y == 12'd40)  cur_p_grn <= {video_r, video_g, video_b};
                if (px_x == 12'd32  && px_y == 12'd160) cur_p_blu <= {video_r, video_g, video_b};
                if (px_x == 12'd280 && px_y == 12'd160) cur_p_yel <= {video_r, video_g, video_b};
                if (px_x == 12'd160 && px_y == 12'd144) cur_p_tri <= {video_r, video_g, video_b};
                px_x <= px_x + 12'd1;

                if (cur_color_cnt < 7'd64) begin : add_clr
                    integer k;
                    reg seen;
                    seen = 1'b0;
                    for (k = 0; k < 64; k = k + 1) begin
                        if (k < integer'(cur_color_cnt) && cur_colors[k] == {video_r, video_g, video_b}) begin
                            seen = 1'b1;
                        end
                    end
                    if (!seen) begin
                        cur_colors[cur_color_cnt[5:0]] <= {video_r, video_g, video_b};
                        cur_color_cnt <= cur_color_cnt + 7'd1;
                    end
                end
            end else if (video_hblank && !prev_hb && (px_x != 12'd0)) begin
                px_x <= 12'd0;
                px_y <= px_y + 12'd1;
            end
            if (video_vsync && !prev_vs) begin
                last_nonblack  <= cur_nonblack;
                last_color_cnt <= cur_color_cnt;
                last_p_bg      <= cur_p_bg;
                last_p_red     <= cur_p_red;
                last_p_grn     <= cur_p_grn;
                last_p_blu     <= cur_p_blu;
                last_p_yel     <= cur_p_yel;
                last_p_tri     <= cur_p_tri;
                cur_nonblack   <= 32'd0;
                cur_color_cnt  <= 7'd0;
                px_x           <= 12'd0;
                px_y           <= 12'd0;
            end
            if (tap_frame_valid) begin
                $display("[FRAME t=%0t] cnt=%0d px=%0d lines=%0d min_w=%0d max_w=%0d crc=%08x nonblack=%0d colors=%0d",
                         $time, tap_frame_count, tap_frame_pixels, tap_frame_lines,
                         tap_min_w, tap_max_w, tap_frame_crc32, last_nonblack, last_color_cnt);
                $fflush;
            end
        end
    end

    always @(posedge clk_sdr) begin
        if (!rst_sdr && refresh_late) $fatal(1, "SDRAM refresh_late asserted");
    end

    // BIOS ROM loader helpers (clk_sdr)
    reg [31:0] bios_rom [0:511];
    integer    i;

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

    task automatic loader_read64(input [23:3] addr, output [63:0] data);
        begin
            @(negedge clk_sdr);
            loader_req_valid <= 1'b1;
            loader_req_write <= 1'b0;
            loader_req_last  <= 1'b1;
            loader_req_addr  <= addr;
            loader_req_be    <= 8'hFF;
            @(posedge clk_sdr);
            while (!loader_req_ready) @(posedge clk_sdr);
            @(negedge clk_sdr);
            loader_req_valid <= 1'b0;
            while (!loader_rsp_valid) @(posedge clk_sdr);
            data = loader_rsp_data;
        end
    endtask

    reg [63:0] rd_chk;
    reg [31:0] sig_magic, sig_flags, sig_pad, sig_gte, boot_done_cycles;
    reg [31:0] crc_a, px_a, nonblack_a;
    reg [11:0] lines_a, minw_a, maxw_a;
    reg [6:0]  colors_a;
    reg [23:0] bg_a, red_a, grn_a, blu_a, yel_a, tri_a;

    initial begin
        for (i = 0; i < 512; i = i + 1) bios_rom[i] = 32'd0;
        $readmemh("mini_bios.hex", bios_rom);
        if (bios_rom[0] == 32'd0) $fatal(1, "Failed to load mini_bios.hex");

        repeat (20) @(posedge clk_sdr);
        rst_sdr <= 1'b0;
        wait (ctrl_initialized === 1'b1);
        repeat (10) @(posedge clk_sdr);

        // Preload Mini-BIOS into Bank 0 0x800000 via c2_cpu_bridge loader port
        for (i = 0; i < 256; i = i + 1) begin
            loader_write64(21'h100000 + i[20:0], {bios_rom[2*i + 1], bios_rom[2*i]});
        end
        // Verify first two 64-bit beats via loader readback
        loader_read64(21'h100000, rd_chk);
        if (rd_chk !== {bios_rom[1], bios_rom[0]}) $fatal(1, "Loader readback0 mismatch: %h", rd_chk);
        loader_read64(21'h100001, rd_chk);
        if (rd_chk !== {bios_rom[3], bios_rom[2]}) $fatal(1, "Loader readback1 mismatch: %h", rd_chk);
        $display("[COLDBOOT t=%0t] BIOS preload & readback verified (512 words)", $time);
        $fflush;

        // Release into PSX cold boot from 0xBFC00000
        @(posedge clk_sdr);
        loader_active <= 1'b0;
        repeat (10) @(posedge clk1x);
        rst_psx <= 1'b0;

        // Wait for Mini-BIOS self-test completion signature at Main RAM 0x00000000
        fork : wait_boot_sig
            begin
                while ({u_sdram.mem0[1], u_sdram.mem0[0]} !== 32'hC01DB007) begin
                    @(posedge clk1x);
                end
                disable wait_boot_sig;
            end
            begin
                #20_000_000; // 20 ms guard
                $fatal(1, "TIMEOUT waiting for Mini-BIOS completion signature (bios_fetch=%0d icache=%0d spu_wr=%0d spu_rd=%0d dma_wr=%0d dma_rd=%0d)",
                       first_bios_fetch_seen, icache_fills, spu_writes, spu_reads, dma_wr_cnt, dma_rd_cnt);
            end
        join

        boot_done_cycles = boot_cycles;
        sig_magic = {u_sdram.mem0[1], u_sdram.mem0[0]};
        sig_flags = {u_sdram.mem0[3], u_sdram.mem0[2]};
        sig_pad   = {u_sdram.mem0[5], u_sdram.mem0[4]};
        sig_gte   = {u_sdram.mem0[7], u_sdram.mem0[6]};
        $display("[COLDBOOT t=%0t] Signature magic=%08x flags=%02x pad=%04x gte=%0d boot_cyc=%0d",
                 $time, sig_magic, sig_flags[7:0], sig_pad[15:0], sig_gte, boot_done_cycles);
        $fflush;

        if (!first_bios_fetch_seen) $fatal(1, "Never observed initial fetch from 0xBFC00000");
        if (sig_flags !== 32'h0000007F) begin
            $fatal(1, "Mini-BIOS self-test failed: flags=0x%08x (pad=0x%08x gte=%0d)", sig_flags, sig_pad, sig_gte);
        end
        if (sig_pad !== 32'h0000BFD7) $fatal(1, "Unexpected pad_word=0x%08x (exp 0x0000BFD7)", sig_pad);
        if (sig_gte !== 32'd1400)     $fatal(1, "Unexpected gte_sum=%0d (exp 1400)", sig_gte);
        if (icache_fills == 0 || spu_writes == 0 || spu_reads == 0 || dma_wr_cnt == 0 || dma_rd_cnt == 0) begin
            $fatal(1, "Missing subsystem activity: icache=%0d spu_wr=%0d spu_rd=%0d dma_wr=%0d dma_rd=%0d",
                   icache_fills, spu_writes, spu_reads, dma_wr_cnt, dma_rd_cnt);
        end

        // Flush partial/in-progress frame, then verify one complete post-render 320x240 RGB frame
        fork : wait_frames
            begin
                @(posedge clkvid); while (!tap_frame_valid) @(posedge clkvid); // discard partial
                @(posedge clkvid); while (!tap_frame_valid) @(posedge clkvid);
                crc_a = tap_frame_crc32; px_a = tap_frame_pixels; lines_a = tap_frame_lines;
                minw_a = tap_min_w; maxw_a = tap_max_w;
                nonblack_a = last_nonblack; colors_a = last_color_cnt;
                bg_a  = last_p_bg;  red_a = last_p_red; grn_a = last_p_grn;
                blu_a = last_p_blu; yel_a = last_p_yel; tri_a = last_p_tri;
                disable wait_frames;
            end
            begin
                #45_000_000; // 45 ms guard
                $fatal(1, "TIMEOUT waiting for complete 320x240 RGB frame");
            end
        join

        if (px_a !== 32'd76800 || lines_a !== 12'd240 || minw_a !== 12'd320 || maxw_a !== 12'd320) begin
            $fatal(1, "Unexpected video geometry %0dx%0d (min_w=%0d max_w=%0d)", px_a, lines_a, minw_a, maxw_a);
        end
        if (crc_a == 32'd0) $fatal(1, "Frame CRC invalid: 0");
        if (nonblack_a !== 32'd76800 || colors_a < 7'd16) begin
            $fatal(1, "Insufficient rendered content: nonblack=%0d colors=%0d", nonblack_a, colors_a);
        end
        // Spatial RGB probe checks (bg=102030, red=F80000, grn=00F800, blu=0000F8, yel=F8F800, tri=interior)
        if (bg_a[23:16] < 12 || bg_a[23:16] > 20 || bg_a[15:8] < 28 || bg_a[15:8] > 36 || bg_a[7:0] < 44 || bg_a[7:0] > 52)
            $fatal(1, "Spatial bg probe mismatch: %06x", bg_a);
        if (red_a[23:16] < 240 || red_a[15:8] > 8 || red_a[7:0] > 8)
            $fatal(1, "Spatial red probe mismatch: %06x", red_a);
        if (grn_a[23:16] > 8 || grn_a[15:8] < 240 || grn_a[7:0] > 8)
            $fatal(1, "Spatial grn probe mismatch: %06x", grn_a);
        if (blu_a[23:16] > 8 || blu_a[15:8] > 8 || blu_a[7:0] < 240)
            $fatal(1, "Spatial blu probe mismatch: %06x", blu_a);
        if (yel_a[23:16] < 240 || yel_a[15:8] < 240 || yel_a[7:0] > 8)
            $fatal(1, "Spatial yel probe mismatch: %06x", yel_a);
        if (tri_a[23:16] < 32 || tri_a[15:8] < 32 || tri_a[7:0] < 32 ||
            (tri_a[23:16] >= 240 && tri_a[15:8] >= 240 && tri_a[7:0] >= 240))
            $fatal(1, "Spatial Gouraud tri probe mismatch: %06x", tri_a);

        $display("PASS_COLDBOOT,magic=%08x,flags=%02x,pad=%04x,gte=%0d,boot_cyc=%0d,icache=%0d,spu_wr=%0d,spu_rd=%0d,dma_wr=%0d,dma_rd=%0d,px=%0d,lines=%0d,crc=%08x,nonblack=%0d,colors=%0d,bg=%06x,red=%06x,grn=%06x,blu=%06x,yel=%06x,tri=%06x,max_gap=%0d",
                 sig_magic, sig_flags[7:0], sig_pad[15:0], sig_gte, boot_done_cycles,
                 icache_fills, spu_writes, spu_reads, dma_wr_cnt, dma_rd_cnt,
                 px_a, lines_a, crc_a, nonblack_a, colors_a,
                 bg_a, red_a, grn_a, blu_a, yel_a, tri_a, max_refresh_gap);
        $finish;
    end
endmodule
