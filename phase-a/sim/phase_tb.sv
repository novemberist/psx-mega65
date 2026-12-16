`timescale 1ps/1ps
// Event-driven CL3 aperture check on one open row. The variable path delay
// lumps clock-out, both board traces, and receiver insertion into one number.
// Unknown states model the legal gap between tOH(min) and tAC(max).
module phase_tb #(
    parameter integer MHZ = 100
);
    localparam integer T = (1000000 + MHZ/2)/MHZ;
    reg clk = 0, rst = 1, valid = 0, write = 0;
    reg [25:3] addr = 0;
    reg [63:0] wdata = 0;
    reg [7:0] enables = 0;
    reg [15:0] dq_in, chip_dq;
    wire ready, done, read_done, initialized, refresh, activate, precharge, refresh_late;
    wire [10:0] max_refresh_gap;
    wire [63:0] rdata;
    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire cke, cs_n;
    wire [2:0] command;
    wire [15:0] dq_out, dq_oe;
    reg sck = 0;
    integer path_ps, phase_ps, expected_bad;
    u44_controller #(.MHZ(MHZ)) dut (.*);
    always begin
        #(T/2) clk = 1'b1;
        #(T-T/2) clk = 1'b0;
    end
    always @(clk) sck <= #(phase_ps) clk;
    always @(chip_dq) dq_in <= #(path_ps) chip_dq;

    integer beats = 0;
    integer pointer = 0;
    integer i, j;
    reg [15:0] memory [0:15];
    always @(posedge sck) if (cke && !cs_n) begin
        if (command == 3'b100) begin
            beats = 4;
            pointer = a;
        end
        if (beats > 0) begin
            if (dq_oe !== 16'hffff) $fatal(1, "WRITE missing output enables");
            if (!dqm[0]) memory[pointer][7:0] = dq_out[7:0];
            if (!dqm[1]) memory[pointer][15:8] = dq_out[15:8];
            pointer = pointer + 1;
            beats = beats - 1;
        end
        if (command == 3'b101) begin
            for (j=0; j<4; j=j+1) begin
                // ISSI Rev. B1 p. 26, CL3: D0 starts after CK2, valid by CK3.
                chip_dq <= #((2+j)*T+2500) 16'hxxxx;
                chip_dq <= #((2+j)*T+5400) memory[a+j];
            end
            chip_dq <= #(6*T+2500) 16'hzzzz;
        end
    end

    reg [63:0] expected [0:3];
    integer seen = 0, bad = 0;
    always @(posedge clk) if (!rst && read_done) begin
        if (rdata !== expected[seen]) bad = bad + 1;
        seen = seen + 1;
    end

    task transfer(input integer index, input wr, input [63:0] data);
        begin
            @(negedge clk);
            valid = 1;
            write = wr;
            addr = index;
            wdata = data;
            enables = 8'hff;
            @(posedge clk);
            while (!ready) @(posedge clk);
            @(negedge clk);
            valid = 0;
        end
    endtask
    initial begin
        if (!$value$plusargs("path=%d", path_ps) || !$value$plusargs("phase=%d", phase_ps) ||
            !$value$plusargs("bad=%d", expected_bad)) $fatal(1, "missing parameters");
        repeat (8) @(negedge clk);
        rst = 0;
        for (i=0; i<4; i=i+1) begin
            expected[i] = 64'hcafe_56ab_00ff_a55a ^ (64'h1122_3344_5566_7788 * i);
            transfer(i, 1, expected[i]);
        end
        for (i=0; i<4; i=i+1) transfer(i, 0, 0);
        repeat (15) @(negedge clk);
        if (seen != 4 || (bad != 0) != (expected_bad != 0)) $fatal(1, "unexpected aperture result");
        $display("EDGE,%0d,%0d,%0d,%0d,%0d", MHZ, phase_ps, path_ps, seen, bad);
        $finish;
    end
    initial begin
        #200000000;
        $fatal(1, "timeout");
    end
endmodule
