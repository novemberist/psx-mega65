// Phase B3.1 Native RGB pre-scaler XSim verification testbench.
// Connects PSX gpu -> b2_vram_bridge -> b2_arbiter (BANK_MODE=3) -> u44_controller (110 MHz)
// + b2_cpu_load (32 or 48 MB/s) + b3_video_tap on clkvid (53.693 MHz).
// SCENARIO:
//   0 = 240p (320x240, 32 MB/s CPU), 3 steady frames
//   1 = 480i (640x480i interlace, 48 MB/s CPU), 4 steady fields (2 even + 2 odd)
//   2 = Dynamic mode switch 240p -> 480i -> 240p (48 MB/s CPU)
`timescale 1ns/1ps
module b3_rgb_tb #(
    parameter integer MHZ       = 110,
    parameter integer BANK_MODE = 3,
    parameter integer SCENARIO  = 0,
    parameter integer CPU_RATE  = 1,
    parameter integer USE_IDEAL = 0
);
    // Exact 2:1 clk2x / clk1x with zero delta skew
    localparam realtime CLK2X_HALF_NS = 7.381;
    reg clk2x = 0;
    reg clk1x = 0;
    always #(CLK2X_HALF_NS) begin
        clk2x = ~clk2x;
        if (clk2x) clk1x = ~clk1x;
    end

    reg clkvid = 0;
    always #9.312170 clkvid = ~clkvid; // 53.693 MHz NTSC

    reg toggle = 0, toggle_latched = 0, clk2x_index = 0;
    always @(posedge clk1x) toggle <= ~toggle;
    always @(posedge clk2x) begin
        toggle_latched <= toggle;
        clk2x_index    <= ~(toggle_latched ^ toggle);
    end

    // Independent 110 MHz SDRAM clock with deliberate phase offset
    reg clk_sdr = 0;
    localparam real SDR_HALF_NS = (MHZ == 110) ? 4.545455 : 5.0;
    initial begin
        #1.37;
        forever #(SDR_HALF_NS) clk_sdr = ~clk_sdr;
    end

    reg reset         = 1;
    reg rst_sdr       = 1;
    reg rst_vid       = 1;
    reg cpu_enable    = 0;
    reg monitor_en    = 0;
    reg video_enable  = 0;

    reg  [3:0]  bus_addr       = 0;
    reg         bus_read       = 0;
    reg         bus_write      = 0;
    reg  [31:0] bus_data_write = 0;
    wire [31:0] bus_data_read;
    wire        bus_stall, irq_vblank, irq_gpu, idle;
    wire [5:0]  errors;

    wire        vram_busy, vram_dout_ready;
    wire [63:0] vram_dout, vram_din;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire        vram_we, vram_rd;
    wire        bridge_drained;

    wire        video_ce, video_hsync, video_vsync, video_hblank, video_vblank;
    wire        video_interlace, video_pal;
    wire [7:0]  video_r, video_g, video_b;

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
        .video_hsync          (video_hsync),
        .video_vsync          (video_vsync),
        .video_hblank         (video_hblank),
        .video_vblank         (video_vblank),
        .video_interlace      (video_interlace),
        .video_isPal          (video_pal),
        .export_gtm           (),
        .video_ce             (video_ce),
        .video_r              (video_r),
        .video_g              (video_g),
        .video_b              (video_b),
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
        end else begin : gen_sdram
            wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
            wire [19:3] vram_req_addr;
            wire [63:0] vram_req_wdata, vram_rsp_data;
            wire [7:0]  vram_req_be;
            wire        vram_rsp_valid, vram_wr_done;

            b2_vram_bridge u_bridge (
                .clk2x          (clk2x),
                .rst2x          (reset),
                .vram_rd        (vram_rd),
                .vram_we        (vram_we),
                .vram_addr      (vram_addr),
                .vram_burstcnt  (vram_burstcnt),
                .vram_be        (vram_be),
                .vram_din       (vram_din),
                .vram_busy      (vram_busy),
                .vram_dout      (vram_dout),
                .vram_dout_ready(vram_dout_ready),
                .bridge_drained (bridge_drained),
                .clk_sdr        (clk_sdr),
                .rst_sdr        (rst_sdr),
                .req_valid      (vram_req_valid),
                .req_write      (vram_req_write),
                .req_is_short   (vram_req_is_short),
                .req_addr       (vram_req_addr),
                .req_wdata      (vram_req_wdata),
                .req_be         (vram_req_be),
                .req_ready      (vram_req_ready),
                .rsp_valid      (vram_rsp_valid),
                .rsp_data       (vram_rsp_data),
                .wr_done        (vram_wr_done)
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

            wire        ctrl_valid, ctrl_ready, ctrl_write, ctrl_read_done;
            wire [25:3] ctrl_addr;
            wire [63:0] ctrl_wdata, ctrl_rdata;
            wire [7:0]  ctrl_enables;

            b2_arbiter #(.BANK_MODE(BANK_MODE), .CPU_QUOTA(5)) u_arbiter (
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
                .ctrl_valid       (ctrl_valid),
                .ctrl_ready       (ctrl_ready),
                .ctrl_addr        (ctrl_addr),
                .ctrl_write       (ctrl_write),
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
                .valid          (ctrl_valid),
                .ready          (ctrl_ready),
                .addr           (ctrl_addr),
                .write          (ctrl_write),
                .wdata          (ctrl_wdata),
                .enables        (ctrl_enables),
                .done           (),
                .read_done      (ctrl_read_done),
                .rdata          (ctrl_rdata),
                .initialized    (ctrl_initialized),
                .refresh        (),
                .activate       (),
                .precharge      (),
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
                .clk     (clk_sdr),
                .a       (a),
                .ba      (ba),
                .cke     (cke),
                .cs_n    (cs_n),
                .command (command),
                .dqm     (dqm),
                .dq_out  (dq_out),
                .dq_oe   (dq_oe),
                .dq_in   (dq_in)
            );
        end
    endgenerate

    wire        frame_valid, frame_field, frame_pal;
    wire [15:0] frame_count, frame_h_offset;
    wire [31:0] frame_crc32, frame_pixels, frame_vsync_clks;
    wire [11:0] frame_lines, frame_line_min_px, frame_line_max_px;

    b3_video_tap u_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_vid),
        .video_ce         (video_ce),
        .video_hsync      (video_hsync),
        .video_vsync      (video_vsync),
        .video_hblank     (video_hblank),
        .video_vblank     (video_vblank),
        .video_interlace  (video_interlace),
        .video_pal        (video_pal),
        .video_r          (video_r),
        .video_g          (video_g),
        .video_b          (video_b),
        .frame_valid      (frame_valid),
        .frame_count      (frame_count),
        .frame_crc32      (frame_crc32),
        .frame_pixels     (frame_pixels),
        .frame_lines      (frame_lines),
        .frame_line_min_px(frame_line_min_px),
        .frame_line_max_px(frame_line_max_px),
        .frame_field      (frame_field),
        .frame_pal        (frame_pal),
        .frame_vsync_clks (frame_vsync_clks),
        .frame_h_offset   (frame_h_offset)
    );

    // Scanout latency monitor & error checks
    reg        scan_active = 0;
    reg [7:0]  scan_rem = 0;
    reg [31:0] scan_timer = 0, scanout_lines = 0, max_scanout_cycles = 0;
    reg [15:0] peak_cpu_debt = 0;

    always @(posedge clk2x) begin
        if (monitor_en) begin
            if (errors !== 6'd0) begin
                $fatal(1, "GPU error bits asserted: %b", errors);
            end
            if (video_enable) begin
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

    always @(posedge clk_sdr) begin
        if (!rst_sdr) begin
            if (cpu_data_error) $fatal(1, "CPU Bank 0 data error");
            if (cpu_overflow)   $fatal(1, "CPU debt overflow");
            if (refresh_late)   $fatal(1, "SDRAM refresh late");
            if (cpu_enable && cpu_debt > peak_cpu_debt) peak_cpu_debt <= cpu_debt;
        end
    end

    task automatic gpu_send(input is_gp1, input [31:0] word);
        begin
            @(posedge clk1x);
            bus_addr       <= is_gp1 ? 4'd4 : 4'd0;
            bus_data_write <= word;
            bus_write      <= 1'b1;
            @(posedge clk1x);
            bus_write      <= 1'b0;
            @(posedge clk1x);
        end
    endtask

    task automatic draw_rect(input [15:0] x, input [15:0] y, input [15:0] w, input [15:0] h, input [23:0] bgr);
        begin
            gpu_send(1'b0, {8'h60, bgr});
            gpu_send(1'b0, {y, x});
            gpu_send(1'b0, {h, w});
        end
    endtask

    task automatic wait_idle;
        begin
            repeat (24) @(posedge clk1x);
            wait(idle === 1'b1 && bridge_drained === 1'b1);
            repeat (8) @(posedge clk1x);
        end
    endtask

    task automatic init_scene;
        integer r;
        begin
            gpu_send(1'b1, 32'h00000000); // Soft reset
            repeat (40) @(posedge clk1x);
            gpu_send(1'b1, 32'h03000001); // Display off
            gpu_send(1'b0, 32'hE3000000); // Draw TL (0,0)
            gpu_send(1'b0, 32'hE40FF3FF); // Draw BR (1023,511)
            gpu_send(1'b0, 32'hE5000000); // Draw offset (0,0)

            // Fill 640x480 background with distinct R=16, G=32, B=48
            gpu_send(1'b0, 32'h02302010);
            gpu_send(1'b0, 32'h00000000);
            gpu_send(1'b0, 32'h01E00280);
            wait_idle();

            // Draw distinct colored quadrants inside 320x240 and 640x480
            draw_rect(16'd16,  16'd16,  16'd128, 16'd96,  24'h0000F8); // Red
            draw_rect(16'd160, 16'd16,  16'd128, 16'd96,  24'h00F800); // Green
            draw_rect(16'd16,  16'd128, 16'd128, 16'd96,  24'hF80000); // Blue
            draw_rect(16'd160, 16'd128, 16'd128, 16'd96,  24'hF88020); // Light blue-amber
            draw_rect(16'd352, 16'd16,  16'd256, 16'd192, 24'hF800F8); // Magenta (480i right)
            draw_rect(16'd352, 16'd256, 16'd256, 16'd192, 24'h00F8F8); // Yellow (480i bottom-right)
            draw_rect(16'd32,  16'd256, 16'd256, 16'd192, 24'hF8F800); // Cyan (480i bottom-left)
            wait_idle();

            // Draw 1px horizontal stripes on EVEN rows y=20..50 and ODD rows y=131..161
            // so Even and Odd fields in 480i have distinct CRCs.
            for (r = 0; r < 16; r = r + 1) begin
                draw_rect(16'd24, 16'(20 + r * 2), 16'd272, 16'd1, 24'h00B0F8);
                draw_rect(16'd24, 16'(131 + r * 2), 16'd272, 16'd1, 24'hF8F820);
            end
            wait_idle();

            // Configure GP1 display window
            gpu_send(1'b1, 32'h05000000);
            gpu_send(1'b1, 32'h06C60260);
            gpu_send(1'b1, 32'h07040010);
        end
    endtask

    task automatic wait_and_log_frame(
        output [31:0] out_crc,
        output [31:0] out_px,
        output [11:0] out_lines,
        output [11:0] out_minw,
        output [11:0] out_maxw,
        output        out_fl,
        output [15:0] out_hoff
    );
        begin
            @(posedge clkvid);
            while (frame_valid !== 1'b1) @(posedge clkvid);
            out_crc   = frame_crc32;
            out_px    = frame_pixels;
            out_lines = frame_lines;
            out_minw  = frame_line_min_px;
            out_maxw  = frame_line_max_px;
            out_fl    = frame_field;
            out_hoff  = frame_h_offset;
            $display("FRAME,scen=%0d,ideal=%0d,cnt=%0d,crc=%08h,px=%0d,lines=%0d,minw=%0d,maxw=%0d,field=%0d,pal=%0d,vs_clks=%0d,h_off=%0d",
                     SCENARIO, USE_IDEAL, frame_count, frame_crc32, frame_pixels, frame_lines,
                     frame_line_min_px, frame_line_max_px, frame_field, frame_pal, frame_vsync_clks, frame_h_offset);
        end
    endtask

    reg [39:0] cpu_bytes_start = 0;
    time       t_meas_start = 0;

    initial begin
        #2000;
        @(posedge clk1x);
        reset <= 1'b0;
        @(posedge clk_sdr);
        rst_sdr <= 1'b0;
        @(posedge clkvid);
        rst_vid <= 1'b0;

        wait(ctrl_initialized === 1'b1);
        if (USE_IDEAL != 0) #120000;

        repeat (20) @(posedge clk1x);
        monitor_en = 1'b1;
        if (USE_IDEAL == 0 && CPU_RATE != 0) begin
            @(posedge clk_sdr);
            cpu_bytes_start = cpu_bytes_done;
            t_meas_start    = $time;
            cpu_enable      = 1'b1;
        end else begin
            t_meas_start    = $time;
        end

        init_scene();

        begin : run_scen
            reg [31:0] c0, c1, c2, c3, cref_240p, ceven, codd, px;
            reg [11:0] lns, minw, maxw;
            reg        fl, fl_prev;
            reg [15:0] hoff, hoff_prev;
            integer    k;
            real       elapsed_ms, cpu_mb_s, max_scan_us;

            if (SCENARIO == 0) begin
                // 240p (320x240)
                gpu_send(1'b1, 32'h08000001);
                gpu_send(1'b1, 32'h03000000);
                video_enable = 1'b1;
                // Skip startup partial frame until we see first full 320x240 frame, then verify 3 frames
                wait_and_log_frame(c0, px, lns, minw, maxw, fl, hoff); // frame 1 (enable mid-frame)
                for (k = 0; k < 3; k = k + 1) begin
                    wait_and_log_frame(c1, px, lns, minw, maxw, fl, hoff);
                    if (lns !== 12'd240 || minw !== 12'd320 || maxw !== 12'd320 || px !== 32'd76800 || fl !== 1'b0) begin
                        $fatal(1, "Scen0 geometry mismatch: lns=%0d minw=%0d maxw=%0d px=%0d fl=%0d", lns, minw, maxw, px, fl);
                    end
                    if (k == 0) c0 = c1;
                    else if (c1 !== c0) $fatal(1, "Scen0 frame CRC unstable: %08h != %08h", c1, c0);
                end
                cref_240p = c0;
            end else if (SCENARIO == 1) begin
                // 480i (640x480i)
                gpu_send(1'b1, 32'h08000037);
                gpu_send(1'b1, 32'h03000000);
                video_enable = 1'b1;
                wait_and_log_frame(c0, px, lns, minw, maxw, fl, hoff); // startup partial frame
                for (k = 0; k < 4; k = k + 1) begin
                    wait_and_log_frame(c1, px, lns, minw, maxw, fl, hoff);
                    if (lns !== 12'd240 || minw !== 12'd640 || maxw !== 12'd640 || px !== 32'd153600) begin
                        $fatal(1, "Scen1 geometry mismatch: lns=%0d minw=%0d maxw=%0d px=%0d", lns, minw, maxw, px);
                    end
                    if (k == 0) begin
                        fl_prev   = fl;
                        hoff_prev = hoff;
                        if (fl == 1'b0) ceven = c1;
                        else            codd  = c1;
                    end else begin
                        if (fl === fl_prev) $fatal(1, "Scen1 field failed to toggle: %0d", fl);
                        if ((hoff > 16'd100) === (hoff_prev > 16'd100)) begin
                            $fatal(1, "Scen1 hsync half-line offset failed to toggle: %0d vs %0d", hoff, hoff_prev);
                        end
                        fl_prev   = fl;
                        hoff_prev = hoff;
                        if (k == 1) begin
                            if (fl == 1'b0) ceven = c1;
                            else            codd  = c1;
                        end else begin
                            if (fl == 1'b0 && c1 !== ceven) $fatal(1, "Scen1 even CRC mismatch: %08h != %08h", c1, ceven);
                            if (fl == 1'b1 && c1 !== codd)  $fatal(1, "Scen1 odd CRC mismatch: %08h != %08h", c1, codd);
                        end
                    end
                end
                if (ceven === codd) $fatal(1, "Scen1 even and odd CRCs unexpectedly identical: %08h", ceven);
            end else begin
                // SCENARIO == 2: Dynamic 240p -> 480i -> 240p mode switch
                gpu_send(1'b1, 32'h08000001);
                gpu_send(1'b1, 32'h03000000);
                video_enable = 1'b1;
                wait_and_log_frame(c0, px, lns, minw, maxw, fl, hoff); // startup
                wait_and_log_frame(cref_240p, px, lns, minw, maxw, fl, hoff);
                if (lns !== 12'd240 || minw !== 12'd320 || maxw !== 12'd320 || fl !== 1'b0) $fatal(1, "Scen2 phase1 fail");
                wait_and_log_frame(c1, px, lns, minw, maxw, fl, hoff);
                if (c1 !== cref_240p) $fatal(1, "Scen2 phase1 CRC unstable");

                // Switch to 480i during VBlank
                @(posedge irq_vblank);
                gpu_send(1'b1, 32'h08000037);
                wait_and_log_frame(c0, px, lns, minw, maxw, fl, hoff); // transition field
                for (k = 0; k < 3; k = k + 1) begin
                    wait_and_log_frame(c1, px, lns, minw, maxw, fl, hoff);
                    if (lns !== 12'd240 || minw !== 12'd640 || maxw !== 12'd640) $fatal(1, "Scen2 phase2 480i fail");
                    if (k > 0 && fl === fl_prev) $fatal(1, "Scen2 phase2 interlace field failed to toggle");
                    fl_prev = fl;
                end

                // Switch back to 240p during VBlank
                @(posedge irq_vblank);
                gpu_send(1'b1, 32'h08000001);
                wait_and_log_frame(c0, px, lns, minw, maxw, fl, hoff); // transition frame
                for (k = 0; k < 2; k = k + 1) begin
                    wait_and_log_frame(c1, px, lns, minw, maxw, fl, hoff);
                    if (lns !== 12'd240 || minw !== 12'd320 || maxw !== 12'd320 || fl !== 1'b0) begin
                        $fatal(1, "Scen2 phase3 240p geometry fail");
                    end
                    if (c1 !== cref_240p) begin
                        $fatal(1, "Scen2 phase3 recovery CRC mismatch: %08h != %08h", c1, cref_240p);
                    end
                end
            end

            elapsed_ms  = ($time - t_meas_start) / 1000000.0;
            cpu_mb_s    = (USE_IDEAL == 0 && CPU_RATE != 0 && elapsed_ms > 0.0)
                          ? ((cpu_bytes_done - cpu_bytes_start) / (elapsed_ms * 1000.0)) : 0.0;
            max_scan_us = max_scanout_cycles / 67.7376;
            cpu_enable  = 1'b0;
            repeat (10) @(posedge clk1x);

            if (USE_IDEAL == 0) begin
                if (CPU_RATE == 1 && cpu_mb_s < 31.68) $fatal(1, "CPU 32MB/s miss: %.3f", cpu_mb_s);
                if (CPU_RATE == 2 && cpu_mb_s < 47.52) $fatal(1, "CPU 48MB/s miss: %.3f", cpu_mb_s);
                if (scanout_lines > 0 && max_scan_us >= 63.555) $fatal(1, "Scanout deadline miss: %.3f", max_scan_us);
            end

            if (SCENARIO == 1) begin
                $display("PASS_RGB,scen=%0d,ideal=%0d,mhz=%0d,bank_mode=%0d,cpu_rate=%0d,crc_even=%08h,crc_odd=%08h,cpu_MB_s=%.3f,peak_debt=%0d,scanout_lines=%0d,max_scanout_us=%.3f",
                         SCENARIO, USE_IDEAL, MHZ, BANK_MODE, CPU_RATE, ceven, codd, cpu_mb_s, peak_cpu_debt, scanout_lines, max_scan_us);
            end else begin
                $display("PASS_RGB,scen=%0d,ideal=%0d,mhz=%0d,bank_mode=%0d,cpu_rate=%0d,crc=%08h,cpu_MB_s=%.3f,peak_debt=%0d,scanout_lines=%0d,max_scanout_us=%.3f",
                         SCENARIO, USE_IDEAL, MHZ, BANK_MODE, CPU_RATE, cref_240p, cpu_mb_s, peak_cpu_debt, scanout_lines, max_scan_us);
            end
        end
        $finish;
    end

    initial begin
        #300000000;
        $fatal(1, "b3_rgb_tb timeout");
    end
endmodule
