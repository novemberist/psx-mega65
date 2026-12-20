// Two-client SDRAM arbiter connecting b2_vram_bridge (VRAM) and b2_cpu_load (CPU Bank 0)
// to phase-a/rtl/u44_controller.sv with configurable VRAM bank mapping.
module b2_arbiter #(
    parameter integer BANK_MODE = 0, // 0=single, 1=stripes, 2=halves, 3=three_bank
    parameter integer CPU_QUOTA = 5
) (
    input  wire        clk_sdr,
    input  wire        rst_sdr,

    // VRAM client (from b2_vram_bridge)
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

    // CPU client (Bank 0, e.g. b2_cpu_load)
    input  wire        cpu_req_valid,
    input  wire        cpu_req_write,
    input  wire        cpu_req_last,
    input  wire [23:3] cpu_req_addr, // byte offset within Bank 0 (16 MiB)
    input  wire [63:0] cpu_req_wdata,
    input  wire [7:0]  cpu_req_be,
    output wire        cpu_req_ready,
    output wire        cpu_rsp_valid,
    output wire [63:0] cpu_rsp_data,
    output wire        cpu_wr_done,

    // u44_controller interface
    output wire        ctrl_valid,
    input  wire        ctrl_ready,
    output wire [25:3] ctrl_addr,
    output wire        ctrl_write,
    output wire [63:0] ctrl_wdata,
    output wire [7:0]  ctrl_enables,
    input  wire        ctrl_read_done,
    input  wire [63:0] ctrl_rdata,
    input  wire        ctrl_initialized
);
    // Bijective physical VRAM bank mapping (1 PSX line = 2 KiB = 1 SDRAM row).
    // Bank 1 (16 MiB), Bank 2 spare (33 MiB, avoiding card region at 32 MiB), Bank 3 (48 MiB).
    function automatic [25:3] map_vram(input [19:3] word_addr);
        begin
            case (BANK_MODE)
                1: map_vram = word_addr[11] ? {2'd2, 4'd1, word_addr} : {2'd1, 4'd0, word_addr};
                2: map_vram = word_addr[19] ? {2'd2, 4'd1, word_addr} : {2'd1, 4'd0, word_addr};
                3: map_vram = word_addr[19] ? {2'd3, 4'd0, word_addr}
                                            : (word_addr[11] ? {2'd2, 4'd1, word_addr} : {2'd1, 4'd0, word_addr});
                default: map_vram = {2'd1, 4'd0, word_addr};
            endcase
        end
    endfunction

    reg       locked_valid;
    reg       locked_is_cpu;
    reg [3:0] cpu_credits;
    reg [1:0] cmd_wait;
    reg [3:0] wr_wait;
    reg       last_was_write;
    reg [3:0] short_streak;
    reg [3:0] wr_streak;
    reg [1:0] rd_bypass_cnt;

    reg       sel_valid;
    reg       sel_is_cpu;

    wire vram_rd = vram_req_valid && !vram_req_write;
    wire vram_wr = vram_req_valid &&  vram_req_write;
    wire cpu_rd  = cpu_req_valid  && !cpu_req_write;
    wire cpu_wr  = cpu_req_valid  &&  cpu_req_write;
    wire any_wr  = vram_wr || cpu_wr;

    always @* begin
        sel_valid  = 1'b0;
        sel_is_cpu = 1'b0;
        if (locked_valid) begin
            sel_valid  = 1'b1;
            sel_is_cpu = locked_is_cpu;
        end else if (ctrl_initialized && (cmd_wait == 2'd0)) begin
            if (vram_rd && vram_req_is_short && (short_streak < 4'd4 || !cpu_req_valid)) begin
                sel_valid  = 1'b1;
                sel_is_cpu = 1'b0;
            end else if (wr_wait != 4'd0 && (vram_rd || cpu_rd) && (rd_bypass_cnt == 2'd0 || !any_wr)) begin
                sel_valid = 1'b1;
                if (vram_rd && cpu_rd) sel_is_cpu = (cpu_credits != 4'd0);
                else                   sel_is_cpu = cpu_rd;
            end else if (wr_wait == 4'd0 && last_was_write && wr_streak < 4'd8 && any_wr &&
                       (vram_wr || !vram_rd || (cpu_credits != 4'd0))) begin
                sel_valid = 1'b1;
                if (vram_wr && cpu_wr) sel_is_cpu = (cpu_credits != 4'd0);
                else                   sel_is_cpu = cpu_wr;
            end else if (cpu_req_valid && ((cpu_credits != 4'd0) || !vram_req_valid)) begin
                sel_valid  = 1'b1;
                sel_is_cpu = 1'b1;
            end else if (vram_req_valid) begin
                sel_valid  = 1'b1;
                sel_is_cpu = 1'b0;
            end
        end
    end

    assign ctrl_valid   = sel_valid;
    assign ctrl_addr    = sel_is_cpu ? {2'b00, cpu_req_addr} : map_vram(vram_req_addr);
    assign ctrl_write   = sel_is_cpu ? cpu_req_write : vram_req_write;
    assign ctrl_wdata   = sel_is_cpu ? cpu_req_wdata : vram_req_wdata;
    assign ctrl_enables = sel_is_cpu ? cpu_req_be    : vram_req_be;

    wire ctrl_fire = ctrl_valid && ctrl_ready;
    assign vram_req_ready = ctrl_fire && !sel_is_cpu;
    assign cpu_req_ready  = ctrl_fire &&  sel_is_cpu;

    // Track in-order read owners (u44_controller has at most 3 reads in flight).
    reg [7:0] rd_owner_ring;
    reg [2:0] rd_wptr, rd_rptr;
    wire      rd_push = ctrl_fire && !ctrl_write;

    // Track write completion pipeline (u44_controller completes writes 4 edges after WRIT).
    reg [3:0] vram_wr_pipe;
    reg [3:0] cpu_wr_pipe;

    assign vram_rsp_valid = ctrl_read_done &&  rd_owner_ring[rd_rptr];
    assign cpu_rsp_valid  = ctrl_read_done && !rd_owner_ring[rd_rptr];
    assign vram_rsp_data  = ctrl_rdata;
    assign cpu_rsp_data   = ctrl_rdata;
    assign vram_wr_done   = vram_wr_pipe[3];
    assign cpu_wr_done    = cpu_wr_pipe[3];

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            locked_valid   <= 1'b0;
            locked_is_cpu  <= 1'b0;
            cpu_credits    <= 4'(CPU_QUOTA);
            cmd_wait       <= 2'd0;
            wr_wait        <= 4'd0;
            last_was_write <= 1'b0;
            short_streak   <= 4'd0;
            wr_streak      <= 4'd0;
            rd_bypass_cnt  <= 2'd0;
            rd_owner_ring  <= 8'd0;
            rd_wptr        <= 3'd0;
            rd_rptr        <= 3'd0;
            vram_wr_pipe   <= 4'd0;
            cpu_wr_pipe    <= 4'd0;
        end else begin
            if (ctrl_valid && !ctrl_ready) begin
                locked_valid  <= 1'b1;
                locked_is_cpu <= sel_is_cpu;
            end else begin
                locked_valid  <= 1'b0;
            end

            if (ctrl_fire) begin
                cmd_wait       <= 2'd3;
                last_was_write <= ctrl_write;
                if (!ctrl_write) begin
                    wr_wait <= 4'd8;
                end else if (wr_wait != 4'd0) begin
                    wr_wait <= wr_wait - 4'd1;
                end

                if (!sel_is_cpu && !ctrl_write && vram_req_is_short) begin
                    if (short_streak != 4'd15) short_streak <= short_streak + 4'd1;
                end else if (sel_is_cpu || !cpu_req_valid) begin
                    short_streak <= 4'd0;
                end

                if (ctrl_write) begin
                    if (wr_streak != 4'd15) wr_streak <= wr_streak + 4'd1;
                    rd_bypass_cnt <= 2'd0;
                end else begin
                    wr_streak <= 4'd0;
                    if (any_wr && rd_bypass_cnt != 2'd3) begin
                        rd_bypass_cnt <= rd_bypass_cnt + 2'd1;
                    end
                end
            end else begin
                if (cmd_wait != 2'd0) cmd_wait <= cmd_wait - 2'd1;
                if (wr_wait  != 4'd0) wr_wait  <= wr_wait  - 4'd1;
                if (!cpu_req_valid)   short_streak <= 4'd0;
                if (!any_wr) begin
                    if (!(vram_rd || cpu_rd)) wr_streak <= 4'd0;
                    rd_bypass_cnt <= 2'd0;
                end
            end

            if (ctrl_fire) begin
                if (!sel_is_cpu) begin
                    cpu_credits <= 4'(CPU_QUOTA);
                end else if (cpu_req_last) begin
                    if (!vram_req_valid) begin
                        cpu_credits <= 4'(CPU_QUOTA);
                    end else if (cpu_credits != 4'd0) begin
                        cpu_credits <= cpu_credits - 4'd1;
                    end
                end
            end else if (!vram_req_valid && !locked_valid) begin
                cpu_credits <= 4'(CPU_QUOTA);
            end

            if (rd_push) begin
                rd_owner_ring[rd_wptr] <= !sel_is_cpu;
                rd_wptr                <= rd_wptr + 3'd1;
            end
            if (ctrl_read_done) begin
                rd_rptr <= rd_rptr + 3'd1;
            end

            vram_wr_pipe <= {vram_wr_pipe[2:0], ctrl_fire &&  ctrl_write && !sel_is_cpu};
            cpu_wr_pipe  <= {cpu_wr_pipe[2:0],  ctrl_fire &&  ctrl_write &&  sel_is_cpu};
        end
    end

`ifndef SYNTHESIS
    always @(posedge clk_sdr) begin
        if (!rst_sdr) begin
            if (rd_push && (rd_wptr + 3'd1 == rd_rptr) && !ctrl_read_done) begin
                $error("b2_arbiter: rd_owner_ring overflow");
            end
            if (ctrl_read_done && (rd_wptr == rd_rptr) && !rd_push) begin
                $error("b2_arbiter: unexpected ctrl_read_done");
            end
        end
    end
`endif
endmodule
