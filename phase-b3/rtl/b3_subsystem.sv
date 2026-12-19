// Synthesizable Phase B3 out-of-context subsystem integrating:
//   - b2_subsystem (PSX GPU + 3 MMCMs + b2_vram_bridge + b2_arbiter + u44_controller)
//   - b3_video_tap (native RGB pre-scaler CRC/geometry tap in clkvid)
//   - b3_scaler_wrapper (M2M ascal + avm_decrease in clkvid / hr_clk / hdmi_clk)
//   - b3_hdmi_encoder (M2M vga_to_hdmi TMDS encoder in hdmi_clk)
module b3_subsystem #(
    parameter integer PAL       = 0,
    parameter integer MHZ       = 110,
    parameter integer BANK_MODE = 3,
    parameter integer CPU_QUOTA = 5
) (
    input  wire        clk100,
    input  wire        reset_request,
    output wire        clk1x,
    output wire        clk2x,
    output wire        clk3x,
    output wire        clkvid,
    output wire        reset_out,

    // PSX CPU bus (clk1x)
    input  wire        video_enable,
    input  wire [3:0]  bus_addr,
    input  wire        bus_read,
    input  wire        bus_write,
    input  wire [31:0] bus_data_write,
    output wire [31:0] bus_data_read,
    output wire        bus_stall,
    output wire        irq_vblank,
    output wire        irq_gpu,
    output wire        idle,

    // GPU error & bridge drain status (clk2x)
    output wire [5:0]  errors,
    output wire        bridge_drained,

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

    // SDRAM domain (clk_sdr) & CPU Bank 0 client
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    input  wire        cpu_req_valid,
    input  wire        cpu_req_write,
    input  wire        cpu_req_last,
    input  wire [23:3] cpu_req_addr,
    input  wire [63:0] cpu_req_wdata,
    input  wire [7:0]  cpu_req_be,
    output wire        cpu_req_ready,
    output wire        cpu_rsp_valid,
    output wire [63:0] cpu_rsp_data,
    output wire        cpu_wr_done,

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
    // Registered full-throughput valid/ready skid buffer on Bank 0 CPU request port (clk_sdr)
    // Isolates b2_arbiter combinational ready path from external CPU/DMA logic (Phase B2 README rec).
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

    wire        b2_cpu_req_ready;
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
            end else if (b2_cpu_req_ready) begin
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

    b2_subsystem #(
        .PAL      (PAL),
        .MHZ      (MHZ),
        .BANK_MODE(BANK_MODE),
        .CPU_QUOTA(CPU_QUOTA)
    ) u_b2 (
        .clk100          (clk100),
        .reset_request   (reset_request),
        .clk1x           (clk1x),
        .clk2x           (clk2x),
        .clk3x           (clk3x),
        .clkvid          (clkvid),
        .reset_out       (reset_out),
        .video_enable    (video_enable),
        .bus_addr        (bus_addr),
        .bus_read        (bus_read),
        .bus_write       (bus_write),
        .bus_data_write  (bus_data_write),
        .bus_data_read   (bus_data_read),
        .bus_stall       (bus_stall),
        .irq_vblank      (irq_vblank),
        .irq_gpu         (irq_gpu),
        .idle            (idle),
        .errors          (errors),
        .bridge_drained  (bridge_drained),
        .video_ce        (video_ce),
        .video_hsync     (video_hsync),
        .video_vsync     (video_vsync),
        .video_hblank    (video_hblank),
        .video_vblank    (video_vblank),
        .video_interlace (video_interlace),
        .video_pal       (video_pal),
        .video_r         (video_r),
        .video_g         (video_g),
        .video_b         (video_b),
        .clk_sdr         (clk_sdr),
        .rst_sdr         (rst_sdr),
        .cpu_req_valid   (cpu_skid_m_valid),
        .cpu_req_write   (cpu_skid_m_write),
        .cpu_req_last    (cpu_skid_m_last),
        .cpu_req_addr    (cpu_skid_m_addr),
        .cpu_req_wdata   (cpu_skid_m_wdata),
        .cpu_req_be      (cpu_skid_m_be),
        .cpu_req_ready   (b2_cpu_req_ready),
        .cpu_rsp_valid   (cpu_rsp_valid),
        .cpu_rsp_data    (cpu_rsp_data),
        .cpu_wr_done     (cpu_wr_done),
        .ctrl_initialized(ctrl_initialized),
        .refresh_late    (refresh_late),
        .max_refresh_gap (max_refresh_gap),
        .sdr_a           (sdr_a),
        .sdr_ba          (sdr_ba),
        .sdr_cke         (sdr_cke),
        .sdr_cs_n        (sdr_cs_n),
        .sdr_command     (sdr_command),
        .sdr_dqm         (sdr_dqm),
        .sdr_dq_out      (sdr_dq_out),
        .sdr_dq_oe       (sdr_dq_oe),
        .sdr_dq_in       (sdr_dq_in)
    );

    // Dedicated single-fanout launch FF in clk1x -> 2-FF ASYNC_REG synchronizer in clkvid (no CDC-11 fanout)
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
