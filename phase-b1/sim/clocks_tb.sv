// Check the vendor primitives, the index convention and the restart controller.
`timescale 1ps/1ps
module clocks_tb;
`ifdef PAL
    localparam integer standard = 1;
    localparam real vperiod = 10000.0 * 5 * 12.875 / 34.25;
`else
    localparam integer standard = 0;
    localparam real vperiod = 10000.0 * 2 * 22 / 23.625;
`endif
    reg src = 0, request = 0;
    always #5000 src = ~src;
    wire a,b,c,v,r,i;
    b1_clocks #(.PAL(standard)) dut (
        .clk100(src), .reset_request(request),
        .clk1x(a), .clk2x(b), .clk3x(c), .clkvid(v),
        .reset(r), .clk2x_index(i)
    );

    task automatic period_check(input string name, input time elapsed, input real target);
        real observed;
        begin
            observed = $itor(elapsed) / 128.0;
            $display("PERIOD,%s,%0.4f,%0.4f", name, observed, target);
            // UNISIM quantizes periods to simulator ticks.
            if (observed/target < 0.9995 || observed/target > 1.0005)
                $fatal(1,"Unexpected period of %s",name);
        end
    endtask
    time ta,tb,tc,tv;
    integer n, checked = 0;
    always @(posedge a) begin
        #200;
        if (r===0) begin
            if (b !== 1 || c !== 1 || i !== 1) $fatal(1,"Wrong phase/index after joint edge");
            @(posedge b);
            #200;
            if (r===0) begin
                if (a !== 0 || i !== 0) $fatal(1,"Wrong phase/index after intermediate edge");
                checked = checked+1;
            end
        end
    end
    initial begin
        #500000000;
        $fatal(1,"Clock startup or restart timed out");
    end

    initial begin
        wait(r===0);
        if (!dut.lock_a || !dut.lock_b || !dut.lock_v) $fatal(1,"Unlocked reset release");
        $display("START,%0t",$time);
        fork
            begin
                @(posedge a); ta=$time; repeat (128) @(posedge a);
                period_check("clk1x", $time-ta, 1000000.0/33.8688);
            end
            begin
                @(posedge b); tb=$time; repeat (128) @(posedge b);
                period_check("clk2x", $time-tb, 1000000.0/67.7376);
            end
            begin
                @(posedge c); tc=$time; repeat (128) @(posedge c);
                period_check("clk3x", $time-tc, 1000000.0/101.6064);
            end
            begin
                @(posedge v); tv=$time; repeat (128) @(posedge v);
                period_check("clkvid", $time-tv, vperiod);
            end
        join
        if (checked < 127) $fatal(1,"Missing index checks");
        // A 1 ns asynchronous pulse between active edges must be captured.
        @(negedge a); #1930; request=1; #1000; request=0;
        for (n=0; n<9; n=n+1) begin
            @(posedge a); #100;
            if (r !== (n<8)) $fatal(1,"Bad reset interval at cycle %0d",n);
        end
        $display("WARM_RESET,8");
        repeat (12) @(posedge a);
        // Inject a falling LOCKED indication. Keep the 100 MHz source running.
        @(negedge a);
        force dut.lock_v = 0;
        wait(r===1);
        wait(dut.reset_a===1);
        release dut.lock_v;
        wait(dut.reset_a===0);
        wait(r===0);
        repeat (32) @(posedge a);
        if (r || !dut.lock_a || !dut.lock_b || !dut.lock_v) $fatal(1,"Restart failed");
        $display("RELOCK,%0t",$time);
        $display("PASS,clocks,%0d,%0d", standard, checked);
        $finish;
    end
endmodule
