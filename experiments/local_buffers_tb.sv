// Exercise a fixed, pre-filled disc cache and all used external SPU halfwords.
`timescale 1ns/1ps
module local_buffers_tb;
    reg clk1x=0, dma_clk=0, reset=1;
    always #14.76285 clk1x = !clk1x;
    always #10 dma_clk = !dma_clk;
    reg [18:0] spu_addr;
    reg [31:0] spu_data;
    reg spu_rnw=0, spu_en=0;
    wire [31:0] result;
    wire done;
    spu_local sound(clk1x, reset, spu_addr, spu_data, 4'h3, spu_rnw, spu_en, result, done);
    reg [15:0] wr_word, wr_data;
    reg dma_write=0, req=0, hit=0;
    reg [4:0] slot;
    wire ack, write;
    wire [15:0] data;
    cd_local disc(dma_clk, dma_write, wr_word, wr_data, clk1x, reset, req, hit, slot, ack, write, data);
    reg [15:0] expected [0:37631];

    function [15:0] pattern(input integer n);
        pattern = (n>>1) ^ (n>>8) ^ 16'hc5e1;
    endfunction

    task automatic transfer(input [4:0] id);
        integer n;
        begin
            @(negedge clk1x);
            req=1;
            hit=0;
            slot=id;
            repeat(4) begin
                @(negedge clk1x);
                if (ack !== 0 || write !== 0) $fatal(1,"Premature response");
            end
            hit=1;
            @(negedge clk1x);
            if (ack !== 1 || write !== 0) $fatal(1,"Missing acknowledge-only cycle");
            req=0;
            hit=0;
            slot=0;
            for (n=0; n<1176; n=n+1) begin
                @(negedge clk1x);
                if (write !== 1 || ack !== 1 || data !== expected[1176*id+n])
                    $fatal(1,"Data mismatch slot %d word %d (%x)",id,n,data);
            end
            repeat(2) begin
                @(negedge clk1x);
                if (ack !== 0 || write !== 0) $fatal(1,"Late response");
            end
        end
    endtask
    integer k;
    initial begin
        $readmemh("sector_words.hex", expected);
        repeat(3) @(negedge clk1x);
        reset=0;
        for (k=0;k<37632;k=k+1) begin
            @(negedge dma_clk);
            dma_write=1;
            wr_word=k;
            wr_data=expected[k];
        end
        @(negedge dma_clk);
        dma_write=0;
        repeat(4) @(negedge clk1x);
        // Permutation visits every slot exactly once, including bank crossings.
        for (k=0;k<32;k=k+1) transfer((k*17+31)%32);
        $display("PASS: 32 sectors, 37632 payload words, acknowledge and miss handling");
        @(negedge clk1x);
        req=1; hit=1; slot=12;
        repeat(31) @(negedge clk1x);
        reset=1; req=0; hit=0;
        @(negedge clk1x);
        if (ack !== 0 || write !== 0) $fatal(1,"Reset failure");
        reset=0;
        transfer(12);
        $display("PASS: replay after a synchronous reset");
        for (k=19'h01000;k<19'h70000;k=k+2) begin
            spu_en=1;
            spu_rnw=0;
            spu_addr=k;
            spu_data=pattern(k);
            @(negedge clk1x);
            if (done !== 1) $fatal(1,"Write response");
        end
        for (k=19'h01000;k<19'h70000;k=k+2) begin
            spu_rnw=1;
            spu_addr=k;
            @(negedge clk1x);
            if (done !== 1 || result !== {16'd0,pattern(k)}) $fatal(1,"SPU read failure %x",k);
        end
        spu_en=0;
        @(negedge clk1x);
        if (done !== 0) $fatal(1,"Unexpected acknowledgement");
        $display("PASS: 227328 SPU halfword writes and reads");
        $finish;
    end
    initial begin
        #20000000;
        $fatal(1,"Simulation timed out");
    end
endmodule
