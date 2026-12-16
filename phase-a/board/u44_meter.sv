// The separate M2M PLL provides a 50 MHz reference. Count the logic clock
// over 500,000 reference cycles. CK is forwarded from a second MMCM output
// with the same divider. This measures a frequency ratio, not pin integrity.
module u44_meter #(
    parameter integer MHZ = 100
) (
    input wire reference_i, clk, clear, run,
    output wire [31:0] measurement
);
    localparam [23:0] NOMINAL = 24'(MHZ * 10000);
    reg [18:0] divider;
    reg tick;
    initial begin
        divider = 0;
        tick = 0;
    end
    always @(posedge reference_i) begin
        if (divider == 499999) begin
            divider <= 0;
            tick <= !tick;
        end else divider <= divider + 1'b1;
    end

    (* ASYNC_REG = "TRUE" *) reg [1:0] tick_pipe;
    reg previous;
    reg seen;
    reg bad;
    reg [23:0] age, latest;
    wire edge_seen = previous != tick_pipe[1];
    wire [23:0] span = age + 1'b1;
    always @(posedge clk) begin
        tick_pipe <= {tick_pipe[0], tick};
        previous <= tick_pipe[1];
        if (clear) begin
            age <= 0;
            seen <= 0;
            latest <= 0;
            bad <= 0;
        end else if (run) begin
            if (edge_seen) begin
                if (seen) begin
                    latest <= span;
                    if (span < NOMINAL - 1'b1 || span > NOMINAL + 1'b1) bad <= 1;
                end
                age <= 0;
                seen <= 1;
            end else if (&age) bad <= 1;
            else age <= span;
        end
    end
    assign measurement = {bad, 7'b0, latest};
endmodule
