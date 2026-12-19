// Phase B3.2 M2M ascal + HyperRAM scaler testbench.
// Drives PSX-exact RGB timing (240p=320x240, 480i=640x480i, and 240p->480i->240p mode switch)
// into b3_scaler_wrapper -> hyperram_avm_model and verifies 720p60 HDMI output & HyperRAM bandwidth.
// SCENARIO:
//   0 = 240p (320x240), FMT=01 (24bpp)
//   1 = 480i (640x480i), FMT=01 (24bpp)
//   2 = 480i (640x480i), FMT=00 (16bpp)
//   3 = mode_switch (240p -> 480i -> 240p), FMT=01 (24bpp)
`timescale 1ns/1ps
module b3_scaler_tb #(
    parameter integer SCENARIO = 0
);
    // Clocks: PSX vid = 53.693 MHz, HyperRAM = 100 MHz, HDMI 720p60 = 74.25 MHz
    reg clkvid = 0;
    always #9.312170 clkvid = ~clkvid;

    reg hr_clk = 0;
    always #5.000 hr_clk = ~hr_clk;

    reg hdmi_clk = 0;
    always #6.734007 hdmi_clk = ~hdmi_clk;

    reg rst_vid = 1;
    reg hr_rst  = 1;
    reg reset_n = 0;

    wire [1:0] scaler_fmt = (SCENARIO == 2) ? 2'b00 : 2'b01;
    wire [4:0] scaler_mode = 5'b01001; // Bilinear + triple buffering

    // PSX behavioral RGB video source matching gpu_videoout_async.vhd timing:
    // htotal=3413 clkvid cycles, active=2560 clkvid cycles (div 8 = 320px, div 4 = 640px)
    // vtotal=262 (240p) or 262/263 alternating with half-line VSync (480i)
    reg        mode_480i = (SCENARIO == 1 || SCENARIO == 2);
    reg        field_fl  = 0;
    reg [11:0] hcnt = 0;
    reg [8:0]  vcnt = 0;
    reg        video_ce = 0;
    reg        video_hs = 0, video_vs = 0, video_hb = 1, video_vb = 1;
    reg [7:0]  video_r = 0, video_g = 0, video_b = 0;

    wire [11:0] vtotal_cur = (mode_480i && !field_fl) ? 12'd263 : 12'd262;
    wire        hsync_on   = (hcnt >= 12'd32 && hcnt < 12'd284);
    wire        hactive    = (hcnt >= 12'd608 && hcnt < 12'd3168);
    wire        vactive    = (vcnt >= 9'd16 && vcnt < 9'd256);

    always @(posedge clkvid) begin
        if (rst_vid) begin
            hcnt      <= 12'd0;
            vcnt      <= 9'd0;
            field_fl  <= 1'b0;
            video_ce  <= 1'b0;
            video_hs  <= 1'b0;
            video_vs  <= 1'b0;
            video_hb  <= 1'b1;
            video_vb  <= 1'b1;
            video_r   <= 8'd0;
            video_g   <= 8'd0;
            video_b   <= 8'd0;
        end else begin
            if (hcnt == 12'd3412) begin
                hcnt <= 12'd0;
                if (vcnt == vtotal_cur - 9'd1) begin
                    vcnt     <= 9'd0;
                    field_fl <= mode_480i ? ~field_fl : 1'b0;
                end else begin
                    vcnt <= vcnt + 9'd1;
                end
            end else begin
                hcnt <= hcnt + 12'd1;
            end

            // Clock enable: /4 in 640px (480i), /8 in 320px (240p)
            video_ce <= mode_480i ? (hcnt[1:0] == 2'd0) : (hcnt[2:0] == 3'd0);
            video_hs <= hsync_on;
            video_hb <= !hactive;
            video_vb <= !vactive;

            // Place VSync cleanly inside vblank (vcnt=2..4; vactive is vcnt=16..255)
            if (mode_480i && !field_fl) begin
                video_vs <= ((vcnt == 9'd2 && hcnt >= 12'd1738) || (vcnt == 9'd3) || (vcnt == 9'd4) || (vcnt == 9'd5 && hcnt < 12'd1738));
            end else begin
                video_vs <= (vcnt >= 9'd2 && vcnt < 9'd5);
            end

            if (hactive && vactive) begin : pix_gen
                integer px, py;
                px = (hcnt - 12'd608) >> (mode_480i ? 2 : 3);
                py = (vcnt - 9'd16);
                if (mode_480i) begin
                    // Distinct quadrant colors + even/odd field markers in outer top/bottom bands
                    if (py >= 4 && py < 12 && !field_fl) begin
                        {video_r, video_g, video_b} <= {8'hF8, 8'hB0, 8'h10};
                    end else if (py >= 228 && py < 236 && field_fl) begin
                        {video_r, video_g, video_b} <= {8'h20, 8'hF8, 8'hF8};
                    end else if (py < 120 && px < 320) begin
                        {video_r, video_g, video_b} <= {8'hF8, 8'h10, 8'h10}; // Red TL
                    end else if (py < 120 && px >= 320) begin
                        {video_r, video_g, video_b} <= {8'h10, 8'hF8, 8'h10}; // Green TR
                    end else if (py >= 120 && px < 320) begin
                        {video_r, video_g, video_b} <= {8'h10, 8'h10, 8'hF8}; // Blue BL
                    end else begin
                        {video_r, video_g, video_b} <= {8'hF8, 8'hF8, 8'h10}; // Yellow BR
                    end
                end else begin
                    if (py < 120 && px < 160) begin
                        {video_r, video_g, video_b} <= {8'hF8, 8'h10, 8'h10};
                    end else if (py < 120 && px >= 160) begin
                        {video_r, video_g, video_b} <= {8'h10, 8'hF8, 8'h10};
                    end else if (py >= 120 && px < 160) begin
                        {video_r, video_g, video_b} <= {8'h10, 8'h10, 8'hF8};
                    end else begin
                        {video_r, video_g, video_b} <= {8'hF8, 8'hF8, 8'h10};
                    end
                end
            end else begin
                {video_r, video_g, video_b} <= 24'h000000;
            end
        end
    end

    wire        in_frame_valid, in_frame_field, in_frame_pal;
    wire [15:0] in_frame_count, in_h_offset;
    wire [31:0] in_frame_crc, in_frame_pixels, in_vs_clks;
    wire [11:0] in_frame_lines, in_min_w, in_max_w;

    b3_video_tap u_in_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_vid),
        .video_ce         (video_ce),
        .video_hsync      (video_hs),
        .video_vsync      (video_vs),
        .video_hblank     (video_hb),
        .video_vblank     (video_vb),
        .video_interlace  (mode_480i ? field_fl : 1'b0),
        .video_pal        (1'b0),
        .video_r          (video_r),
        .video_g          (video_g),
        .video_b          (video_b),
        .frame_valid      (in_frame_valid),
        .frame_count      (in_frame_count),
        .frame_crc32      (in_frame_crc),
        .frame_pixels     (in_frame_pixels),
        .frame_lines      (in_frame_lines),
        .frame_line_min_px(in_min_w),
        .frame_line_max_px(in_max_w),
        .frame_field      (in_frame_field),
        .frame_pal        (in_frame_pal),
        .frame_vsync_clks (in_vs_clks),
        .frame_h_offset   (in_h_offset)
    );

    wire [11:0] i_hdmax, i_vdmax;
    wire [7:0]  hdmi_r, hdmi_g, hdmi_b;
    wire        hdmi_hs, hdmi_vs, hdmi_de, hdmi_vbl;

    wire        hr_write, hr_read, hr_readdatavalid, hr_waitrequest;
    wire [21:0] hr_address;
    wire [15:0] hr_writedata, hr_readdata;
    wire [1:0]  hr_byteenable;
    wire [7:0]  hr_burstcount;

    b3_scaler_wrapper u_dut (
        .video_clk_i       (clkvid),
        .video_ce_i        (video_ce),
        .video_r_i         (video_r),
        .video_g_i         (video_g),
        .video_b_i         (video_b),
        .video_hs_i        (video_hs),
        .video_vs_i        (video_vs),
        .video_fl_i        (mode_480i ? field_fl : 1'b0),
        .video_de_i        (!(video_hb || video_vb)),
        .reset_n_i         (reset_n),
        .scaler_mode_i     (scaler_mode),
        .scaler_fmt_i      (scaler_fmt),
        .i_hdmax_o         (i_hdmax),
        .i_vdmax_o         (i_vdmax),
        .hdmi_clk_i        (hdmi_clk),
        .hdmi_r_o          (hdmi_r),
        .hdmi_g_o          (hdmi_g),
        .hdmi_b_o          (hdmi_b),
        .hdmi_hs_o         (hdmi_hs),
        .hdmi_vs_o         (hdmi_vs),
        .hdmi_de_o         (hdmi_de),
        .hdmi_vbl_o        (hdmi_vbl),
        .hr_clk_i          (hr_clk),
        .hr_rst_i          (hr_rst),
        .hr_write_o        (hr_write),
        .hr_read_o         (hr_read),
        .hr_address_o      (hr_address),
        .hr_writedata_o    (hr_writedata),
        .hr_byteenable_o   (hr_byteenable),
        .hr_burstcount_o   (hr_burstcount),
        .hr_readdata_i     (hr_readdata),
        .hr_readdatavalid_i(hr_readdatavalid),
        .hr_waitrequest_i  (hr_waitrequest)
    );

    wire [63:0] stat_wr_words, stat_rd_words;
    wire [31:0] stat_peak_wait;
    wire [7:0]  stat_max_burst;

    hyperram_avm_model u_hr (
        .clk               (hr_clk),
        .rst               (hr_rst),
        .avm_write         (hr_write),
        .avm_read          (hr_read),
        .avm_address       (hr_address),
        .avm_writedata     (hr_writedata),
        .avm_byteenable    (hr_byteenable),
        .avm_burstcount    (hr_burstcount),
        .avm_readdata      (hr_readdata),
        .avm_readdatavalid (hr_readdatavalid),
        .avm_waitrequest   (hr_waitrequest),
        .stat_wr_words     (stat_wr_words),
        .stat_rd_words     (stat_rd_words),
        .stat_peak_wait    (stat_peak_wait),
        .stat_max_burst    (stat_max_burst)
    );

    // Sync i_hdmax, i_vdmax and track HDMI output frame integrity on hdmi_clk
    reg        hdmi_prev_vs = 0, hdmi_prev_de = 0;
    reg [15:0] out_frame_cnt = 0;
    reg [31:0] out_act_px = 0, out_nonblack = 0, out_line_px = 0, out_lines = 0;
    reg [31:0] out_red_tl = 0, out_green_tr = 0, out_blue_bl = 0, out_yellow_br = 0;
    reg [31:0] cur_x = 0, cur_y = 0;
    reg        out_frame_valid = 0;
    reg [31:0] lat_act_px = 0, lat_lines = 0, lat_nonblack = 0;
    reg [31:0] lat_red_tl = 0, lat_green_tr = 0, lat_blue_bl = 0, lat_yellow_br = 0;
    reg [11:0] lat_hdmax = 0, lat_vdmax = 0;
    reg [11:0] lat_ihsize = 0, lat_ivsize = 0;
    reg [1:0]  lat_ibuf0 = 0, lat_obuf0 = 0;
    reg        lat_i_inter = 0;

    always @(posedge hdmi_clk) begin
        if (!reset_n) begin
            hdmi_prev_vs    <= 1'b0;
            hdmi_prev_de    <= 1'b0;
            out_frame_cnt   <= 16'd0;
            out_act_px      <= 32'd0;
            out_nonblack    <= 32'd0;
            out_line_px     <= 32'd0;
            out_lines       <= 32'd0;
            out_red_tl      <= 32'd0;
            out_green_tr    <= 32'd0;
            out_blue_bl     <= 32'd0;
            out_yellow_br   <= 32'd0;
            cur_x           <= 32'd0;
            cur_y           <= 32'd0;
            out_frame_valid <= 1'b0;
        end else begin
            hdmi_prev_vs    <= hdmi_vs;
            hdmi_prev_de    <= hdmi_de;
            out_frame_valid <= 1'b0;

            if (hdmi_de) begin
                out_act_px  <= out_act_px + 32'd1;
                out_line_px <= out_line_px + 32'd1;
                if (hdmi_r > 8'd8 || hdmi_g > 8'd8 || hdmi_b > 8'd8) begin
                    out_nonblack <= out_nonblack + 32'd1;
                end
                // Sample inside the 4 centered 4:3 quadrants (x in 160..1119, y in 0..719)
                if (cur_x >= 32'd240 && cur_x < 32'd560 && cur_y >= 32'd80 && cur_y < 32'd280 && hdmi_r > 8'd180 && hdmi_g < 8'd80) begin
                    out_red_tl <= out_red_tl + 32'd1;
                end
                if (cur_x >= 32'd720 && cur_x < 32'd1040 && cur_y >= 32'd80 && cur_y < 32'd280 && hdmi_g > 8'd180 && hdmi_r < 8'd80) begin
                    out_green_tr <= out_green_tr + 32'd1;
                end
                if (cur_x >= 32'd240 && cur_x < 32'd560 && cur_y >= 32'd440 && cur_y < 32'd640 && hdmi_b > 8'd180 && hdmi_r < 8'd80) begin
                    out_blue_bl <= out_blue_bl + 32'd1;
                end
                if (cur_x >= 32'd720 && cur_x < 32'd1040 && cur_y >= 32'd440 && cur_y < 32'd640 && hdmi_r > 8'd180 && hdmi_g > 8'd180) begin
                    out_yellow_br <= out_yellow_br + 32'd1;
                end
                cur_x <= cur_x + 32'd1;
            end else if (hdmi_prev_de) begin
                out_lines   <= out_lines + 32'd1;
                out_line_px <= 32'd0;
                cur_x       <= 32'd0;
                cur_y       <= cur_y + 32'd1;
            end

            if (hdmi_vs && !hdmi_prev_vs) begin
                out_frame_valid <= 1'b1;
                out_frame_cnt   <= out_frame_cnt + 16'd1;
                lat_act_px      <= out_act_px;
                lat_lines       <= out_lines;
                lat_nonblack    <= out_nonblack;
                lat_red_tl      <= out_red_tl;
                lat_green_tr    <= out_green_tr;
                lat_blue_bl     <= out_blue_bl;
                lat_yellow_br   <= out_yellow_br;
                lat_hdmax       <= i_hdmax;
                lat_vdmax       <= i_vdmax;
                lat_ihsize      <= u_dut.i_ascal.o_ihsize;
                lat_ivsize      <= u_dut.i_ascal.o_ivsize;
                lat_ibuf0       <= u_dut.i_ascal.o_ibuf0;
                lat_obuf0       <= u_dut.i_ascal.o_obuf0;
                lat_i_inter     <= u_dut.i_ascal.i_inter;

                out_act_px    <= 32'd0;
                out_nonblack  <= 32'd0;
                out_lines     <= 32'd0;
                out_line_px   <= 32'd0;
                out_red_tl    <= 32'd0;
                out_green_tr  <= 32'd0;
                out_blue_bl   <= 32'd0;
                out_yellow_br <= 32'd0;
                cur_x         <= 32'd0;
                cur_y         <= 32'd0;
            end
        end
    end

    reg [63:0] wr_start = 0, rd_start = 0;
    time       t_start = 0;

    task automatic wait_out_frame;
        begin
            @(posedge hdmi_clk);
            while (out_frame_valid !== 1'b1) @(posedge hdmi_clk);
            $display("HDMI_FRAME,scen=%0d,cnt=%0d,act_px=%0d,lines=%0d,nonblack=%0d,hdmax=%0d,vdmax=%0d,ih=%0d,iv=%0d,buf=%0d/%0d,i_inter=%0d,quads=%0d/%0d/%0d/%0d",
                     SCENARIO, out_frame_cnt, lat_act_px, lat_lines, lat_nonblack,
                     lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_ibuf0, lat_obuf0, lat_i_inter,
                     lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
        end
    endtask

    initial begin
        #500;
        @(posedge clkvid); rst_vid = 1'b0;
        @(posedge hr_clk); hr_rst  = 1'b0;
        repeat (5) @(posedge hr_clk);
        reset_n = 1'b1;

        // Warm up 5 output frames (240p) or 7 output frames (480i 30Hz field pairs)
        repeat ((SCENARIO == 1 || SCENARIO == 2) ? 7 : 5) wait_out_frame();
        @(posedge hr_clk);
        wr_start = stat_wr_words;
        rd_start = stat_rd_words;
        t_start  = $time;

        if (SCENARIO == 0) begin
            repeat (3) begin
                wait_out_frame();
                if (lat_act_px !== 32'd921600 || lat_lines !== 32'd720) $fatal(1, "720p geometry fail");
                if (lat_hdmax !== 12'd319 || lat_vdmax !== 12'd239 || lat_ihsize !== 12'd320 || lat_ivsize !== 12'd240 || lat_i_inter !== 1'b0) begin
                    $fatal(1, "Scen0 detect mismatch: hd=%0d vd=%0d ih=%0d iv=%0d inter=%0d",
                           lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_i_inter);
                end
                if (lat_nonblack <= 32'd600000 ||
                    lat_red_tl <= 32'd10000 || lat_green_tr <= 32'd10000 || lat_blue_bl <= 32'd10000 || lat_yellow_br <= 32'd10000) begin
                    $fatal(1, "Scen0 content/quadrant RGB fail: nonblack=%0d quads=%0d/%0d/%0d/%0d",
                           lat_nonblack, lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
                end
            end
        end else if (SCENARIO == 1 || SCENARIO == 2) begin
            repeat (3) begin
                wait_out_frame();
                if (lat_act_px !== 32'd921600 || lat_lines !== 32'd720) $fatal(1, "720p geometry fail");
                if (lat_hdmax !== 12'd639 || lat_vdmax !== 12'd239 || lat_ihsize !== 12'd640 || lat_ivsize !== 12'd480 || lat_i_inter !== 1'b1) begin
                    $fatal(1, "480i detect mismatch: hd=%0d vd=%0d ih=%0d iv=%0d inter=%0d",
                           lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_i_inter);
                end
                if (lat_nonblack <= 32'd600000 ||
                    lat_red_tl <= 32'd10000 || lat_green_tr <= 32'd10000 || lat_blue_bl <= 32'd10000 || lat_yellow_br <= 32'd10000) begin
                    $fatal(1, "480i content/quadrant RGB fail: nonblack=%0d quads=%0d/%0d/%0d/%0d",
                           lat_nonblack, lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
                end
            end
        end else begin
            // SCENARIO 3: 240p -> 480i -> 240p dynamic switch
            repeat (2) begin
                wait_out_frame();
                if (lat_act_px !== 32'd921600 || lat_lines !== 32'd720) $fatal(1, "Scen3 phase1 720p geometry fail");
                if (lat_hdmax !== 12'd319 || lat_vdmax !== 12'd239 || lat_ihsize !== 12'd320 || lat_ivsize !== 12'd240 || lat_i_inter !== 1'b0) begin
                    $fatal(1, "Scen3 phase1 240p mismatch: hd=%0d vd=%0d ih=%0d iv=%0d inter=%0d",
                           lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_i_inter);
                end
                if (lat_red_tl <= 32'd10000 || lat_green_tr <= 32'd10000 || lat_blue_bl <= 32'd10000 || lat_yellow_br <= 32'd10000) begin
                    $fatal(1, "Scen3 phase1 quadrant RGB fail: %0d/%0d/%0d/%0d",
                           lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
                end
            end
            @(negedge video_vs);
            mode_480i = 1'b1;
            repeat (6) wait_out_frame();
            repeat (2) begin
                wait_out_frame();
                if (lat_act_px !== 32'd921600 || lat_lines !== 32'd720) $fatal(1, "Scen3 phase2 720p geometry fail");
                if (lat_hdmax !== 12'd639 || lat_vdmax !== 12'd239 || lat_ihsize !== 12'd640 || lat_ivsize !== 12'd480 || lat_i_inter !== 1'b1) begin
                    $fatal(1, "Scen3 phase2 480i mismatch: hd=%0d vd=%0d ih=%0d iv=%0d inter=%0d",
                           lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_i_inter);
                end
                if (lat_nonblack <= 32'd600000 ||
                    lat_red_tl <= 32'd10000 || lat_green_tr <= 32'd10000 || lat_blue_bl <= 32'd10000 || lat_yellow_br <= 32'd10000) begin
                    $fatal(1, "Scen3 phase2 content/quadrant RGB fail: nonblack=%0d quads=%0d/%0d/%0d/%0d",
                           lat_nonblack, lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
                end
            end
            @(negedge video_vs);
            mode_480i = 1'b0;
            // Allow 7 frames (~117ms) so ascal i_intercnt (3 VSyncs) and triple buffer flush return to progressive mode
            repeat (7) wait_out_frame();
            repeat (2) begin
                wait_out_frame();
                if (lat_act_px !== 32'd921600 || lat_lines !== 32'd720) $fatal(1, "Scen3 phase3 720p geometry fail");
                if (lat_hdmax !== 12'd319 || lat_vdmax !== 12'd239 || lat_ihsize !== 12'd320 || lat_ivsize !== 12'd240 || lat_i_inter !== 1'b0) begin
                    $fatal(1, "Scen3 phase3 240p recovery mismatch: hd=%0d vd=%0d ih=%0d iv=%0d inter=%0d",
                           lat_hdmax, lat_vdmax, lat_ihsize, lat_ivsize, lat_i_inter);
                end
                if (lat_nonblack <= 32'd600000 ||
                    lat_red_tl <= 32'd10000 || lat_green_tr <= 32'd10000 || lat_blue_bl <= 32'd10000 || lat_yellow_br <= 32'd10000) begin
                    $fatal(1, "Scen3 phase3 content/quadrant RGB fail: nonblack=%0d quads=%0d/%0d/%0d/%0d",
                           lat_nonblack, lat_red_tl, lat_green_tr, lat_blue_bl, lat_yellow_br);
                end
            end
        end

        begin : stats_blk
            real elapsed_ms, wr_mb_s, rd_mb_s, tot_mb_s;
            elapsed_ms = ($time - t_start) / 1000000.0;
            wr_mb_s    = (elapsed_ms > 0.0) ? (((stat_wr_words - wr_start) * 2.0) / (elapsed_ms * 1000.0)) : 0.0;
            rd_mb_s    = (elapsed_ms > 0.0) ? (((stat_rd_words - rd_start) * 2.0) / (elapsed_ms * 1000.0)) : 0.0;
            tot_mb_s   = wr_mb_s + rd_mb_s;
            $display("PASS_SCALER,scen=%0d,fmt=%0d,hdmax=%0d,vdmax=%0d,i_inter=%0d,nonblack=%0d,hr_wr_MB_s=%.3f,hr_rd_MB_s=%.3f,hr_tot_MB_s=%.3f,peak_wait=%0d,max_burst=%0d",
                     SCENARIO, scaler_fmt, lat_hdmax, lat_vdmax, lat_i_inter, lat_nonblack,
                     wr_mb_s, rd_mb_s, tot_mb_s, stat_peak_wait, stat_max_burst);
        end
        $finish;
    end

    initial begin
        #550000000;
        $fatal(1, "b3_scaler_tb timeout");
    end
endmodule
