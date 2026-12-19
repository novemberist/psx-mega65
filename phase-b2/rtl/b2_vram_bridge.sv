// Bridge between the PSX GPU VRAM port (clk2x) and single-beat BL4 arbiter (clk_sdr).
// Guarantees ordered Write/Read execution (RaW coherency), registered vram_busy,
// exact return of all requested read beats, and safe response-FIFO backpressure.
module b2_vram_bridge #(
    parameter integer CMD_DEPTH_LOG2 = 4,
    parameter integer RSP_DEPTH_LOG2 = 5
) (
    // GPU side (clk2x)
    input  wire        clk2x,
    input  wire        rst2x,
    input  wire        vram_rd,
    input  wire        vram_we,
    input  wire [27:0] vram_addr,
    input  wire [7:0]  vram_burstcnt,
    input  wire [7:0]  vram_be,
    input  wire [63:0] vram_din,
    output wire        vram_busy,
    output reg  [63:0] vram_dout,
    output reg         vram_dout_ready,
    output wire        bridge_drained,

    // Arbiter / SDRAM side (clk_sdr)
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    output wire        req_valid,
    output wire        req_write,
    output wire        req_is_short,
    output wire [19:3] req_addr,
    output wire [63:0] req_wdata,
    output wire [7:0]  req_be,
    input  wire        req_ready,
    input  wire        rsp_valid,
    input  wire [63:0] rsp_data,
    input  wire        wr_done
);
    localparam integer CMD_WIDTH = 1 + 1 + 17 + 8 + 8 + 64; // 99 bits
    localparam integer RSP_DEPTH = 1 << RSP_DEPTH_LOG2;
    localparam [RSP_DEPTH_LOG2:0] RSP_ACCEPT_LIMIT = (RSP_DEPTH_LOG2+1)'(RSP_DEPTH - 3);

    // -------------------------------------------------------------------------
    // Command FIFO: clk2x -> clk_sdr
    // -------------------------------------------------------------------------
    wire                   cmd_push     = (vram_we || vram_rd) && !vram_busy;
    wire                   cmd_is_short = vram_rd && (vram_burstcnt == 8'd1);
    wire [CMD_WIDTH-1:0]   cmd_wdata    = {cmd_is_short, vram_we, vram_addr[19:3], vram_burstcnt, vram_be, vram_din};
    wire                   cmd_w_full;
    wire                   cmd_w_almost_full;
    wire                   cmd_w_empty;
    wire [CMD_DEPTH_LOG2:0] cmd_w_used_unused;

    wire                   cmd_pop;
    wire [CMD_WIDTH-1:0]   cmd_rdata;
    wire                   cmd_r_empty;

    b2_async_fifo #(
        .WIDTH(CMD_WIDTH),
        .DEPTH_LOG2(CMD_DEPTH_LOG2),
        .ALMOST_FULL_MARGIN(2),
        .REG_OUT(1)
    ) u_cmd_fifo (
        .w_clk(clk2x),
        .w_rst(rst2x),
        .w_en(cmd_push),
        .w_data(cmd_wdata),
        .w_full(cmd_w_full),
        .w_almost_full(cmd_w_almost_full),
        .w_empty(cmd_w_empty),
        .w_used(cmd_w_used_unused),
        .r_clk(clk_sdr),
        .r_rst(rst_sdr),
        .r_en(cmd_pop),
        .r_data(cmd_rdata),
        .r_empty(cmd_r_empty)
    );

    // Keep vram_busy directly from the registered almost-full FF.
    assign vram_busy = cmd_w_almost_full;

    // -------------------------------------------------------------------------
    // Read-Response FIFO: clk_sdr -> clk2x
    // -------------------------------------------------------------------------
    wire                   rsp_w_full;
    wire                   rsp_w_almost_full_unused;
    wire                   rsp_w_empty_unused;
    wire [RSP_DEPTH_LOG2:0] rsp_w_used;

    wire                   rsp_r_empty;
    wire [63:0]            rsp_r_data;
    wire                   rsp_pop = !rsp_r_empty;

    b2_async_fifo #(
        .WIDTH(64),
        .DEPTH_LOG2(RSP_DEPTH_LOG2),
        .ALMOST_FULL_MARGIN(2),
        .REG_OUT(0)
    ) u_rsp_fifo (
        .w_clk(clk_sdr),
        .w_rst(rst_sdr),
        .w_en(rsp_valid),
        .w_data(rsp_data),
        .w_full(rsp_w_full),
        .w_almost_full(rsp_w_almost_full_unused),
        .w_empty(rsp_w_empty_unused),
        .w_used(rsp_w_used),
        .r_clk(clk2x),
        .r_rst(rst2x),
        .r_en(rsp_pop),
        .r_data(rsp_r_data),
        .r_empty(rsp_r_empty)
    );

    always @(posedge clk2x) begin
        if (rst2x) begin
            vram_dout       <= 64'd0;
            vram_dout_ready <= 1'b0;
        end else begin
            vram_dout_ready <= rsp_pop;
            if (rsp_pop) begin
                vram_dout <= rsp_r_data;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Burst Expander & In-Flight Tracking (clk_sdr) - FWFT direct-issue
    // -------------------------------------------------------------------------
    reg        cur_active;
    reg [19:3] cur_addr;
    reg [7:0]  cur_remain; // beats remaining after current beat (0 = final beat)

    reg [RSP_DEPTH_LOG2:0] rd_in_flight;
    reg [4:0]  wr_in_flight;

    wire [RSP_DEPTH_LOG2:0] rsp_worst_used = rsp_w_used + rd_in_flight;
    reg                     rsp_can_accept_reg;

    // Registered show-ahead fields from cmd_fifo (REG_OUT=1)
    wire        head_is_short = cmd_rdata[98];
    wire        head_write    = cmd_rdata[97];
    wire [19:3] head_addr     = cmd_rdata[96:80];
    wire [7:0]  head_burst    = cmd_rdata[79:72];
    wire [7:0]  head_be       = cmd_rdata[71:64];
    wire [63:0] head_wdata    = cmd_rdata[63:0];

    assign req_valid    = cur_active ? rsp_can_accept_reg : (!cmd_r_empty && (head_write || rsp_can_accept_reg));
    assign req_write    = cur_active ? 1'b0 : head_write;
    assign req_is_short = cur_active ? 1'b0 : head_is_short;
    assign req_addr     = cur_active ? cur_addr : head_addr;
    assign req_wdata    = cur_active ? 64'd0 : head_wdata;
    assign req_be       = cur_active ? 8'hff : head_be;

    wire req_fire = req_valid && req_ready;
    wire rd_fire  = req_fire && !req_write;
    wire wr_fire  = req_fire && req_write;

    assign cmd_pop = !cur_active && req_fire;

    reg sdr_idle_reg;
    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            cur_active   <= 1'b0;
            cur_addr     <= 17'd0;
            cur_remain   <= 8'd0;
            rd_in_flight       <= {(RSP_DEPTH_LOG2+1){1'b0}};
            wr_in_flight       <= 5'd0;
            sdr_idle_reg       <= 1'b1;
            rsp_can_accept_reg <= 1'b0;
        end else begin
            if (!cur_active && req_fire && !head_write && (head_burst > 8'd1)) begin
                cur_active <= 1'b1;
                cur_addr   <= head_addr + 17'd1;
                cur_remain <= head_burst - 8'd2;
            end else if (cur_active && req_fire) begin
                if (cur_remain == 8'd0) begin
                    cur_active <= 1'b0;
                end else begin
                    cur_addr   <= cur_addr + 17'd1;
                    cur_remain <= cur_remain - 8'd1;
                end
            end

            case ({rd_fire, rsp_valid})
                2'b10: rd_in_flight <= rd_in_flight + {{RSP_DEPTH_LOG2{1'b0}}, 1'b1};
                2'b01: rd_in_flight <= rd_in_flight - {{RSP_DEPTH_LOG2{1'b0}}, 1'b1};
                default: ;
            endcase

            case ({wr_fire, wr_done})
                2'b10: wr_in_flight <= wr_in_flight + 5'd1;
                2'b01: wr_in_flight <= wr_in_flight - 5'd1;
                default: ;
            endcase

            sdr_idle_reg       <= cmd_r_empty && !cur_active && (rd_in_flight == {(RSP_DEPTH_LOG2+1){1'b0}}) && (wr_in_flight == 5'd0);
            rsp_can_accept_reg <= (rsp_worst_used < RSP_ACCEPT_LIMIT);
        end
    end

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_idle_s1, sdr_idle_s2;
    always @(posedge clk2x) begin
        if (rst2x) begin
            sdr_idle_s1 <= 1'b0;
            sdr_idle_s2 <= 1'b0;
        end else begin
            sdr_idle_s1 <= sdr_idle_reg;
            sdr_idle_s2 <= sdr_idle_s1;
        end
    end

    assign bridge_drained = !cmd_push && cmd_w_empty && rsp_r_empty && !vram_dout_ready && sdr_idle_s2;

`ifndef SYNTHESIS
    always @(posedge clk2x) begin
        if (!rst2x && (vram_we || vram_rd) && !vram_busy) begin
            if (vram_we && vram_rd) begin
                $error("b2_vram_bridge: simultaneous vram_we and vram_rd");
            end
            if (vram_addr[27:20] !== 8'h00) begin
                $error("b2_vram_bridge: non-zero upper VRAM address %h", vram_addr);
            end
            if (vram_addr[2:0] !== 3'b000) begin
                $error("b2_vram_bridge: unaligned 64-bit VRAM address %h", vram_addr);
            end
            if (vram_rd && vram_burstcnt == 8'h00) begin
                $error("b2_vram_bridge: zero burstcnt on vram_rd");
            end
            if (cmd_w_full) begin
                $error("b2_vram_bridge: cmd_fifo overflow");
            end
        end
    end

    always @(posedge clk_sdr) begin
        if (!rst_sdr) begin
            if (rsp_valid && rsp_w_full) begin
                $error("b2_vram_bridge: rsp_fifo overflow");
            end
            if (rsp_valid && rd_in_flight == {(RSP_DEPTH_LOG2+1){1'b0}}) begin
                $error("b2_vram_bridge: unexpected rsp_valid");
            end
            if (wr_done && wr_in_flight == 5'd0) begin
                $error("b2_vram_bridge: unexpected wr_done");
            end
        end
    end
`endif
endmodule
