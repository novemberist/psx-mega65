// Post-synthesis gate/funcsim XSim verification for b2_subsystem (110 MHz, BANK_MODE=3).
// Runs Mode 0 GPU integrity suite concurrently with 48 MB/s CPU Bank 0 stress traffic.
`timescale 1ns/1ps
module postsynth_tb;
    localparam integer MHZ = 110;
    localparam integer BANK_MODE = 3;
    localparam integer CPU_RATE = 2; // 48 MB/s

    reg clk100 = 0;
    always #5 clk100 = ~clk100;

    // Independent 110 MHz SDRAM clock with deliberate phase offset
    reg clk_sdr = 0;
    initial begin
        #1.37;
        forever #4.5454545 clk_sdr = ~clk_sdr;
    end

    reg reset_request   = 1;
    reg sdr_reset_req   = 1;
    reg warm_reset_done = 0;
    reg seq_start       = 0;
    reg cpu_enable      = 0;

    (* ASYNC_REG = "TRUE" *) reg rst_sdr_s1 = 1, rst_sdr_s2 = 1;
    always @(posedge clk_sdr) begin
        rst_sdr_s1 <= sdr_reset_req;
        rst_sdr_s2 <= rst_sdr_s1;
    end

    wire        clk1x, clk2x, clk3x, clkvid, reset_out;
    wire        video_enable;
    wire [3:0]  bus_addr;
    wire        bus_read, bus_write;
    wire [31:0] bus_data_write, bus_data_read;
    wire        bus_stall, irq_vblank, irq_gpu, idle;
    wire [5:0]  errors;
    wire        bridge_drained;

    wire        video_ce, video_hsync, video_vsync, video_hblank, video_vblank;
    wire        video_interlace, video_pal;
    wire [7:0]  video_r, video_g, video_b;

    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done;

    wire        ctrl_initialized, refresh_late;
    wire [10:0] max_refresh_gap;
    wire [12:0] sdr_a;
    wire [1:0]  sdr_ba, sdr_dqm;
    wire        sdr_cke, sdr_cs_n;
    wire [2:0]  sdr_command;
    wire [15:0] sdr_dq_out, sdr_dq_oe, sdr_dq_in;

    b2_subsystem u_dut (
        .clk100         (clk100),
        .reset_request  (reset_request),
        .clk1x          (clk1x),
        .clk2x          (clk2x),
        .clk3x          (clk3x),
        .clkvid         (clkvid),
        .reset_out      (reset_out),
        .video_enable   (video_enable),
        .bus_addr       (bus_addr),
        .bus_read       (bus_read),
        .bus_write      (bus_write),
        .bus_data_write (bus_data_write),
        .bus_data_read  (bus_data_read),
        .bus_stall      (bus_stall),
        .irq_vblank     (irq_vblank),
        .irq_gpu        (irq_gpu),
        .idle           (idle),
        .errors         (errors),
        .bridge_drained (bridge_drained),
        .video_ce       (video_ce),
        .video_hsync    (video_hsync),
        .video_vsync    (video_vsync),
        .video_hblank   (video_hblank),
        .video_vblank   (video_vblank),
        .video_interlace(video_interlace),
        .video_pal      (video_pal),
        .video_r        (video_r),
        .video_g        (video_g),
        .video_b        (video_b),
        .clk_sdr        (clk_sdr),
        .rst_sdr        (rst_sdr_s2),
        .cpu_req_valid  (cpu_req_valid),
        .cpu_req_write  (cpu_req_write),
        .cpu_req_last   (cpu_req_last),
        .cpu_req_addr   (cpu_req_addr),
        .cpu_req_wdata  (cpu_req_wdata),
        .cpu_req_be     (cpu_req_be),
        .cpu_req_ready  (cpu_req_ready),
        .cpu_rsp_valid  (cpu_rsp_valid),
        .cpu_rsp_data   (cpu_rsp_data),
        .cpu_wr_done    (cpu_wr_done),
        .ctrl_initialized(ctrl_initialized),
        .refresh_late   (refresh_late),
        .max_refresh_gap(max_refresh_gap),
        .sdr_a          (sdr_a),
        .sdr_ba         (sdr_ba),
        .sdr_cke        (sdr_cke),
        .sdr_cs_n       (sdr_cs_n),
        .sdr_command    (sdr_command),
        .sdr_dqm        (sdr_dqm),
        .sdr_dq_out     (sdr_dq_out),
        .sdr_dq_oe      (sdr_dq_oe),
        .sdr_dq_in      (sdr_dq_in)
    );

    wire        cpu_overflow, cpu_data_error;
    wire [39:0] cpu_bytes_done;
    wire [15:0] cpu_debt;
    reg  [15:0] peak_cpu_debt = 0;

    b2_cpu_load #(.MHZ(MHZ)) u_cpu (
        .clk_sdr       (clk_sdr),
        .rst_sdr       (rst_sdr_s2),
        .preload_start (1'b0),
        .preload_done  (),
        .enable        (cpu_enable),
        .rate_mode     (2'd2),
        .req_valid     (cpu_req_valid),
        .req_write     (cpu_req_write),
        .req_last      (cpu_req_last),
        .req_addr      (cpu_req_addr),
        .req_wdata     (cpu_req_wdata),
        .req_be        (cpu_req_be),
        .req_ready     (cpu_req_ready),
        .rsp_valid     (cpu_rsp_valid),
        .rsp_data      (cpu_rsp_data),
        .wr_done       (cpu_wr_done),
        .overflow      (cpu_overflow),
        .data_error    (cpu_data_error),
        .first_err_addr(),
        .first_err_exp (),
        .first_err_got (),
        .bytes_done    (cpu_bytes_done),
        .debt          (cpu_debt)
    );

    sdram_model #(.MHZ(MHZ), .FAST_PRELOAD(1), .GSR_SKIP_CYC(16)) u_sdram (
        .clk     (clk_sdr),
        .a       (sdr_a),
        .ba      (sdr_ba),
        .cke     (sdr_cke),
        .cs_n    (sdr_cs_n),
        .command (sdr_command),
        .dqm     (sdr_dqm),
        .dq_out  (sdr_dq_out),
        .dq_oe   (sdr_dq_oe),
        .dq_in   (sdr_dq_in)
    );

    wire        measuring, seq_done;
    wire [31:0] draw_cycles, crc32_out, readback_w0, readback_w1, readback_w2;
    wire [7:0]  fields_crossed;

    b2_sequencer u_seq (
        .clk1x         (clk1x),
        .rst1x         (reset_out),
        .start         (seq_start),
        .mode          (4'd0),
        .gpu_idle      (idle),
        .bridge_drained(bridge_drained),
        .irq_vblank    (irq_vblank),
        .bus_stall     (bus_stall),
        .bus_data_read (bus_data_read),
        .bus_addr      (bus_addr),
        .bus_read      (bus_read),
        .bus_write     (bus_write),
        .bus_data_write(bus_data_write),
        .video_enable  (video_enable),
        .measuring     (measuring),
        .done          (seq_done),
        .draw_cycles   (draw_cycles),
        .fields_crossed(fields_crossed),
        .crc32_out     (crc32_out),
        .readback_w0   (readback_w0),
        .readback_w1   (readback_w1),
        .readback_w2   (readback_w2)
    );

    always @(posedge clk2x) begin
        if (warm_reset_done && reset_out === 1'b0 && errors !== 6'd0) begin
            $fatal(1, "GPU error bits asserted: %b", errors);
        end
    end

    always @(posedge clk_sdr) begin
        if (warm_reset_done && rst_sdr_s2 === 1'b0) begin
            if (cpu_data_error) $fatal(1, "CPU Bank 0 data error");
            if (cpu_overflow)   $fatal(1, "CPU debt overflow");
            if (refresh_late)   $fatal(1, "SDRAM refresh late");
            if (cpu_enable && cpu_debt > peak_cpu_debt) peak_cpu_debt <= cpu_debt;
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
        repeat (20) @(posedge clk1x);
        @(posedge clk_sdr);
        cpu_bytes_start = cpu_bytes_done;
        t_start = $time;
        cpu_enable = 1;
        seq_start = 1;
        wait(seq_done === 1);
        begin : report_blk
            real elapsed_ms, cpu_mb_s;
            elapsed_ms = ($time - t_start) / 1000000.0;
            cpu_mb_s   = (elapsed_ms > 0.0) ? ((cpu_bytes_done - cpu_bytes_start) / (elapsed_ms * 1000.0)) : 0.0;
            cpu_enable = 0;
            repeat (20) @(posedge clk1x);
            $display("PASS,postsynth,mhz=%0d,bank_mode=%0d,cpu_rate=%0d,crc=%08h,w0=%08h,w1=%08h,w2=%08h,draw_cycles=%0d,cpu_MB_s=%.3f,peak_debt=%0d",
                     MHZ, BANK_MODE, CPU_RATE, crc32_out, readback_w0, readback_w1, readback_w2,
                     draw_cycles, cpu_mb_s, peak_cpu_debt);
            if (crc32_out !== 32'hc1e6f89e || readback_w0 !== 32'h0a020a02 ||
                readback_w1 !== 32'h0a020a02 || readback_w2 !== 32'h0a020a02) begin
                $fatal(1, "Post-synth integrity CRC/readback mismatch");
            end
            if (cpu_mb_s < 47.5) begin
                $fatal(1, "Post-synth CPU throughput too low: %.3f", cpu_mb_s);
            end
        end
        $finish;
    end

    initial begin
        #150000000;
        $fatal(1, "postsynth_tb timeout");
    end
endmodule
