// Dual-clock Gray-coded asynchronous FIFO using distributed RAM.
// Show-ahead (FWFT) read output; optional 1-stage output register (REG_OUT=1)
// isolates read-domain combinational logic from the cross-clock LUTRAM outputs.
module b2_async_fifo #(
    parameter integer WIDTH = 64,
    parameter integer DEPTH_LOG2 = 4,
    parameter integer ALMOST_FULL_MARGIN = 2,
    parameter integer REG_OUT = 0
) (
    input  wire                     w_clk,
    input  wire                     w_rst,
    input  wire                     w_en,
    input  wire [WIDTH-1:0]         w_data,
    output wire                     w_full,
    output reg                      w_almost_full,
    output wire                     w_empty,
    output wire [DEPTH_LOG2:0]      w_used,

    input  wire                     r_clk,
    input  wire                     r_rst,
    input  wire                     r_en,
    output wire [WIDTH-1:0]         r_data,
    output wire                     r_empty
);
    localparam integer DEPTH = 1 << DEPTH_LOG2;
    localparam [DEPTH_LOG2:0] AF_THRESH = (DEPTH_LOG2+1)'(DEPTH - ALMOST_FULL_MARGIN);

    (* ram_style = "distributed" *) reg [WIDTH-1:0] mem [0:DEPTH-1];

    // Prevent synthesis from merging Gray MSB with binary counter MSB.
    reg  [DEPTH_LOG2:0] w_bin;
    (* KEEP = "TRUE", DONT_TOUCH = "TRUE" *) reg [DEPTH_LOG2:0] w_gray;
    reg  [DEPTH_LOG2:0] r_bin;
    (* KEEP = "TRUE", DONT_TOUCH = "TRUE" *) reg [DEPTH_LOG2:0] r_gray;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [DEPTH_LOG2:0] r_gray_w1, r_gray_w2;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [DEPTH_LOG2:0] w_gray_r1, w_gray_r2;

    function automatic [DEPTH_LOG2:0] bin2gray(input [DEPTH_LOG2:0] b);
        bin2gray = b ^ (b >> 1);
    endfunction

    function automatic [DEPTH_LOG2:0] gray2bin(input [DEPTH_LOG2:0] g);
        integer i;
        reg [DEPTH_LOG2:0] b;
        begin
            b[DEPTH_LOG2] = g[DEPTH_LOG2];
            for (i = DEPTH_LOG2 - 1; i >= 0; i = i - 1) begin
                b[i] = b[i + 1] ^ g[i];
            end
            gray2bin = b;
        end
    endfunction

    wire [DEPTH_LOG2:0] r_bin_w     = gray2bin(r_gray_w2);
    wire [DEPTH_LOG2:0] w_bin_next  = w_bin + {{DEPTH_LOG2{1'b0}}, (w_en && !w_full)};
    wire [DEPTH_LOG2:0] w_gray_next = bin2gray(w_bin_next);
    wire [DEPTH_LOG2:0] w_used_next = w_bin_next - r_bin_w;

    assign w_used  = w_bin - r_bin_w;
    assign w_full  = (w_gray == {~r_gray_w2[DEPTH_LOG2:DEPTH_LOG2-1], r_gray_w2[DEPTH_LOG2-2:0]});
    assign w_empty = (w_gray == r_gray_w2);

    always @(posedge w_clk) begin
        if (w_rst) begin
            w_bin         <= {(DEPTH_LOG2+1){1'b0}};
            w_gray        <= {(DEPTH_LOG2+1){1'b0}};
            r_gray_w1     <= {(DEPTH_LOG2+1){1'b0}};
            r_gray_w2     <= {(DEPTH_LOG2+1){1'b0}};
            w_almost_full <= 1'b1;
        end else begin
            r_gray_w1     <= r_gray;
            r_gray_w2     <= r_gray_w1;
            if (w_en && !w_full) begin
                mem[w_bin[DEPTH_LOG2-1:0]] <= w_data;
            end
            w_bin         <= w_bin_next;
            w_gray        <= w_gray_next;
            w_almost_full <= (w_used_next >= AF_THRESH);
        end
    end

    wire fifo_r_empty = (r_gray == w_gray_r2);
    wire r_pop_int;

    generate
        if (REG_OUT != 0) begin : gen_reg_out
            reg             out_valid;
            reg [WIDTH-1:0] out_data;

            assign r_pop_int = !fifo_r_empty && (!out_valid || r_en);
            assign r_empty   = !out_valid;
            assign r_data    = out_data;

            always @(posedge r_clk) begin
                if (r_rst) begin
                    out_valid <= 1'b0;
                    out_data  <= {WIDTH{1'b0}};
                end else if (r_pop_int) begin
                    out_data  <= mem[r_bin[DEPTH_LOG2-1:0]];
                    out_valid <= 1'b1;
                end else if (r_en) begin
                    out_valid <= 1'b0;
                end
            end
        end else begin : gen_comb_out
            assign r_pop_int = r_en && !fifo_r_empty;
            assign r_empty   = fifo_r_empty;
            assign r_data    = mem[r_bin[DEPTH_LOG2-1:0]];
        end
    endgenerate

    wire [DEPTH_LOG2:0] r_bin_next  = r_bin + {{DEPTH_LOG2{1'b0}}, r_pop_int};
    wire [DEPTH_LOG2:0] r_gray_next = bin2gray(r_bin_next);

    always @(posedge r_clk) begin
        if (r_rst) begin
            r_bin     <= {(DEPTH_LOG2+1){1'b0}};
            r_gray    <= {(DEPTH_LOG2+1){1'b0}};
            w_gray_r1 <= {(DEPTH_LOG2+1){1'b0}};
            w_gray_r2 <= {(DEPTH_LOG2+1){1'b0}};
        end else begin
            w_gray_r1 <= w_gray;
            w_gray_r2 <= w_gray_r1;
            r_bin     <= r_bin_next;
            r_gray    <= r_gray_next;
        end
    end
endmodule
