// Separate synthesis fixture. Preserve both RAM ports, including write data
// and readback. The selector prevents traffic on unrelated instances.
`timescale 1ns/1ps
module b1_storage (
    input wire ca, cb, ea, eb, wa, wb, sa, sb,
    input wire [3:0] sel,
    input wire [11:0] aa, ab,
    input wire [63:0] da, db,
    output wire [63:0] qa, qb,
    input wire rst, push, pop,
    input wire [2:0] kind,
    input wire [97:0] din,
    output wire [97:0] dout,
    output wire full, empty, nf, ne
);
    wire [63:0] side_a [0:9];
    wire [63:0] side_b [0:9];
    assign qa = side_a[sel];
    assign qb = side_b[sel];
    // Order matches the width tuples enumerated from psx.qip by compare.py.
`define RAM(N,A,W,B,V) \
    wire [(W)-1:0] ra``N; \
    wire [(V)-1:0] rb``N; \
    dpram_dif #(.addr_width_a(A), .data_width_a(W), .addr_width_b(B), .data_width_b(V)) \
        ram``N (.clock_a(ca), .clken_a(ea && (sel==N)), .cs_a(sa), \
             .wren_a(wa), .address_a(aa[(A)-1:0]), .data_a(da[(W)-1:0]), .q_a(ra``N), \
             .clock_b(cb), .clken_b(eb && (sel==N)), .cs_b(sb), \
             .wren_b(wb), .address_b(ab[(B)-1:0]), .data_b(db[(V)-1:0]), .q_b(rb``N)); \
    assign side_a[N] = ra``N; \
    assign side_b[N] = rb``N
    `RAM(0,5,32,7,8);
    `RAM(1,6,32,6,32);
    `RAM(2,6,64,8,16);
    `RAM(3,7,8,4,64);
    `RAM(4,7,64,9,16);
    `RAM(5,8,64,10,16);
    `RAM(6,9,64,11,16);
    `RAM(7,10,32,12,8);
`undef RAM
    dpram #(.addr_width(8), .data_width(64)) cache (
        .clock_a(ca), .clken_a(ea && sel==8), .wren_a(wa), .address_a(aa[7:0]),
        .data_a(da), .q_a(side_a[8]),
        .clock_b(cb), .clken_b(eb && sel==8), .wren_b(wb), .address_b(ab[7:0]),
        .data_b(db), .q_b(side_b[8])
    );
    wire [9:0] tag;
    RamMLAB #(.width(10), .width_byteena(1), .widthad(8)) tags (
        .inclock(ca), .wren(wa && ea && sel==9), .data(da[9:0]),
        .wraddress(aa[7:0]), .rdaddress(ab[7:0]), .q(tag)
    );
    assign side_a[9] = tag;
    assign side_b[9] = 0;

    wire [5:0] f, e, high, low;
    wire [97:0] words [0:5];
    assign dout = words[kind];
    assign full = f[kind];
    assign empty = e[kind];
    assign nf = high[kind];
    assign ne = low[kind];
`define PORTS(N,W) \
        .clk(ca), .reset(rst), .Din(din[(W)-1:0]), .Wr(push && kind==N), .Rd(pop && kind==N), \
        .Dout(q``N), .Full(f[N]), .NearFull(high[N]), .Empty(e[N])
    wire [31:0] q0;
    wire [97:0] q1;
    wire [85:0] q2;
    wire [63:0] q3;
    wire [31:0] q4;
    wire [69:0] q5;
    SyncFifo #(.SIZE(256), .DATAWIDTH(32), .NEARFULLDISTANCE(16)) fifo0 (`PORTS(0,32));
    SyncFifo #(.SIZE(64), .DATAWIDTH(98), .NEARFULLDISTANCE(60)) fifo1 (`PORTS(1,98));
    SyncFifoFallThrough #(.SIZE(256), .DATAWIDTH(86), .NEARFULLDISTANCE(250), .NEAREMPTYDISTANCE(0))
        fifo2 (`PORTS(2,86), .NearEmpty(low[2]));
    SyncFifoFallThrough #(.SIZE(256), .DATAWIDTH(64), .NEARFULLDISTANCE(250), .NEAREMPTYDISTANCE(0))
        fifo3 (`PORTS(3,64), .NearEmpty(low[3]));
    SyncFifoFallThrough #(.SIZE(1024), .DATAWIDTH(32), .NEARFULLDISTANCE(500), .NEAREMPTYDISTANCE(16))
        fifo4 (`PORTS(4,32), .NearEmpty(low[4]));
    SyncFifoFallThroughMLAB #(.SIZE(8), .DATAWIDTH(70), .NEARFULLDISTANCE(4), .NEAREMPTYDISTANCE(2))
        fifo5 (`PORTS(5,70), .NearEmpty(low[5]));
`undef PORTS
    assign low[1:0] = 0;
    assign words[0] = q0;
    assign words[1] = q1;
    assign words[2] = q2;
    assign words[3] = q3;
    assign words[4] = q4;
    assign words[5] = q5;
endmodule
