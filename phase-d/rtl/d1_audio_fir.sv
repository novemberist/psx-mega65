// Nominal 44.1 kHz to 48 kHz polyphase FIR resampler (160/147 ratio) in clk_aud (12.288 MHz).
// Every 256 clk_aud cycles, tick advances output phase by 147 mod 160 and pops next input PCM
// from a first-word-fall-through source when phase wraps.
module d1_audio_fir #(
    parameter integer TAPS = 112,
    parameter         COEFF_FILE = "audio_coeff_112.hex"
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        tick,
    input  wire [31:0] pcm_in,      // [31:16] left, [15:0] right (signed 16-bit)
    input  wire        available,
    output wire        pop,
    output reg  [31:0] pcm_out,
    output reg         valid,
    output reg         busy,
    output reg         fault
);
    localparam integer AW = $clog2(TAPS);
    localparam integer CW = $clog2(TAPS * 160);

    (* rom_style = "block" *) reg signed [17:0] coeff [0:TAPS*160-1];
    initial begin
        $readmemh(COEFF_FILE, coeff);
    end

    reg [31:0] history [0:(1<<AW)-1];
    reg [AW-1:0] head;
    reg [AW:0] kept;
    reg [AW:0] index;
    reg [7:0] phase;
    reg [CW-1:0] coefficient_index;
    reg consume;
    reg issue;

    reg signed [39:0] sum_left;
    reg signed [39:0] sum_right;
    reg signed [17:0] factor;
    reg [31:0] pair;
    reg signed [33:0] product;
    reg side0, side1, last0, last1, present0, en0, en1;

    wire [AW-1:0] address   = head - index[AW:1];
    wire [AW-1:0] next_head = head + {{(AW-1){1'b0}}, 1'b1};
    wire signed [15:0] sample  = side0 ? $signed(pair[15:0]) : $signed(pair[31:16]);
    wire signed [39:0] prior   = side1 ? sum_right : sum_left;
    wire signed [39:0] updated = prior + {{6{product[33]}}, product};

    assign pop = !reset && tick && !busy && consume && available;

    function automatic [15:0] quantize(input signed [39:0] x);
        reg signed [39:0] y;
        begin
            y = (x + 40'sd65536) >>> 17;
            if (y > 40'sd32767)       quantize = 16'h7FFF;
            else if (y < -40'sd32768) quantize = 16'h8000;
            else                      quantize = y[15:0];
        end
    endfunction

    always @(posedge clk) begin
        if (pop) begin
            history[next_head] <= pcm_in;
        end
        if (issue) begin
            factor <= coeff[coefficient_index];
            pair   <= history[address];
        end

        present0 <= ({1'b0, index[AW:1]} < kept);
        side0    <= index[0];
        side1    <= side0;
        last0    <= (index == ((AW+1)'(TAPS * 2 - 1)));
        last1    <= last0;
        product  <= present0 ? (sample * factor) : 34'sd0;
        en0      <= issue;
        en1      <= en0;
        valid    <= 1'b0;
        fault    <= 1'b0;

        if (reset) begin
            phase             <= 8'd0;
            head              <= {AW{1'b1}};
            kept              <= {(AW+1){1'b0}};
            index             <= {(AW+1){1'b0}};
            coefficient_index <= {CW{1'b0}};
            consume           <= 1'b1;
            issue             <= 1'b0;
            busy              <= 1'b0;
            factor            <= 18'sd0;
            pair              <= 32'd0;
            product           <= 34'sd0;
            sum_left          <= 40'sd0;
            sum_right         <= 40'sd0;
            side0             <= 1'b0;
            side1             <= 1'b0;
            last0             <= 1'b0;
            last1             <= 1'b0;
            present0          <= 1'b0;
            en0               <= 1'b0;
            en1               <= 1'b0;
            pcm_out           <= 32'd0;
        end else begin
            if (tick) begin
                if (busy || (consume && !available)) begin
                    fault <= 1'b1;
                end else begin
                    if (consume) begin
                        head <= next_head;
                        if (kept < (AW+1)'(TAPS)) begin
                            kept <= kept + {{AW{1'b0}}, 1'b1};
                        end
                    end
                    if (TAPS == 64) begin
                        coefficient_index <= CW'({phase, 6'd0});
                    end else begin
                        coefficient_index <= {phase, 7'd0} - {3'd0, phase, 4'd0};
                    end
                    consume   <= (phase >= 8'd13);
                    phase     <= (phase >= 8'd13) ? (phase - 8'd13) : (phase + 8'd147);
                    index     <= {(AW+1){1'b0}};
                    issue     <= 1'b1;
                    busy      <= 1'b1;
                    sum_left  <= 40'sd0;
                    sum_right <= 40'sd0;
                end
            end

            if (issue) begin
                index <= index + {{AW{1'b0}}, 1'b1};
                if (index[0]) begin
                    coefficient_index <= coefficient_index + {{(CW-1){1'b0}}, 1'b1};
                end
                if (index == ((AW+1)'(TAPS * 2 - 1))) begin
                    issue <= 1'b0;
                end
            end

            if (en1) begin
                if (side1) sum_right <= updated;
                else       sum_left  <= updated;

                if (last1) begin
                    pcm_out <= {quantize(sum_left), quantize(updated)};
                    valid   <= 1'b1;
                    busy    <= 1'b0;
                end
            end
        end
    end
endmodule
