`timescale 1ns/1ps
module audio_fir_tb #(parameter TAPS=112);
    reg clk=0, reset=1, tick=0, available=0;
    wire busy, valid, pop, fault;
    reg [31:0] source[0:4409];
    reg [31:0] expected[0:4799];
    wire [31:0] pcm;
    integer input_index=0, output_index=0, i, cycles, latency=0;
    audio_fir #(.TAPS(TAPS)) dut(clk,reset,tick,source[input_index],available,pop,pcm,valid,busy,fault);
    always #5 clk=~clk;
    always @(posedge clk) if (pop) input_index <= input_index+1;
    initial begin
        $readmemh("audio_in.hex",source);
        $readmemh("audio_expected.hex",expected);
        repeat (4) @(negedge clk);
        reset=0;
        tick=1;
        @(negedge clk);
        if (!fault || valid || busy || pop) $fatal(1,"Missing input not handled");
        tick=0;
        available=1;
        for (i=0;i<4800;i=i+1) begin
            for (cycles=0;cycles<256;cycles=cycles+1) begin
                tick=(cycles==0);
                @(negedge clk);
                if (fault) $fatal(1,"Unexpected filter fault");
                if (valid) begin
                    if (output_index != i || pcm !== expected[i])
                        $fatal(1,"Output %0d got %h expected %h",i,pcm,expected[i]);
                    if (cycles != 2*TAPS+2 || busy) $fatal(1,"Latency %0d",cycles);
                    latency=cycles;
                    output_index=output_index+1;
                end
            end
            if (input_index != (i*147)/160+1 || output_index != i+1)
                $fatal(1,"Incorrect rate at %0d",i);
        end
        $display("PASS: %0d input pairs, %0d bit-exact output pairs, latency %0d clocks",
                 input_index,output_index,latency);
        $finish;
    end
endmodule
