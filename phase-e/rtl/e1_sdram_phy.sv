// Physical U44 SDRAM subsystem for MEGA65 R6 (110 MHz, CL3, BL4, BANK_MODE=3).
// Wraps b2_arbiter + u44_controller and (when PHY_SIM_BYPASS=0) the R6 MMCME2_BASE,
// ODDR clock forwarder, lock-protected reset synchronizer, and 16x IOBUF lanes.
module e1_sdram_phy #(
    parameter integer MHZ            = 110,
    parameter integer BANK_MODE      = 3,
    parameter integer CPU_QUOTA      = 5,
    parameter integer PHY_SIM_BYPASS = 0
) (
    input  wire        clk100_i,
    input  wire        rst_i,
    input  wire        sim_clk_sdr_i,
    input  wire        sim_rst_sdr_i,

    output wire        clk_sdr_o,
    output wire        rst_sdr_o,
    output wire        ctrl_initialized_o,
    output wire        refresh_late_o,
    output wire [10:0] max_refresh_gap_o,

    // Port 0: CPU/DMA/Loader (Bank 0)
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

    // Port 1: GPU VRAM (Banks 1..3)
    input  wire        vram_req_valid,
    input  wire        vram_req_write,
    input  wire        vram_req_is_short,
    input  wire [19:3] vram_req_addr,
    input  wire [63:0] vram_req_wdata,
    input  wire [7:0]  vram_req_be,
    output wire        vram_req_ready,
    output wire        vram_rsp_valid,
    output wire [63:0] vram_rsp_data,
    output wire        vram_wr_done,

    // Physical R6 U44 SDRAM pins
    output wire        sdram_clk_o,
    output wire        sdram_cke_o,
    output wire        sdram_ras_n_o,
    output wire        sdram_cas_n_o,
    output wire        sdram_we_n_o,
    output wire        sdram_cs_n_o,
    output wire [1:0]  sdram_ba_o,
    output wire [12:0] sdram_a_o,
    output wire        sdram_dqml_o,
    output wire        sdram_dqmh_o,
    inout  wire [15:0] sdram_dq_io,

    // Optional digital DQ tap when PHY_SIM_BYPASS=1 (simulation only)
    input  wire [15:0] sim_dq_in_i,
    output wire [15:0] sim_dq_out_o,
    output wire [15:0] sim_dq_oe_o
);
    wire        clk_sdr;
    wire        rst_sdr;
    wire [15:0] dq_out;
    wire [15:0] dq_oe;
    wire [15:0] dq_in;

    generate
        if (PHY_SIM_BYPASS == 0) begin : gen_r6_phy
            wire clk_raw, forward_raw, forward, fb_raw, feedback, locked;

            MMCME2_BASE #(
                .BANDWIDTH       ("OPTIMIZED"),
                .CLKIN1_PERIOD   (10.0),
                .DIVCLK_DIVIDE   (1),
                .CLKFBOUT_MULT_F (11.0),
                .CLKOUT0_DIVIDE_F(10.0),
                .CLKOUT1_DIVIDE  (10),
                .CLKOUT1_PHASE   (243.0),
                .STARTUP_WAIT    ("FALSE")
            ) u_mmcm (
                .CLKIN1   (clk100_i),
                .CLKFBIN  (feedback),
                .CLKFBOUT (fb_raw),
                .CLKFBOUTB(),
                .CLKOUT0  (clk_raw),
                .CLKOUT0B (),
                .CLKOUT1  (forward_raw),
                .CLKOUT1B (),
                .CLKOUT2  (),
                .CLKOUT2B (),
                .CLKOUT3  (),
                .CLKOUT3B (),
                .CLKOUT4  (),
                .CLKOUT5  (),
                .CLKOUT6  (),
                .LOCKED   (locked),
                .PWRDWN   (1'b0),
                .RST      (1'b0)
            );

            BUFG feedback_buf (.I(fb_raw),      .O(feedback));
            BUFG data_buf     (.I(clk_raw),     .O(clk_sdr));
            BUFG clock_buf    (.I(forward_raw), .O(forward));

            ODDR #(
                .DDR_CLK_EDGE("SAME_EDGE"),
                .INIT        (1'b0),
                .SRTYPE      ("SYNC")
            ) u_ck (
                .C (forward),
                .CE(1'b1),
                .D1(1'b1),
                .D2(1'b0),
                .R (1'b0),
                .S (1'b0),
                .Q (sdram_clk_o)
            );

            (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [3:0] sync_reset;
            (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst_pipe;
            (* DONT_TOUCH = "TRUE" *) reg rst_sdr_r;
            initial begin
                sync_reset = 4'hF;
                rst_pipe   = 2'b11;
                rst_sdr_r  = 1'b1;
            end
            always @(posedge clk_sdr or negedge locked) begin
                if (!locked) sync_reset <= 4'hF;
                else         sync_reset <= {1'b0, sync_reset[3:1]};
            end
            always @(posedge clk_sdr) begin
                rst_pipe  <= {rst_pipe[0], rst_i};
                rst_sdr_r <= sync_reset[0] || rst_pipe[1];
            end
            assign rst_sdr = rst_sdr_r;

            genvar i;
            for (i = 0; i < 16; i = i + 1) begin : lane
                IOBUF u_dq (
                    .T (~dq_oe[i]),
                    .I (dq_out[i]),
                    .O (dq_in[i]),
                    .IO(sdram_dq_io[i])
                );
            end
        end else begin : gen_sim_phy
            assign clk_sdr     = sim_clk_sdr_i;
            assign rst_sdr     = sim_rst_sdr_i;
            assign sdram_clk_o = ~sim_clk_sdr_i;
            assign dq_in       = sim_dq_in_i;
        end
    endgenerate

    assign clk_sdr_o    = clk_sdr;
    assign rst_sdr_o    = rst_sdr;
    assign sim_dq_out_o = dq_out;
    assign sim_dq_oe_o  = dq_oe;

    wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done, ctrl_initialized;
    wire [25:3] ctrl_addr;
    wire [63:0] ctrl_wdata, ctrl_rdata;
    wire [7:0]  ctrl_enables;

    assign ctrl_initialized_o = ctrl_initialized;

    // Port 0 (CPU/DMA/Loader) decoupled 1-entry registered skid stage in clk_sdr
    reg        cpu_out_valid, cpu_out_write, cpu_out_last;
    reg [23:3] cpu_out_addr;
    reg [63:0] cpu_out_wdata;
    reg [7:0]  cpu_out_be;

    reg        cpu_skid_valid, cpu_skid_write, cpu_skid_last;
    reg [23:3] cpu_skid_addr;
    reg [63:0] cpu_skid_wdata;
    reg [7:0]  cpu_skid_be;

    wire       arb_cpu_ready;
    assign     cpu_req_ready = !cpu_skid_valid;
    wire       cpu_fire      = cpu_req_valid && !cpu_skid_valid;

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            cpu_out_valid  <= 1'b0;
            cpu_out_write  <= 1'b0;
            cpu_out_last   <= 1'b0;
            cpu_out_addr   <= 21'd0;
            cpu_out_wdata  <= 64'd0;
            cpu_out_be     <= 8'd0;
            cpu_skid_valid <= 1'b0;
            cpu_skid_write <= 1'b0;
            cpu_skid_last  <= 1'b0;
            cpu_skid_addr  <= 21'd0;
            cpu_skid_wdata <= 64'd0;
            cpu_skid_be    <= 8'd0;
        end else begin
            if (!cpu_out_valid) begin
                if (cpu_fire) begin
                    cpu_out_valid <= 1'b1;
                    cpu_out_write <= cpu_req_write;
                    cpu_out_last  <= cpu_req_last;
                    cpu_out_addr  <= cpu_req_addr;
                    cpu_out_wdata <= cpu_req_wdata;
                    cpu_out_be    <= cpu_req_be;
                end
            end else if (arb_cpu_ready) begin
                if (cpu_skid_valid) begin
                    cpu_out_valid  <= 1'b1;
                    cpu_out_write  <= cpu_skid_write;
                    cpu_out_last   <= cpu_skid_last;
                    cpu_out_addr   <= cpu_skid_addr;
                    cpu_out_wdata  <= cpu_skid_wdata;
                    cpu_out_be     <= cpu_skid_be;
                    cpu_skid_valid <= 1'b0;
                end else if (cpu_fire) begin
                    cpu_out_valid <= 1'b1;
                    cpu_out_write <= cpu_req_write;
                    cpu_out_last  <= cpu_req_last;
                    cpu_out_addr  <= cpu_req_addr;
                    cpu_out_wdata <= cpu_req_wdata;
                    cpu_out_be    <= cpu_req_be;
                end else begin
                    cpu_out_valid <= 1'b0;
                end
            end else if (cpu_fire) begin
                cpu_skid_valid <= 1'b1;
                cpu_skid_write <= cpu_req_write;
                cpu_skid_last  <= cpu_req_last;
                cpu_skid_addr  <= cpu_req_addr;
                cpu_skid_wdata <= cpu_req_wdata;
                cpu_skid_be    <= cpu_req_be;
            end
        end
    end

    b2_arbiter #(
        .BANK_MODE(BANK_MODE),
        .CPU_QUOTA(CPU_QUOTA)
    ) u_arbiter (
        .clk_sdr          (clk_sdr),
        .rst_sdr          (rst_sdr),
        .cpu_req_valid    (cpu_out_valid),
        .cpu_req_write    (cpu_out_write),
        .cpu_req_last     (cpu_out_last),
        .cpu_req_addr     (cpu_out_addr),
        .cpu_req_wdata    (cpu_out_wdata),
        .cpu_req_be       (cpu_out_be),
        .cpu_req_ready    (arb_cpu_ready),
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
        .ctrl_initialized (ctrl_initialized)
    );

    u44_controller #(
        .MHZ(MHZ)
    ) u_controller (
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
        .refresh_late   (refresh_late_o),
        .max_refresh_gap(max_refresh_gap_o),
        .a              (sdram_a_o),
        .ba             (sdram_ba_o),
        .cke            (sdram_cke_o),
        .cs_n           (sdram_cs_n_o),
        .command        ({sdram_ras_n_o, sdram_cas_n_o, sdram_we_n_o}),
        .dqm            ({sdram_dqmh_o, sdram_dqml_o}),
        .dq_out         (dq_out),
        .dq_oe          (dq_oe),
        .dq_in          (dq_in)
    );
endmodule
