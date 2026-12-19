// Synthesizable Phase B2 out-of-context subsystem integrating:
//   - b1_gpu (MMCMs, clocks, reset release, PSX GPU core, video sync/async)
//   - b2_vram_bridge (clk2x <-> clk_sdr FWFT async FIFO bridge)
//   - b2_arbiter (BANK_MODE 0..3 VRAM/CPU SDRAM arbiter)
//   - u44_controller (BL4/CL3 SDR SDRAM controller for MEGA65 R6 U44)
module b2_subsystem #(
    parameter integer PAL       = 0,
    parameter integer MHZ       = 100,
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

    // Video output (clkvid)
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
    input  wire [15:0] sdr_dq_in
);
    // Internal GPU <-> Bridge VRAM signals (clk2x)
    wire        vram_busy;
    wire        vram_dout_ready;
    wire [63:0] vram_dout;
    wire [7:0]  vram_burstcnt;
    wire [7:0]  vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_din;
    wire        vram_we;
    wire        vram_rd;

    b1_gpu #(
        .PAL(PAL)
    ) u_gpu (
        .clk100         (clk100),
        .reset_request  (reset_request),
        .clk1x          (clk1x),
        .clk2x          (clk2x),
        .clk3x          (clk3x),
        .clkvid         (clkvid),
        .reset_out      (reset_out),
        .video_enable   (video_enable),
        .bus_addr       (bus_addr),
        .bus_read       (bus_read),
        .bus_write      (bus_write),
        .bus_data_write (bus_data_write),
        .bus_data_read  (bus_data_read),
        .bus_stall      (bus_stall),
        .irq_vblank     (irq_vblank),
        .irq_gpu        (irq_gpu),
        .idle           (idle),
        .errors         (errors),
        .vram_busy      (vram_busy),
        .vram_dout_ready(vram_dout_ready),
        .vram_dout      (vram_dout),
        .vram_burstcnt  (vram_burstcnt),
        .vram_be        (vram_be),
        .vram_addr      (vram_addr),
        .vram_din       (vram_din),
        .vram_we        (vram_we),
        .vram_rd        (vram_rd),
        .video_ce       (video_ce),
        .video_hsync    (video_hsync),
        .video_vsync    (video_vsync),
        .video_hblank   (video_hblank),
        .video_vblank   (video_vblank),
        .video_interlace(video_interlace),
        .video_pal      (video_pal),
        .video_r        (video_r),
        .video_g        (video_g),
        .video_b        (video_b)
    );

    // Internal Bridge <-> Arbiter VRAM signals (clk_sdr)
    wire        vram_req_valid;
    wire        vram_req_write;
    wire        vram_req_is_short;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata;
    wire [7:0]  vram_req_be;
    wire        vram_req_ready;
    wire        vram_rsp_valid;
    wire [63:0] vram_rsp_data;
    wire        vram_wr_done;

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
        .bridge_drained (bridge_drained),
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

    // Internal Arbiter <-> Controller signals (clk_sdr)
    wire        ctrl_valid;
    wire        ctrl_ready;
    wire [25:3] ctrl_addr;
    wire        ctrl_write;
    wire [63:0] ctrl_wdata;
    wire [7:0]  ctrl_enables;
    wire        ctrl_read_done;
    wire [63:0] ctrl_rdata;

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

    u44_controller #(
        .MHZ(MHZ)
    ) u_ctrl (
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
endmodule
