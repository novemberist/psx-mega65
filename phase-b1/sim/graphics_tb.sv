// Post-synthesis smoke test, with no external RAM or frame generator.
// Check the clock tree, warm restart, fills, clipped geometry and the
// two different word sizes on the VRAM-to-CPU read path. Check two
// scanout requests with the actual MMCM models and a constant answer.
`timescale 1ns/1ps
module graphics_tb;
    reg clk100=0, reset_request=1, video_enable=0;
    reg [3:0] bus_addr=0;
    reg bus_read=0, bus_write=0, vram_busy=0, vram_dout_ready=0;
    reg [31:0] bus_data_write=0;
    reg [63:0] vram_dout=0;
    wire clk1x, clk2x, clk3x, clkvid, reset_out;
    wire [31:0] bus_data_read;
    wire bus_stall, irq_vblank, irq_gpu, idle;
    wire [5:0] errors;
    wire [7:0] vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_din;
    wire vram_we, vram_rd;
    wire video_ce, video_hsync, video_vsync, video_hblank, video_vblank;
    wire video_interlace, video_pal;
    wire [7:0] video_r, video_g, video_b;

    b1_gpu dut (.*);
    always #5 clk100=~clk100;
    integer writes=0, round=0;
    reg check_enable=0, check_clip=0;
    reg [15:0] color;
    reg [27:0] offset;
    integer pixels=0;
    reg [63:0] seen=0;
    reg check_read=0;
    reg check_scan=0;
    integer scan_requests=0;
    integer waits=0, read_requests=0, blocked=0;
    task automatic send(input [3:0] addr, input [31:0] value);
        begin
            @(negedge clk1x);
            bus_addr=addr;
            bus_data_write=value;
            bus_write=1;
            @(negedge clk1x);
            bus_write=0;
        end
    endtask
    task automatic scanout;
        integer line_number;
        begin
            // Same GP1 initialization as the 320-pixel GHDL control.
            send(4,32'h00000000);
            repeat(40) @(posedge clk1x);
            send(4,32'h08000001);
            send(4,32'h06c60260);
            send(4,32'h07040010);
            send(4,32'h03000000);
            video_enable=1;
            check_scan=1;
            for (line_number=1;line_number<=2;line_number=line_number+1) begin
                wait(vram_rd===1);
                @(negedge clk2x);
                if (vram_addr!==(line_number<<11) || vram_burstcnt!==80 ||
                    vram_busy!==0 || video_pal!==0 || video_interlace!==0)
                    $fatal(1,"Scanout %0d addr=%h burst=%h PAL=%b interlace=%b",
                           line_number,vram_addr,vram_burstcnt,video_pal,video_interlace);
                $display("SCANOUT,%0d,%07h,%0d",line_number,vram_addr,vram_burstcnt);
                repeat(8) @(negedge clk2x);
                vram_dout=64'h1234123412341234;
                vram_dout_ready=1;
                repeat(80) @(negedge clk2x);
                vram_dout_ready=0;
            end
            repeat(40) @(posedge clk2x);
            if (scan_requests!=2) $fatal(1,"Scanout count %0d",scan_requests);
            check_scan=0;
        end
    endtask
    // Independent integer raster oracle for (-4,9), (6,12), (0,19).
    // Left edge is clipped to zero. The top edge has dx/dy=10/3.
    // The lower right edge has dx/dy=-6/7. The right edge is exclusive.
    function automatic integer width_at(input integer y);
        if (y<11 || y>=19) width_at=0;
        else if (y<12) width_at=(10*(y-9)-12+2)/3;
        else width_at=(6*(19-y)+6)/7;
    endfunction
    task automatic clipped_word;
        integer x,y,i,index;
        begin
            y=vram_addr >> 11;
            if ($isunknown({vram_addr,vram_be}) || vram_addr[2:0]!==0 ||
                vram_burstcnt!==1 || vram_be===0 || y<11 || y>=19)
                $fatal(1,"Invalid triangle write %h %h",vram_addr,vram_be);
            for (i=0;i<4;i=i+1) begin
                x=vram_addr[10:1]+i;
                if (vram_be[2*i +: 2]===3) begin
                    if (x>=width_at(y) || vram_din[16*i +: 16]!==16'h001f)
                        $fatal(1,"Unexpected pixel %0d,%0d data %h",x,y,vram_din);
                    index=(y-11)*8+x;
                    if (seen[index]) $fatal(1,"Duplicate pixel %0d,%0d",x,y);
                    seen[index]=1;
                    pixels=pixels+1;
                end else if (vram_be[2*i +: 2]!==0)
                    $fatal(1,"Partial pixel mask %h",vram_be);
            end
        end
    endtask
    task automatic status_read(input bit disabled);
        begin
            @(negedge clk1x); bus_addr=4; bus_read=1;
            @(negedge clk1x); bus_read=0;
            if (bus_stall!==0 || bus_data_read[23]!==disabled)
                $fatal(1,"GPUSTAT mismatch %h",bus_data_read);
            $display("STATUS,%0d,%0d,%h",round,disabled,bus_data_read);
        end
    endtask
    task automatic cpu_word(input [31:0] expected, input bit first);
        begin
            @(negedge clk1x); bus_addr=0; bus_read=1;
            @(negedge clk1x); bus_read=0;
            if (first && bus_stall!==1) $fatal(1,"First GPUREAD did not wait for data");
            while (bus_stall===1) begin
                waits=waits+1;
                @(negedge clk1x);
            end
            if (bus_stall!==0 || bus_data_read!==expected)
                $fatal(1,"GPUREAD got %h expected %h",bus_data_read,expected);
            $display("GPUREAD,%08h",bus_data_read);
        end
    endtask
    task automatic readback;
        begin
            // Read six pixels starting at x=1. The upstream GPU requests
            // three words although the first two already contain all pixels.
            check_enable=0; check_read=1;
            send(0,32'hc0000000);
            send(0,32'h00040001);
            send(0,32'h00010006);
            wait(vram_rd===1);
            fork
                begin
                    @(negedge clk2x); vram_busy=1;
                    repeat(3) @(negedge clk2x);
                    vram_busy=0;
                    repeat(8) @(negedge clk2x);
                    vram_dout=64'h4444333322221111; vram_dout_ready=1;
                    @(negedge clk2x); vram_dout_ready=0;
                    repeat(3) @(negedge clk2x);
                    vram_dout=64'h8888777766665555; vram_dout_ready=1;
                    @(negedge clk2x); vram_dout=64'hccccbbbbaaaa9999;
                    @(negedge clk2x); vram_dout_ready=0;
                end
                begin
                    cpu_word(32'h33332222,1);
                    cpu_word(32'h55554444,0);
                    cpu_word(32'h77776666,0);
                end
            join
            repeat(32) @(posedge clk1x);
            @(negedge clk1x); bus_addr=4; bus_read=1;
            @(negedge clk1x); bus_read=0;
            if (bus_data_read[27]!==0 || idle!==1 || read_requests!=1 || blocked!=3)
                $fatal(1,"Incomplete readback: %h, %b, %0d, %0d",bus_data_read,idle,read_requests,blocked);
            $display("READBACK,%0d,%0d,%0d",read_requests,blocked,waits);
            check_read=0;
        end
    endtask
    always @(posedge clk2x) begin
        if (check_scan) begin
            if (errors!==0 || vram_we!==0 || $isunknown(vram_rd)) $fatal(1,"Invalid scanout");
            if (vram_rd) scan_requests=scan_requests+1;
        end
        if (check_read) begin
            if (errors!==0 || vram_we!==0 || (vram_rd!==0 && vram_rd!==1))
                $fatal(1,"Unexpected traffic during readback");
            if (vram_rd) begin
                if (vram_addr!==28'h2000 || vram_burstcnt!==3)
                    $fatal(1,"Read request %h, burst %h",vram_addr,vram_burstcnt);
                if (!vram_busy) read_requests=read_requests+1;
                else blocked=blocked+1;
            end
        end
        if (check_enable) begin
            if (errors!==0 || vram_rd!==0 || bus_stall!==0 || (vram_we!==0 && vram_we!==1))
                $fatal(1,"Unexpected traffic or error %b,%b,%b,%b",errors,vram_rd,bus_stall,vram_we);
            if (vram_we) begin
                if (check_clip) clipped_word();
                else if (writes>=32 || vram_be!==8'hff || vram_burstcnt!==1 ||
                    vram_din!=={4{color}} || vram_addr!==(offset+(writes/8)*2048+(writes%8)*8))
                    $fatal(1,"Fill at word %0d addr=%h data=%h be=%h burst=%h",
                              writes,vram_addr,vram_din,vram_be,vram_burstcnt);
                writes=writes+1;
            end
        end
    end
    initial begin
        #2000; reset_request=0;
        for (round=0;round<2;round=round+1) begin
            wait(reset_out===0);
            repeat(40) @(posedge clk1x);
            send(4,32'h00000000);
            repeat(40) @(posedge clk1x);
            status_read(1);
            send(4,32'h03000000);
            status_read(0);
            send(4,32'h03000001);
            status_read(1);
            send(0,32'he3000000);
            send(0,32'he407ffff);
            repeat(40) @(posedge clk1x);
            writes=0; check_enable=1;
            color=(round==0)?16'h001f:16'h7c00;
            offset=(round==0)?0:28'h1820;
            send(0,(round==0)?32'h020000ff:32'h02ff0000);
            send(0,(round==0)?0:32'h00030010);
            send(0,32'h00040020);
            repeat (150) @(posedge clk1x);
            if (writes!=32 || idle!==1) $fatal(1,"Fill incomplete: %0d writes, idle %b",writes,idle);
            $display("FILL,%0d,%0d,%04h,%07h",round,writes,color,offset);
            check_enable=0;
            if (round==0) begin
                @(negedge clk1x); #1; reset_request=1; #5; reset_request=0;
                wait(reset_out===1);
            end
        end
        writes=0; check_clip=1; check_enable=1;
        send(0,32'h200000ff);
        send(0,32'h000907fc);
        send(0,32'h000c0006);
        send(0,32'h00130000);
        repeat(220) @(posedge clk1x);
        if (pixels!=30 || writes!=11 || idle!==1)
            $fatal(1,"Clipping: %0d pixels in %0d writes, idle %b",pixels,writes,idle);
        $display("CLIP,%0d,%0d,%h",writes,pixels,seen);
        readback();
        scanout();
        $display("PASS,graphics");
        $finish;
    end
    initial begin
        #1700000;
        $fatal(1,"GPU timeout");
    end
endmodule
