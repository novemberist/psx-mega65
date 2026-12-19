// Pin-level storing IS42S16320F-6BL SDR SDRAM behavioral model for XSim.
// Covers the active B2 regions:
//   Bank 0: [0..2 MiB)   (CPU load)
//   Bank 1: [16..17 MiB) (VRAM)
//   Bank 2: [33..34 MiB) (VRAM spare stripe/half; row[9:0] in 512..1023)
//   Bank 3: [48..49 MiB) (VRAM upper half in three-bank mode)
// Checks ISSI Rev. B1 timing constraints (tRP, tRCD, tRAS, tRC, tRRD, tDPL, tMRD, Refresh).
`timescale 1ns/1ps
module sdram_model #(
    parameter integer MHZ = 100,
    parameter integer FAST_PRELOAD = 0,
    parameter integer GSR_SKIP_CYC = 0
) (
    input  wire        clk,
    input  wire [12:0] a,
    input  wire [1:0]  ba,
    input  wire        cke,
    input  wire        cs_n,
    input  wire [2:0]  command,
    input  wire [1:0]  dqm,
    input  wire [15:0] dq_out,
    input  wire [15:0] dq_oe,
    output reg  [15:0] dq_in
);
    localparam longint NEVER = -64'sd1000000000;
    localparam [2:0] MRS = 3'b000, REF = 3'b001, PRE = 3'b010, ACT = 3'b011,
                     WRIT = 3'b100, RD = 3'b101, NOP = 3'b111;

    // Sparse memory arrays for active B2 regions
    reg [15:0] mem0 [0:(1<<20)-1]; // 2 MiB
    reg [15:0] mem1 [0:(1<<19)-1]; // 1 MiB
    reg [15:0] mem2 [0:(1<<19)-1]; // 1 MiB (rows 512..1023)
    reg [15:0] mem3 [0:(1<<19)-1]; // 1 MiB

    function automatic [63:0] cpu_pattern(input [22:0] word_index);
        reg [31:0] x;
        reg [31:0] y;
        begin
            x = {9'b0, word_index} ^ 32'h65a1_5eed;
            x = x ^ (x << 13);
            x = x ^ (x >> 17);
            x = x ^ (x << 5);
            y = x ^ 32'hb4d2_37c1;
            y = y ^ (y << 13);
            y = y ^ (y >> 17);
            y = y ^ (y << 5);
            cpu_pattern = {y, x};
        end
    endfunction

    integer idx;
    initial begin
        dq_in = 16'h93f1;
        for (idx = 0; idx < (1<<20); idx = idx + 1) mem0[idx] = 16'd0;
        for (idx = 0; idx < (1<<19); idx = idx + 1) begin
            mem1[idx] = 16'd0;
            mem2[idx] = 16'd0;
            mem3[idx] = 16'd0;
        end
        if (FAST_PRELOAD != 0) begin : fast_preload_blk
            reg [13:0] p_idx;
            reg [23:3] req_addr;
            reg [63:0] w64;
            reg [19:0] base16;
            for (idx = 0; idx < 16384; idx = idx + 1) begin
                p_idx    = idx[13:0];
                req_addr = {3'b000, p_idx[13:4], 1'b0, 3'b000, p_idx[3:0]};
                w64      = cpu_pattern({2'b00, req_addr});
                base16   = {p_idx[13:4], 4'b0000, p_idx[3:0], 2'b00};
                mem0[base16 + 20'd0] = w64[15:0];
                mem0[base16 + 20'd1] = w64[31:16];
                mem0[base16 + 20'd2] = w64[47:32];
                mem0[base16 + 20'd3] = w64[63:48];
            end
        end
    end

    function automatic [15:0] read_cell(input [1:0] b, input [12:0] r, input [9:0] c);
        begin
            case (b)
                2'd0: begin
                    if (r[12:10] != 3'd0) $fatal(1, "SDRAM Bank 0 out-of-range row %0d", r);
                    read_cell = mem0[{r[9:0], c}];
                end
                2'd1: begin
                    if (r[12:9] != 4'd0) $fatal(1, "SDRAM Bank 1 out-of-range row %0d", r);
                    read_cell = mem1[{r[8:0], c}];
                end
                2'd2: begin
                    if (r[12:9] != 4'd1) $fatal(1, "SDRAM Bank 2 out-of-range row %0d", r);
                    read_cell = mem2[{r[8:0], c}];
                end
                default: begin
                    if (r[12:9] != 4'd0) $fatal(1, "SDRAM Bank 3 out-of-range row %0d", r);
                    read_cell = mem3[{r[8:0], c}];
                end
            endcase
        end
    endfunction

    task automatic write_cell(input [1:0] b, input [12:0] r, input [9:0] c, input [1:0] mask, input [15:0] val);
        reg [15:0] cur;
        begin
            cur = read_cell(b, r, c);
            if (!mask[0]) cur[7:0]  = val[7:0];
            if (!mask[1]) cur[15:8] = val[15:8];
            case (b)
                2'd0: mem0[{r[9:0], c}] = cur;
                2'd1: mem1[{r[8:0], c}] = cur;
                2'd2: mem2[{r[8:0], c}] = cur;
                default: mem3[{r[8:0], c}] = cur;
            endcase
        end
    endtask

    longint t = 0;
    longint cke_start = NEVER;
    longint prior_act = NEVER;
    longint prior_ref = NEVER;
    longint prior_mrs = NEVER;
    longint prior_read = NEVER;
    longint prior_column = NEVER;
    integer init_step = 0;

    integer bank_row [0:3];
    longint bank_act [0:3];
    longint bank_pre [0:3];
    longint bank_last_write [0:3];
    longint bank_read [0:3];
    initial begin
        for (idx = 0; idx < 4; idx = idx + 1) begin
            bank_row[idx]        = -1;
            bank_act[idx]        = NEVER;
            bank_pre[idx]        = NEVER;
            bank_last_write[idx] = NEVER;
            bank_read[idx]       = NEVER;
        end
    end

    longint ret_cycle [0:15];
    reg [15:0] ret_data [0:15];
    reg [1:0]  dqm_hist [0:15];
    initial begin
        for (idx = 0; idx < 16; idx = idx + 1) begin
            ret_cycle[idx] = NEVER;
            ret_data[idx]  = 16'd0;
            dqm_hist[idx]  = 2'b11;
        end
    end

    integer wr_beats = 0;
    reg [1:0]  wr_bank = 0;
    reg [12:0] wr_row = 0;
    reg [9:0]  wr_col = 0;
    reg        last_was_write = 0;

    task automatic check_ns(input longint since, input integer limit_ns, input [255:0] name);
        begin
            if ((t - since) * 64'sd1000 < longint'(limit_ns) * longint'(MHZ)) begin
                $fatal(1, "SDRAM CK %0d timing violation: %0s (delta=%0d)", t, name, t - since);
            end
        end
    endtask

    wire [2:0] op = cs_n ? NOP : command;

    always @(posedge clk) begin : model_tick
        integer k;
        reg [9:0] col;
        dqm_hist[t % 16] = dqm;

        if (t < longint'(GSR_SKIP_CYC) || (t == 0 && cke === 1'bx)) begin
            if (t == 0 && cke === 1'bx && dq_oe !== 16'd0) begin
                $fatal(1, "SDRAM CK 0 dq_oe nonzero before reset: %h", dq_oe);
            end
            dq_in <= {t[7:0], t[7:0]} ^ 16'h93f1;
            t = t + 1;
        end else if (!cke) begin
            if (init_step != 0 || dq_oe != 16'd0 || op != NOP) begin
                $fatal(1, "SDRAM CK %0d unexpected clock disable", t);
            end
            dq_in <= {t[7:0], t[7:0]} ^ 16'h93f1;
            t = t + 1;
        end else begin
            if (cke_start == NEVER) cke_start = t;
            if (init_step >= 4) begin
                if ((t - prior_ref) * 64'sd128 > longint'(MHZ) * 64'sd1000) begin
                    $fatal(1, "SDRAM CK %0d refresh deadline exceeded", t);
                end
                for (k = 0; k < 4; k = k + 1) begin
                    if (bank_row[k] >= 0 && (t - bank_act[k]) * 64'sd1000 > 64'sd100000 * longint'(MHZ)) begin
                        $fatal(1, "SDRAM CK %0d tRAS max exceeded on bank %0d", t, k);
                    end
                end
            end

            if (op != NOP) begin
                check_ns(cke_start, 100000, "power-up <100us");
                check_ns(prior_ref, 60, "tRC after REF");
                check_ns(prior_mrs, 12, "tMRD");
                if (init_step < 4) begin
                    if ((init_step == 0 && op != PRE) ||
                        (init_step == 1 && op != REF) ||
                        (init_step == 2 && op != REF) ||
                        (init_step == 3 && op != MRS)) begin
                        $fatal(1, "SDRAM CK %0d invalid init order step=%0d op=%0d", t, init_step, op);
                    end
                    if (dqm != 2'b11) $fatal(1, "SDRAM CK %0d DQM must mask startup", t);
                end
            end

            case (op)
                NOP: ;
                PRE: begin
                    if (init_step == 0 && !a[10]) $fatal(1, "SDRAM first precharge must be ALL");
                    for (k = 0; k < 4; k = k + 1) begin
                        if (a[10] || k == ba) begin
                            if (bank_row[k] >= 0) begin
                                check_ns(bank_act[k], 42, "tRAS");
                                check_ns(bank_last_write[k], 12, "tDPL");
                                if (t - bank_read[k] < 4) $fatal(1, "SDRAM read burst terminated");
                            end
                            bank_pre[k] = t;
                            bank_row[k] = -1;
                        end
                    end
                    if (init_step == 0) init_step = 1;
                end
                REF: begin
                    for (k = 0; k < 4; k = k + 1) begin
                        if (bank_row[k] >= 0) $fatal(1, "SDRAM refresh with open bank %0d", k);
                        check_ns(bank_pre[k], 18, "tRP before REF");
                    end
                    if (init_step < 4) init_step = init_step + 1;
                    prior_ref = t;
                end
                MRS: begin
                    if (init_step != 3 || a != 13'h032 || ba != 2'd0) begin
                        $fatal(1, "SDRAM unexpected MRS a=%h ba=%0d", a, ba);
                    end
                    prior_mrs = t;
                    init_step = 4;
                end
                ACT: begin
                    if (bank_row[ba] >= 0) $fatal(1, "SDRAM ACT on open bank %0d", ba);
                    check_ns(bank_pre[ba], 18, "tRP before ACT");
                    check_ns(bank_act[ba], 60, "tRC before ACT");
                    check_ns(prior_act, 12, "tRRD");
                    bank_row[ba] = a;
                    prior_act = t;
                    bank_act[ba] = t;
                end
                WRIT, RD: begin
                    if (bank_row[ba] < 0) $fatal(1, "SDRAM column cmd to closed bank %0d", ba);
                    if ((a & ~13'h03fc) != 13'd0) $fatal(1, "SDRAM unaligned BL4 a=%h", a);
                    if (t - prior_column < 4) $fatal(1, "SDRAM overlapping BL4 commands");
                    check_ns(bank_act[ba], 18, "tRCD");
                    col = a[9:0];
                    if (op == WRIT) begin
                        if (t - prior_read < 9) $fatal(1, "SDRAM no high-Z guard for read to write");
                        wr_bank = ba;
                        wr_row  = bank_row[ba][12:0];
                        wr_col  = col;
                        wr_beats = 4;
                    end else begin
                        bank_read[ba] = t;
                        prior_read = t;
                        for (k = 0; k < 4; k = k + 1) begin
                            // Sampled at t; driven via <= at t+2+k so captured by u44_controller at t+3+k
                            ret_cycle[(t + 3 + k) % 16] = t + 3 + k;
                            ret_data[(t + 3 + k) % 16]  = read_cell(ba, bank_row[ba][12:0], col + k[9:0]);
                        end
                    end
                    last_was_write = (op == WRIT);
                    prior_column = t;
                end
                default: $fatal(1, "SDRAM illegal command %b", op);
            endcase

            if (wr_beats > 0) begin
                if (dq_oe !== 16'hffff) $fatal(1, "SDRAM CK %0d DQ not driven during write", t);
                write_cell(wr_bank, wr_row, wr_col, dqm, dq_out);
                wr_col = wr_col + 10'd1;
                wr_beats = wr_beats - 1;
                bank_last_write[wr_bank] = t;
            end else begin
                if (dq_oe !== 16'd0) $fatal(1, "SDRAM CK %0d bus contention dq_oe=%h", t, dq_oe);
            end

            // Drive dq_in for next cycle capture
            if (ret_cycle[(t + 1) % 16] == (t + 1)) begin
                if (dqm_hist[(t - 1) % 16] != 2'b00) begin
                    $fatal(1, "SDRAM CK %0d DQM suppressed read beat", t);
                end
                dq_in <= ret_data[(t + 1) % 16];
            end else begin
                dq_in <= {t[7:0], t[7:0]} ^ 16'h93f1;
            end

            t = t + 1;
        end
    end
endmodule
