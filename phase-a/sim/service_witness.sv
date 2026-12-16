// Reach a worst case from reset using a real initial refresh interval.
// The first READ occupies the target bank with row 0. Request row 1 one
// clock later. Its ACT is followed immediately by the refresh threshold.
module service_witness #(parameter integer MHZ=100, parameter integer WRITE=0);
    localparam integer RP = (18*MHZ + 999)/1000;
    localparam integer LIMIT = 1000*MHZ/128;
    localparam integer START = LIMIT-32 - (6+RP+1) - 1 - RP;
    reg clk=0, rst=1, valid=0, write=0;
    reg [25:3] addr=0;
    wire ready, done, read_done, initialized, refresh, late;
    always #5 clk = ~clk;
    u44_controller #(.MHZ(MHZ)) dut(
        .clk(clk), .rst(rst), .valid(valid), .ready(ready), .addr(addr), .write(write),
        .wdata(64'h0123456789abcdef), .enables(8'hff), .dq_in(16'hcabe), .done(done),
        .read_done(read_done), .initialized(initialized), .refresh(refresh), .refresh_late(late));
    integer waited, cycles, refreshes;
    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        while (!initialized || dut.refresh_age != START) @(negedge clk);
        valid = 1;
        @(posedge clk);
        while (!ready) @(posedge clk);
        if (dut.cmd != 3'b101) $fatal(1, "First command should be a READ");
        @(negedge clk);
        addr = 23'h100;
        write = WRITE != 0;
        waited = 0;
        refreshes = 0;
        @(posedge clk);
        while (!ready) begin
            $display("EDGE %0d %0d",waited,dut.cmd);
            if (refresh) refreshes = refreshes+1;
            waited = waited+1;
            @(posedge clk);
        end
        $display("EDGE %0d %0d",waited,dut.cmd);
        @(negedge clk);
        valid = 0;
        cycles = waited+1;
        @(posedge clk);
        while (!done) begin
            cycles = cycles+1;
            @(posedge clk);
        end
        if (late || refreshes != 1 || read_done != (WRITE == 0))
            $fatal(1, "Bad completion");
        $display("RESULT %0d %0d %0d %0d",MHZ,WRITE,waited,cycles);
        $finish;
    end
    initial begin
        repeat (120*MHZ + LIMIT + 1024) @(posedge clk);
        $fatal(1, "Missing response");
    end
endmodule
