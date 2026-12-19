module cpu_bridge_tb #(
    parameter integer MHZ = 110,
    parameter integer BANK_MODE = 3
) (
    input  wire        clk1x,
    input  wire        clk3x,
    input  wire        clk2x,
    input  wire        rst_psx,
    input  wire        clk_sdr,
    input  wire        rst_sdr,

    // PSX CPU/Cache/DMA side
    input  wire        ram_ena,
    input  wire        ram_rnw,
    input  wire        ram_dma,
    input  wire        ram_cache,
    input  wire [1:0]  ram_cntDMA,
    input  wire [24:0] ram_Adr,
    input  wire [3:0]  ram_be,
    input  wire [31:0] ram_dataWrite,
    output wire        ram_done,
    output wire [31:0] ram_dataRead32,
    output wire [3:0]  cache_wr,
    output wire [31:0] cache_data,
    output wire [7:0]  cache_addr,
    input  wire [22:0] ram_dmafifo_adr,
    input  wire [31:0] ram_dmafifo_data,
    input  wire        ram_dmafifo_empty,
    output wire        ram_dmafifo_read,
    output wire        dma_wr,
    output wire        dma_reqprocessed,
    output wire [31:0] dma_data,

    // Loader interface (clk_sdr)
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
    output wire        bridge_idle,

    // Concurrent GPU VRAM Bank 1/2/3 traffic side (clk2x)
    input  wire        vram_rd,
    input  wire        vram_we,
    input  wire [27:0] vram_addr,
    input  wire [7:0]  vram_burstcnt,
    input  wire [7:0]  vram_be,
    input  wire [63:0] vram_din,
    output wire        vram_busy,
    output wire [63:0] vram_dout,
    output wire        vram_dout_ready,
    output wire        vram_drained,

    // SDRAM pins (clk_sdr)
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

    b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(5)) u_arb (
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
