// Synthesizable Phase C out-of-context full PSX subsystem integrating:
//   - b1_clocks (3 MMCMs: clk1x, clk2x, clk3x, clkvid)
//   - c_psx_core (full staged psx_mister: CPU, I-Cache, GTE, MDEC, DMA, SPU, Joypad, Timer, IRQ, GPU)
//   - c_spu_local (448 KiB BRAM SPU auxiliary memory)
//   - c2_cpu_bridge (Bank-0 CPU/I-Cache/DMA/Loader SDRAM bridge + clk_sdr skid buffer)
//   - b2_vram_bridge (Banks 1..3 GPU VRAM bridge)
//   - b2_arbiter (BANK_MODE=3) + u44_controller (110 MHz)
//   - b3_video_tap + b3_scaler_wrapper + b3_hdmi_encoder
module c_subsystem #(
    parameter integer PAL       = 0,
    parameter integer MHZ       = 110,
    parameter integer BANK_MODE = 3,
    parameter integer CPU_QUOTA = 5,
    parameter integer IS_SIMU   = 0
) (
    input  wire        clk100,
    input  wire        reset_request,
    output wire        clk1x,
    output wire        clk2x,
    output wire        clk3x,
    output wire        clkvid,
    output wire        reset_out,

    // PSX system controls & status (clk1x)
    input  wire [1:0]  biosregion,
    input  wire        pad1_enable,
    input  wire [15:0] pad1_buttons,
    output wire        is_paused,
    output wire        bridge_idle,
    output wire        vram_drained,
    output wire [15:0] sound_out_left,
    output wire [15:0] sound_out_right,

    // Native RGB video output (clkvid)
    output wire        video_ce,
    output wire        video_hsync,
    output wire        video_vsync,
    output wire        video_hblank,
    output wire        video_vblank,
    output wire        video_interlace,
    output wire        video_pal,
    output wire [7:0]  video_r,
    output wire [7:0]  video_g,
    output wire [7:0]  video_b,

    // Pre-scaler RGB tap telemetry (clkvid)
    output wire        tap_frame_valid,
    output wire [15:0] tap_frame_count,
    output wire [31:0] tap_frame_crc32,
    output wire [31:0] tap_frame_pixels,
    output wire [11:0] tap_frame_lines,
    output wire        tap_frame_field,
    output wire [15:0] tap_frame_h_offset,

    // SDRAM domain (clk_sdr) & BIOS/RAM loader port
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    input  wire        loader_active,
    input  wire        loader_req_valid,
    input  wire        loader_req_write,
    input  wire        loader_req_last,
    input  wire [23:3] loader_req_addr,
    input  wire [63:0] loader_req_wdata,
    input  wire [7:0]  loader_req_be,
    output wire        loader_req_ready,
    output wire        loader_rsp_valid,
    output wire [63:0] loader_rsp_data,
    output wire        loader_wr_done,

    // SDRAM controller status & pin-level signals (clk_sdr)
    output wire        ctrl_initialized,
    output wire        refresh_late,
    output wire [10:0] max_refresh_gap,
    output wire [12:0] sdr_a,
    output wire [1:0]  sdr_ba,
    output wire        sdr_cke,
    output wire        sdr_cs_n,
    output wire [2:0]  sdr_command,
    output wire [1:0]  sdr_dqm,
    output wire [15:0] sdr_dq_out,
    output wire [15:0] sdr_dq_oe,
    input  wire [15:0] sdr_dq_in,

    // Scaler configuration (clkvid) & detected frame geometry (clkvid)
    input  wire [4:0]  scaler_mode,
    input  wire [1:0]  scaler_fmt,
    output wire [11:0] i_hdmax,
    output wire [11:0] i_vdmax,

    // 16-bit Avalon-MM HyperRAM interface (hr_clk)
    input  wire        hr_clk,
    input  wire        hr_rst,
    output wire        hr_write,
    output wire        hr_read,
    output wire [21:0] hr_address,
    output wire [15:0] hr_writedata,
    output wire [1:0]  hr_byteenable,
    output wire [7:0]  hr_burstcount,
    input  wire [15:0] hr_readdata,
    input  wire        hr_readdatavalid,
    input  wire        hr_waitrequest,

    // 720p60 HDMI video & TMDS encoded streams (hdmi_clk)
    input  wire        hdmi_clk,
    input  wire        hdmi_rst,
    output wire [7:0]  hdmi_r,
    output wire [7:0]  hdmi_g,
    output wire [7:0]  hdmi_b,
    output wire        hdmi_hs,
    output wire        hdmi_vs,
    output wire        hdmi_de,
    output wire        hdmi_vbl,
    output wire [9:0]  tmds_ch0,
    output wire [9:0]  tmds_ch1,
    output wire [9:0]  tmds_ch2
);
    wire clk2x_index_unused;

    b1_clocks #(
        .PAL          (PAL),
        .BUFFER_INPUT (1)
    ) u_clocks (
        .clk100       (clk100),
        .reset_request(reset_request),
        .clk1x        (clk1x),
        .clk2x        (clk2x),
        .clk3x        (clk3x),
        .clkvid       (clkvid),
        .reset        (reset_out),
        .clk2x_index  (clk2x_index_unused)
    );

    // Register external clk1x control inputs once inside clk1x
    reg [1:0]  biosregion_r   = 2'b00;
    reg        pad1_enable_r  = 1'b1;
    reg [15:0] pad1_buttons_r = 16'd0;
    always @(posedge clk1x) begin
        biosregion_r   <= biosregion;
        pad1_enable_r  <= pad1_enable;
        pad1_buttons_r <= pad1_buttons;
    end

    // PSX <-> c2_cpu_bridge wires
    wire [31:0] ram_dataWrite, ram_dataRead32;
    wire [24:0] ram_Adr;
    wire [1:0]  ram_cntDMA;
    wire [3:0]  ram_be;
    wire        ram_rnw, ram_ena, ram_dma, ram_cache, ram_done;
    wire [22:0] ram_dmafifo_adr;
    wire [31:0] ram_dmafifo_data;
    wire        ram_dmafifo_empty, ram_dmafifo_read;
    wire [3:0]  cache_wr;
    wire [31:0] cache_data;
    wire [7:0]  cache_addr;
    wire        dma_wr, dma_reqprocessed;
    wire [31:0] dma_data;

    // PSX <-> b2_vram_bridge wires
    wire        vram_busy, vram_rd, vram_we, vram_dout_ready;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_dout, vram_din;

    // PSX <-> c_spu_local wires
    wire [31:0] spuram_dataWrite, spuram_dataRead;
    wire [18:0] spuram_Adr;
    wire [3:0]  spuram_be;
    wire        spuram_rnw, spuram_ena, spuram_done;

    c_psx_core u_psx (
        .clk1x            (clk1x),
        .clk2x            (clk2x),
        .clk3x            (clk3x),
        .clkvid           (clkvid),
        .reset            (reset_out),
        .biosregion       (biosregion_r),
        .isPaused         (is_paused),
        .pad1_enable      (pad1_enable_r),
        .pad1_buttons     (pad1_buttons_r),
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
        .reset           (reset_out),
        .spuram_Adr      (spuram_Adr),
        .spuram_dataWrite(spuram_dataWrite),
        .spuram_be       (spuram_be),
        .spuram_rnw      (spuram_rnw),
        .spuram_ena      (spuram_ena),
        .spuram_dataRead (spuram_dataRead),
        .spuram_done     (spuram_done)
    );

    // c2_cpu_bridge <-> clk_sdr skid buffer <-> b2_arbiter Bank 0
    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done;

    c2_cpu_bridge u_cpu_bridge (
        .clk1x            (clk1x),
        .clk3x            (clk3x),
        .rst_psx          (reset_out),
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

    // Registered full-throughput valid/ready skid buffer on Bank 0 CPU request port (clk_sdr)
    reg         cpu_skid_m_valid = 1'b0;
    reg         cpu_skid_m_write = 1'b0;
    reg         cpu_skid_m_last  = 1'b0;
    reg [23:3]  cpu_skid_m_addr  = 21'd0;
    reg [63:0]  cpu_skid_m_wdata = 64'd0;
    reg [7:0]   cpu_skid_m_be    = 8'd0;

    reg         cpu_skid_s_valid = 1'b0;
    reg         cpu_skid_s_write = 1'b0;
    reg         cpu_skid_s_last  = 1'b0;
    reg [23:3]  cpu_skid_s_addr  = 21'd0;
    reg [63:0]  cpu_skid_s_wdata = 64'd0;
    reg [7:0]   cpu_skid_s_be    = 8'd0;

    wire        arb_cpu_req_ready;
    assign cpu_req_ready = ~cpu_skid_s_valid;

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            cpu_skid_m_valid <= 1'b0;
            cpu_skid_s_valid <= 1'b0;
        end else begin
            if (!cpu_skid_m_valid) begin
                if (cpu_req_valid && cpu_req_ready) begin
                    cpu_skid_m_valid <= 1'b1;
                    cpu_skid_m_write <= cpu_req_write;
                    cpu_skid_m_last  <= cpu_req_last;
                    cpu_skid_m_addr  <= cpu_req_addr;
                    cpu_skid_m_wdata <= cpu_req_wdata;
                    cpu_skid_m_be    <= cpu_req_be;
                end
            end else if (arb_cpu_req_ready) begin
                if (cpu_skid_s_valid) begin
                    cpu_skid_m_valid <= 1'b1;
                    cpu_skid_m_write <= cpu_skid_s_write;
                    cpu_skid_m_last  <= cpu_skid_s_last;
                    cpu_skid_m_addr  <= cpu_skid_s_addr;
                    cpu_skid_m_wdata <= cpu_skid_s_wdata;
                    cpu_skid_m_be    <= cpu_skid_s_be;
                    cpu_skid_s_valid <= 1'b0;
                end else if (cpu_req_valid && cpu_req_ready) begin
                    cpu_skid_m_valid <= 1'b1;
                    cpu_skid_m_write <= cpu_req_write;
                    cpu_skid_m_last  <= cpu_req_last;
                    cpu_skid_m_addr  <= cpu_req_addr;
                    cpu_skid_m_wdata <= cpu_req_wdata;
                    cpu_skid_m_be    <= cpu_req_be;
                end else begin
                    cpu_skid_m_valid <= 1'b0;
                end
            end else if (cpu_req_valid && cpu_req_ready) begin
                cpu_skid_s_valid <= 1'b1;
                cpu_skid_s_write <= cpu_req_write;
                cpu_skid_s_last  <= cpu_req_last;
                cpu_skid_s_addr  <= cpu_req_addr;
                cpu_skid_s_wdata <= cpu_req_wdata;
                cpu_skid_s_be    <= cpu_req_be;
            end
        end
    end

    // b2_vram_bridge <-> b2_arbiter <-> u44_controller
    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done;

    wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done;
    wire [25:3] ctrl_addr;
    wire [63:0] ctrl_wdata, ctrl_rdata;
    wire [7:0]  ctrl_enables;

    b2_vram_bridge u_bridge (
        .clk2x          (clk2x),
        .rst2x          (reset_out),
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

    b2_arbiter #(
        .BANK_MODE(BANK_MODE),
        .CPU_QUOTA(CPU_QUOTA)
    ) u_arbiter (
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

    // Dedicated single-fanout launch FF in clk1x -> 2-FF ASYNC_REG synchronizer in clkvid
    (* KEEP = "TRUE", DONT_TOUCH = "TRUE" *) reg tap_rst_launch = 1'b1;
    always @(posedge clk1x) begin
        tap_rst_launch <= reset_out;
    end

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst_vid_sync = 2'b11;
    always @(posedge clkvid) begin
        rst_vid_sync <= {rst_vid_sync[0], tap_rst_launch};
    end

    b3_video_tap u_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_vid_sync[1]),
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
        .frame_line_min_px(),
        .frame_line_max_px(),
        .frame_field      (tap_frame_field),
        .frame_pal        (),
        .frame_vsync_clks (),
        .frame_h_offset   (tap_frame_h_offset)
    );

    // Register scaler static config on clkvid and couple ascal reset to HyperRAM reset
    (* KEEP = "TRUE" *) reg [6:0] scaler_cfg_r = 7'b0100101;
    (* KEEP = "TRUE" *) reg       ascal_reset_n = 1'b0;
    always @(posedge clkvid) begin
        scaler_cfg_r <= {scaler_mode, scaler_fmt};
    end
    always @(posedge hr_clk) begin
        ascal_reset_n <= ~hr_rst;
    end

    wire [7:0] hdmi_r_w, hdmi_g_w, hdmi_b_w;
    wire       hdmi_hs_w, hdmi_vs_w, hdmi_de_w, hdmi_vbl_w;

    b3_scaler_wrapper u_scaler (
        .video_clk_i       (clkvid),
        .video_ce_i        (video_ce),
        .video_r_i         (video_r),
        .video_g_i         (video_g),
        .video_b_i         (video_b),
        .video_hs_i        (video_hsync),
        .video_vs_i        (video_vsync),
        .video_fl_i        (video_interlace),
        .video_de_i        (~(video_hblank | video_vblank)),
        .reset_n_i         (ascal_reset_n),
        .scaler_mode_i     (scaler_cfg_r[6:2]),
        .scaler_fmt_i      (scaler_cfg_r[1:0]),
        .i_hdmax_o         (i_hdmax),
        .i_vdmax_o         (i_vdmax),
        .hdmi_clk_i        (hdmi_clk),
        .hdmi_r_o          (hdmi_r_w),
        .hdmi_g_o          (hdmi_g_w),
        .hdmi_b_o          (hdmi_b_w),
        .hdmi_hs_o         (hdmi_hs_w),
        .hdmi_vs_o         (hdmi_vs_w),
        .hdmi_de_o         (hdmi_de_w),
        .hdmi_vbl_o        (hdmi_vbl_w),
        .hr_clk_i          (hr_clk),
        .hr_rst_i          (hr_rst),
        .hr_write_o        (hr_write),
        .hr_read_o         (hr_read),
        .hr_address_o      (hr_address),
        .hr_writedata_o    (hr_writedata),
        .hr_byteenable_o   (hr_byteenable),
        .hr_burstcount_o   (hr_burstcount),
        .hr_readdata_i     (hr_readdata),
        .hr_readdatavalid_i(hr_readdatavalid),
        .hr_waitrequest_i  (hr_waitrequest)
    );

    assign hdmi_r   = hdmi_r_w;
    assign hdmi_g   = hdmi_g_w;
    assign hdmi_b   = hdmi_b_w;
    assign hdmi_hs  = hdmi_hs_w;
    assign hdmi_vs  = hdmi_vs_w;
    assign hdmi_de  = hdmi_de_w;
    assign hdmi_vbl = hdmi_vbl_w;

    b3_hdmi_encoder u_hdmi (
        .hdmi_clk_i (hdmi_clk),
        .hdmi_rst_i (hdmi_rst),
        .vga_hs_i   (hdmi_hs_w),
        .vga_vs_i   (hdmi_vs_w),
        .vga_de_i   (hdmi_de_w),
        .vga_r_i    (hdmi_r_w),
        .vga_g_i    (hdmi_g_w),
        .vga_b_i    (hdmi_b_w),
        .tmds_ch0_o (tmds_ch0),
        .tmds_ch1_o (tmds_ch1),
        .tmds_ch2_o (tmds_ch2)
    );
endmodule
