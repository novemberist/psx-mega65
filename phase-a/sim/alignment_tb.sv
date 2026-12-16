`timescale 1ps/1ps
// Fixed pin-level timeline for the very first 100 MHz R6 transaction.
// The table follows the ISSI Rev. B1 p.26 waveform, independent of the
// controller shift register and the C++ scheduler. No RAM array is used.
module alignment_tb;
    reg clk = 0, rst = 1, valid = 0, write = 1;
    wire ready, done, read_done, initialized, refresh, activate, precharge, refresh_late;
    wire [10:0] max_refresh_gap;
    wire [63:0] rdata;
    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire cke, cs_n;
    wire [2:0] command;
    wire [15:0] dq_out, dq_oe;
    reg [15:0] dq = 16'hzzzz;
    // Example propagation times in ps. Logic to DRAM CK includes clock out.
    // The test sweeps the total delay separately in phase_tb.
    reg ck = 0;
    always @(clk) ck <= #9031 clk;
    wire [15:0] #2000 wdata_pad = dq_out;
    wire [15:0] #1000 dq_in = dq;
    wire [15:0] #2000 output_enable = dq_oe;
    wire [2:0] #2000 cmd_pad = command;
    wire [12:0] #2000 addr_pad = a;
    wire [1:0] #2000 mask_pad = dqm;
    wire #2000 selected = cke && !cs_n;
    integer late, retain, wrote = 0, issued = 0, latency = 0, read_at = 0;
    always #5000 clk = !clk;
    u44_controller #(.MHZ(100)) dut (
        .addr(23'h03ffff), .wdata(64'h0123_4567_89ab_cdef), .enables(8'hff), .*
    );

    initial begin
        if (!$value$plusargs("late=%d", late) || !$value$plusargs("retain=%d", retain))
            $fatal(1, "Missing delay/error switch");
        repeat (8) @(negedge clk);
        rst = 0;
        valid = 1;
        @(posedge clk);
        while (!ready) @(posedge clk);
        @(negedge clk);
        write = 0;
        @(posedge clk);
        while (!ready) @(posedge clk);
        read_at = $time;
        @(negedge clk);
        valid = 0;
    end

    // Verify the four consecutive WRITE beats and the mode at the pins.
    always @(posedge ck) if (selected) begin
        if (cmd_pad == 3'b000 && addr_pad !== 13'h032) $fatal(1, "MRS");
        if (cmd_pad == 3'b100 || (wrote > 0 && wrote < 4)) begin
            if (mask_pad !== 0 || output_enable !== 16'hffff) $fatal(1, "Masked or undriven");
            case (wrote)
                0: if (wdata_pad !== 16'hcdef) $fatal(1, "D0");
                1: if (wdata_pad !== 16'h89ab) $fatal(1, "D1");
                2: if (wdata_pad !== 16'h4567) $fatal(1, "D2");
                3: if (wdata_pad !== 16'h0123) $fatal(1, "D3");
                default: $fatal(1, "Extra write");
            endcase
            wrote = wrote + 1;
        end
        if (cmd_pad == 3'b101) begin
            if (wrote != 4 || issued || addr_pad !== 13'h3fc) $fatal(1, "READ");
            issued = 1;
            // Relative to pin READ, CK2 + tAC(max) = 25.4 ns.
            // Invalidate each beat at the earliest legal end of its hold.
            dq <= #20000 16'hxxxx;
            dq <= #25400 16'hcdef;
            dq <= #32500 16'hxxxx;
            dq <= #35400 16'h89ab;
            dq <= #42500 16'hxxxx;
            dq <= #45400 16'h4567;
            dq <= #52500 16'hxxxx;
            dq <= #55400 16'h0123;
            // Retention is only a counterexample for an undriven bus.
            if (!retain) dq <= #62500 16'hzzzz;
        end
    end

    always @(posedge clk) if (!rst && read_done) begin
        latency = ($time - read_at)/10000;
        if (!issued || latency != 9) $fatal(1, "Unexpected read completion");
        if (!late && rdata !== 64'h0123_4567_89ab_cdef) $fatal(1, "Late or early sample");
        if (late && rdata !== (retain ? 64'h0123_0123_4567_89ab : 64'hzzzz_0123_4567_89ab))
            $fatal(1, "Old capture mismatch did not reproduce");
        $display("ALIGN,%0d,%0d,%0d,%016h", late, retain, latency, rdata);
        $finish;
    end
    initial begin
        #200000000;
        $fatal(1, "Missing reply");
    end
endmodule
