// R6 OOC clock tree. clk100 must be a continuous 100 MHz clock.
// Tie BUFFER_INPUT to zero only if the parent already drives a BUFG.
// The two video standards are build alternatives. No live clock switching.
`timescale 1ns/1ps
module b1_clocks #(
    parameter integer PAL = 0,
    parameter integer BUFFER_INPUT = 1
) (
    input wire clk100, reset_request,
    output wire clk1x, clk2x, clk3x, clkvid,
    output wire reset, clk2x_index
);
    wire refclk;
    if (BUFFER_INPUT) begin : buffered
        BUFG input_clock (.I(clk100), .O(refclk));
    end else begin : parent_clock
        assign refclk = clk100;
    end

    wire bridge_raw, bridge, one_raw, two_raw, three_raw, video_raw;
    wire fb_a, fb_b, fb_v, loop_a, loop_b, loop_v;
    wire lock_a, lock_b, lock_v;
    wire reset_a, reset_b;
    b1_supervisor supervisor (
        .refclk(refclk), .lock_a(lock_a), .lock_b(lock_b), .lock_v(lock_v),
        .reset_a(reset_a), .reset_b(reset_b)
    );

    // 100 MHz * 63 / 5 / 15.625 = 80.64 MHz.
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(5), .CLKFBOUT_MULT_F(63.0),
        .CLKOUT0_DIVIDE_F(15.625), .STARTUP_WAIT("FALSE")
    ) stage_a (
        .CLKIN1(refclk), .CLKFBIN(loop_a), .CLKFBOUT(fb_a), .CLKOUT0(bridge_raw),
        .LOCKED(lock_a), .RST(reset_a), .PWRDWN(1'b0)
    );
    BUFG feedback_a (.I(fb_a), .O(loop_a));
    BUFG intermediate_clock (.I(bridge_raw), .O(bridge));

    // Shared VCO. Do not mask the paths between its three outputs.
    MMCME2_BASE #(
        .CLKIN1_PERIOD(12.400794), .DIVCLK_DIVIDE(5), .CLKFBOUT_MULT_F(63.0),
        .CLKOUT0_DIVIDE_F(30.0), .CLKOUT1_DIVIDE(15), .CLKOUT2_DIVIDE(10),
        .STARTUP_WAIT("FALSE")
    ) stage_b (
        .CLKIN1(bridge), .CLKFBIN(loop_b), .CLKFBOUT(fb_b),
        .CLKOUT0(one_raw), .CLKOUT1(two_raw), .CLKOUT2(three_raw),
        .LOCKED(lock_b), .RST(reset_b), .PWRDWN(1'b0)
    );
    BUFG feedback_b (.I(fb_b), .O(loop_b));
    BUFG core_clock (.I(one_raw), .O(clk1x));
    BUFG gpu_clock (.I(two_raw), .O(clk2x));
    BUFG fast_clock (.I(three_raw), .O(clk3x));

    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(PAL ? 5 : 2),
        .CLKFBOUT_MULT_F(PAL ? 34.25 : 23.625),
        .CLKOUT0_DIVIDE_F(PAL ? 12.875 : 22.0), .STARTUP_WAIT("FALSE")
    ) stage_v (
        .CLKIN1(refclk), .CLKFBIN(loop_v), .CLKFBOUT(fb_v),
        .CLKOUT0(video_raw), .LOCKED(lock_v), .RST(reset_a), .PWRDWN(1'b0)
    );
    BUFG feedback_v (.I(fb_v), .O(loop_v));
    BUFG video_clock (.I(video_raw), .O(clkvid));

    b1_release release_core (
        .clk1x(clk1x), .clk2x(clk2x),
        .inhibit({reset_request,reset_a,reset_b,~lock_a,~lock_b,~lock_v}),
        .reset(reset), .clk2x_index(clk2x_index)
    );
endmodule

// Stretch a brief loss of lock, even between reference edges. The second
// pair samples both transitions of the asynchronous clear into the FSM.
module b1_lock_monitor (
    input wire refclk, locked,
    output wire stable
);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] present = 0;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] synced = 0;
    always @(posedge refclk or negedge locked)
        if (!locked) present <= 0;
        else present <= {present[0],1'b1};
    always @(posedge refclk)
        synced <= {synced[0],present[1]};
    assign stable = synced[1];
endmodule

// All three MMCM RST inputs are register outputs. No combinational
// reduction of independent lock signals drives an asynchronous control.
module b1_supervisor (
    input wire refclk, lock_a, lock_b, lock_v,
    output reg reset_a=1, reset_b=1
);
    wire a_ok, b_ok, v_ok;
    b1_lock_monitor m_a (.refclk(refclk),.locked(lock_a),.stable(a_ok));
    b1_lock_monitor m_b (.refclk(refclk),.locked(lock_b),.stable(b_ok));
    b1_lock_monitor m_v (.refclk(refclk),.locked(lock_v),.stable(v_ok));
    reg [16:0] count = 0;
    reg running = 0;
    wire ready = a_ok & b_ok & v_ok & ~reset_a & ~reset_b;
    always @(posedge refclk) begin
        running <= ready;
        if ((running && !ready) || (!ready && &count)) begin
            running <= 0;
            count <= 0;
            reset_a <= 1;
            reset_b <= 1;
        end else begin
            if (!ready) count <= count + 1'b1;
            if (count == 15) reset_a <= 0;
            reset_b <= reset_a | ~a_ok;
        end
    end
endmodule

// One independent release chain per asynchronous cause. Combine only at
// the D input of the locally clocked GPU reset register. No shared LUT
// drives asynchronous CLR. Indices use the phase convention in psx_top.
module b1_release (
    input wire clk1x, clk2x,
    input wire [5:0] inhibit,
    output reg reset = 1, clk2x_index = 0
);
    wire [5:0] ready;
    for (genvar n=0; n<6; n=n+1) begin : release_pipe
        (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [7:0] chain = 0;
        always @(posedge clk1x or posedge inhibit[n])
            if (inhibit[n]) chain <= 0;
            else chain <= {chain[6:0],1'b1};
        assign ready[n] = chain[7];
    end

    reg toggle = 0, sampled = 0;
    always @(posedge clk1x) begin
        reset <= ~(&ready);
        toggle <= ~toggle;
    end
    always @(posedge clk2x) begin
        sampled <= toggle;
        clk2x_index <= ~(sampled ^ toggle);
    end
endmodule
