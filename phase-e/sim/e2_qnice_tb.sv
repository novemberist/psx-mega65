// Phase E End-to-End QNICE MMIO System Testbench (XSim).
// Boots the full e1_psx_m2m_core (IS_SIMU=1, PHY_SIM_BYPASS=1) completely via
// the 50 MHz QNICE ramrom MMIO bus (DEV_ID=0x0110):
//   - BIOS 64-bit SDRAM preload + readback/CRC-32 verification (+ negative control)
//   - P65CD TOC + sector ring upload + miss LBA refill over QNICE Window 0x0001
//   - MemCard 1 128 KiB load/save/abort-negative-control/commit via Window 0x0002
//   - MEGA65 keyboard + Joystick 1 mapping & OSD pad_menu_lock
//   - 48 kHz audio telemetry & Window 0x0003 pre-scaler video tap telemetry
`timescale 1ns/1ps
module e2_qnice_tb;
    localparam integer MHZ        = 110;
    localparam integer BANK_MODE  = 3;
    localparam integer CPU_QUOTA  = 5;
    localparam integer CD_SECTORS = 64;
    localparam [15:0]  PSX_DEV_ID = 16'h0110;

    reg clk100      = 1'b0;
    reg qnice_clk   = 1'b0;
    reg audio_clk   = 1'b0;
    reg sim_clk_sdr = 1'b0;
    reg sim_clk1x   = 1'b0;
    reg sim_clk2x   = 1'b0;
    reg sim_clk3x   = 1'b0;
    reg sim_clkvid  = 1'b0;

    reg [3:0] clk_phase = 4'd11;
    always begin
        #2.460; // 203.2128 MHz half-period tick
        clk_phase = (clk_phase == 4'd11) ? 4'd0 : (clk_phase + 4'd1);
        sim_clk1x <= (clk_phase < 4'd6);
        sim_clk2x <= ((clk_phase % 6) < 3);
        sim_clk3x <= ((clk_phase % 4) < 2);
    end

    always #5.000  clk100      = ~clk100;      // 100.000 MHz
    always #10.000 qnice_clk   = ~qnice_clk;   //  50.000 MHz
    always #40.690 audio_clk   = ~audio_clk;   //  12.288 MHz
    always #4.545  sim_clk_sdr = ~sim_clk_sdr; // 110.011 MHz
    always #9.312  sim_clkvid  = ~sim_clkvid;  //  53.694 MHz

    reg reset_hard = 1'b1;
    reg reset_soft = 1'b0;
    reg pause_core = 1'b0;
    reg qnice_rst  = 1'b1;
    reg audio_rst  = 1'b1;
    reg sim_rst_sdr = 1'b1;
    reg sim_rst1x   = 1'b1;

    // QNICE ramrom master signals
    reg  [15:0] q_dev_id = PSX_DEV_ID;
    reg  [27:0] q_addr   = 28'd0;
    reg  [15:0] q_wdata  = 16'd0;
    wire [15:0] q_rdata;
    reg         q_ce     = 1'b0;
    reg         q_we     = 1'b0;
    wire        q_wait;

    // Core outputs & M2M interfaces
    wire        clk1x, rst1x, clk2x, clk3x, clkvid, rstvid, clk_sdr, rst_sdr;
    wire        video_ce, video_hsync, video_vsync, video_hblank, video_vblank;
    wire [7:0]  video_r, video_g, video_b;
    wire [15:0] audio_left, audio_right;
    wire        audio_valid;
    wire        activity_led, ctrl_initialized, db9_5v_disable;
    always @(posedge sim_clk1x) begin
        if (!sim_rst1x && db9_5v_disable)
            $fatal(1, "Unexpected db9_5v_disable in e2_qnice_tb");
    end

    reg         osd_open = 1'b0;
    reg  [6:0]  kb_key_num = 7'd1; // Return (Start)
    reg         kb_key_pressed_n = 1'b0;
    reg         joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1;
    reg         joy1_right_n = 1'b0, joy1_fire_n = 1'b0; // Right + Cross => 0x4028 (0xBFD7 active-low)

    wire        sdram_clk, sdram_cke, sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cs_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_a;
    wire        sdram_dqml, sdram_dqmh;
    wire [15:0] sdram_dq_io;
    wire [15:0] sim_dq_in, sim_dq_out, sim_dq_oe;

    e1_psx_m2m_core #(
        .PAL             (0),
        .MHZ             (MHZ),
        .BANK_MODE       (BANK_MODE),
        .CPU_QUOTA       (CPU_QUOTA),
        .IS_SIMU         (1),
        .PHY_SIM_BYPASS  (1),
        .QNICE_DEV_ID    (PSX_DEV_ID),
        .AUDIO_COEFF_HEX ("audio_coeff_112.hex")
    ) dut (
        .clk100_i           (clk100),
        .reset_hard_i       (reset_hard),
        .reset_soft_i       (reset_soft),
        .pause_i            (pause_core),
        .clk1x_o            (clk1x),
        .rst1x_o            (rst1x),
        .clk2x_o            (clk2x),
        .clk3x_o            (clk3x),
        .clkvid_o           (clkvid),
        .rstvid_o           (rstvid),
        .clk_sdr_o          (clk_sdr),
        .rst_sdr_o          (rst_sdr),
        .qnice_clk_i        (qnice_clk),
        .qnice_rst_i        (qnice_rst),
        .qnice_dev_id_i     (q_dev_id),
        .qnice_dev_addr_i   (q_addr),
        .qnice_dev_data_i   (q_wdata),
        .qnice_dev_data_o   (q_rdata),
        .qnice_dev_ce_i     (q_ce),
        .qnice_dev_we_i     (q_we),
        .qnice_dev_wait_o   (q_wait),
        .video_ce_o         (video_ce),
        .video_hsync_o      (video_hsync),
        .video_vsync_o      (video_vsync),
        .video_hblank_o     (video_hblank),
        .video_vblank_o     (video_vblank),
        .video_r_o          (video_r),
        .video_g_o          (video_g),
        .video_b_o          (video_b),
        .audio_clk_i        (audio_clk),
        .audio_rst_i        (audio_rst),
        .audio_left_o       (audio_left),
        .audio_right_o      (audio_right),
        .audio_valid_o      (audio_valid),
        .osd_open_i         (osd_open),
        .pal60_i            (1'b0),
        .kb_key_num_i       (kb_key_num),
        .kb_key_pressed_n_i (kb_key_pressed_n),
        .joy1_up_n_i        (joy1_up_n),
        .joy1_down_n_i      (joy1_down_n),
        .joy1_left_n_i      (joy1_left_n),
        .joy1_right_n_i     (joy1_right_n),
        .joy1_fire_n_i      (joy1_fire_n),
        .joy2_up_n_i        (1'b1),
        .joy2_down_n_i      (1'b1),
        .joy2_left_n_i      (1'b1),
        .joy2_right_n_i     (1'b1),
        .joy2_fire_n_i      (1'b1),
        .pot1_x_i           (8'hFF),
        .pot1_y_i           (8'hFF),
        .pot2_x_i           (8'hFF),
        .pot2_y_i           (8'hFF),
        .mouse_speed_i      (2'd0),
        .activity_led_o     (activity_led),
        .ctrl_initialized_o (ctrl_initialized),
        .db9_5v_disable_o   (db9_5v_disable),
        .sdram_clk_o        (sdram_clk),
        .sdram_cke_o        (sdram_cke),
        .sdram_ras_n_o      (sdram_ras_n),
        .sdram_cas_n_o      (sdram_cas_n),
        .sdram_we_n_o       (sdram_we_n),
        .sdram_cs_n_o       (sdram_cs_n),
        .sdram_ba_o         (sdram_ba),
        .sdram_a_o          (sdram_a),
        .sdram_dqml_o       (sdram_dqml),
        .sdram_dqmh_o       (sdram_dqmh),
        .sdram_dq_io        (sdram_dq_io),
        .sim_clk_sdr_i      (sim_clk_sdr),
        .sim_rst_sdr_i      (sim_rst_sdr),
        .sim_clk1x_i        (sim_clk1x),
        .sim_clk2x_i        (sim_clk2x),
        .sim_clk3x_i        (sim_clk3x),
        .sim_clkvid_i       (sim_clkvid),
        .sim_rst1x_i        (sim_rst1x),
        .sim_dq_in_i        (sim_dq_in),
        .sim_dq_out_o       (sim_dq_out),
        .sim_dq_oe_o        (sim_dq_oe)
    );

    c_sdram_model #(.MHZ(MHZ), .GSR_SKIP_CYC(0)) u_sdram (
        .clk    (clk_sdr),
        .a      (sdram_a),
        .ba     (sdram_ba),
        .cke    (sdram_cke),
        .cs_n   (sdram_cs_n),
        .command({sdram_ras_n, sdram_cas_n, sdram_we_n}),
        .dqm    ({sdram_dqmh, sdram_dqml}),
        .dq_out (sim_dq_out),
        .dq_oe  (sim_dq_oe),
        .dq_in  (sim_dq_in)
    );

    // -------------------------------------------------------------------------
    // QNICE CPU Bus Tasks (drive on posedge qnice_clk, sample on next posedge)
    // -------------------------------------------------------------------------
    task automatic q_write(input [15:0] dev, input [15:0] win, input [11:0] off, input [15:0] val);
        begin
            @(posedge qnice_clk);
            q_dev_id <= dev;
            q_addr   <= {win, off};
            q_wdata  <= val;
            q_ce     <= 1'b1;
            q_we     <= 1'b1;
            @(posedge qnice_clk);
            while (q_wait) @(posedge qnice_clk);
            q_ce <= 1'b0;
            q_we <= 1'b0;
        end
    endtask

    task automatic q_read(input [15:0] dev, input [15:0] win, input [11:0] off, output [15:0] val);
        begin
            @(posedge qnice_clk);
            q_dev_id <= dev;
            q_addr   <= {win, off};
            q_ce     <= 1'b1;
            q_we     <= 1'b0;
            @(posedge qnice_clk);
            while (q_wait) @(posedge qnice_clk);
            val  = q_rdata;
            q_ce <= 1'b0;
        end
    endtask

    task automatic q_ldr_op(input [15:0] cmd);
        reg [15:0] st;
        begin
            q_write(PSX_DEV_ID, 16'h0000, 12'h016, cmd);
            q_read(PSX_DEV_ID, 16'h0000, 12'h016, st);
            while (st[0] === 1'b1) begin
                q_read(PSX_DEV_ID, 16'h0000, 12'h016, st);
            end
        end
    endtask

    // -------------------------------------------------------------------------
    // Test Data & Helpers
    // -------------------------------------------------------------------------
    reg [31:0] toc_rom  [0:399];
    reg [15:0] cd_words [0:CD_SECTORS*1176-1];
    reg [31:0] bios_rom [0:1023];
    reg [7:0]  flash_mc0 [0:131071];
    reg [7:0]  mc_export [0:131071];

    function automatic [7:0] mc_pattern(input integer idx);
        integer v;
        begin
            v = (37 * idx + (idx / 83) + (idx / 257) + 19) & 255;
            mc_pattern = v[7:0];
        end
    endfunction

    task automatic q_cd_write_sector(input [4:0] slot, input [23:0] lba, input [3:0] gen);
        integer w, off;
        reg [15:0] st;
        begin
            off = (lba - 24'd150) * 1176;
            q_write(PSX_DEV_ID, 16'h0000, 12'h023, {3'd0, 1'b0, gen, 3'd0, slot});
            for (w = 0; w < 1176; w = w + 1) begin
                q_write(PSX_DEV_ID, 16'h0001, w[11:0], cd_words[off + w]);
            end
            q_write(PSX_DEV_ID, 16'h0000, 12'h024, lba[15:0]);
            q_write(PSX_DEV_ID, 16'h0000, 12'h025, {8'd0, lba[23:16]});
            q_read(PSX_DEV_ID, 16'h0000, 12'h003, st);
            while (st[6] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, st);
        end
    endtask

    task automatic q_mc_xfer_one(input is_write, input integer blk_idx);
        integer w, base_b;
        reg [15:0] st, rd16;
        begin
            base_b = blk_idx * 1024;
            if (!is_write) begin
                for (w = 0; w < 512; w = w + 1) begin
                    q_write(PSX_DEV_ID, 16'h0002, w[11:0], {flash_mc0[base_b + 2*w + 1], flash_mc0[base_b + 2*w]});
                end
            end
            q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0010); // sector_xfer_go
            q_read(PSX_DEV_ID, 16'h0000, 12'h031, st);
            while (st[5] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h031, st);
            if (is_write) begin
                for (w = 0; w < 512; w = w + 1) begin
                    q_read(PSX_DEV_ID, 16'h0002, w[11:0], rd16);
                    mc_export[base_b + 2*w]     = rd16[7:0];
                    mc_export[base_b + 2*w + 1] = rd16[15:8];
                end
            end
        end
    endtask

    // Monitors (audio, OSD pad lock, boot progress, refresh_late)
    integer aud_valid_cnt   = 0;
    integer aud_nonzero_cnt = 0;
    reg     track_boot      = 1'b0;
    always @(posedge audio_clk) begin
        if (!audio_rst && audio_valid) begin
            aud_valid_cnt = aud_valid_cnt + 1;
            if (audio_left != 16'd0 || audio_right != 16'd0) begin
                aud_nonzero_cnt = aud_nonzero_cnt + 1;
            end
        end
    end

    reg [31:0] last_flags = 32'd0;
    always @(posedge clk1x) begin
        if (!track_boot || rst1x) begin
            osd_open   <= 1'b0;
            last_flags <= 32'd0;
        end else begin
            if ({u_sdram.mem0[9], u_sdram.mem0[8]} == 32'd1) begin
                osd_open <= 1'b1;
            end else if ({u_sdram.mem0[9], u_sdram.mem0[8]} == 32'd2) begin
                osd_open <= 1'b0;
            end
            if ({u_sdram.mem0[3], u_sdram.mem0[2]} !== last_flags) begin
                last_flags <= {u_sdram.mem0[3], u_sdram.mem0[2]};
                $display("[E2_QNICE t=%0t] flags=0x%08x", $time, {u_sdram.mem0[3], u_sdram.mem0[2]});
                $fflush;
            end
        end
    end

    always #10_000_000 begin
        $display("[E2_QNICE t=%0t] heartbeat flags=0x%08x", $time, {u_sdram.mem0[3], u_sdram.mem0[2]});
        $fflush;
    end

    // CD Miss Auto-Servicer via QNICE MMIO during BIOS CD test
    reg        cd_service_en = 1'b0;
    reg        sim_done      = 1'b0;
    reg [15:0] q_rd, q_lo, q_hi;
    reg [31:0] wr_crc, rd_crc, rd_crc_bad;
    reg [31:0] sig_magic, sig_flags, sig_pad, sig_gte, sig_cd, sig_mc;
    reg [31:0] tap_crc, tap_px, aud_under, aud_over, mc_gen_pre, mc_gen_post, mc_commit_crc, mc_export_crc, mc_words;
    reg [15:0] tap_cnt, tap_meta, miss_lba_lo, miss_lba_hi;
    reg [23:0] miss_lba;
    integer    i, blk, mc_loads, mc_saves, cd_misses_served;

    initial begin
        for (i = 0; i < 1024; i = i + 1) bios_rom[i] = 32'd0;
        for (i = 0; i < 131072; i = i + 1) begin
            flash_mc0[i] = mc_pattern(i);
            mc_export[i] = 8'h00;
        end
        $readmemh("d_bios.hex", bios_rom);
        $readmemh("toc.hex", toc_rom);
        $readmemh("cd_words.hex", cd_words);
        if (bios_rom[0] == 32'd0 || toc_rom[0] == 32'd0) $fatal(1, "Failed to load d_bios.hex or toc.hex");

        repeat (20) @(posedge sim_clk_sdr);
        sim_rst_sdr <= 1'b0;
        sim_rst1x   <= 1'b0;
        repeat (10) @(posedge qnice_clk);
        qnice_rst  <= 1'b0;
        reset_hard <= 1'b0;

        // 1. Check wrong device ID negative control + MAGIC/VERSION + init lock via QNICE MMIO
        q_read(16'h01FF, 16'h0000, 12'h000, q_rd);
        if (q_rd !== 16'hEEEE) $fatal(1, "Wrong dev_id negative control returned %04x", q_rd);
        q_read(PSX_DEV_ID, 16'h0000, 12'h000, q_rd);
        if (q_rd !== 16'h5053) $fatal(1, "MAGIC mismatch %04x", q_rd);
        q_read(PSX_DEV_ID, 16'h0000, 12'h001, q_rd);
        if (q_rd !== 16'h0E01) $fatal(1, "VERSION mismatch %04x", q_rd);

        q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        while (q_rd[0] !== 1'b1 || q_rd[15] !== 1'b1) begin
            q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        end
        $display("[E2_QNICE t=%0t] SDRAM & MMCMs locked (STATUS=0x%04x)", $time, q_rd);

        // 2. Load 512 QWORDs of synthetic BIOS into Bank 0 EU BIOS offset (21'h120000) via QNICE MMIO
        //    CTRL = has_cd=1, lid_open=0, biosregion=2'b10, cd_region=2'b11, pad1_enable=1, core_reset_hold=1, loader_active=1 -> 0x078E
        q_write(PSX_DEV_ID, 16'h0000, 12'h002, 16'h078E);
        repeat (8) @(posedge qnice_clk);
        q_write(PSX_DEV_ID, 16'h0000, 12'h016, 16'h0004); // reset loader CRCs
        q_write(PSX_DEV_ID, 16'h0000, 12'h010, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h011, 16'h0012);
        for (i = 0; i < 512; i = i + 1) begin
            q_write(PSX_DEV_ID, 16'h0000, 12'h012, bios_rom[2*i][15:0]);
            q_write(PSX_DEV_ID, 16'h0000, 12'h013, bios_rom[2*i][31:16]);
            q_write(PSX_DEV_ID, 16'h0000, 12'h014, bios_rom[2*i+1][15:0]);
            q_write(PSX_DEV_ID, 16'h0000, 12'h015, bios_rom[2*i+1][31:16]);
            q_ldr_op(16'h0003); // write + auto_inc
        end

        // Read back 512 QWORDs via QNICE MMIO and verify CRC-32 matches
        q_write(PSX_DEV_ID, 16'h0000, 12'h010, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h011, 16'h0012);
        for (i = 0; i < 512; i = i + 1) begin
            q_ldr_op(16'h0002); // read + auto_inc
        end
        q_read(PSX_DEV_ID, 16'h0000, 12'h017, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h018, q_hi);
        wr_crc = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h019, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h01A, q_hi);
        rd_crc = {q_hi, q_lo};
        if (wr_crc == 32'd0 || wr_crc !== rd_crc) begin
            $fatal(1, "BIOS readback CRC mismatch wr=%08x rd=%08x", wr_crc, rd_crc);
        end

        // Negative control on readback CRC: read 1 un-zeroed/extra QWORD at address 0 and confirm rd_crc diverges
        q_write(PSX_DEV_ID, 16'h0000, 12'h010, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h011, 16'h0000);
        q_ldr_op(16'h0000);
        q_read(PSX_DEV_ID, 16'h0000, 12'h019, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h01A, q_hi);
        rd_crc_bad = {q_hi, q_lo};
        if (rd_crc_bad === wr_crc) $fatal(1, "Negative control CRC did not change");
        $display("[E2_QNICE t=%0t] BIOS 512 QWORDs verified via QNICE CRC32=%08x (neg_crc=%08x)", $time, wr_crc, rd_crc_bad);

        // Zero signature QWORDs 0..15 in Bank 0 via loader
        q_write(PSX_DEV_ID, 16'h0000, 12'h012, 16'd0);
        q_write(PSX_DEV_ID, 16'h0000, 12'h013, 16'd0);
        q_write(PSX_DEV_ID, 16'h0000, 12'h014, 16'd0);
        q_write(PSX_DEV_ID, 16'h0000, 12'h015, 16'd0);
        q_write(PSX_DEV_ID, 16'h0000, 12'h010, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h011, 16'h0000);
        for (i = 0; i < 16; i = i + 1) q_ldr_op(16'h0003);

        // 3. Drop loader_active & reset_hold (mc1_mounted=1, mc1_available=0), then upload TOC + CD sectors
        //    CTRL = mc1_mounted(11)=1, pad1_enable(10)=1, cd_region(9:8)=11, biosregion(7:6)=10, has_cd(3)=1 -> 0x0F88
        q_write(PSX_DEV_ID, 16'h0000, 12'h002, 16'h0F88);
        repeat (16) @(posedge qnice_clk);

        q_write(PSX_DEV_ID, 16'h0000, 12'h020, 16'd0);
        for (i = 0; i < 400; i = i + 1) begin
            q_write(PSX_DEV_ID, 16'h0000, 12'h021, toc_rom[i][15:0]);
            q_write(PSX_DEV_ID, 16'h0000, 12'h022, toc_rom[i][31:16]);
            q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
            while (q_rd[7] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        end
        q_write(PSX_DEV_ID, 16'h0000, 12'h023, 16'h1100); // invalidate gen=1 slot=0
        q_write(PSX_DEV_ID, 16'h0000, 12'h024, 16'd0);
        q_write(PSX_DEV_ID, 16'h0000, 12'h025, 16'd0);
        q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        while (q_rd[6] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);

        for (i = 0; i < 16; i = i + 1) begin
            q_cd_write_sector(i[4:0], 24'(160 + i), 4'd1);
        end
        $display("[E2_QNICE t=%0t] TOC (400w) + 16 CD sectors streamed via QNICE MMIO", $time);

        // 4. Preload 128 KiB MemCard 1 via Window 0x0002 (matching block LBA strictly)
        q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0001); // mc1_host_load_req

        mc_loads = 0;
        while (mc_loads < 128) begin
            q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
            if (q_rd[0] === 1'b1 && q_rd[15:9] === mc_loads[6:0]) begin
                blk = q_rd[15:9];
                q_mc_xfer_one(1'b0, blk);
                mc_loads = mc_loads + 1;
            end
        end
        // Wait for core unpause (STATUS[3] == 0)
        q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        while (q_rd[3] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        repeat (80) @(posedge qnice_clk);
        $display("[E2_QNICE t=%0t] MemCard 1 loaded (%0d sectors) via QNICE Window 0x0002", $time, mc_loads);

        // 5. Hold core reset first, wait for bridge_idle & vram_drained (STATUS[1] & STATUS[2]),
        //    THEN assert loader_active to zero signature area, then release clean + pulse reset!
        q_write(PSX_DEV_ID, 16'h0000, 12'h002, 16'h1F8C); // core_reset_hold=1, loader_active=0, mc1_available=1
        repeat (40) @(posedge qnice_clk);
        q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        while (q_rd[1] !== 1'b1 || q_rd[2] !== 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
        $display("[E2_QNICE t=%0t] Bridges idle & drained (STATUS=0x%04x)", $time, q_rd);

        q_write(PSX_DEV_ID, 16'h0000, 12'h002, 16'h1F8E); // core_reset_hold=1, loader_active=1
        repeat (12) @(posedge qnice_clk);
        q_write(PSX_DEV_ID, 16'h0000, 12'h010, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h011, 16'h0000);
        for (i = 0; i < 8; i = i + 1) q_ldr_op(16'h0003);
        q_write(PSX_DEV_ID, 16'h0000, 12'h002, 16'h3F88); // release loader_active & hold + pulse reset
        repeat (60) @(posedge qnice_clk);
        track_boot    = 1'b1;
        cd_service_en = 1'b1;
        audio_rst     <= 1'b0;
        $display("[E2_QNICE t=%0t] Clean boot released via QNICE MMIO (newCDCounter cleared)", $time);
        $fflush;

        // 6. Wait for BIOS completion while servicing any CD miss over QNICE MMIO
        cd_misses_served = 0;
        fork : wait_boot
            begin
                while ({u_sdram.mem0[1], u_sdram.mem0[0]} !== 32'hD4505001) begin
                    q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
                    if (q_rd[8] === 1'b1) begin
                        q_read(PSX_DEV_ID, 16'h0000, 12'h026, miss_lba_lo);
                        q_read(PSX_DEV_ID, 16'h0000, 12'h027, miss_lba_hi);
                        miss_lba = {miss_lba_hi[7:0], miss_lba_lo};
                        if (miss_lba >= 24'd150 && miss_lba < 24'(150 + CD_SECTORS)) begin
                            while (q_rd[9] === 1'b1) q_read(PSX_DEV_ID, 16'h0000, 12'h003, q_rd);
                            q_cd_write_sector(5'd31, miss_lba, 4'd1);
                            cd_misses_served = cd_misses_served + 1;
                        end
                    end
                    repeat (64) @(posedge qnice_clk);
                end
                disable wait_boot;
            end
            begin
                #75_000_000;
                $fatal(1, "TIMEOUT waiting for Phase E QNICE BIOS signature");
            end
        join

        sig_magic = {u_sdram.mem0[1],  u_sdram.mem0[0]};
        sig_flags = {u_sdram.mem0[3],  u_sdram.mem0[2]};
        sig_pad   = {u_sdram.mem0[5],  u_sdram.mem0[4]};
        sig_gte   = {u_sdram.mem0[7],  u_sdram.mem0[6]};
        sig_cd    = {u_sdram.mem0[11], u_sdram.mem0[10]};
        sig_mc    = {u_sdram.mem0[13], u_sdram.mem0[12]};
        if (sig_flags !== 32'h000000FF) $fatal(1, "BIOS flags mismatch: %08x", sig_flags);
        if (sig_pad   !== 32'h0000BFD7) $fatal(1, "Pad mismatch: %08x", sig_pad);
        if (sig_gte   !== 32'd1400)     $fatal(1, "GTE mismatch: %0d", sig_gte);
        if (sig_cd    !== 32'h30444301) $fatal(1, "CD mismatch: %08x", sig_cd);
        if (sig_mc    !== 32'hA6A7A4A5) $fatal(1, "MC mismatch: %08x", sig_mc);

        // 7. Wait for two full post-BIOS frames on QNICE Window 0x0003 & verify Video/Audio telemetry
        fork : wait_vid_aud
            begin : vid_wait_blk
                reg [15:0] tap_cnt0;
                q_read(PSX_DEV_ID, 16'h0003, 12'h000, tap_cnt0);
                q_read(PSX_DEV_ID, 16'h0003, 12'h000, tap_cnt);
                while (tap_cnt < (tap_cnt0 + 16'd2)) begin
                    repeat (200) @(posedge qnice_clk);
                    q_read(PSX_DEV_ID, 16'h0003, 12'h000, tap_cnt);
                end
                q_read(PSX_DEV_ID, 16'h0003, 12'h001, q_lo); q_read(PSX_DEV_ID, 16'h0003, 12'h002, q_hi);
                tap_crc = {q_hi, q_lo};
                q_read(PSX_DEV_ID, 16'h0003, 12'h003, q_lo); q_read(PSX_DEV_ID, 16'h0003, 12'h004, q_hi);
                tap_px = {q_hi, q_lo};
                q_read(PSX_DEV_ID, 16'h0003, 12'h005, tap_meta);
                disable wait_vid_aud;
            end
            begin
                #50_000_000;
                $fatal(1, "TIMEOUT waiting for QNICE Window 0x0003 frame");
            end
        join

        if (tap_px !== 32'd76800 || tap_meta[11:0] !== 12'd240 || tap_crc == 32'd0) begin
            $fatal(1, "Video telemetry mismatch px=%0d lines=%0d crc=%08x", tap_px, tap_meta[11:0], tap_crc);
        end
        q_read(PSX_DEV_ID, 16'h0000, 12'h006, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h007, q_hi);
        aud_under = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h008, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h009, q_hi);
        aud_over  = {q_hi, q_lo};
        if (aud_valid_cnt < 300 || aud_nonzero_cnt < 50 || aud_under != 0) begin
            $fatal(1, "Audio check failed valid=%0d nz=%0d under=%0d over=%0d", aud_valid_cnt, aud_nonzero_cnt, aud_under, aud_over);
        end
        $display("[E2_QNICE t=%0t] Video %0dx%0d crc=%08x Audio valid=%0d nz=%0d -> starting MC save abort/commit",
                 $time, tap_px, tap_meta[11:0], tap_crc, aud_valid_cnt, aud_nonzero_cnt);

        // 8. Negative control: MemCard save_req + export 128 blocks + save_abort must preserve dirty=1 & gen=0
        q_read(PSX_DEV_ID, 16'h0000, 12'h032, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h033, q_hi);
        mc_gen_pre = {q_hi, q_lo};
        q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0002); // save_req
        mc_saves = 0;
        while (mc_saves < 128) begin
            q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
            if (q_rd[1] === 1'b1 && q_rd[15:9] === mc_saves[6:0]) begin
                blk = q_rd[15:9];
                q_mc_xfer_one(1'b1, blk);
                mc_saves = mc_saves + 1;
            end
        end
        repeat (40) @(posedge qnice_clk);
        q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0008); // save_abort!
        q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
        while (q_rd[3] === 1'b1) begin
            repeat (20) @(posedge qnice_clk);
            q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
        end
        repeat (40) @(posedge qnice_clk);
        q_read(PSX_DEV_ID, 16'h0000, 12'h032, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h033, q_hi);
        mc_gen_post = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
        if (mc_gen_post !== mc_gen_pre || q_rd[2] !== 1'b1) begin
            $fatal(1, "MC abort negative control failed gen_pre=%0d gen_post=%0d dirty=%b", mc_gen_pre, mc_gen_post, q_rd[2]);
        end

        // 9. Clean MemCard 1 export + commit via QNICE MMIO
        q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0002); // save_req
        mc_saves = 0;
        while (mc_saves < 128) begin
            q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
            if (q_rd[1] === 1'b1 && q_rd[15:9] === mc_saves[6:0]) begin
                blk = q_rd[15:9];
                q_mc_xfer_one(1'b1, blk);
                mc_saves = mc_saves + 1;
            end
        end
        repeat (80) @(posedge qnice_clk);
        q_write(PSX_DEV_ID, 16'h0000, 12'h030, 16'h0004); // save_commit
        repeat (80) @(posedge qnice_clk);

        q_read(PSX_DEV_ID, 16'h0000, 12'h031, q_rd);
        q_read(PSX_DEV_ID, 16'h0000, 12'h032, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h033, q_hi);
        mc_gen_post = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h034, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h035, q_hi);
        mc_commit_crc = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h036, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h037, q_hi);
        mc_export_crc = {q_hi, q_lo};
        q_read(PSX_DEV_ID, 16'h0000, 12'h038, q_lo); q_read(PSX_DEV_ID, 16'h0000, 12'h039, q_hi);
        mc_words = {q_hi, q_lo};

        if (mc_gen_post !== 32'd1 || q_rd[2] !== 1'b0 || q_rd[4] !== 1'b1 || mc_commit_crc !== mc_export_crc || mc_words !== 32'd65536) begin
            $fatal(1, "MC commit mismatch gen=%0d st=%04x ccrc=%08x ecrc=%08x words=%0d",
                   mc_gen_post, q_rd, mc_commit_crc, mc_export_crc, mc_words);
        end
        if (mc_export[0] !== 8'hA5 || mc_export[127] !== (8'd127 ^ 8'hA5)) begin
            $fatal(1, "Exported MemCard bytes mismatch [0]=%02x [127]=%02x", mc_export[0], mc_export[127]);
        end

        // 10. Quick smoke check of Input/Mouse/Keymap MMIO registers (0x040..0x043)
        q_write(PSX_DEV_ID, 16'h0000, 12'h043, 16'h0005); // 1351 mode, PSX Port 1
        q_read(PSX_DEV_ID, 16'h0000, 12'h043, q_rd);
        if (q_rd !== 16'h0005) $fatal(1, "MOUSE_CFG readback mismatch %04x", q_rd);
        q_write(PSX_DEV_ID, 16'h0000, 12'h043, 16'h0000);
        q_write(PSX_DEV_ID, 16'h0000, 12'h041, 16'h0004);
        q_write(PSX_DEV_ID, 16'h0000, 12'h042, 16'h7F15); // sec=127, pri=21
        q_read(PSX_DEV_ID, 16'h0000, 12'h041, q_rd);
        if (q_rd !== 16'h0004) $fatal(1, "KEY_IDX readback mismatch %04x", q_rd);
        q_read(PSX_DEV_ID, 16'h0000, 12'h042, q_rd);
        if (q_rd !== 16'h7F15) $fatal(1, "KEY_CFG readback mismatch %04x", q_rd);
        q_write(PSX_DEV_ID, 16'h0000, 12'h041, 16'h8000); // reset keymap
        repeat (16) @(posedge qnice_clk);
        q_read(PSX_DEV_ID, 16'h0000, 12'h040, q_rd);     // KEY_SCAN (kb_key_num=1 pressed)
        if (q_rd !== 16'h8001) $fatal(1, "KEY_SCAN mismatch %04x (exp 8001)", q_rd);

        sim_done = 1'b1;
        $display("PASS_E2_QNICE,bios_crc=%08x,neg_crc=%08x,magic=%08x,flags=%02x,pad=%04x,gte=%0d,cd=%08x,mc=%08x,cd_misses=%0d,aud_valid=%0d,aud_nz=%0d,aud_under=%0d,mc_gen=%0d,mc_crc=%08x,px=%0d,lines=%0d,tap_crc=%08x",
                 wr_crc, rd_crc_bad, sig_magic, sig_flags[7:0], sig_pad[15:0], sig_gte, sig_cd, sig_mc,
                 cd_misses_served, aud_valid_cnt, aud_nonzero_cnt, aud_under,
                 mc_gen_post, mc_commit_crc, tap_px, tap_meta[11:0], tap_crc);
        $finish;
    end
endmodule
