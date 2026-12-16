// Exercise watchdog and lock-loss paths independently of the vendor PLL model.
`timescale 1ns/1ps
module guard_tb;
    reg refclk=0, a=0, b=0, v=0;
    wire start_reset, second_reset;
    b1_supervisor dut(.refclk(refclk),.lock_a(a),.lock_b(b),.lock_v(v),
                      .reset_a(start_reset),.reset_b(second_reset));
    always #5 refclk=~refclk;
    integer n, attempt;
    task automatic tick;
        begin @(posedge refclk); #1; end
    endtask
    task automatic wait_release;
        begin
            for(n=1;n<=16;n=n+1) begin
                tick();
                if (start_reset!==(n<16) || second_reset!==1)
                    $fatal(1,"Start guard cycle %d",n);
            end
        end
    endtask
    task automatic lock;
        begin
            a=1;
            for(n=1;n<=5;n=n+1) begin
                tick();
                if (start_reset!==0 || second_reset!==(n<5))
                    $fatal(1,"Cascade guard cycle %d",n);
            end
            repeat (3) tick();
            b=1;
            repeat (5) tick();
            v=1;
            repeat (10) tick();
            if (start_reset!==0 || second_reset!==0) $fatal(1,"Unwanted restart");
        end
    endtask
    initial begin
        wait_release();
        for (n=17;n<131072;n=n+1) begin
            tick();
            if (start_reset!==0 || second_reset!==1) $fatal(1,"Watchdog timing");
        end
        tick();
        if (start_reset!==1 || second_reset!==1) $fatal(1,"Watchdog failed");
        $display("WATCHDOG,131072");
        for (attempt=0;attempt<3;attempt=attempt+1) begin
            wait_release();
            lock();
            // The loss is shorter than one reference clock period.
            #1;
            case (attempt)
                0: a=0;
                1: b=0;
                2: v=0;
            endcase
            #2; a=1; b=1; v=1;
            repeat(2) begin
                tick();
                if (start_reset!==0 || second_reset!==0) $fatal(1,"Early restart");
            end
            tick();
            if (start_reset!==1 || second_reset!==1) $fatal(1,"Missed loss %d",attempt);
            a=0; b=0; v=0;
            $display("LOCK_LOSS,%0d",attempt);
        end
        wait_release();
        lock();
        repeat (135000) begin
            tick();
            if (start_reset!==0 || second_reset!==0) $fatal(1,"Retry during stable lock");
        end
        $display("PASS,supervisor");
        $finish;
    end
endmodule
