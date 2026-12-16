// Verification-only taps. No simulation branches in the hardware datapath.
module probe_tb #(
    parameter integer MHZ = 100,
    parameter integer FAST = 1,
    parameter integer CPU_QUOTA = 5,
    parameter integer SHORT_MS = 10
) (
    input wire clk, rst, go,
    input wire [2:0] mode,
    output wire finished, busy,
    input wire [8:0] select_word,
    output wire [63:0] result,
    output wire [12:0] a,
    output wire [1:0] ba,
    output wire cke, cs_n,
    output wire [2:0] command,
    output wire [1:0] dqm,
    output wire [15:0] dq_out, dq_oe,
    input wire [15:0] dq_in,
    output wire load, window, accepted, retire, write,
    output wire [3:0] arrivals,
    output wire [22:0] word_index,
    output wire [7:0] mask
);
    u44_probe #(.MHZ(MHZ), .FAST(FAST), .CPU_QUOTA(CPU_QUOTA), .SHORT_MS(SHORT_MS)) dut (.*);
    assign load = dut.state == 2 && !dut.drained;
    assign window = dut.window;
    assign accepted = dut.issue;
    assign retire = dut.done;
    assign write = dut.write;
    assign arrivals = dut.offer;
    assign word_index = dut.index;
    assign mask = dut.enables;
endmodule
