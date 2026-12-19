`timescale 1ns/1ps
module gpu_sdram_tb #(
    parameter integer MHZ = 100,
    parameter integer BANK_MODE = 0,
    parameter integer MODE = 0,
    parameter integer CPU_RATE = 2 // 0=off, 1=32 MB/s, 2=48 MB/s
);
    reg clk100 = 0;
    always #5 clk100 = ~clk100;

    // Independent SDRAM clock with deliberate phase offset
    reg clk_sdr = 0;
    localparam real SDR_HALF_NS = (MHZ == 110) ? 4.5454545 : 5.0;
    initial begin
        #1.37;
        forever #(SDR_HALF_NS) clk_sdr = ~clk_sdr;
    end

    reg reset_request = 1;
    reg sdr_reset_req = 1;
    reg warm_reset_done = 0;
    reg seq_start = 0;
    reg cpu_preload_start = 0;
    reg cpu_enable = 0;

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

    (* ASYNC_REG = "TRUE" *) reg rst2x_s1 = 1, rst2x_s2 = 1;
    always @(posedge clk2x) begin
        rst2x_s1 <= reset_out;
        rst2x_s2 <= rst2x_s1;
    end

    (* ASYNC_REG = "TRUE" *) reg rst_sdr_s1 = 1, rst_sdr_s2 = 1;
    always @(posedge clk_sdr) begin
        rst_sdr_s1 <= sdr_reset_req;
        rst_sdr_s2 <= rst_sdr_s1;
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

    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done;

    b2_vram_bridge u_bridge (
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
        .bridge_drained(bridge_drained),
        .clk_sdr(clk_sdr),
        .rst_sdr(rst_sdr_s2),
        .req_valid(vram_req_valid),
        .req_write(vram_req_write),
        .req_is_short(vram_req_is_short),
        .req_addr(vram_req_addr),
        .req_wdata(vram_req_wdata),
        .req_be(vram_req_be),
        .req_ready(vram_req_ready),
        .rsp_valid(vram_rsp_valid),
        .rsp_data(vram_rsp_data),
        .wr_done(vram_wr_done)
    );

    wire        cpu_preload_done, cpu_overflow, cpu_data_error;
    wire [39:0] cpu_bytes_done;
    wire [15:0] cpu_debt;
    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done;

    b2_cpu_load #(.MHZ(MHZ)) u_cpu (
        .clk_sdr(clk_sdr),
        .rst_sdr(rst_sdr_s2),
        .preload_start(cpu_preload_start),
        .preload_done(cpu_preload_done),
        .enable(cpu_enable),
        .rate_mode(CPU_RATE[1:0]),
        .req_valid(cpu_req_valid),
        .req_write(cpu_req_write),
        .req_last(cpu_req_last),
        .req_addr(cpu_req_addr),
        .req_wdata(cpu_req_wdata),
        .req_be(cpu_req_be),
        .req_ready(cpu_req_ready),
        .rsp_valid(cpu_rsp_valid),
        .rsp_data(cpu_rsp_data),
        .wr_done(cpu_wr_done),
        .overflow(cpu_overflow),
        .data_error(cpu_data_error),
        .first_err_addr(),
        .first_err_exp(),
        .first_err_got(),
        .bytes_done(cpu_bytes_done),
        .debt(cpu_debt)
    );

    wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done, ctrl_initialized;
    wire [25:3] ctrl_addr;
    wire [63:0] ctrl_wdata, ctrl_rdata;
    wire [7:0]  ctrl_enables;

    b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(5)) u_arb (
        .clk_sdr(clk_sdr),
        .rst_sdr(rst_sdr_s2),
        .vram_req_valid(vram_req_valid),
        .vram_req_write(vram_req_write),
        .vram_req_is_short(vram_req_is_short),
        .vram_req_addr(vram_req_addr),
        .vram_req_wdata(vram_req_wdata),
        .vram_req_be(vram_req_be),
        .vram_req_ready(vram_req_ready),
        .vram_rsp_valid(vram_rsp_valid),
        .vram_rsp_data(vram_rsp_data),
        .vram_wr_done(vram_wr_done),
        .cpu_req_valid(cpu_req_valid),
        .cpu_req_write(cpu_req_write),
        .cpu_req_last(cpu_req_last),
        .cpu_req_addr(cpu_req_addr),
        .cpu_req_wdata(cpu_req_wdata),
        .cpu_req_be(cpu_req_be),
        .cpu_req_ready(cpu_req_ready),
        .cpu_rsp_valid(cpu_rsp_valid),
        .cpu_rsp_data(cpu_rsp_data),
        .cpu_wr_done(cpu_wr_done),
        .ctrl_valid(ctrl_valid),
        .ctrl_ready(ctrl_ready),
        .ctrl_addr(ctrl_addr),
        .ctrl_write(ctrl_write),
        .ctrl_wdata(ctrl_wdata),
        .ctrl_enables(ctrl_enables),
        .ctrl_read_done(ctrl_read_done),
        .ctrl_rdata(ctrl_rdata),
        .ctrl_initialized(ctrl_initialized)
    );

    wire [12:0] a;
    wire [1:0]  ba, dqm;
    wire        cke, cs_n;
    wire [2:0]  command;
    wire [15:0] dq_out, dq_oe, dq_in;
    wire        refresh_late;

    u44_controller #(.MHZ(MHZ)) u_ctrl (
        .clk(clk_sdr),
        .rst(rst_sdr_s2),
        .valid(ctrl_valid),
        .ready(ctrl_ready),
        .addr(ctrl_addr),
        .write(ctrl_write),
        .wdata(ctrl_wdata),
        .enables(ctrl_enables),
        .done(),
        .read_done(ctrl_read_done),
        .rdata(ctrl_rdata),
        .initialized(ctrl_initialized),
        .refresh(),
        .activate(),
        .precharge(),
        .refresh_late(refresh_late),
        .max_refresh_gap(),
        .a(a),
        .ba(ba),
        .cke(cke),
        .cs_n(cs_n),
        .command(command),
        .dqm(dqm),
        .dq_out(dq_out),
        .dq_oe(dq_oe),
        .dq_in(dq_in)
    );

    sdram_model #(.MHZ(MHZ)) u_sdram (
        .clk(clk_sdr),
        .a(a),
        .ba(ba),
        .cke(cke),
        .cs_n(cs_n),
        .command(command),
        .dqm(dqm),
        .dq_out(dq_out),
        .dq_oe(dq_oe),
        .dq_in(dq_in)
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

    always @(posedge clk2x) begin
        if (warm_reset_done && rst2x_s2 === 1'b0 && errors !== 6'd0) begin
            $fatal(1, "GPU error bits asserted: %b", errors);
        end
    end
    always @(posedge clk_sdr) begin
        if (warm_reset_done && rst_sdr_s2 === 1'b0) begin
            if (cpu_data_error) $fatal(1, "CPU Bank 0 data error");
            if (cpu_overflow) $fatal(1, "CPU debt overflow");
            if (refresh_late) $fatal(1, "SDRAM refresh late");
        end
    end

    reg [39:0] cpu_bytes_start = 0;
    time       t_start = 0;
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
        sdr_reset_req = 0;
        wait(ctrl_initialized === 1);
        if (CPU_RATE != 0) begin
            @(posedge clk_sdr);
            cpu_preload_start = 1;
            wait(cpu_preload_done === 1);
            cpu_preload_start = 0;
        end
        repeat (20) @(posedge clk1x);
        if (CPU_RATE != 0) begin
            @(posedge clk_sdr);
            cpu_bytes_start = cpu_bytes_done;
            t_start = $time;
            cpu_enable = 1;
        end else begin
            t_start = $time;
        end
        seq_start = 1;
        wait(seq_done === 1);
        begin : report_blk
            real elapsed_ms, cpu_mb_s;
            elapsed_ms = ($time - t_start) / 1000000.0;
            cpu_mb_s = (CPU_RATE != 0 && elapsed_ms > 0.0) ? ((cpu_bytes_done - cpu_bytes_start) / (elapsed_ms * 1000.0)) : 0.0;
            cpu_enable = 0;
            repeat (20) @(posedge clk1x);
            $display("PASS,sdram,mhz=%0d,bank_mode=%0d,mode=%0d,cpu_rate=%0d,crc=%08h,w0=%08h,w1=%08h,w2=%08h,draw_cycles=%0d,fields=%0d,cpu_MB_s=%.3f",
                     MHZ, BANK_MODE, MODE, CPU_RATE, crc32_out, readback_w0, readback_w1, readback_w2,
                     draw_cycles, fields_crossed, cpu_mb_s);
        end
        $finish;
    end

    initial begin
        #150000000; // 150 ms timeout
        $fatal(1, "gpu_sdram_tb timeout");
    end
endmodule
