// Nominal 44.1 kHz to 48 kHz stereo resampler. All ports are in the
// 12.288 MHz domain. An external first-word-fall-through FIFO supplies PCM.
// A tick every 256 cycles requests the next output. No clock drift control.
module audio_fir #(parameter TAPS=112) (
    input clk, reset, tick,
    input [31:0] pcm_in, // signed left in upper half
    input available,
    output pop,
    output reg [31:0] pcm_out,
    output reg valid, busy, fault
);
    // The generator and testbench support 64 and 112 taps.
    localparam AW = $clog2(TAPS);
    localparam CW = $clog2(TAPS*160);
    (* rom_style="block" *) reg signed [17:0] coeff[0:TAPS*160-1];
    initial $readmemh("audio_coeff.hex",coeff);
    reg [31:0] history[0:(1<<AW)-1];
    reg [AW-1:0] head;
    reg [AW:0] kept, index;
    reg [7:0] phase;
    reg [CW-1:0] coefficient_index;
    reg consume, issue;
    reg signed [39:0] sum_left, sum_right;
    reg signed [17:0] factor;
    reg [31:0] pair;
    reg signed [33:0] product;
    reg side0, side1, last0, last1, present0, en0, en1;
    wire [AW-1:0] address = head-index[AW:1];
    wire [AW-1:0] next_head = head+1'b1;
    wire signed [15:0] sample = side0 ? pair[15:0] : pair[31:16];
    wire signed [39:0] prior = side1 ? sum_right : sum_left;
    wire signed [39:0] updated = prior + {{6{product[33]}},product};
    assign pop = !reset && tick && !busy && consume && available;

    function [15:0] quantize(input signed [39:0] x);
        reg signed [39:0] y;
        begin
            y = (x + 40'sd65536) >>> 17;
            if (y > 32767) quantize = 16'h7fff;
            else if (y < -32768) quantize = 16'h8000;
            else quantize = y[15:0];
        end
    endfunction

    always @(posedge clk) begin
        // Single read port per memory. No history read is used on the load cycle.
        if (pop) history[next_head] <= pcm_in;
        if (issue) begin
            factor <= coeff[coefficient_index];
            pair <= history[address];
        end
        present0 <= {1'b0,index[AW:1]} < kept;
        side0 <= index[0];
        side1 <= side0;
        last0 <= index==TAPS*2-1;
        last1 <= last0;
        product <= present0 ? sample*factor : 34'sd0;
        en0 <= issue;
        en1 <= en0;
        valid <= 0;
        fault <= 0;
        if (reset) begin
            phase <= 0;
            head <= {AW{1'b1}};
            kept <= 0;
            consume <= 1;
            issue <= 0;
            busy <= 0;
            en0 <= 0;
            en1 <= 0;
            pcm_out <= 0;
        end else begin
            if (tick) begin
                if (busy || (consume && !available)) fault <= 1;
                else begin
                    if (consume) begin
                        head <= next_head;
                        if (kept<TAPS) kept <= kept+1'b1;
                    end
                    // phase + 147 modulo 160. The carry requests the NEXT sample.
                    if (TAPS==64) coefficient_index <= {phase,6'd0};
                    else coefficient_index <= {phase,7'd0} - {3'd0,phase,4'd0};
                    consume <= phase>=13;
                    if (phase>=13) phase <= phase-8'd13;
                    else phase <= phase+8'd147;
                    index <= 0;
                    issue <= 1;
                    busy <= 1;
                    sum_left <= 0;
                    sum_right <= 0;
                end
            end
            if (issue) begin
                index <= index+1'b1;
                if (index[0]) coefficient_index <= coefficient_index+1'b1;
                if (index==TAPS*2-1) issue <= 0;
            end
            if (en1) begin
                if (side1) sum_right <= updated;
                else sum_left <= updated;
                if (last1) begin
                    pcm_out <= {quantize(sum_left),quantize(updated)};
                    valid <= 1;
                    busy <= 0;
                end
            end
        end
    end
endmodule
