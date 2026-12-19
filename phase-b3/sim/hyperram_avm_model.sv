// Behavioral 16-bit Avalon-MM HyperRAM model (4 MWords = 8 MiB @ 100 MHz)
// Models IS66WVH8M8 initial command latency, burst streaming, and periodic refresh stalls.
`timescale 1ns/1ps
module hyperram_avm_model #(
    parameter integer INIT_RD_LATENCY = 18,
    parameter integer INIT_WR_LATENCY = 8,
    parameter integer REFRESH_PERIOD  = 400,
    parameter integer REFRESH_CYC     = 16
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        avm_write,
    input  wire        avm_read,
    input  wire [21:0] avm_address,
    input  wire [15:0] avm_writedata,
    input  wire [1:0]  avm_byteenable,
    input  wire [7:0]  avm_burstcount,
    output reg  [15:0] avm_readdata,
    output reg         avm_readdatavalid,
    output wire        avm_waitrequest,

    output reg  [63:0] stat_wr_words,
    output reg  [63:0] stat_rd_words,
    output reg  [31:0] stat_peak_wait,
    output reg  [7:0]  stat_max_burst
);
    // 4 M x 16-bit = 8 MiB backing store
    reg [15:0] mem [0:4194303];
    integer i;
    initial begin
        for (i = 0; i < 4194304; i = i + 1) begin
            mem[i] = 16'h0000;
        end
    end

    localparam [2:0] S_IDLE = 3'd0, S_WR_LAT = 3'd1, S_WR_BURST = 3'd2, S_RD_LAT = 3'd3, S_RD_DATA = 3'd4;
    reg [2:0]  state;
    reg [21:0] cur_addr;
    reg [8:0]  rem_beats;
    reg [7:0]  lat_cnt;

    reg [15:0] ref_timer;
    reg [5:0]  ref_stall;
    reg [31:0] cur_wait;

    wire refreshing = (ref_stall != 6'd0);

    // Waitrequest high whenever busy in latency/read states, refreshing, or waiting for initial write latency
    assign avm_waitrequest = rst || refreshing ||
                             (state == S_WR_LAT) ||
                             (state == S_RD_LAT) ||
                             (state == S_RD_DATA) ||
                             ((state == S_IDLE) && avm_write && (INIT_WR_LATENCY > 0));

    always @(posedge clk) begin
        if (rst) begin
            state             <= S_IDLE;
            cur_addr          <= 22'd0;
            rem_beats         <= 9'd0;
            lat_cnt           <= 8'd0;
            avm_readdata      <= 16'd0;
            avm_readdatavalid <= 1'b0;
            ref_timer         <= 16'd0;
            ref_stall         <= 6'd0;
            cur_wait          <= 32'd0;
            stat_wr_words     <= 64'd0;
            stat_rd_words     <= 64'd0;
            stat_peak_wait    <= 32'd0;
            stat_max_burst    <= 8'd0;
        end else begin
            avm_readdatavalid <= 1'b0;

            // Periodic HyperRAM distributed refresh stall
            if (ref_stall != 6'd0) begin
                ref_stall <= ref_stall - 6'd1;
            end else if (ref_timer >= 16'(REFRESH_PERIOD - 1)) begin
                ref_timer <= 16'd0;
                ref_stall <= 6'(REFRESH_CYC);
            end else begin
                ref_timer <= ref_timer + 16'd1;
            end

            // Track worst stall duration seen by master
            if ((avm_write || avm_read) && avm_waitrequest) begin
                cur_wait <= cur_wait + 32'd1;
                if ((cur_wait + 32'd1) > stat_peak_wait) begin
                    stat_peak_wait <= cur_wait + 32'd1;
                end
            end else begin
                cur_wait <= 32'd0;
            end

            case (state)
                S_IDLE: begin
                    if (!refreshing) begin
                        if (avm_read) begin
                            cur_addr  <= avm_address;
                            rem_beats <= (avm_burstcount == 8'd0) ? 9'd1 : {1'b0, avm_burstcount};
                            if (avm_burstcount > stat_max_burst) stat_max_burst <= avm_burstcount;
                            lat_cnt   <= (INIT_RD_LATENCY > 1) ? 8'(INIT_RD_LATENCY - 1) : 8'd0;
                            state     <= (INIT_RD_LATENCY > 1) ? S_RD_LAT : S_RD_DATA;
                        end else if (avm_write) begin
                            cur_addr  <= avm_address;
                            rem_beats <= (avm_burstcount == 8'd0) ? 9'd1 : {1'b0, avm_burstcount};
                            if (avm_burstcount > stat_max_burst) stat_max_burst <= avm_burstcount;
                            if (INIT_WR_LATENCY > 0) begin
                                lat_cnt <= 8'(INIT_WR_LATENCY - 1);
                                state   <= S_WR_LAT;
                            end else begin
                                if (avm_byteenable[0]) mem[avm_address][7:0]  <= avm_writedata[7:0];
                                if (avm_byteenable[1]) mem[avm_address][15:8] <= avm_writedata[15:8];
                                stat_wr_words <= stat_wr_words + 64'd1;
                                if (avm_burstcount > 8'd1) begin
                                    cur_addr  <= avm_address + 22'd1;
                                    rem_beats <= {1'b0, avm_burstcount} - 9'd1;
                                    state     <= S_WR_BURST;
                                end
                            end
                        end
                    end
                end

                S_WR_LAT: begin
                    if (lat_cnt != 8'd0) begin
                        lat_cnt <= lat_cnt - 8'd1;
                    end else if (!refreshing) begin
                        state <= S_WR_BURST;
                    end
                end

                S_WR_BURST: begin
                    if (!refreshing && avm_write) begin
                        if (avm_byteenable[0]) mem[cur_addr][7:0]  <= avm_writedata[7:0];
                        if (avm_byteenable[1]) mem[cur_addr][15:8] <= avm_writedata[15:8];
                        stat_wr_words <= stat_wr_words + 64'd1;
                        if (rem_beats == 9'd1) begin
                            rem_beats <= 9'd0;
                            state     <= S_IDLE;
                        end else begin
                            cur_addr  <= cur_addr + 22'd1;
                            rem_beats <= rem_beats - 9'd1;
                        end
                    end
                end

                S_RD_LAT: begin
                    if (lat_cnt != 8'd0) begin
                        lat_cnt <= lat_cnt - 8'd1;
                    end else if (!refreshing) begin
                        state <= S_RD_DATA;
                    end
                end

                S_RD_DATA: begin
                    if (!refreshing) begin
                        avm_readdata      <= mem[cur_addr];
                        avm_readdatavalid <= 1'b1;
                        stat_rd_words     <= stat_rd_words + 64'd1;
                        if (rem_beats == 9'd1) begin
                            rem_beats <= 9'd0;
                            state     <= S_IDLE;
                        end else begin
                            cur_addr  <= cur_addr + 22'd1;
                            rem_beats <= rem_beats - 9'd1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
