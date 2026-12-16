`timescale 1ns/1fs
module meter_tb #(parameter integer MHZ=100);
    reg clk=0, refclk=0, running=1, pause=0, clear=1;
    wire [31:0] measurement;
    u44_meter #(.MHZ(MHZ)) dut (.clk(clk), .reference_i(refclk), .clear(clear),
                                .run(running), .measurement(measurement));
    always #(500.0/MHZ) clk = !clk;
    always #10 if (!pause) refclk = !refclk;
    initial begin
        #200 clear=0;
        #20500000;
        if ($isunknown(measurement) || measurement < MHZ*10000-1 || measurement > MHZ*10000+1)
            $fatal(1, "wrong ratio %d", measurement);
        $display("frequency %0d, good interval %0d", MHZ, measurement);
        pause=1;
        #200 pause=0;
        #10000000;
        if (!measurement[31]) $fatal(1, "missing reference glitch flag");
        $display("frequency %0d, bad interval %0d detected", MHZ, measurement[30:0]);
        $finish;
    end
endmodule
