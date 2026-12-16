// Test generated post-synthesis UNISIM primitives, including lane order and flags.
`timescale 1ns/1ps
module storage_tb;
    reg ca=0, cb=0, ea=0, eb=0, wa=0, wb=0, sa=1, sb=1;
    reg [3:0] sel=0;
    reg [11:0] aa=0, ab=0;
    reg [63:0] da=0, db=0;
    wire [63:0] qa, qb;
    reg rst=1, push=0, pop=0;
    reg [2:0] kind=0;
    reg [97:0] din=0;
    wire [97:0] dout;
    wire full, empty, nf, ne;
    b1_storage dut (.*);
    always #7 ca = ~ca;
    always #11 cb = ~cb;

    function automatic [63:0] pattern(input integer addr, width, salt);
        integer i, pos;
        begin
            pattern=0;
            for (i=0;i<width/8;i=i+1) begin
                pos=addr*(width/8)+i;
                pattern[i*8 +: 8]=pos*73+pos/256+salt;
            end
        end
    endfunction
    task automatic access_port(input bit side, write_en,
                               input integer logdepth, width, salt);
        integer j;
        reg [63:0] value, observed;
        begin
            for (j=0; j<(1<<logdepth); j=j+1) begin
                value=pattern(j,width,salt);
                if (side) begin
                    @(negedge cb); eb=1; ab=j; db=value; wb=write_en;
                    @(posedge cb); #1; observed=qb; eb=0; wb=0;
                end else begin
                    @(negedge ca); ea=1; aa=j; da=value; wa=write_en;
                    @(posedge ca); #1; observed=qa; ea=0; wa=0;
                end
                if (observed!==value)
                    $fatal(1,"RAM %0d side %0d write %0d addr %0d got %h expected %h",
                           sel,side,write_en,j,observed,value);
                if (j%11==0) begin
                    if (side) begin
                        ab=j+1; db=~value; wb=1;
                        @(posedge cb); #1; observed=qb; wb=0;
                    end else begin
                        aa=j+1; da=~value; wa=1;
                        @(posedge ca); #1; observed=qa; wa=0;
                    end
                    if (observed!==value) $fatal(1,"RAM %0d side %0d CE",sel,side);
                end
            end
        end
    endtask
    task automatic test_ram(input integer number, aw, dw, bw, ew);
        integer k;
        reg [63:0] mask_a, mask_b;
        begin
            sel=number;
            @(negedge ca); aa=0; ea=1;
            @(posedge ca); #1; ea=0;
            @(negedge cb); ab=0; eb=1;
            @(posedge cb); #1; eb=0;
            if (qa!==0 || qb!==0) $fatal(1,"RAM %0d power-up",number);
            access_port(0,1,aw,dw,17);
            access_port(1,0,bw,ew,17);
            access_port(1,1,bw,ew,131);
            access_port(0,0,aw,dw,131);
            mask_a={64{1'b1}} >> (64-dw);
            mask_b={64{1'b1}} >> (64-ew);
            if (number<8) begin
                @(negedge ca); sa=0; wa=1; ea=1; da=0; aa=0;
                @(posedge ca); #1; ea=0; wa=0;
                @(negedge cb); sb=0; wb=1; eb=1; db=0; ab=0;
                @(posedge cb); #1; eb=0; wb=0;
                if (qa!==mask_a || qb!==mask_b) $fatal(1,"RAM %0d deselect",number);
                sa=1; sb=1; #1;
                if (qa!==pattern(0,dw,131) || qb!==pattern(0,ew,131))
                    $fatal(1,"RAM %0d deselected write",number);
                // Reread through both ports to verify the stored word.
                @(negedge ca); ea=1;
                @(posedge ca); #1; ea=0;
                @(negedge cb); eb=1;
                @(posedge cb); #1; eb=0;
                if (qa!==pattern(0,dw,131) || qb!==pattern(0,ew,131))
                    $fatal(1,"RAM %0d storage changed",number);
            end
            // Exercise both write enables at once, always in disjoint halves.
            for (k=0;k<64;k=k+1) begin
                @(negedge ca); aa=k%(1<<(aw-1)); ab=(1<<(bw-1))+k%(1<<(bw-1));
                da=pattern(k,dw,61); db=pattern(k,ew,94); ea=1; eb=1; wa=1; wb=1;
                #46;
                if (qa!==da || qb!==db) $fatal(1,"RAM %0d concurrent writes",number);
                ea=0; eb=0; wa=0; wb=0;
            end
            $display("PASS,RAM,%0d,%0d,%0d,%0d,%0d",number,aw,dw,bw,ew);
        end
    endtask

    reg [97:0] queue [0:1023];
    reg [97:0] expected, mask;
    integer head, tail, count, cycles, comparisons;
    integer depth, hi, lo, mode;
    reg direct_valid;
    task automatic step(input bit w, r, clear);
        integer old_count, threshold;
        reg put, take, f, e;
        begin
            @(negedge ca);
            old_count=count;
            put=w && count<depth-1;
            take=r && count>0;
            rst=clear;
            push=(mode==2)?put:w;
            pop=(mode==2)?take:r;
            din={cycles[1:0],~cycles,cycles*32'h90716bef,cycles} & mask;
            @(posedge ca); #1;
            if (clear) begin
                count=0; head=0; tail=0; direct_valid=0;
            end else begin
                if (take) begin
                    expected=queue[head]; head=(head+1)%depth;
                    count=count-1; direct_valid=1;
                end
                if (put) begin
                    queue[tail]=din; tail=(tail+1)%depth;
                    count=count+1;
                end
            end
            cycles=cycles+1;
            f=(count==depth-1) || (!clear && mode!=0 && old_count==depth-1);
            e=(count==0) || (mode==1 && (old_count==0 || (old_count==1 && take)));
            if (full!==f || empty!==e)
                $fatal(1,"FIFO %0d cycle %0d flags",kind,cycles);
            threshold=(mode==2)?count:old_count;
            if (!clear && (nf!==(threshold>=hi) || ne!==(threshold<lo)))
                $fatal(1,"FIFO %0d cycle %0d thresholds",kind,cycles);
            if ((mode==0 && direct_valid) || (mode!=0 && !e)) begin
                if (mode!=0) expected=queue[head];
                if (dout!==expected)
                    $fatal(1,"FIFO %0d cycle %0d data %h vs %h",kind,cycles,dout,expected);
                comparisons=comparisons+1;
            end
        end
    endtask
    task automatic test_fifo(input integer number, typ, size, width, high_mark, low_mark);
        integer k, j;
        reg [31:0] prng;
        begin
            kind=number; depth=size; hi=high_mark; lo=low_mark; mode=typ;
            mask={98{1'b1}} >> (98-width);
            cycles=0; count=0; comparisons=0;
            step(0,0,1);
            step(0,1,0);
            step(1,0,0);
            step(0,0,0);
            step(1,1,0);
            step(0,0,0);
            step(0,1,0);
            for (j=0;j<2;j=j+1) begin
                for (k=0;k<size+2;k=k+1) step(1,0,0);
                for (k=0;k<size+2;k=k+1) step(1,1,0);
                for (k=0;k<size+2;k=k+1) step(0,1,0);
            end
            prng=32'h5eeadc13;
            for (k=0;k<2048;k=k+1) begin
                prng={prng[30:0],prng[31]^prng[21]^prng[1]^prng[0]};
                step(prng[1],prng[8],(k%379)==0);
            end
            if (comparisons<depth) $fatal(1,"FIFO %0d short run",kind);
            $display("PASS,FIFO,%0d,%0d,%0d,%0d,%0d",number,size,width,cycles,comparisons);
            rst=1; push=0; pop=0;
        end
    endtask
    integer address;
    initial begin
        #200;
        test_ram(0,5,32,7,8);
        test_ram(1,6,32,6,32);
        test_ram(2,6,64,8,16);
        test_ram(3,7,8,4,64);
        test_ram(4,7,64,9,16);
        test_ram(5,8,64,10,16);
        test_ram(6,9,64,11,16);
        test_ram(7,10,32,12,8);
        test_ram(8,8,64,8,64);
        sel=9;
        for (address=0;address<256;address=address+1) begin
            @(negedge ca); aa=address; wa=1; ea=1; da=address+277;
            @(posedge ca); #1; wa=0; ea=0;
        end
        for (address=0;address<256;address=address+1) begin
            ab=address; #2;
            if (qa!==address+277) $fatal(1,"Async tag %0d",address);
        end
        $display("PASS,MLAB,256,10");
        test_fifo(0,0,256,32,16,0);
        test_fifo(1,0,64,98,60,0);
        test_fifo(2,1,256,86,250,0);
        test_fifo(3,1,256,64,250,0);
        test_fifo(4,1,1024,32,500,16);
        test_fifo(5,2,8,70,4,2);
        $display("PASS,storage");
        $finish;
    end
    initial begin
        #3000000;
        $fatal(1,"Storage timeout");
    end
endmodule
