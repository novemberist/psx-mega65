`timescale 1ns/1ps
module gpu_golden_tb #(
    parameter integer MODE = 0
) (
    // no ports
);
    reg clk100 = 0;
    always #5 clk100 = ~clk100;

    reg reset_request = 1;
    reg seq_start = 0;

    wire clk1x, clk2x, clk3x, clkvid, reset_out;
    wire [3:0]  bus_addr;
    wire        bus_read, bus_write;
    wire [31:0] bus_data_write, bus_data_read;
    wire        bus_stall, irq_vblank, irq_gpu, idle;
    wire [5:0]  errors;
    wire        vram_busy, vram_dout_ready;
    wire [63:0] vram_dout, vram_din;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire        vram_we, vram_rd;
    wire        video_enable;
    wire        video_ce, video_hsync, video_vsync, video_hblank, video_vblank;
    wire        video_interlace, video_pal;
    wire [7:0]  video_r, video_g, video_b;
    wire        bridge_drained;

    reg rst2x_s1 = 1, rst2x_s2 = 1;
    always @(posedge clk2x) begin
        rst2x_s1 <= reset_out;
        rst2x_s2 <= rst2x_s1;
    end

    b1_gpu #(.PAL(0)) u_gpu (
        .clk100(clk100),
        .reset_request(reset_request),
        .clk1x(clk1x),
        .clk2x(clk2x),
        .clk3x(clk3x),
        .clkvid(clkvid),
        .reset_out(reset_out),
        .video_enable(video_enable),
        .bus_addr(bus_addr),
        .bus_read(bus_read),
        .bus_write(bus_write),
        .bus_data_write(bus_data_write),
        .bus_data_read(bus_data_read),
        .bus_stall(bus_stall),
        .irq_vblank(irq_vblank),
        .irq_gpu(irq_gpu),
        .idle(idle),
        .errors(errors),
        .vram_busy(vram_busy),
        .vram_dout_ready(vram_dout_ready),
        .vram_dout(vram_dout),
        .vram_burstcnt(vram_burstcnt),
        .vram_be(vram_be),
        .vram_addr(vram_addr),
        .vram_din(vram_din),
        .vram_we(vram_we),
        .vram_rd(vram_rd),
        .video_ce(video_ce),
        .video_hsync(video_hsync),
        .video_vsync(video_vsync),
        .video_hblank(video_hblank),
        .video_vblank(video_vblank),
        .video_interlace(video_interlace),
        .video_pal(video_pal),
        .video_r(video_r),
        .video_g(video_g),
        .video_b(video_b)
    );

    vram_ideal u_vram (
        .clk2x(clk2x),
        .rst2x(rst2x_s2),
        .vram_rd(vram_rd),
        .vram_we(vram_we),
        .vram_addr(vram_addr),
        .vram_burstcnt(vram_burstcnt),
        .vram_be(vram_be),
        .vram_din(vram_din),
        .vram_busy(vram_busy),
        .vram_dout(vram_dout),
        .vram_dout_ready(vram_dout_ready),
        .bridge_drained(bridge_drained)
    );

    wire        measuring, seq_done;
    wire [31:0] draw_cycles, crc32_out, readback_w0, readback_w1, readback_w2;
    wire [7:0]  fields_crossed;

    b2_sequencer u_seq (
        .clk1x(clk1x),
        .rst1x(reset_out),
        .start(seq_start),
        .mode(MODE[3:0]),
        .gpu_idle(idle),
        .bridge_drained(bridge_drained),
        .irq_vblank(irq_vblank),
        .bus_stall(bus_stall),
        .bus_data_read(bus_data_read),
        .bus_addr(bus_addr),
        .bus_read(bus_read),
        .bus_write(bus_write),
        .bus_data_write(bus_data_write),
        .video_enable(video_enable),
        .measuring(measuring),
        .done(seq_done),
        .draw_cycles(draw_cycles),
        .fields_crossed(fields_crossed),
        .crc32_out(crc32_out),
        .readback_w0(readback_w0),
        .readback_w1(readback_w1),
        .readback_w2(readback_w2)
    );

    reg warm_reset_done = 0;

    always @(posedge clk2x) begin
        if (warm_reset_done && rst2x_s2 === 1'b0 && errors !== 6'd0) begin
            $fatal(1, "GPU error bits asserted: %b", errors);
        end
    end

    initial begin
        #2000;
        reset_request = 0;
        wait(reset_out === 0);
        repeat (4) @(posedge clk1x);
        reset_request = 1;
        wait(reset_out === 1);
        repeat (16) @(posedge clk1x);
        reset_request = 0;
        wait(reset_out === 0);
        warm_reset_done = 1;
        repeat (40) @(posedge clk1x);
        seq_start = 1;
        wait(seq_done === 1);
        repeat (20) @(posedge clk1x);
        $display("PASS,golden,mode=%0d,crc=%08h,w0=%08h,w1=%08h,w2=%08h,draw_cycles=%0d,fields=%0d",
                 MODE, crc32_out, readback_w0, readback_w1, readback_w2, draw_cycles, fields_crossed);
        $finish;
    end

    initial begin
        #100000000; // 100 ms timeout
        $fatal(1, "gpu_golden_tb timeout");
    end
endmodule
