// Fast direct-GPU performance testbench (no MMCME2_BASE, optional FAST_PRELOAD).
// Instantiates work.gpu directly for B2.3 matrix benchmarking at 100/110 MHz.
`timescale 1ns/1ps
module gpu_perf_tb #(
    parameter integer MHZ = 100,
    parameter integer BANK_MODE = 0,
    parameter integer MODE = 7,
    parameter integer CPU_RATE = 1, // 0=off, 1=32 MB/s, 2=48 MB/s
    parameter integer USE_IDEAL = 0
);
    // Behavioral GPU & Video clocks matching experiments/gpu_probe.vhd
    // Use blocking assignment in a single always block so clk1x and clk2x rising
    // edges land in the exact same delta cycle (no 1-delta FIFO read skew).
    localparam realtime CLK2X_HALF_NS = 7.381; // 7381 ps (~67.741 MHz, exact 2:1)
    reg clk2x = 0;
    reg clk1x = 0;
    always #(CLK2X_HALF_NS) begin
        clk2x = ~clk2x;
        if (clk2x) clk1x = ~clk1x;
    end

    reg clkvid = 0;
    always #9.312170 clkvid = ~clkvid;

    reg toggle = 0, toggle_latched = 0, clk2x_index = 0;
    always @(posedge clk1x) toggle <= ~toggle;
    always @(posedge clk2x) begin
        toggle_latched <= toggle;
        clk2x_index    <= ~(toggle_latched ^ toggle);
    end

    // Independent SDRAM clock with deliberate phase offset
    reg clk_sdr = 0;
    localparam real SDR_HALF_NS = (MHZ == 110) ? 4.545455 : 5.0;
    initial begin
        #1.37;
        forever #(SDR_HALF_NS) clk_sdr = ~clk_sdr;
    end

    reg reset = 1;
    reg rst_sdr = 1;
    reg seq_start = 0;
    reg cpu_enable = 0;
    reg monitor_enable = 0;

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
    wire        bridge_drained;

    gpu u_gpu (
        .clk1x                (clk1x),
        .clk2x                (clk2x),
        .clk2xIndex           (clk2x_index),
        .clkvid               (clkvid),
        .ce                   (1'b1),
        .reset                (reset),
        .allowunpause         (),
        .savestate_busy       (1'b0),
        .system_paused        (1'b0),
        .ditherOff            (1'b0),
        .interlaced480pHack   (1'b0),
        .REPRODUCIBLEGPUTIMING(1'b0),
        .videoout_on          (video_enable),
        .isPal                (1'b0),
        .pal60                (1'b0),
        .fpscountOn           (1'b0),
        .noTexture            (1'b0),
        .textureFilter        (2'b00),
        .textureFilterStrength(2'b00),
        .textureFilter2DOff   (1'b0),
        .dither24             (1'b0),
        .render24             (1'b0),
        .drawSlow             (1'b0),
        .debugmodeOn          (1'b0),
        .syncVideoOut         (1'b0),
        .syncInterlace        (1'b0),
        .rotate180            (1'b0),
        .fixedVBlank          (1'b0),
        .vCrop                (2'b00),
        .hCrop                (1'b0),
        .oldGPU               (1'b0),
        .Gun1CrosshairOn      (1'b0),
        .Gun1X                (8'h00),
        .Gun1Y_scanlines      (9'd0),
        .Gun1offscreen        (1'b1),
        .Gun1IRQ10            (),
        .Gun2CrosshairOn      (1'b0),
        .Gun2X                (8'h00),
        .Gun2Y_scanlines      (9'd0),
        .Gun2offscreen        (1'b1),
        .Gun2IRQ10            (),
        .cdSlow               (1'b0),
        .errorOn              (1'b0),
        .errorEna             (1'b0),
        .errorCode            (4'h0),
        .LBAOn                (1'b0),
        .LBAdisplay           (20'd0),
        .errorLINE            (errors[4]),
        .errorRECT            (errors[2]),
        .errorPOLY            (errors[3]),
        .errorGPU             (errors[1]),
        .errorMASK            (errors[5]),
        .errorFIFO            (errors[0]),
        .bus_addr             (bus_addr),
        .bus_dataWrite        (bus_data_write),
        .bus_read             (bus_read),
        .bus_write            (bus_write),
        .bus_dataRead         (bus_data_read),
        .bus_stall            (bus_stall),
        .dmaOn                (1'b0),
        .gpu_dmaRequest       (),
        .gpu_dmaDrawActive    (),
        .DMA_GPU_waiting      (1'b0),
        .DMA_GPU_writeEna     (1'b0),
        .DMA_GPU_readEna      (1'b0),
        .DMA_GPU_write        (32'd0),
        .DMA_GPU_read         (),
        .irq_VBLANK           (irq_vblank),
        .irq_GPU              (irq_gpu),
        .vram_pause           (1'b0),
        .vram_paused          (),
        .vram_BUSY            (vram_busy),
        .vram_DOUT            (vram_dout),
        .vram_DOUT_READY      (vram_dout_ready),
        .vram_BURSTCNT        (vram_burstcnt),
        .vram_ADDR            (vram_addr),
        .vram_DIN             (vram_din),
        .vram_BE              (vram_be),
        .vram_WE              (vram_we),
        .vram_RD              (vram_rd),
        .hblank_tmr           (),
        .vblank_tmr           (),
        .dotclock             (),
        .video_hsync          (),
        .video_vsync          (),
        .video_hblank         (),
        .video_vblank         (),
        .video_DisplayWidth   (),
        .video_DisplayHeight  (),
        .video_DisplayOffsetX (),
        .video_DisplayOffsetY (),
        .video_ce             (),
        .video_interlace      (),
        .video_r              (),
        .video_g              (),
        .video_b              (),
        .video_isPal          (),
        .video_fbmode         (),
        .video_fb24           (),
        .video_hResMode       (),
        .video_frameindex     (),
        .loading_savestate    (1'b0),
        .SS_reset             (reset),
        .SS_DataWrite         (32'd0),
        .SS_Adr               (3'd0),
        .SS_wren_GPU          (1'b0),
        .SS_wren_Timing       (1'b0),
        .SS_rden_GPU          (1'b0),
        .SS_rden_Timing       (1'b0),
        .SS_DataRead_GPU      (),
        .SS_DataRead_Timing   (),
        .SS_Idle              (idle)
    );

    wire        ctrl_initialized;
    wire        cpu_overflow, cpu_data_error, refresh_late;
    wire [39:0] cpu_bytes_done;
    wire [15:0] cpu_debt;
    wire        sdr_activate, sdr_precharge, sdr_refresh, sdr_ctrl_valid, sdr_ctrl_ready, sdr_ctrl_write;

    generate
        if (USE_IDEAL != 0) begin : gen_ideal
            vram_ideal u_vram (
                .clk2x         (clk2x),
                .rst2x         (reset),
                .vram_rd       (vram_rd),
                .vram_we       (vram_we),
                .vram_addr     (vram_addr),
                .vram_burstcnt (vram_burstcnt),
                .vram_be       (vram_be),
                .vram_din      (vram_din),
                .vram_busy     (vram_busy),
                .vram_dout     (vram_dout),
                .vram_dout_ready(vram_dout_ready),
                .bridge_drained(bridge_drained)
            );
            assign ctrl_initialized = 1'b1;
            assign cpu_overflow     = 1'b0;
            assign cpu_data_error   = 1'b0;
            assign refresh_late     = 1'b0;
            assign cpu_bytes_done   = 40'd0;
            assign cpu_debt         = 16'd0;
            assign sdr_activate     = 1'b0;
            assign sdr_precharge    = 1'b0;
            assign sdr_refresh      = 1'b0;
            assign sdr_ctrl_valid   = 1'b0;
            assign sdr_ctrl_ready   = 1'b0;
            assign sdr_ctrl_write   = 1'b0;
        end else begin : gen_sdram
            wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
            wire [19:3] vram_req_addr;
            wire [63:0] vram_req_wdata, vram_rsp_data;
            wire [7:0]  vram_req_be;
            wire        vram_rsp_valid, vram_wr_done;

            b2_vram_bridge u_bridge (
                .clk2x         (clk2x),
                .rst2x         (reset),
                .vram_rd       (vram_rd),
                .vram_we       (vram_we),
                .vram_addr     (vram_addr),
                .vram_burstcnt (vram_burstcnt),
                .vram_be       (vram_be),
                .vram_din      (vram_din),
                .vram_busy     (vram_busy),
                .vram_dout     (vram_dout),
                .vram_dout_ready(vram_dout_ready),
                .bridge_drained(bridge_drained),
                .clk_sdr       (clk_sdr),
                .rst_sdr       (rst_sdr),
                .req_valid     (vram_req_valid),
                .req_write     (vram_req_write),
                .req_is_short  (vram_req_is_short),
                .req_addr      (vram_req_addr),
                .req_wdata     (vram_req_wdata),
                .req_be        (vram_req_be),
                .req_ready     (vram_req_ready),
                .rsp_valid     (vram_rsp_valid),
                .rsp_data      (vram_rsp_data),
                .wr_done       (vram_wr_done)
            );

            wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
            wire [23:3] cpu_req_addr;
            wire [63:0] cpu_req_wdata, cpu_rsp_data;
            wire [7:0]  cpu_req_be;
            wire        cpu_rsp_valid, cpu_wr_done;

            b2_cpu_load #(.MHZ(MHZ)) u_cpu (
                .clk_sdr       (clk_sdr),
                .rst_sdr       (rst_sdr),
                .preload_start (1'b0),
                .preload_done  (),
                .enable        (cpu_enable),
                .rate_mode     (CPU_RATE[1:0]),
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

            wire        ctrl_read_done;
            wire [25:3] ctrl_addr;
            wire [63:0] ctrl_wdata, ctrl_rdata;
            wire [7:0]  ctrl_enables;

            b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(5)) u_arb (
                .clk_sdr          (clk_sdr),
                .rst_sdr          (rst_sdr),
                .vram_req_valid   (vram_req_valid),
                .vram_req_write   (vram_req_write),
                .vram_req_is_short(vram_req_is_short),
                .vram_req_addr    (vram_req_addr),
                .vram_req_wdata   (vram_req_wdata),
                .vram_req_be      (vram_req_be),
                .vram_req_ready   (vram_req_ready),
                .vram_rsp_valid   (vram_rsp_valid),
                .vram_rsp_data    (vram_rsp_data),
                .vram_wr_done     (vram_wr_done),
                .cpu_req_valid    (cpu_req_valid),
                .cpu_req_write    (cpu_req_write),
                .cpu_req_last     (cpu_req_last),
                .cpu_req_addr     (cpu_req_addr),
                .cpu_req_wdata    (cpu_req_wdata),
                .cpu_req_be       (cpu_req_be),
                .cpu_req_ready    (cpu_req_ready),
                .cpu_rsp_valid    (cpu_rsp_valid),
                .cpu_rsp_data     (cpu_rsp_data),
                .cpu_wr_done      (cpu_wr_done),
                .ctrl_valid       (sdr_ctrl_valid),
                .ctrl_ready       (sdr_ctrl_ready),
                .ctrl_addr        (ctrl_addr),
                .ctrl_write       (sdr_ctrl_write),
                .ctrl_wdata       (ctrl_wdata),
                .ctrl_enables     (ctrl_enables),
                .ctrl_read_done   (ctrl_read_done),
                .ctrl_rdata       (ctrl_rdata),
                .ctrl_initialized (ctrl_initialized)
            );

            wire [12:0] a;
            wire [1:0]  ba, dqm;
            wire        cke, cs_n;
            wire [2:0]  command;
            wire [15:0] dq_out, dq_oe, dq_in;

            u44_controller #(.MHZ(MHZ)) u_ctrl (
                .clk            (clk_sdr),
                .rst            (rst_sdr),
                .valid          (sdr_ctrl_valid),
                .ready          (sdr_ctrl_ready),
                .addr           (ctrl_addr),
                .write          (sdr_ctrl_write),
                .wdata          (ctrl_wdata),
                .enables        (ctrl_enables),
                .done           (),
                .read_done      (ctrl_read_done),
                .rdata          (ctrl_rdata),
                .initialized    (ctrl_initialized),
                .refresh        (sdr_refresh),
                .activate       (sdr_activate),
                .precharge      (sdr_precharge),
                .refresh_late   (refresh_late),
                .max_refresh_gap(),
                .a              (a),
                .ba             (ba),
                .cke            (cke),
                .cs_n           (cs_n),
                .command        (command),
                .dqm            (dqm),
                .dq_out         (dq_out),
                .dq_oe          (dq_oe),
                .dq_in          (dq_in)
            );

            sdram_model #(.MHZ(MHZ), .FAST_PRELOAD(1)) u_sdram (
                .clk    (clk_sdr),
                .a      (a),
                .ba     (ba),
                .cke    (cke),
                .cs_n   (cs_n),
                .command(command),
                .dqm    (dqm),
                .dq_out (dq_out),
                .dq_oe  (dq_oe),
                .dq_in  (dq_in)
            );
        end
    endgenerate

    wire        measuring, seq_done;
    wire [31:0] draw_cycles, crc32_out, readback_w0, readback_w1, readback_w2;
    wire [7:0]  fields_crossed;

    b2_sequencer u_seq (
        .clk1x         (clk1x),
        .rst1x         (reset),
        .start         (seq_start),
        .mode          (MODE[3:0]),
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

    // -------------------------------------------------------------------------
    // Performance & Scanout Instrumentation
    // -------------------------------------------------------------------------
    reg [63:0] vram_busy_cycles  = 0;
    reg [63:0] vram_rd_words     = 0;
    reg [63:0] vram_wr_words     = 0;
    reg [63:0] meas_clk2x_cycles = 0;
    reg        scan_active       = 0;
    reg [7:0]  scan_rem          = 0;
    reg [31:0] scan_timer        = 0;
    reg [31:0] scanout_lines     = 0;
    reg [31:0] max_scanout_cycles= 0;
    reg        failed_gpu_error  = 0;

    always @(posedge clk2x) begin
        if (monitor_enable) begin
            if (errors !== 6'd0 && !failed_gpu_error) begin
                failed_gpu_error <= 1'b1;
                $display("FAIL_GPU_ERROR,mhz=%0d,bank_mode=%0d,mode=%0d,cpu_rate=%0d,errors=%b,draw_cycles=%0d,fields=%0d,scanout_lines=%0d,max_scanout_us=%.3f",
                         MHZ, BANK_MODE, MODE, CPU_RATE, errors, draw_cycles, fields_crossed,
                         scanout_lines, max_scanout_cycles / 67.7376);
                $finish;
            end
            if (measuring) begin
                meas_clk2x_cycles <= meas_clk2x_cycles + 64'd1;
                if (vram_busy) vram_busy_cycles <= vram_busy_cycles + 64'd1;
                if (!vram_busy && vram_we) vram_wr_words <= vram_wr_words + 64'd1;
                if (!vram_busy && vram_rd) vram_rd_words <= vram_rd_words + {56'd0, vram_burstcnt};

                if (scan_active) begin
                    scan_timer <= scan_timer + 32'd1;
                    if (vram_dout_ready) begin
                        if (scan_rem == 8'd1) begin
                            scan_active <= 1'b0;
                            if ((scan_timer + 32'd1) > max_scanout_cycles) begin
                                max_scanout_cycles <= scan_timer + 32'd1;
                            end
                        end else begin
                            scan_rem <= scan_rem - 8'd1;
                        end
                    end
                end else if (!vram_busy && vram_rd && vram_burstcnt >= 8'd64) begin
                    scanout_lines <= scanout_lines + 32'd1;
                    scan_active   <= 1'b1;
                    scan_rem      <= vram_burstcnt;
                    scan_timer    <= 32'd1;
                end
            end else begin
                scan_active <= 1'b0;
            end
        end
    end

    (* ASYNC_REG = "TRUE" *) reg meas_sdr_s1 = 0, meas_sdr_s2 = 0, meas_sdr_prev = 0;
    reg [63:0] sdr_ticks      = 0;
    reg [63:0] sdr_activates  = 0;
    reg [63:0] sdr_precharges = 0;
    reg [63:0] sdr_refreshes  = 0;
    reg [63:0] sdr_reads      = 0;
    reg [63:0] sdr_writes     = 0;
    reg [15:0] peak_cpu_debt  = 0;
    reg [39:0] cpu_bytes_start = 0, cpu_bytes_end = 0;
    time       t_meas_start = 0, t_meas_end = 0;

    always @(posedge clk_sdr) begin
        meas_sdr_s1   <= measuring;
        meas_sdr_s2   <= meas_sdr_s1;
        meas_sdr_prev <= meas_sdr_s2;

        if (!rst_sdr) begin
            if (cpu_data_error) $fatal(1, "CPU Bank 0 data error");
            if (cpu_overflow)   $fatal(1, "CPU debt overflow");
            if (refresh_late)   $fatal(1, "SDRAM refresh late");
        end

        if (meas_sdr_s2 && !meas_sdr_prev) begin
            cpu_bytes_start <= cpu_bytes_done;
            t_meas_start    <= $time;
        end
        if (!meas_sdr_s2 && meas_sdr_prev) begin
            cpu_bytes_end <= cpu_bytes_done;
            t_meas_end    <= $time;
        end

        if (meas_sdr_s2) begin
            sdr_ticks <= sdr_ticks + 64'd1;
            if (sdr_activate)  sdr_activates  <= sdr_activates + 64'd1;
            if (sdr_precharge) sdr_precharges <= sdr_precharges + 64'd1;
            if (sdr_refresh)   sdr_refreshes  <= sdr_refreshes + 64'd1;
            if (sdr_ctrl_valid && sdr_ctrl_ready) begin
                if (sdr_ctrl_write) sdr_writes <= sdr_writes + 64'd1;
                else                sdr_reads  <= sdr_reads + 64'd1;
            end
            if (cpu_debt > peak_cpu_debt) peak_cpu_debt <= cpu_debt;
        end
    end

    initial begin
        #2000;
        @(posedge clk1x);
        reset <= 1'b0;
        @(posedge clk_sdr);
        rst_sdr <= 1'b0;
        wait(ctrl_initialized === 1'b1);
        if (USE_IDEAL != 0) begin
            #120000; // Match u44_controller 120 us SDRAM power-up so interlaced field parity aligns
        end
        repeat (20) @(posedge clk1x);
        monitor_enable = 1'b1;
        if (USE_IDEAL == 0 && CPU_RATE != 0) begin
            @(posedge clk_sdr);
            cpu_enable = 1'b1;
        end
        seq_start = 1'b1;
        wait(seq_done === 1'b1);
        repeat (20) @(posedge clk1x);
        begin : report_blk
            real draw_ms, window_ms, cpu_mb_s, busy_pct;
            draw_ms   = draw_cycles / 67737.6;
            window_ms = (t_meas_end > t_meas_start) ? ((t_meas_end - t_meas_start) / 1000000.0) : draw_ms;
            cpu_mb_s  = (USE_IDEAL == 0 && CPU_RATE != 0 && window_ms > 0.0) ? ((cpu_bytes_end - cpu_bytes_start) / (window_ms * 1000.0)) : 0.0;
            busy_pct  = (meas_clk2x_cycles > 0) ? (100.0 * vram_busy_cycles / meas_clk2x_cycles) : 0.0;
            $display("PASS_PERF,ideal=%0d,mhz=%0d,bank_mode=%0d,mode=%0d,cpu_rate=%0d,crc=%08h,draw_cycles=%0d,draw_ms=%.4f,fields=%0d,cpu_MB_s=%.3f,peak_debt=%0d,vram_busy_pct=%.2f,scanout_lines=%0d,max_scanout_us=%.3f,activates=%0d,precharges=%0d,refreshes=%0d,sdr_reads=%0d,sdr_writes=%0d",
                     USE_IDEAL, MHZ, BANK_MODE, MODE, CPU_RATE, crc32_out,
                     draw_cycles, draw_ms, fields_crossed, cpu_mb_s, peak_cpu_debt,
                     busy_pct, scanout_lines, max_scanout_cycles / 67.7376,
                     sdr_activates, sdr_precharges, sdr_refreshes, sdr_reads, sdr_writes);
        end
        $finish;
    end

    initial begin
        #200000000; // 200 ms timeout
        $fatal(1, "gpu_perf_tb timeout");
    end
endmodule
