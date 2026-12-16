// Accelerated boundary checks only. The testbench seeds internal registers
// immediately before counter transitions; no SDRAM transactions are modeled.
`timescale 1ns/1ps
module long_tb #(parameter integer MHZ=100);
    reg clk=0, rst=1, go=0;
    reg [8:0] select_word=0;
    wire [63:0] result;
    localparam [63:0] TICKS = 64'd1800000000 * MHZ;
    localparam [63:0] CPU_REQUESTS = 64'd9000000000;
    localparam [63:0] CPU_BYTES = 64'd57600000000;
    localparam [63:0] BUS_BYTES = 64'd206899200000;
    u44_probe #(.MHZ(MHZ)) dut (
        .clk(clk), .rst(rst), .go(go), .mode(3'd3), .select_word(select_word),
        .result(result), .dq_in(16'b0)
    );
    always #5 clk = !clk;

    task automatic read_counter(input [8:0] index, input [63:0] expected);
        begin
            select_word=index;
            repeat (3) @(negedge clk);
            if (result !== expected)
                $fatal(1, "register %d, expected %d, received %d", index, expected, result);
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst=0;
        go=1;
        @(negedge clk);
        go=0;
        if (dut.ms_left !== 1800000 || dut.selected !== 3 || dut.with_load !== 1)
            $fatal(1, "D did not select the 30-minute interval");
        // Skip BIST and advance the controller through a millisecond boundary.
        // No physical command can issue while the controller is in POWER.
        @(negedge clk);
        dut.state=dut.LOAD;
        dut.ms_tick=MHZ*1000-1;
        dut.sources.debt[0]=34'h1ffffffff;
        dut.metrics.offered[0]=64'h1ffffffff;
        dut.metrics.active_ticks=64'hffffffff;
        @(negedge clk);
        if (dut.ms_left !== 1799999 || dut.ms_tick !== 0 ||
            dut.metrics.offered[0] !== 64'h200000000 || dut.sources.debt[0] !== 34'h200000000 ||
            dut.metrics.active_ticks !== 64'h100000000 || dut.debt_error !== 0)
            $fatal(1, "64-bit counters or the 34-bit debt accumulator wrapped");
        // Seed the last tick of D and retire one final masked CPU write.
        dut.ms_left=1;
        dut.ms_tick=MHZ*1000-1;
        dut.sources.valid=0;
        for (integer j=0; j<4; j=j+1) begin
            dut.sources.phase[j]=0;
            dut.sources.debt[j]=0;
            dut.metrics.depth[j]=0;
        end
        dut.used=1;
        dut.head=0;
        dut.tag[0]=5'b00_1_1_1;
        dut.controller.writes=4'b1000;
        dut.metrics.depth[0]=1;
        dut.metrics.offered[0]=CPU_REQUESTS;
        dut.metrics.finished[0]=CPU_REQUESTS-1;
        dut.metrics.in_count[0]=CPU_REQUESTS-1;
        dut.metrics.useful[0]=CPU_BYTES-4;
        dut.metrics.physical_bytes=BUS_BYTES-8;
        dut.metrics.active_ticks=TICKS-1;
        @(negedge clk);
        if (dut.ms_left !== 0 || dut.window !== 0 || dut.drained !== 1 || dut.fifo_error !== 0)
            $fatal(1, "window or drain did not close on the last clock");
        @(negedge clk);
        if (dut.state !== dut.AUDIT)
            $fatal(1, "did not enter the post-run audit");
        read_counter(18, TICKS);
        read_counter(19, 0);
        read_counter(24, BUS_BYTES);
        read_counter(32, CPU_REQUESTS);
        read_counter(33, CPU_REQUESTS);
        read_counter(34, CPU_BYTES);
        read_counter(36, 0);
        read_counter(37, CPU_REQUESTS);
        $display("boundary %0d MHz, %0d ticks, %0d CPU requests, %0d CPU bytes, %0d bus bytes",
                 MHZ, TICKS, CPU_REQUESTS, CPU_BYTES, BUS_BYTES);
        $finish;
    end
endmodule
