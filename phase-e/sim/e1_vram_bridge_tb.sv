// Phase E VRAM bridge stress testbench reusing Phase B2 C++ stimulus + SDRAM model
// against the Phase E skid-pipelined e1_vram_bridge.
module e1_vram_bridge_tb #(
    parameter integer MHZ = 110,
    parameter integer BANK_MODE = 3
) (
    input  wire        clk2x,
    input  wire        rst2x,
    input  wire        clk_sdr,
    input  wire        rst_sdr,

    input  wire        vram_rd,
    input  wire        vram_we,
    input  wire [27:0] vram_addr,
    input  wire [7:0]  vram_burstcnt,
    input  wire [7:0]  vram_be,
    input  wire [63:0] vram_din,
    output wire        vram_busy,
    output wire [63:0] vram_dout,
    output wire        vram_dout_ready,
    output wire        bridge_drained,

    input  wire        cpu_preload_start,
    output wire        cpu_preload_done,
    input  wire        cpu_enable,
    input  wire [1:0]  cpu_rate_mode,
    output wire        cpu_overflow,
    output wire        cpu_data_error,
    output wire [39:0] cpu_bytes_done,
    output wire [15:0] cpu_debt,

    output wire        initialized,
    output wire [12:0] a,
    output wire [1:0]  ba,
    output wire        cke,
    output wire        cs_n,
    output wire [2:0]  command,
    output wire [1:0]  dqm,
    output wire [15:0] dq_out,
    output wire [15:0] dq_oe,
    input  wire [15:0] dq_in
);
    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done;

    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done;

    wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done;
    wire [25:3] ctrl_addr;
    wire [63:0] ctrl_wdata, ctrl_rdata;
    wire [7:0]  ctrl_enables;

    /* verilator lint_off PINCONNECTEMPTY */
    e1_vram_bridge u_bridge (
        .clk2x          (clk2x),
        .rst2x          (rst2x),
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

    b2_cpu_load #(.MHZ(MHZ)) u_cpu (
        .clk_sdr      (clk_sdr),
        .rst_sdr      (rst_sdr),
        .preload_start(cpu_preload_start),
        .preload_done (cpu_preload_done),
        .enable       (cpu_enable),
        .rate_mode    (cpu_rate_mode),
        .req_valid    (cpu_req_valid),
        .req_write    (cpu_req_write),
        .req_last     (cpu_req_last),
        .req_addr     (cpu_req_addr),
        .req_wdata    (cpu_req_wdata),
        .req_be       (cpu_req_be),
        .req_ready    (cpu_req_ready),
        .rsp_valid    (cpu_rsp_valid),
        .rsp_data     (cpu_rsp_data),
        .wr_done      (cpu_wr_done),
        .overflow     (cpu_overflow),
        .data_error   (cpu_data_error),
        .first_err_addr(),
        .first_err_exp(),
        .first_err_got(),
        .bytes_done   (cpu_bytes_done),
        .debt         (cpu_debt)
    );

    b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(5)) u_arb (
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
        .ctrl_valid       (ctrl_valid),
        .ctrl_ready       (ctrl_ready),
        .ctrl_addr        (ctrl_addr),
        .ctrl_write       (ctrl_write),
        .ctrl_wdata       (ctrl_wdata),
        .ctrl_enables     (ctrl_enables),
        .ctrl_read_done   (ctrl_read_done),
        .ctrl_rdata       (ctrl_rdata),
        .ctrl_initialized (initialized)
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
        .initialized    (initialized),
        .refresh        (),
        .activate       (),
        .precharge      (),
        .refresh_late   (),
        .max_refresh_gap(),
        .a              (a),
        .ba             (ba),
        .cke            (cke),
        .cs_n           (cs_n),
        .command        (command),
        .dqm            (dqm),
        .dq_out         (dq_out),
        .dq_oe          (dq_oe),
        .dq_in          (dq_in)
    );
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
