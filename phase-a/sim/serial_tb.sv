// Same diagnostic link as the board, with an accelerated address sweep.
module serial_tb #(
    parameter integer MHZ = 100
) (
    input wire clk, rst, rx,
    output wire tx,
    output wire [12:0] a,
    output wire [1:0] ba,
    output wire cke, cs_n,
    output wire [2:0] command,
    output wire [1:0] dqm,
    output wire [15:0] dq_out, dq_oe,
    input wire [15:0] dq_in
);
    wire go, busy, finished;
    wire [2:0] mode;
    wire [8:0] select_word;
    wire [63:0] result;
    u44_serial #(.MHZ(MHZ)) serial_link (.*);
    u44_probe #(.MHZ(MHZ), .FAST(1)) dut (.*);
endmodule
