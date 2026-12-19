// Synthesizable Phase A CPU traffic generator and Bank 0 readback checker.
// Models 32 MB/s (5000 req/ms) or 48 MB/s (7500 req/ms) in groups of 5 requests:
// 1x 16-byte read (2 BL4), 2x 4-byte reads, 2x 4-byte writes; changing row every 8 groups.
module b2_cpu_load #(
    parameter integer MHZ = 100
) (
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    input  wire        preload_start,
    output reg         preload_done,
    input  wire        enable,
    input  wire [1:0]  rate_mode, // 0=off, 1=32 MB/s, 2=48 MB/s

    // To b2_arbiter
    output reg         req_valid,
    output reg         req_write,
    output reg         req_last,
    output reg  [23:3] req_addr,
    output wire [63:0] req_wdata,
    output reg  [7:0]  req_be,
    input  wire        req_ready,
    input  wire        rsp_valid,
    input  wire [63:0] rsp_data,
    input  wire        wr_done,

    // Diagnostics
    output reg         overflow,
    output reg         data_error,
    output reg  [23:3] first_err_addr,
    output reg  [63:0] first_err_exp,
    output reg  [63:0] first_err_got,
    output reg  [39:0] bytes_done,
    output reg  [15:0] debt
);
    localparam [17:0] PERIOD = 18'(MHZ * 1000);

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

    // Preload FSM: writes all 1024 * 16 = 16,384 read-region words in Bank 0.
    localparam [1:0] P_IDLE = 2'd0, P_RUN = 2'd1, P_DRAIN = 2'd2, P_DONE = 2'd3;
    reg [1:0]  p_state;
    reg [13:0] p_idx;
    reg [4:0]  wr_in_flight;

    wire [17:0] rate = (rate_mode == 2'd2) ? 18'd7500 :
                       (rate_mode == 2'd1) ? 18'd5000 : 18'd0;

    reg  [17:0] phase;
    reg  [12:0] cpu_number;
    reg  [2:0]  cpu_op;
    reg         cpu_tail;
    reg         cur_is_half; // 4-byte transfer

    // Expected-read address ring (max 3 reads in flight inside u44_controller)
    reg  [23:3] exp_ring [0:7];
    reg  [2:0]  exp_wptr, exp_rptr;

    wire [22:0] pat_index = {2'b00, req_addr};
    wire [63:0] pat_word = cpu_pattern(pat_index);
    assign req_wdata = (p_state == P_RUN) ? pat_word : (req_write ? ~pat_word : pat_word);

    wire accept = req_valid && req_ready;
    wire wr_fire = accept && req_write;
    wire rd_fire = accept && !req_write;

    wire [18:0] phase_sum = {1'b0, phase} + {1'b0, rate};
    wire        offer = (p_state == P_DONE || !preload_start) && enable && (rate != 18'd0) && (phase_sum >= {1'b0, PERIOD});
    wire        taken = (p_state != P_RUN && p_state != P_DRAIN) && accept && req_last;

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            p_state        <= P_IDLE;
            p_idx          <= 14'd0;
            preload_done   <= 1'b0;
            wr_in_flight   <= 5'd0;
            req_valid      <= 1'b0;
            req_write      <= 1'b0;
            req_last       <= 1'b0;
            req_addr       <= 21'd0;
            req_be         <= 8'hff;
            phase          <= 18'd0;
            debt           <= 16'd0;
            cpu_number     <= 13'd0;
            cpu_op         <= 3'd0;
            cpu_tail       <= 1'b0;
            cur_is_half    <= 1'b0;
            exp_wptr       <= 3'd0;
            exp_rptr       <= 3'd0;
            overflow       <= 1'b0;
            data_error     <= 1'b0;
            first_err_addr <= 21'd0;
            first_err_exp  <= 64'd0;
            first_err_got  <= 64'd0;
            bytes_done     <= 40'd0;
        end else begin
            case ({wr_fire, wr_done})
                2'b10: wr_in_flight <= wr_in_flight + 5'd1;
                2'b01: wr_in_flight <= wr_in_flight - 5'd1;
                default: ;
            endcase

            // Check Bank 0 read completions
            if (rd_fire) begin
                exp_ring[exp_wptr] <= req_addr;
                exp_wptr           <= exp_wptr + 3'd1;
            end
            if (rsp_valid) begin : check_read
                reg [23:3] e_addr;
                reg [63:0] e_data;
                e_addr = exp_ring[exp_rptr];
                e_data = cpu_pattern({2'b00, e_addr});
                exp_rptr <= exp_rptr + 3'd1;
                if (rsp_data !== e_data && !data_error) begin
                    data_error     <= 1'b1;
                    first_err_addr <= e_addr;
                    first_err_exp  <= e_data;
                    first_err_got  <= rsp_data;
                end
            end

            // Preload state machine
            if (p_state == P_IDLE) begin
                if (preload_start) begin
                    p_state      <= P_RUN;
                    p_idx        <= 14'd0;
                    preload_done <= 1'b0;
                end
            end else if (p_state == P_RUN) begin
                if (!req_valid) begin
                    req_valid <= 1'b1;
                    req_write <= 1'b1;
                    req_last  <= 1'b1;
                    req_be    <= 8'hff;
                    // p_idx[13:4] = row[9:0], p_idx[3:0] = {cpu_number[2:0], cpu_tail}
                    req_addr  <= {3'b000, p_idx[13:4], 1'b0, 3'b000, p_idx[3:0]};
                end else if (req_ready) begin
                    req_valid <= 1'b0;
                    if (p_idx == 14'h3fff) begin
                        p_state <= P_DRAIN;
                    end else begin
                        p_idx <= p_idx + 14'd1;
                    end
                end
            end else if (p_state == P_DRAIN) begin
                if (wr_in_flight == 5'd0 && !wr_fire) begin
                    p_state      <= P_DONE;
                    preload_done <= 1'b1;
                end
            end

            // Normal CPU load arrival & issuance
            if (p_state != P_RUN && p_state != P_DRAIN) begin
                if (!enable) begin
                    debt       <= 16'd0;
                    phase      <= PERIOD - rate;
                    req_valid  <= 1'b0;
                    cpu_number <= 13'd0;
                    cpu_op     <= 3'd0;
                    cpu_tail   <= 1'b0;
                end else begin
                    phase <= offer ? (phase_sum[17:0] - PERIOD) : phase_sum[17:0];
                    if (offer && !taken) begin
                        if (&debt) overflow <= 1'b1;
                        else debt <= debt + 16'd1;
                    end else if (!offer && taken) begin
                        debt <= debt - 16'd1;
                    end

                    if (accept) begin
                        req_valid  <= 1'b0;
                        bytes_done <= bytes_done + (cur_is_half ? 40'd4 : 40'd8);
                        cpu_tail   <= !req_last;
                        if (req_last) begin
                            cpu_number <= cpu_number + 13'd1;
                            cpu_op     <= (cpu_op == 3'd4) ? 3'd0 : (cpu_op + 3'd1);
                        end
                    end else if (!req_valid && (debt != 16'd0)) begin
                        req_valid   <= 1'b1;
                        req_addr    <= {3'b000, cpu_number[12:3], (cpu_op >= 3'd3), 3'b000, cpu_number[2:0], cpu_tail};
                        req_write   <= (cpu_op >= 3'd3);
                        req_last    <= (cpu_op != 3'd0) || cpu_tail;
                        cur_is_half <= (cpu_op != 3'd0);
                        req_be      <= (cpu_op >= 3'd3) ? (cpu_number[0] ? 8'hf0 : 8'h0f) : 8'hff;
                    end
                end
            end
        end
    end
endmodule
