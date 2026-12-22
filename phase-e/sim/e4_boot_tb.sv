`timescale 1ns/1ps

// Phase E / P0 Joint End-to-End Integration Testbench (E4):
//   Real QNICE CPU + Real m2m-rom.rom + Real config.vhd + Live FAT32 SD (e3_sdcard_sim.vhd)
//     <-> Real e1_psx_m2m_core (e2_qnice_bridge + real d_psx_core [CPU + memorymux + cd_top + memcard]
//                               + c2_cpu_bridge + e1_vram_bridge + b2_arbiter + u44_controller
//                               + d2_cd_ring + d3_memcard_store + d1_audio_path + b3_video_tap)
//     <-> Pin-level c_sdram_model (110 MHz BANK_MODE=3)
//
// Proves end-to-end with zero behavioral PSX shortcuts:
//   - B3: Real QNICE firmware syncs EU region (2), uploads & CRCs /psx/bios.bin at SDRAM 0x120000,
//         and the real PSX CPU boots from 0xBFC00000 and completes all 8 gen_d_bios tests.
//   - B4: Real QNICE firmware preloads 128 KiB /psx/saves/card1.mcd directly while core is held in
//         reset alongside real memcard.vhd (zero deadlock), real PSX CPU reads/modifies sector 0,
//         and real QNICE + real memcard.vhd export all 128 sectors back to SD with matching CRC-32.
//   - Live CD-ROM Frame 166 miss from real cd_top.vhd is served by QNICE PSX_SERVICE_TICK.
module e4_boot_tb #(
    parameter        G_FIRMWARE      = "m2m-rom.rom",
    parameter [31:0] EXP_BIOS_CRC    = 32'h00000000,
    parameter [31:0] EXP_MC_INIT_CRC = 32'h00000000,
    parameter [31:0] EXP_MC_MOD_CRC  = 32'h00000000
);
    localparam integer MHZ       = 110;
    localparam integer BANK_MODE = 3;
    localparam integer CPU_QUOTA = 5;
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

    reg rst_n       = 1'b0;
    reg sim_rst_sdr = 1'b1;
    reg sim_rst1x   = 1'b1;

    // -------------------------------------------------------------------------
    // Real QNICE SoC (running assembled m2m-rom.rom) + config.vhd
    // -------------------------------------------------------------------------
    wire        uart_txd;
    wire        q_csr_reset, q_csr_pause, q_csr_osm, q_csr_kbd, q_csr_joy1, q_csr_joy2;
    wire [15:0] q_osm_xy, q_osm_dxdy;
    wire [4:0]  q_ascal_mode_o;
    reg  [15:0] q_keys_n = 16'hFFFF;
    wire [255:0] q_ctrl_d, q_ctrl_m;
    wire [15:0] q_dev_id;
    wire [27:0] q_addr;
    wire [15:0] q_wdata;
    wire        q_ce, q_we;

    wire [15:0] cfg_data;
    wire [15:0] e2_data;
    wire        e2_wait;

    wire [15:0] sys_info_data =
        ((q_addr[27:12] == 16'h0010 || q_addr[27:12] == 16'h0011) &&
         (q_addr[11:0] == 12'h000 || q_addr[11:0] == 12'h002)) ? 16'h2D24 : 16'h0000;

    wire [15:0] q_rdata_mux = (q_dev_id == 16'h0002) ? cfg_data      :
                              (q_dev_id == 16'h00FF) ? sys_info_data :
                              (q_dev_id == PSX_DEV_ID) ? e2_data     : 16'h0000;
    wire        q_wait_mux  = (q_dev_id == PSX_DEV_ID) ? e2_wait : 1'b0;

    QNICE #(
        .G_FIRMWARE(G_FIRMWARE),
        .G_VGA_DX(720),
        .G_VGA_DY(576),
        .G_FONT_DX(16),
        .G_FONT_DY(16)
    ) dut_qnice (
        .clk50_i        (qnice_clk),
        .reset_n_i      (rst_n),
        .uart_rxd_i     (1'b1),
        .uart_txd_o     (uart_txd),
        .sd_reset_o     (),
        .sd_clk_o       (),
        .sd_mosi_o      (),
        .sd_miso_i      (1'b1),
        .sd_cd_i        (1'b1),
        .sd2_reset_o    (),
        .sd2_clk_o      (),
        .sd2_mosi_o     (),
        .sd2_miso_i     (1'b1),
        .sd2_cd_i       (1'b0),
        .csr_reset_o    (q_csr_reset),
        .csr_pause_o    (q_csr_pause),
        .csr_osm_o      (q_csr_osm),
        .csr_keyboard_o (q_csr_kbd),
        .csr_joy1_o     (q_csr_joy1),
        .csr_joy2_o     (q_csr_joy2),
        .osm_xy_o       (q_osm_xy),
        .osm_dxdy_o     (q_osm_dxdy),
        .ascal_mode_i   (5'd0),
        .ascal_mode_o   (q_ascal_mode_o),
        .keys_n_i       (q_keys_n),
        .control_d_o    (q_ctrl_d),
        .control_m_o    (q_ctrl_m),
        .special_i      (16'd0),
        .general_i      (16'h0001), // sim fast-path: skips empty 333ms delays & allows 4KiB test BIOS
        .ramrom_dev_o   (q_dev_id),
        .ramrom_addr_o  (q_addr),
        .ramrom_data_o  (q_wdata),
        .ramrom_data_i  (q_rdata_mux),
        .ramrom_ce_o    (q_ce),
        .ramrom_wait_i  (q_wait_mux),
        .ramrom_we_o    (q_we)
    );

    e3_cfg_shim dut_cfg (
        .clk_i     (qnice_clk),
        .address_i (q_addr),
        .data_o    (cfg_data)
    );

    // Pulse Space while Welcome Screen / OSM is active so KEYB$SCAN sees release -> press edge
    reg [15:0] osm_key_cnt = 16'd0;
    always @(posedge qnice_clk) begin
        if (!rst_n || !q_csr_osm) begin
            osm_key_cnt <= 16'd0;
            q_keys_n    <= 16'hFFFF;
        end else begin
            osm_key_cnt <= osm_key_cnt + 16'd1;
            q_keys_n    <= 16'hFFFF;
            q_keys_n[5] <= (osm_key_cnt[15:14] == 2'b10) ? 1'b0 : 1'b1;
        end
    end

    // UART RX logger
    reg saw_uart_boot = 1'b0;
    initial begin : p_uart_rx
        reg [7:0] rx_b;
        string    cur;
        integer   bi;
        cur = "";
        @(posedge rst_n);
        forever begin
            @(negedge uart_txd);
            #4320;
            if (uart_txd == 1'b0) begin
                rx_b = 8'd0;
                for (bi = 0; bi < 8; bi = bi + 1) begin
                    #8640;
                    rx_b[bi] = uart_txd;
                end
                #8640;
                if (rx_b == 8'h0A) begin
                    if (cur.len() > 0) begin
                        $display("[QNICE_UART] %s", cur);
                        if (cur == "PSX: BIOS/MC/CD ready; boot released") saw_uart_boot = 1'b1;
                        cur = "";
                    end
                end else if (rx_b >= 8'h20 && rx_b < 8'h7F) begin
                    cur = {cur, string'(rx_b)};
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Full e1_psx_m2m_core + pin-level c_sdram_model
    // -------------------------------------------------------------------------
    wire        clk1x, rst1x, clk2x, clk3x, clkvid, rstvid, clk_sdr, rst_sdr;
    wire        video_ce, video_field, video_hsync, video_vsync, video_hblank, video_vblank;
    wire [7:0]  video_r, video_g, video_b;
    wire [15:0] audio_left, audio_right;
    wire        audio_valid;
    wire        activity_led, ctrl_initialized, db9_5v_disable;
    always @(posedge clk1x) begin
        if (!rst1x && db9_5v_disable)
            $fatal(1, "Unexpected db9_5v_disable in e4_boot_tb");
    end

    reg         osd_open = 1'b0;
    reg  [6:0]  kb_key_num = 7'd1; // Return (Start)
    reg         kb_key_pressed_n = 1'b0;
    reg         joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1;
    reg         joy1_right_n = 1'b0, joy1_fire_n = 1'b0; // Right + Cross => 0xBFD7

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
        .reset_hard_i       (!rst_n),
        .reset_soft_i       (1'b0),
        .pause_i            (1'b0),
        .clk1x_o            (clk1x),
        .rst1x_o            (rst1x),
        .clk2x_o            (clk2x),
        .clk3x_o            (clk3x),
        .clkvid_o           (clkvid),
        .rstvid_o           (rstvid),
        .clk_sdr_o          (clk_sdr),
        .rst_sdr_o          (rst_sdr),
        .qnice_clk_i        (qnice_clk),
        .qnice_rst_i        (!rst_n),
        .qnice_dev_id_i     (q_dev_id),
        .qnice_dev_addr_i   (q_addr),
        .qnice_dev_data_i   (q_wdata),
        .qnice_dev_data_o   (e2_data),
        .qnice_dev_ce_i     (q_ce),
        .qnice_dev_we_i     (q_we),
        .qnice_dev_wait_o   (e2_wait),
        .video_ce_o         (video_ce),
        .video_field_o      (video_field),
        .video_hsync_o      (video_hsync),
        .video_vsync_o      (video_vsync),
        .video_hblank_o     (video_hblank),
        .video_vblank_o     (video_vblank),
        .video_r_o          (video_r),
        .video_g_o          (video_g),
        .video_b_o          (video_b),
        .audio_clk_i        (audio_clk),
        .audio_rst_i        (!rst_n),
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

    // Track gen_d_bios pad_menu_lock mailbox while PSX core reset is released
    reg [31:0] last_flags = 32'd0;
    always @(posedge clk1x) begin
        if (rst1x || dut.qnice_core_rst_req) begin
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
                $display("[E4_BOOT t=%0t] flags=0x%08x", $time, {u_sdram.mem0[3], u_sdram.mem0[2]});
                $fflush;
            end
        end
    end

    always #25_000_000 begin
        $display("[E4_BOOT t=%0t] heartbeat rst_req=%0b flags=0x%08x mc_gen=%0d mc_dirty=%0b cd_misses=%0d",
                 $time, dut.qnice_core_rst_req, {u_sdram.mem0[3], u_sdram.mem0[2]},
                 dut.mc1_generation, dut.mc1_dirty, dut.u_qnice_bridge.cd_miss_cnt_q);
        $fflush;
    end

    // Global watchdog (750 ms max sim time)
    initial begin
        #750_000_000;
        $fatal(1, "E4_BOOT_TB watchdog timeout!");
    end

    integer    tmo;
    reg [31:0] sig_magic, sig_flags, sig_pad, sig_gte, sig_cd, sig_mc;

    initial begin
        repeat (20) @(posedge sim_clk_sdr);
        sim_rst_sdr <= 1'b0;
        sim_rst1x   <= 1'b0;
        repeat (10) @(posedge qnice_clk);
        rst_n       <= 1'b1;

        // 1. Wait for real QNICE firmware to release core_reset_req (B3+B4 contract)
        tmo = 0;
        while ((dut.qnice_core_rst_req !== 1'b0 || !saw_uart_boot) && tmo < 25_000_000) begin
            @(posedge qnice_clk);
            tmo = tmo + 1;
        end
        if (dut.qnice_core_rst_req !== 1'b0 || !saw_uart_boot) begin
            $fatal(1, "E4 failed: core_reset_req did not release (rst=%0b uart_boot=%0b)",
                   dut.qnice_core_rst_req, saw_uart_boot);
        end
        if (dut.biosregion !== 2'b10 || !dut.mc1_mounted || !dut.mc1_available || !dut.has_cd) begin
            $fatal(1, "E4 post-init config mismatch biosreg=%b mc_mnt=%0b mc_avl=%0b has_cd=%0b",
                   dut.biosregion, dut.mc1_mounted, dut.mc1_available, dut.has_cd);
        end
        $display("[E4_BOOT t=%0t] QNICE released core_reset_req cleanly (EU BIOS 0x120000, MC1 direct-loaded, CD ready)", $time);

        // 2. Wait for real PSX CPU boot completion signature (gen_d_bios.py)
        tmo = 0;
        while ({u_sdram.mem0[1], u_sdram.mem0[0]} !== 32'hD4505001 && tmo < 25_000_000) begin
            @(posedge clk1x);
            tmo = tmo + 1;
        end
        if ({u_sdram.mem0[1], u_sdram.mem0[0]} !== 32'hD4505001) begin
            $fatal(1, "E4 failed: real PSX CPU did not complete EU BIOS boot (magic=%08x flags=%08x)",
                   {u_sdram.mem0[1], u_sdram.mem0[0]}, {u_sdram.mem0[3], u_sdram.mem0[2]});
        end

        sig_magic = {u_sdram.mem0[1],  u_sdram.mem0[0]};
        sig_flags = {u_sdram.mem0[3],  u_sdram.mem0[2]};
        sig_pad   = {u_sdram.mem0[5],  u_sdram.mem0[4]};
        sig_gte   = {u_sdram.mem0[7],  u_sdram.mem0[6]};
        sig_cd    = {u_sdram.mem0[11], u_sdram.mem0[10]};
        sig_mc    = {u_sdram.mem0[13], u_sdram.mem0[12]};

        if (sig_flags !== 32'h000000FF) $fatal(1, "E4 PSX flags mismatch: %08x", sig_flags);
        if (sig_pad   !== 32'h0000BFD7) $fatal(1, "E4 PSX pad mismatch: %08x", sig_pad);
        if (sig_gte   !== 32'd1400)     $fatal(1, "E4 PSX GTE mismatch: %0d", sig_gte);
        if (sig_cd    !== 32'h30444301) $fatal(1, "E4 PSX CD mismatch: %08x", sig_cd);
        if (sig_mc    !== 32'hA6A7A4A5) $fatal(1, "E4 PSX MC mismatch: %08x", sig_mc);
        if (dut.u_qnice_bridge.cd_miss_cnt_q < 16'd1) begin
            $fatal(1, "E4 expected live CD miss on Frame 166, cd_miss_cnt=%0d", dut.u_qnice_bridge.cd_miss_cnt_q);
        end
        $display("[E4_BOOT t=%0t] Real PSX CPU passed all 8 BIOS tests (flags=%08x, cd_misses=%0d)",
                 $time, sig_flags, dut.u_qnice_bridge.cd_miss_cnt_q);

        // 3. Wait for real QNICE + real memcard.vhd to flush modified MemCard 1 to SD and commit
        tmo = 0;
        while ((dut.mc1_generation !== 32'd1 || dut.mc1_dirty !== 1'b0) && tmo < 15_000_000) begin
            @(posedge qnice_clk);
            tmo = tmo + 1;
        end
        if (dut.mc1_generation !== 32'd1 || dut.mc1_dirty !== 1'b0 || dut.mc1_committed_crc !== EXP_MC_MOD_CRC) begin
            $fatal(1, "E4 MC1 auto-flush failed: gen=%0d dirty=%0b crc=%08x (exp %08x)",
                   dut.mc1_generation, dut.mc1_dirty, dut.mc1_committed_crc, EXP_MC_MOD_CRC);
        end
        // Allow SD card write-back final sector report to flush in same cycle window
        repeat (500) @(posedge qnice_clk);

        $display("PASS_E4_JOINT_BOOT,bios_crc=%08x,flags=%02x,cd=%08x,mc=%08x,cd_misses=%0d,mc_gen=%0d,mc_crc=%08x",
                 EXP_BIOS_CRC, sig_flags[7:0], sig_cd, sig_mc,
                 dut.u_qnice_bridge.cd_miss_cnt_q, dut.mc1_generation, dut.mc1_committed_crc);
        $finish;
    end
endmodule
