// OOC timing fixture. All external interfaces are bounded by actual placed
// registers, clocked as in the intended parent. This module is never for
// hardware or functional simulation. The stimulus has no protocol semantics.
`timescale 1ns/1ps
module b1_fixture #(parameter integer PAL=0) (
    input wire clk100, reset_request,
    output reg check_cpu=0, check_gpu=0, check_video=0, check_fast=0
);
    wire clk1x, clk2x, clk3x, clkvid;
    (* SHREG_EXTRACT="NO", DONT_TOUCH="TRUE" *) reg [38:0] launch_bus=39'd1;
    (* SHREG_EXTRACT="NO", DONT_TOUCH="TRUE" *) reg [65:0] launch_vram=66'd1;
    wire [36:0] cpu;
    wire [115:0] gpu;
    wire [30:0] video;
    (* DONT_TOUCH="TRUE" *) reg [36:0] capture_bus;
    (* DONT_TOUCH="TRUE" *) reg [115:0] capture_vram;
    (* DONT_TOUCH="TRUE" *) reg [30:0] capture_video;

    always @(posedge clk1x) begin
        launch_bus <= {launch_bus[37:0], launch_bus[38]^launch_bus[34]};
        capture_bus <= cpu;
        check_cpu <= ^capture_bus;
    end
    always @(posedge clk2x) begin
        launch_vram <= {launch_vram[64:0], launch_vram[65]^launch_vram[62]};
        capture_vram <= gpu;
        check_gpu <= ^capture_vram;
    end
    always @(posedge clkvid) begin
        capture_video <= video;
        check_video <= ^capture_video;
    end
    always @(posedge clk3x) check_fast <= ~check_fast;

    (* KEEP_HIERARCHY="yes" *) b1_gpu #(.PAL(PAL)) subsystem (
        .clk100(clk100), .reset_request(reset_request),
        .clk1x(clk1x), .clk2x(clk2x), .clk3x(clk3x), .clkvid(clkvid), .reset_out(cpu[36]),
        .video_enable(launch_bus[38]), .bus_addr(launch_bus[37:34]),
        .bus_read(launch_bus[33]), .bus_write(launch_bus[32]), .bus_data_write(launch_bus[31:0]),
        .bus_data_read(cpu[31:0]), .bus_stall(cpu[32]), .irq_vblank(cpu[33]),
        .irq_gpu(cpu[34]), .idle(cpu[35]), .errors(gpu[115:110]),
        .vram_busy(launch_vram[65]), .vram_dout_ready(launch_vram[64]), .vram_dout(launch_vram[63:0]),
        .vram_din(gpu[63:0]), .vram_addr(gpu[91:64]), .vram_burstcnt(gpu[99:92]),
        .vram_be(gpu[107:100]), .vram_we(gpu[108]), .vram_rd(gpu[109]),
        .video_ce(video[30]), .video_hsync(video[29]), .video_vsync(video[28]),
        .video_hblank(video[27]), .video_vblank(video[26]), .video_interlace(video[25]),
        .video_pal(video[24]), .video_r(video[23:16]), .video_g(video[15:8]), .video_b(video[7:0])
    );
endmodule
