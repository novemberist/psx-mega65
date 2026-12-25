// Full MEGA65 R6 M2M PlayStation Core Subsystem (Phase E).
// Integrates:
//   - b1_clocks (clk100 -> clk1x=33.8688MHz, clk2x=67.7376MHz, clk3x=101.6064MHz, clkvid=53.69MHz)
//   - d_psx_core (full Phase D PSX core) + c_spu_local (448 KiB SPU BRAM)
//   - c2_cpu_bridge (Bank 0 CPU/DMA/Loader) + e1_vram_bridge (skid-pipelined VRAM bridge)
//   - e1_sdram_phy (b2_arbiter BANK_MODE=3 + u44_controller 110 MHz + R6 MMCM/ODDR/IOBUF)
//   - d1_audio_path (44.1 kHz -> 48 kHz polyphase FIR in audio_clk = 12.288 MHz)
//   - d2_cd_ring (32-sector P65CD BRAM ring in qnice_clk = 50 MHz)
//   - d3_memcard_store (128 KiB MemCard 1 BRAM + persistence/CRC-32 guard)
//   - b3_video_tap (pre-scaler RGB tap telemetry) + e1_pad_mapper + e2_qnice_bridge
module e1_psx_m2m_core #(
    parameter integer PAL            = 0,
    parameter integer MHZ            = 110,
    parameter integer BANK_MODE      = 3,
    parameter integer CPU_QUOTA      = 5,
    parameter integer IS_SIMU        = 0,
    parameter integer PHY_SIM_BYPASS = 0,
    parameter [15:0]  QNICE_DEV_ID   = 16'h0110,
    parameter         AUDIO_COEFF_HEX = "audio_coeff_112.hex"
) (
    // Board 100 MHz clock & M2M resets
    input  wire        clk100_i,
    input  wire        reset_hard_i,
    input  wire        reset_soft_i,
    input  wire        pause_i,

    // Exported core & video clocks for M2M framework
    output wire        clk1x_o,
    output wire        rst1x_o,
    output wire        clk2x_o,
    output wire        clk3x_o,
    output wire        clkvid_o,
    output wire        rstvid_o,
    output wire        clk_sdr_o,
    output wire        rst_sdr_o,

    // QNICE MMIO bus (50 MHz)
    input  wire        qnice_clk_i,
    input  wire        qnice_rst_i,
    input  wire [15:0] qnice_dev_id_i,
    input  wire [27:0] qnice_dev_addr_i,
    input  wire [15:0] qnice_dev_data_i,
    output wire [15:0] qnice_dev_data_o,
    input  wire        qnice_dev_ce_i,
    input  wire        qnice_dev_we_i,
    output wire        qnice_dev_wait_o,

    // Native video output for M2M av_pipeline (clkvid domain)
    output wire        video_ce_o,
    output wire        video_field_o,
    output wire        video_hsync_o,
    output wire        video_vsync_o,
    output wire        video_hblank_o,
    output wire        video_vblank_o,
    output wire [7:0]  video_r_o,
    output wire [7:0]  video_g_o,
    output wire [7:0]  video_b_o,

    // Resampled 48 kHz stereo PCM for M2M audio DAC & HDMI (audio_clk = 12.288 MHz)
    input  wire        audio_clk_i,
    input  wire        audio_rst_i,
    output wire [15:0] audio_left_o,
    output wire [15:0] audio_right_o,
    output wire        audio_valid_o,

    // M2M Keyboard, Joysticks 1/2, POTs & OSD menu lock (clk1x domain)
    input  wire        osd_open_i,
    input  wire        pal60_i,
    input  wire [6:0]  kb_key_num_i,
    input  wire        kb_key_pressed_n_i,
    input  wire        joy1_up_n_i,
    input  wire        joy1_down_n_i,
    input  wire        joy1_left_n_i,
    input  wire        joy1_right_n_i,
    input  wire        joy1_fire_n_i,
    input  wire        joy2_up_n_i,
    input  wire        joy2_down_n_i,
    input  wire        joy2_left_n_i,
    input  wire        joy2_right_n_i,
    input  wire        joy2_fire_n_i,
    input  wire [7:0]  pot1_x_i,
    input  wire [7:0]  pot1_y_i,
    input  wire [7:0]  pot2_x_i,
    input  wire [7:0]  pot2_y_i,
    input  wire [1:0]  mouse_speed_i,

    // Status LEDs & DB9 power control (clk1x)
    output wire        activity_led_o,
    output wire        ctrl_initialized_o,
    output wire        db9_5v_disable_o,

    // Physical R6 U44 SDRAM pins
    output wire        sdram_clk_o,
    output wire        sdram_cke_o,
    output wire        sdram_ras_n_o,
    output wire        sdram_cas_n_o,
    output wire        sdram_we_n_o,
    output wire        sdram_cs_n_o,
    output wire [1:0]  sdram_ba_o,
    output wire [12:0] sdram_a_o,
    output wire        sdram_dqml_o,
    output wire        sdram_dqmh_o,
    inout  wire [15:0] sdram_dq_io,

    // Simulation-only hooks when PHY_SIM_BYPASS=1
    input  wire        sim_clk_sdr_i,
    input  wire        sim_rst_sdr_i,
    input  wire        sim_clk1x_i,
    input  wire        sim_clk2x_i,
    input  wire        sim_clk3x_i,
    input  wire        sim_clkvid_i,
    input  wire        sim_rst1x_i,
    input  wire [15:0] sim_dq_in_i,
    output wire [15:0] sim_dq_out_o,
    output wire [15:0] sim_dq_oe_o
);
    // -------------------------------------------------------------------------
    // Clocks & Resets (b1_clocks: 3 MMCMs for 1x/2x/3x/vid; bypassed in sim)
    // -------------------------------------------------------------------------
    wire clk1x, clk2x, clk3x, clkvid, b1_rst1x;
    wire clk2x_index_unused;

    generate
        if (PHY_SIM_BYPASS == 0) begin : gen_clocks
            b1_clocks #(
                .PAL         (PAL),
                .BUFFER_INPUT(0)
            ) u_clocks (
                .clk100       (clk100_i),
                .reset_request(reset_hard_i),
                .clk1x        (clk1x),
                .clk2x        (clk2x),
                .clk3x        (clk3x),
                .clkvid       (clkvid),
                .reset        (b1_rst1x),
                .clk2x_index  (clk2x_index_unused)
            );
        end else begin : gen_sim_clocks
            assign clk1x    = sim_clk1x_i;
            assign clk2x    = sim_clk2x_i;
            assign clk3x    = sim_clk3x_i;
            assign clkvid   = sim_clkvid_i;
            assign b1_rst1x = sim_rst1x_i;
            assign clk2x_index_unused = 1'b0;
        end
    endgenerate

    // Synchronize b1_rst1x cleanly into clk2x, clk3x, clkvid
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst2x_sync_reg  = 2'b11;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst3x_sync_reg  = 2'b11;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst_vid_sync_reg = 2'b11;
    always @(posedge clk2x)  rst2x_sync_reg   <= {rst2x_sync_reg[0],   b1_rst1x};
    always @(posedge clk3x)  rst3x_sync_reg   <= {rst3x_sync_reg[0],   b1_rst1x};
    always @(posedge clkvid) rst_vid_sync_reg <= {rst_vid_sync_reg[0], b1_rst1x};

    wire rst1x   = b1_rst1x;
    wire rst2x   = rst2x_sync_reg[1];
    wire rst3x   = rst3x_sync_reg[1];
    wire rst_vid = rst_vid_sync_reg[1];

    // Synchronize rst_sdr back to clk1x/clk2x/clk3x so an isolated SDRAM MMCM lock loss cleanly resets FIFO writers
    wire        clk_sdr, rst_sdr;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_rst_1x_s1 = 1'b1, sdr_rst_1x_s2 = 1'b1;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_rst_2x_s1 = 1'b1, sdr_rst_2x_s2 = 1'b1;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_rst_3x_s1 = 1'b1, sdr_rst_3x_s2 = 1'b1;
    always @(posedge clk1x) {sdr_rst_1x_s2, sdr_rst_1x_s1} <= {sdr_rst_1x_s1, rst_sdr};
    always @(posedge clk2x) {sdr_rst_2x_s2, sdr_rst_2x_s1} <= {sdr_rst_2x_s1, rst_sdr};
    always @(posedge clk3x) {sdr_rst_3x_s2, sdr_rst_3x_s1} <= {sdr_rst_3x_s1, rst_sdr};

    assign clk1x_o  = clk1x;
    assign rst1x_o  = rst1x;
    assign clk2x_o  = clk2x;
    assign clk3x_o  = clk3x;
    assign clkvid_o = clkvid;
    assign rstvid_o = rst_vid;

    // -------------------------------------------------------------------------
    // Pad Mapper & Mouse Decoder (clk1x)
    // -------------------------------------------------------------------------
    wire [15:0] pad1_buttons;
    wire        scan_any_pressed, keymap_we, keymap_reset, remap_capture_en;
    wire [6:0]  scan_key_code, keymap_pri, keymap_sec;
    wire [3:0]  keymap_idx;
    wire [1:0]  mouse_hw_mode, mouse_psx_port;
    wire        mouse_db9_port, mouse_port1_en, mouse_port2_en;
    wire        mouse_event, mouse_left, mouse_right, mask_joy1;
    wire [8:0]  mouse_x, mouse_y;
    wire [15:0] dbg_pot_xy, dbg_mouse_stat;
    wire        pad_menu_lock = osd_open_i || pause_i || remap_capture_en;

    e1_mouse_decoder u_mouse_decoder (
        .clk1x            (clk1x),
        .rst1x            (rst1x),
        .pad_menu_lock_i  (pad_menu_lock),
        .mouse_hw_mode_i  (mouse_hw_mode),
        .mouse_psx_port_i (mouse_psx_port),
        .mouse_db9_port_i (mouse_db9_port),
        .mouse_speed_i    (mouse_speed_i),
        .joy1_up_n_i      (joy1_up_n_i),
        .joy1_down_n_i    (joy1_down_n_i),
        .joy1_left_n_i    (joy1_left_n_i),
        .joy1_right_n_i   (joy1_right_n_i),
        .joy1_fire_n_i    (joy1_fire_n_i),
        .joy2_up_n_i      (joy2_up_n_i),
        .joy2_down_n_i    (joy2_down_n_i),
        .joy2_left_n_i    (joy2_left_n_i),
        .joy2_right_n_i   (joy2_right_n_i),
        .joy2_fire_n_i    (joy2_fire_n_i),
        .pot1_x_i         (pot1_x_i),
        .pot1_y_i         (pot1_y_i),
        .pot2_x_i         (pot2_x_i),
        .pot2_y_i         (pot2_y_i),
        .mouse_port1_en_o (mouse_port1_en),
        .mouse_port2_en_o (mouse_port2_en),
        .mouse_event_o    (mouse_event),
        .mouse_left_o     (mouse_left),
        .mouse_right_o    (mouse_right),
        .mouse_x_o        (mouse_x),
        .mouse_y_o        (mouse_y),
        .mask_joy1_o      (mask_joy1),
        .db9_5v_disable_o (db9_5v_disable_o),
        .dbg_pot_xy_o     (dbg_pot_xy),
        .dbg_mouse_stat_o (dbg_mouse_stat)
    );

    e1_pad_mapper u_pad_mapper (
        .clk1x             (clk1x),
        .rst1x             (rst1x),
        .pad_menu_lock_i   (pad_menu_lock),
        .joy1_mask_i       (mask_joy1),
        .kb_key_num_i      (kb_key_num_i),
        .kb_key_pressed_n_i(kb_key_pressed_n_i),
        .joy1_up_n_i       (joy1_up_n_i),
        .joy1_down_n_i     (joy1_down_n_i),
        .joy1_left_n_i     (joy1_left_n_i),
        .joy1_right_n_i    (joy1_right_n_i),
        .joy1_fire_n_i     (joy1_fire_n_i),
        .keymap_we_i       (keymap_we),
        .keymap_reset_i    (keymap_reset),
        .remap_capture_i   (remap_capture_en),
        .keymap_idx_i      (keymap_idx),
        .keymap_pri_i      (keymap_pri),
        .keymap_sec_i      (keymap_sec),
        .pad1_buttons_o    (pad1_buttons),
        .scan_any_pressed_o(scan_any_pressed),
        .scan_key_code_o   (scan_key_code)
    );

    // -------------------------------------------------------------------------
    // QNICE Bridge Control & Status Signals
    // -------------------------------------------------------------------------
    wire        qnice_core_rst_req;
    wire [1:0]  biosregion, cd_region_in, cd_region_out;
    wire        is_pal, has_cd, lid_open, pad1_enable;
    wire        reset_from_cd, is_paused;

    wire        ctrl_initialized, refresh_late;
    wire [10:0] max_refresh_gap;
    assign clk_sdr_o          = clk_sdr;
    assign rst_sdr_o          = rst_sdr;
    assign ctrl_initialized_o = ctrl_initialized;

    wire        loader_active, loader_req_valid, loader_req_write, loader_req_last;
    wire [23:3] loader_req_addr;
    wire [63:0] loader_req_wdata, loader_rsp_data;
    wire [7:0]  loader_req_be;
    wire        loader_req_ready, loader_rsp_valid, loader_wr_done;

    wire        cd_dma_wr_en, cd_host_commit_req, cd_host_commit_invalidate, cd_host_commit_busy;
    wire        cd_host_toc_req, cd_host_toc_busy, cd_host_miss_valid, cd_host_consume_pulse, cd_host_replay_busy;
    wire [4:0]  cd_dma_wr_slot, cd_host_commit_slot, cd_host_last_slot;
    wire [10:0] cd_dma_wr_idx;
    wire [15:0] cd_dma_wr_data;
    wire [23:0] cd_host_commit_lba, cd_host_miss_lba, cd_host_last_lba;
    wire [3:0]  cd_host_commit_gen;
    wire [8:0]  cd_host_toc_addr;
    wire [31:0] cd_host_toc_data;

    wire        bridge_activity_led;
    wire        mc1_mounted, mc1_available, mc1_host_load_req, mc1_host_save_req;
    wire        mc1_host_save_commit, mc1_host_save_abort, mc1_export_word_valid;
    wire [15:0] mc1_export_word_data;
    wire        mc1_direct_we, mc1_direct_done, mc1_direct_copy;
    wire [13:0] mc1_direct_addr;
    wire [63:0] mc1_direct_din;
    wire        mc1_rd, mc1_wr, mc1_ack, mc1_write;
    wire [6:0]  mc1_lba;
    wire [8:0]  mc1_addr;
    wire [15:0] mc1_data_in, mc1_data_out;
    wire        mc1_dirty, mc1_active_copy, mc1_saving, mc_changed_w, mc_saving_w;
    wire [31:0] mc1_generation, mc1_committed_crc, mc1_export_crc;
    wire [16:0] mc1_export_word_cnt;

    wire        aud_active;
    wire [6:0]  aud_fifo_level;
    wire [31:0] aud_underrun_cnt, aud_overrun_cnt;

    wire        tap_frame_valid, tap_frame_field, tap_frame_pal;
    wire [15:0] tap_frame_count;
    wire [31:0] tap_frame_crc32, tap_frame_pixels, tap_frame_vsync_clks_unused;
    wire [11:0] tap_frame_lines, tap_min_px_unused, tap_max_px_unused;
    wire [15:0] tap_h_off_unused;

    wire        bridge_idle, vram_drained;
    wire        core_rst_1x = rst1x || reset_soft_i || qnice_core_rst_req || sdr_rst_1x_s2;
    wire        bridge_rst_3x = rst3x || sdr_rst_3x_s2;
    wire        bridge_rst_2x = rst2x || sdr_rst_2x_s2;

    e2_qnice_bridge #(
        .DEV_ID(QNICE_DEV_ID)
    ) u_qnice_bridge (
        .qnice_clk               (qnice_clk_i),
        .qnice_rst               (qnice_rst_i),
        .dev_id_i                (qnice_dev_id_i),
        .addr_i                  (qnice_dev_addr_i),
        .data_i                  (qnice_dev_data_i),
        .data_o                  (qnice_dev_data_o),
        .ce_i                    (qnice_dev_ce_i),
        .we_i                    (qnice_dev_we_i),
        .wait_o                  (qnice_dev_wait_o),
        .clk1x                   (clk1x),
        .rst1x                   (rst1x),
        .b1_locked_i             (!b1_rst1x),
        .core_reset_req_o        (qnice_core_rst_req),
        .biosregion_o            (biosregion),
        .is_pal_o                (is_pal),
        .has_cd_o                (has_cd),
        .lid_open_o              (lid_open),
        .cd_region_in_o          (cd_region_in),
        .pad1_enable_o           (pad1_enable),
        .cd_region_out_i         (cd_region_out),
        .reset_from_cd_i         (reset_from_cd),
        .is_paused_i             (is_paused),
        .scan_any_pressed_i      (scan_any_pressed),
        .scan_key_code_i         (scan_key_code),
        .dbg_pot_xy_i            (dbg_pot_xy),
        .dbg_mouse_stat_i        (dbg_mouse_stat),
        .keymap_we_o             (keymap_we),
        .keymap_reset_o          (keymap_reset),
        .keymap_idx_o            (keymap_idx),
        .keymap_pri_o            (keymap_pri),
        .keymap_sec_o            (keymap_sec),
        .mouse_hw_mode_o         (mouse_hw_mode),
        .mouse_psx_port_o        (mouse_psx_port),
        .mouse_db9_port_o        (mouse_db9_port),
        .remap_capture_en_o      (remap_capture_en),
        .clk3x                   (clk3x),
        .rst3x                   (rst3x),
        .bridge_idle_i           (bridge_idle),
        .clk_sdr                 (clk_sdr),
        .rst_sdr                 (rst_sdr),
        .ctrl_initialized_i      (ctrl_initialized),
        .refresh_late_i          (refresh_late),
        .max_refresh_gap_i       (max_refresh_gap),
        .loader_active_o         (loader_active),
        .loader_req_valid_o      (loader_req_valid),
        .loader_req_write_o      (loader_req_write),
        .loader_req_last_o       (loader_req_last),
        .loader_req_addr_o       (loader_req_addr),
        .loader_req_wdata_o      (loader_req_wdata),
        .loader_req_be_o         (loader_req_be),
        .loader_req_ready_i      (loader_req_ready),
        .loader_rsp_valid_i      (loader_rsp_valid),
        .loader_rsp_data_i       (loader_rsp_data),
        .loader_wr_done_i        (loader_wr_done),
        .cd_dma_wr_en_o          (cd_dma_wr_en),
        .cd_dma_wr_slot_o        (cd_dma_wr_slot),
        .cd_dma_wr_idx_o         (cd_dma_wr_idx),
        .cd_dma_wr_data_o        (cd_dma_wr_data),
        .cd_host_commit_req_o    (cd_host_commit_req),
        .cd_host_commit_slot_o   (cd_host_commit_slot),
        .cd_host_commit_lba_o    (cd_host_commit_lba),
        .cd_host_commit_gen_o    (cd_host_commit_gen),
        .cd_host_commit_invalidate_o(cd_host_commit_invalidate),
        .cd_host_commit_busy_i   (cd_host_commit_busy),
        .cd_host_toc_req_o       (cd_host_toc_req),
        .cd_host_toc_addr_o      (cd_host_toc_addr),
        .cd_host_toc_data_o      (cd_host_toc_data),
        .cd_host_toc_busy_i      (cd_host_toc_busy),
        .cd_host_miss_valid_i    (cd_host_miss_valid),
        .cd_host_miss_lba_i      (cd_host_miss_lba),
        .cd_host_consume_pulse_i (cd_host_consume_pulse),
        .cd_host_last_lba_i      (cd_host_last_lba),
        .cd_host_last_slot_i     (cd_host_last_slot),
        .cd_host_replay_busy_i   (cd_host_replay_busy),
        .clk2x                   (clk2x),
        .rst2x                   (rst2x),
        .vram_drained_i          (vram_drained),
        .mc1_mounted_o           (mc1_mounted),
        .mc1_available_o         (mc1_available),
        .mc1_host_load_req_o     (mc1_host_load_req),
        .mc1_host_save_req_o     (mc1_host_save_req),
        .mc1_host_save_commit_o  (mc1_host_save_commit),
        .mc1_host_save_abort_o   (mc1_host_save_abort),
        .mc1_export_word_valid_o (mc1_export_word_valid),
        .mc1_export_word_data_o  (mc1_export_word_data),
        .mc1_direct_we_o         (mc1_direct_we),
        .mc1_direct_addr_o       (mc1_direct_addr),
        .mc1_direct_din_o        (mc1_direct_din),
        .mc1_direct_done_o       (mc1_direct_done),
        .mc1_direct_copy_o       (mc1_direct_copy),
        .mc1_rd_i                (mc1_rd),
        .mc1_wr_i                (mc1_wr),
        .mc1_lba_i               (mc1_lba),
        .mc1_ack_o               (mc1_ack),
        .mc1_write_o             (mc1_write),
        .mc1_addr_o              (mc1_addr),
        .mc1_data_in_o           (mc1_data_in),
        .mc1_data_out_i          (mc1_data_out),
        .mc1_dirty_i             (mc1_dirty),
        .mc1_active_copy_i       (mc1_active_copy),
        .mc1_generation_i        (mc1_generation),
        .mc1_committed_crc_i     (mc1_committed_crc),
        .mc1_export_crc_i        (mc1_export_crc),
        .mc1_export_word_cnt_i   (mc1_export_word_cnt),
        .mc1_saving_i            (mc1_saving || mc_saving_w),
        .clk_aud                 (audio_clk_i),
        .rst_aud                 (audio_rst_i),
        .aud_active_i            (aud_active),
        .aud_fifo_level_i        (aud_fifo_level),
        .aud_underrun_cnt_i      (aud_underrun_cnt),
        .aud_overrun_cnt_i       (aud_overrun_cnt),
        .clkvid                  (clkvid),
        .rst_vid                 (rst_vid),
        .tap_frame_valid_i       (tap_frame_valid),
        .tap_frame_count_i       (tap_frame_count),
        .tap_frame_crc32_i       (tap_frame_crc32),
        .tap_frame_pixels_i      (tap_frame_pixels),
        .tap_frame_lines_i       (tap_frame_lines),
        .tap_frame_field_i       (tap_frame_field),
        .tap_frame_pal_i         (tap_frame_pal),
        .activity_led_o          (bridge_activity_led)
    );

    // -------------------------------------------------------------------------
    // Full Phase D PSX Core + SPU Local BRAM
    // -------------------------------------------------------------------------
    wire [31:0] ram_dataWrite, ram_dataRead32, ram_dmafifo_data, cache_data, dma_data;
    wire [24:0] ram_Adr;
    wire [1:0]  ram_cntDMA;
    wire [3:0]  ram_be, cache_wr;
    wire        ram_rnw, ram_ena, ram_dma, ram_cache, ram_done;
    wire [22:0] ram_dmafifo_adr;
    wire        ram_dmafifo_empty, ram_dmafifo_read, dma_wr, dma_reqprocessed;
    wire [7:0]  cache_addr;

    wire        vram_busy, vram_rd, vram_we, vram_dout_ready;
    wire [7:0]  vram_burstcnt, vram_be;
    wire [27:0] vram_addr;
    wire [63:0] vram_dout, vram_din;

    wire        mc_busy, mc_rd, mc_we, mc_dout_ready;
    wire [7:0]  mc_burstcnt, mc_be;
    wire [16:3] mc_addr;
    wire [63:0] mc_dout, mc_din;
    wire        mc_core_load, mc_core_save;

    wire [31:0] spuram_dataWrite, spuram_dataRead;
    wire [18:0] spuram_Adr;
    wire [3:0]  spuram_be;
    wire        spuram_rnw, spuram_ena, spuram_done;

    wire        cd_hps_req, cd_hps_ack, cd_hps_write;
    wire [31:0] cd_hps_lba;
    wire [15:0] cd_hps_data;
    wire        trackinfo_write, cd_slow_unused;
    wire [8:0]  trackinfo_addr;
    wire [31:0] trackinfo_data;

    wire        video_ce_w, video_interlace_w, video_pal_w;
    wire        video_hsync_w, video_vsync_w, video_hblank_w, video_vblank_w;
    wire [7:0]  video_r_w, video_g_w, video_b_w;
    wire [15:0] sound_out_left, sound_out_right;

    reg pal60_1x_reg;
    always @(posedge clk1x) begin
        if (rst1x)
            pal60_1x_reg <= 1'b1;
        else
            pal60_1x_reg <= pal60_i;
    end

`ifdef SYNTHESIS
    d_psx_core u_psx (
`else
    d_psx_core #(
        .IS_SIMU(IS_SIMU)
    ) u_psx (
`endif
        .clk1x             (clk1x),
        .clk2x             (clk2x),
        .clk3x             (clk3x),
        .clkvid            (clkvid),
        .reset             (core_rst_1x),
        .biosregion        (biosregion),
        .isPal_in          (is_pal),
        .pal60_in          (pal60_1x_reg),
        .isPaused          (is_paused),
        .pad1_enable       (pad1_enable),
        .pad_menu_lock     (pad_menu_lock),
        .pad1_buttons      (pad1_buttons),
        .mouse_port1_en    (mouse_port1_en),
        .mouse_port2_en    (mouse_port2_en),
        .mouse_event       (mouse_event),
        .mouse_left        (mouse_left),
        .mouse_right       (mouse_right),
        .mouse_x           (mouse_x),
        .mouse_y           (mouse_y),
        .ram_dataWrite     (ram_dataWrite),
        .ram_dataRead32    (ram_dataRead32),
        .ram_Adr           (ram_Adr),
        .ram_cntDMA        (ram_cntDMA),
        .ram_be            (ram_be),
        .ram_rnw           (ram_rnw),
        .ram_ena           (ram_ena),
        .ram_dma           (ram_dma),
        .ram_cache         (ram_cache),
        .ram_done          (ram_done),
        .ram_dmafifo_adr   (ram_dmafifo_adr),
        .ram_dmafifo_data  (ram_dmafifo_data),
        .ram_dmafifo_empty (ram_dmafifo_empty),
        .ram_dmafifo_read  (ram_dmafifo_read),
        .cache_wr          (cache_wr),
        .cache_data        (cache_data),
        .cache_addr        (cache_addr),
        .dma_wr            (dma_wr),
        .dma_reqprocessed  (dma_reqprocessed),
        .dma_data          (dma_data),
        .vram_busy         (vram_busy),
        .vram_burstcnt     (vram_burstcnt),
        .vram_addr         (vram_addr),
        .vram_dout         (vram_dout),
        .vram_dout_ready   (vram_dout_ready),
        .vram_rd           (vram_rd),
        .vram_din          (vram_din),
        .vram_be           (vram_be),
        .vram_we           (vram_we),
        .mc_busy           (mc_busy),
        .mc_burstcnt       (mc_burstcnt),
        .mc_addr           (mc_addr),
        .mc_dout           (mc_dout),
        .mc_dout_ready     (mc_dout_ready),
        .mc_rd             (mc_rd),
        .mc_din            (mc_din),
        .mc_be             (mc_be),
        .mc_we             (mc_we),
        .spuram_dataWrite  (spuram_dataWrite),
        .spuram_Adr        (spuram_Adr),
        .spuram_be         (spuram_be),
        .spuram_rnw        (spuram_rnw),
        .spuram_ena        (spuram_ena),
        .spuram_dataRead   (spuram_dataRead),
        .spuram_done       (spuram_done),
        .cd_region_in      (cd_region_in),
        .cd_region_out     (cd_region_out),
        .hasCD             (has_cd),
        .LIDopen           (lid_open),
        .fastCD            (1'b0),
        .pauseOnCDSlow     (1'b1),
        .trackinfo_data    (trackinfo_data),
        .trackinfo_addr    (trackinfo_addr),
        .trackinfo_write   (trackinfo_write),
        .resetFromCD       (reset_from_cd),
        .cd_hps_req        (cd_hps_req),
        .cd_hps_lba        (cd_hps_lba),
        .cd_hps_ack        (cd_hps_ack),
        .cd_hps_write      (cd_hps_write),
        .cd_hps_data       (cd_hps_data),
        .cd_slow           (cd_slow_unused),
        .memcard_changed   (mc_changed_w),
        .saving_memcard    (mc_saving_w),
        .memcard1_load     (mc_core_load),
        .memcard_save      (mc_core_save),
        .memcard1_mounted  (mc1_mounted),
        .memcard1_available(mc1_available),
        .memcard1_rd       (mc1_rd),
        .memcard1_wr       (mc1_wr),
        .memcard1_lba      (mc1_lba),
        .memcard1_ack      (mc1_ack),
        .memcard1_write    (mc1_write),
        .memcard1_addr     (mc1_addr),
        .memcard1_dataIn   (mc1_data_in),
        .memcard1_dataOut  (mc1_data_out),
        .hsync             (video_hsync_w),
        .vsync             (video_vsync_w),
        .hblank            (video_hblank_w),
        .vblank            (video_vblank_w),
        .video_ce          (video_ce_w),
        .video_interlace   (video_interlace_w),
        .video_isPal       (video_pal_w),
        .video_r           (video_r_w),
        .video_g           (video_g_w),
        .video_b           (video_b_w),
        .sound_out_left    (sound_out_left),
        .sound_out_right   (sound_out_right)
    );

    c_spu_local u_spu_local (
        .clk1x           (clk1x),
        .reset           (core_rst_1x),
        .spuram_Adr      (spuram_Adr),
        .spuram_dataWrite(spuram_dataWrite),
        .spuram_be       (spuram_be),
        .spuram_rnw      (spuram_rnw),
        .spuram_ena      (spuram_ena),
        .spuram_dataRead (spuram_dataRead),
        .spuram_done     (spuram_done)
    );

    // -------------------------------------------------------------------------
    // Audio Resampler (D1), CD Ring (D2), MemCard Store (D3), Video Tap (B3)
    // -------------------------------------------------------------------------
    d1_audio_path #(
        .TAPS      (112),
        .COEFF_FILE(AUDIO_COEFF_HEX)
    ) u_audio (
        .clk1x            (clk1x),
        .rst_1x           (core_rst_1x),
        .core_paused      (is_paused),
        .sound_left       (sound_out_left),
        .sound_right      (sound_out_right),
        .sample_strobe_en (1'b0),
        .sample_strobe_ext(1'b0),
        .clk_aud          (audio_clk_i),
        .rst_aud          (audio_rst_i),
        .aud_left         (audio_left_o),
        .aud_right        (audio_right_o),
        .aud_valid        (audio_valid_o),
        .underrun_cnt     (aud_underrun_cnt),
        .overrun_cnt      (aud_overrun_cnt),
        .fifo_level       (aud_fifo_level),
        .active           (aud_active)
    );

    d2_cd_ring u_cd_ring (
        .dma_clk               (qnice_clk_i),
        .dma_rst               (qnice_rst_i),
        .dma_wr_en             (cd_dma_wr_en),
        .dma_wr_slot           (cd_dma_wr_slot),
        .dma_wr_idx            (cd_dma_wr_idx),
        .dma_wr_data           (cd_dma_wr_data),
        .host_commit_req       (cd_host_commit_req),
        .host_commit_slot      (cd_host_commit_slot),
        .host_commit_lba       (cd_host_commit_lba),
        .host_commit_gen       (cd_host_commit_gen),
        .host_commit_invalidate(cd_host_commit_invalidate),
        .host_commit_busy      (cd_host_commit_busy),
        .host_toc_req          (cd_host_toc_req),
        .host_toc_addr         (cd_host_toc_addr),
        .host_toc_data         (cd_host_toc_data),
        .host_toc_busy         (cd_host_toc_busy),
        .host_miss_valid       (cd_host_miss_valid),
        .host_miss_lba         (cd_host_miss_lba),
        .host_consume_pulse    (cd_host_consume_pulse),
        .host_last_lba         (cd_host_last_lba),
        .host_last_slot        (cd_host_last_slot),
        .host_replay_busy      (cd_host_replay_busy),
        .clk1x                 (clk1x),
        .rst_1x                (rst1x),
        .cd_hps_req            (cd_hps_req),
        .cd_hps_lba            (cd_hps_lba),
        .cd_hps_ack            (cd_hps_ack),
        .cd_hps_write          (cd_hps_write),
        .cd_hps_data           (cd_hps_data),
        .trackinfo_write       (trackinfo_write),
        .trackinfo_addr        (trackinfo_addr),
        .trackinfo_data        (trackinfo_data)
    );

    // Pulse-stretch CD sector transfers (~62 ms in clk1x) onto shared drive LED with zero CDC.
    reg [20:0] cd_act_led_cnt;
    reg        cd_hps_ack_d;
    always @(posedge clk1x) begin
        if (rst1x) begin
            cd_act_led_cnt <= 21'd0;
            cd_hps_ack_d   <= 1'b0;
        end else begin
            cd_hps_ack_d <= cd_hps_ack;
            if (cd_hps_ack && !cd_hps_ack_d)
                cd_act_led_cnt <= 21'h1FFFFF;
            else if (cd_act_led_cnt != 21'd0)
                cd_act_led_cnt <= cd_act_led_cnt - 21'd1;
        end
    end
    assign activity_led_o = bridge_activity_led || (cd_act_led_cnt != 21'd0);

    d3_memcard_store u_memcard_store (
        .clk2x            (clk2x),
        .rst_2x           (rst2x),
        .mc_we            (mc_we),
        .mc_rd            (mc_rd),
        .mc_addr          (mc_addr),
        .mc_burstcnt      (mc_burstcnt),
        .mc_din           (mc_din),
        .mc_be            (mc_be),
        .mc_busy          (mc_busy),
        .mc_dout          (mc_dout),
        .mc_dout_ready    (mc_dout_ready),
        .memcard_changed  (mc_changed_w),
        .saving_memcard   (mc_saving_w),
        .host_load_req    (mc1_host_load_req),
        .host_save_req    (mc1_host_save_req),
        .host_save_commit (mc1_host_save_commit),
        .host_save_abort  (mc1_host_save_abort),
        .export_word_valid(mc1_export_word_valid),
        .export_word_data (mc1_export_word_data),
        .host_direct_we   (mc1_direct_we),
        .host_direct_addr (mc1_direct_addr),
        .host_direct_din  (mc1_direct_din),
        .host_direct_done (mc1_direct_done),
        .host_direct_copy (mc1_direct_copy),
        .core_memcard_load(mc_core_load),
        .core_memcard_save(mc_core_save),
        .dirty_latched    (mc1_dirty),
        .active_copy      (mc1_active_copy),
        .generation       (mc1_generation),
        .committed_crc    (mc1_committed_crc),
        .export_crc       (mc1_export_crc),
        .export_word_cnt  (mc1_export_word_cnt),
        .save_in_progress (mc1_saving)
    );

    // M2M scandoubler requires per-line HBlank falling edges even during VBlank
    // (gpu_videoout_async holds video_hblank_w=1 throughout WAITINVSYNC, which stops
    // scandoubler.v from shifting vso/vbo and suppresses VGA_VS). Track exact active-line
    // HSync-fall -> HBlank positions (deterministic per-line clkCnt reset; no hysteresis)
    // and emit registered, continuous HSync-locked HBlank pulses across active and VBlank
    // lines with +8 clkvid right-edge pad so the 1-clk last pixel is not clipped.
    reg        vid_prev_hs, vid_prev_hb;
    reg [11:0] vid_hs_age;
    reg [11:0] vid_hb_fall_pos, vid_hb_rise_pos;
    always @(posedge clkvid) begin
        if (rst_vid) begin
            vid_prev_hs     <= 1'b0;
            vid_prev_hb     <= 1'b1;
            vid_hs_age      <= 12'd4095;
            vid_hb_fall_pos <= 12'd420;
            vid_hb_rise_pos <= 12'd2980;
        end else begin
            vid_prev_hs <= video_hsync_w;
            vid_prev_hb <= video_hblank_w;
            if (vid_prev_hs && !video_hsync_w) begin
                vid_hs_age <= 12'd0;
            end else if (vid_hs_age != 12'd4095) begin
                vid_hs_age <= vid_hs_age + 12'd1;
            end
            if (!video_vblank_w) begin
                if (vid_prev_hb && !video_hblank_w && (vid_hs_age > 12'd16) && (vid_hs_age < 12'd1500))
                    vid_hb_fall_pos <= vid_hs_age;
                if (!vid_prev_hb && video_hblank_w && (vid_hs_age > vid_hb_fall_pos + 12'd64) && (vid_hs_age < 12'd3300))
                    vid_hb_rise_pos <= vid_hs_age;
            end
        end
    end

    wire [11:0] vid_hb_fall_cmp = (vid_hb_fall_pos > 12'd1) ? (vid_hb_fall_pos - 12'd1) : 12'd0;
    wire [11:0] vid_hb_rise_cmp = (vid_hb_rise_pos < 12'd3340) ? (vid_hb_rise_pos + 12'd7) : vid_hb_rise_pos;
    reg         vid_hb_out_q;
    always @(posedge clkvid) begin
        if (rst_vid)
            vid_hb_out_q <= 1'b1;
        else
            vid_hb_out_q <= !(vid_hs_age >= vid_hb_fall_cmp && vid_hs_age < vid_hb_rise_cmp);
    end

    // Synthetic 60 Hz 240p black-screen sync while PSX core is held in cold reset so the
    // VGA monitor locks cleanly before frame 0 of the boot sequence; switches synchronously
    // on the first real VSync after reset release. Brief soft-reset pulses (< 19 us) never re-engage.
    (* DONT_TOUCH = "TRUE" *) reg core_rst_1x_reg;
    always @(posedge clk1x) begin
        if (rst1x) core_rst_1x_reg <= 1'b1;
        else       core_rst_1x_reg <= core_rst_1x;
    end

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg core_rst_vid_s1_reg = 1'b1, core_rst_vid_s2_reg = 1'b1;
    always @(posedge clkvid) begin
        if (rst_vid) begin
            core_rst_vid_s1_reg <= 1'b1;
            core_rst_vid_s2_reg <= 1'b1;
        end else begin
            core_rst_vid_s1_reg <= core_rst_1x_reg;
            core_rst_vid_s2_reg <= core_rst_vid_s1_reg;
        end
    end

    reg        vid_use_syn;
    reg [10:0] core_rst_vid_hold;
    reg        vid_prev_vs;
    reg [11:0] syn_hcnt;
    reg  [8:0] syn_vcnt;
    always @(posedge clkvid) begin
        if (rst_vid) begin
            vid_use_syn       <= 1'b1;
            core_rst_vid_hold <= 11'd0;
            vid_prev_vs       <= 1'b0;
            syn_hcnt          <= 12'd0;
            syn_vcnt          <= 9'd0;
        end else begin
            vid_prev_vs <= video_vsync_w;
            if (syn_hcnt == 12'd3412) begin
                syn_hcnt <= 12'd0;
                if (syn_vcnt == 9'd262) syn_vcnt <= 9'd0;
                else                    syn_vcnt <= syn_vcnt + 9'd1;
            end else begin
                syn_hcnt <= syn_hcnt + 12'd1;
            end

            if (core_rst_vid_s2_reg) begin
                if (core_rst_vid_hold != 11'd1024)
                    core_rst_vid_hold <= core_rst_vid_hold + 11'd1;
                if (core_rst_vid_hold >= 11'd1024)
                    vid_use_syn <= 1'b1;
            end else begin
                core_rst_vid_hold <= 11'd0;
                if (!vid_prev_vs && video_vsync_w)
                    vid_use_syn <= 1'b0;
            end
        end
    end

    wire syn_hs = (syn_hcnt < 12'd252);
    wire syn_hb = !(syn_hcnt >= 12'd672 && syn_hcnt < 12'd3232);
    wire syn_vs = (syn_vcnt < 9'd3);
    wire syn_vb = (syn_vcnt < 9'd23);
    wire syn_ce = (syn_hcnt[2:0] == 3'd0);

    wire vid_blank_mask = vid_hb_out_q || video_vblank_w;
    // The widened HBlank window must not add samples: drop pixel enables in the pad between the two edges.
    // VBlank lines keep all enables because their HBlank is purely synthetic.
    wire vid_pad_ce = video_hblank_w && !vid_hb_out_q && !video_vblank_w;
    assign video_ce_o     = vid_use_syn ? syn_ce : (video_ce_w && !vid_pad_ce);
    assign video_hsync_o  = vid_use_syn ? syn_hs : video_hsync_w;
    assign video_vsync_o  = vid_use_syn ? syn_vs : video_vsync_w;
    assign video_hblank_o = vid_use_syn ? syn_hb : vid_hb_out_q;
    assign video_vblank_o = vid_use_syn ? syn_vb : video_vblank_w;
    assign video_r_o      = (vid_use_syn || vid_blank_mask) ? 8'd0 : video_r_w;
    assign video_g_o      = (vid_use_syn || vid_blank_mask) ? 8'd0 : video_g_w;
    assign video_b_o      = (vid_use_syn || vid_blank_mask) ? 8'd0 : video_b_w;
    assign video_field_o  = vid_use_syn ? 1'b0 : video_interlace_w;

    b3_video_tap u_video_tap (
        .clkvid           (clkvid),
        .rst_vid          (rst_vid),
        .video_ce         (video_ce_w),
        .video_hsync      (video_hsync_w),
        .video_vsync      (video_vsync_w),
        .video_hblank     (video_hblank_w),
        .video_vblank     (video_vblank_w),
        .video_interlace  (video_interlace_w),
        .video_pal        (video_pal_w),
        .video_r          (video_r_w),
        .video_g          (video_g_w),
        .video_b          (video_b_w),
        .frame_valid      (tap_frame_valid),
        .frame_count      (tap_frame_count),
        .frame_crc32      (tap_frame_crc32),
        .frame_pixels     (tap_frame_pixels),
        .frame_lines      (tap_frame_lines),
        .frame_line_min_px(tap_min_px_unused),
        .frame_line_max_px(tap_max_px_unused),
        .frame_field      (tap_frame_field),
        .frame_pal        (tap_frame_pal),
        .frame_vsync_clks (tap_frame_vsync_clks_unused),
        .frame_h_offset   (tap_h_off_unused)
    );

    // -------------------------------------------------------------------------
    // SDRAM Bridges & R6 U44 Controller/PHY
    // -------------------------------------------------------------------------
    wire        cpu_req_valid, cpu_req_write, cpu_req_last, cpu_req_ready;
    wire [23:3] cpu_req_addr;
    wire [63:0] cpu_req_wdata, cpu_rsp_data;
    wire [7:0]  cpu_req_be;
    wire        cpu_rsp_valid, cpu_wr_done;

    // Local pipeline flop for loader_active near c2_cpu_bridge to meet 110 MHz IOB setup
    (* DONT_TOUCH = "TRUE" *) reg loader_active_sdr_q;
    always @(posedge clk_sdr) begin
        if (rst_sdr) loader_active_sdr_q <= 1'b0;
        else         loader_active_sdr_q <= loader_active;
    end

    // psx_top re-times the external reset: reset_intern reaches dma.vhd/memorymux only 3 clk1x cycles after
    // core_rst_1x is released. Until then a ram_ena frozen by the reset (ce=0) must not reach the bridge.
    reg [1:0] ram_ena_mask_cnt;
    always @(posedge clk1x) begin
        if (core_rst_1x)                   ram_ena_mask_cnt <= 2'd3;
        else if (ram_ena_mask_cnt != 2'd0) ram_ena_mask_cnt <= ram_ena_mask_cnt - 2'd1;
    end

    c2_cpu_bridge u_cpu_bridge (
        .clk1x            (clk1x),
        .clk3x            (clk3x),
        .rst_psx          (bridge_rst_3x),
        .ram_ena          (ram_ena && !core_rst_1x && (ram_ena_mask_cnt == 2'd0)),
        .ram_rnw          (ram_rnw),
        .ram_dma          (ram_dma),
        .ram_cache        (ram_cache),
        .ram_cntDMA       (ram_cntDMA),
        .ram_Adr          (ram_Adr),
        .ram_be           (ram_be),
        .ram_dataWrite    (ram_dataWrite),
        .ram_done         (ram_done),
        .ram_dataRead32   (ram_dataRead32),
        .cache_wr         (cache_wr),
        .cache_data       (cache_data),
        .cache_addr       (cache_addr),
        .ram_dmafifo_adr  (ram_dmafifo_adr),
        .ram_dmafifo_data (ram_dmafifo_data),
        .ram_dmafifo_empty(ram_dmafifo_empty),
        .ram_dmafifo_read (ram_dmafifo_read),
        .dma_wr           (dma_wr),
        .dma_reqprocessed (dma_reqprocessed),
        .dma_data         (dma_data),
        .loader_active    (loader_active_sdr_q),
        .loader_req_valid (loader_req_valid),
        .loader_req_write (loader_req_write),
        .loader_req_last  (loader_req_last),
        .loader_req_addr  (loader_req_addr),
        .loader_req_wdata (loader_req_wdata),
        .loader_req_be    (loader_req_be),
        .loader_req_ready (loader_req_ready),
        .loader_rsp_valid (loader_rsp_valid),
        .loader_rsp_data  (loader_rsp_data),
        .loader_wr_done   (loader_wr_done),
        .clk_sdr          (clk_sdr),
        .rst_sdr          (rst_sdr),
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
        .bridge_idle      (bridge_idle)
    );

    wire        vram_req_valid, vram_req_write, vram_req_is_short, vram_req_ready;
    wire [19:3] vram_req_addr;
    wire [63:0] vram_req_wdata, vram_rsp_data;
    wire [7:0]  vram_req_be;
    wire        vram_rsp_valid, vram_wr_done;

    e1_vram_bridge u_vram_bridge (
        .clk2x          (clk2x),
        .rst2x          (bridge_rst_2x),
        .vram_rd        (vram_rd),
        .vram_we        (vram_we),
        .vram_addr      (vram_addr),
        .vram_burstcnt  (vram_burstcnt),
        .vram_be        (vram_be),
        .vram_din       (vram_din),
        .vram_busy      (vram_busy),
        .vram_dout      (vram_dout),
        .vram_dout_ready(vram_dout_ready),
        .bridge_drained (vram_drained),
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

    e1_sdram_phy #(
        .MHZ           (MHZ),
        .BANK_MODE     (BANK_MODE),
        .CPU_QUOTA     (CPU_QUOTA),
        .PHY_SIM_BYPASS(PHY_SIM_BYPASS)
    ) u_sdram_phy (
        .clk100_i           (clk100_i),
        .rst_i              (b1_rst1x),
        .sim_clk_sdr_i      (sim_clk_sdr_i),
        .sim_rst_sdr_i      (sim_rst_sdr_i),
        .clk_sdr_o          (clk_sdr),
        .rst_sdr_o          (rst_sdr),
        .ctrl_initialized_o (ctrl_initialized),
        .refresh_late_o     (refresh_late),
        .max_refresh_gap_o  (max_refresh_gap),
        .cpu_req_valid      (cpu_req_valid),
        .cpu_req_write      (cpu_req_write),
        .cpu_req_last       (cpu_req_last),
        .cpu_req_addr       (cpu_req_addr),
        .cpu_req_wdata      (cpu_req_wdata),
        .cpu_req_be         (cpu_req_be),
        .cpu_req_ready      (cpu_req_ready),
        .cpu_rsp_valid      (cpu_rsp_valid),
        .cpu_rsp_data       (cpu_rsp_data),
        .cpu_wr_done        (cpu_wr_done),
        .vram_req_valid     (vram_req_valid),
        .vram_req_write     (vram_req_write),
        .vram_req_is_short  (vram_req_is_short),
        .vram_req_addr      (vram_req_addr),
        .vram_req_wdata     (vram_req_wdata),
        .vram_req_be        (vram_req_be),
        .vram_req_ready     (vram_req_ready),
        .vram_rsp_valid     (vram_rsp_valid),
        .vram_rsp_data      (vram_rsp_data),
        .vram_wr_done       (vram_wr_done),
        .sdram_clk_o        (sdram_clk_o),
        .sdram_cke_o        (sdram_cke_o),
        .sdram_ras_n_o      (sdram_ras_n_o),
        .sdram_cas_n_o      (sdram_cas_n_o),
        .sdram_we_n_o       (sdram_we_n_o),
        .sdram_cs_n_o       (sdram_cs_n_o),
        .sdram_ba_o         (sdram_ba_o),
        .sdram_a_o          (sdram_a_o),
        .sdram_dqml_o       (sdram_dqml_o),
        .sdram_dqmh_o       (sdram_dqmh_o),
        .sdram_dq_io        (sdram_dq_io),
        .sim_dq_in_i        (sim_dq_in_i),
        .sim_dq_out_o       (sim_dq_out_o),
        .sim_dq_oe_o        (sim_dq_oe_o)
    );
endmodule
