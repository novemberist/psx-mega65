`timescale 1ns/1ps

// Focused Verilator regression testbench covering Post-Phase-E RTL bugfixes:
// 1. c2_cpu_bridge: cached BIOS single-word fill (B2), loader_active ownership rings (F04),
//    dma_fifo_will_full backpressure (R01), bridge_idle SDRAM-write wait (F05)
// 2. b2_arbiter: fairness under continuous VRAM writes/reads + cmd_wait gaps (F07)
// 3. d1_audio_path: rst_1x -> clk_aud reset synchronization (AUD-01)
// 4. d2_cd_ring: dma_wr_idx >= 1176 guard (CD-06), slot-fill lock, mid-commit miss clear (CD-05)
// 5. d3_memcard_store: deferred dirty_latched clear (MC-03), same-cycle 65536th export+commit
// 6. e2_qnice_bridge: CRC reset concurrency guard (F09/R5), MemCard mid-save abort drain (MC-02/R10)
module rtl_fixes_tb;
    integer err_cnt = 0;

    task automatic fail(input string msg);
        begin
            $display("FAIL: %s", msg);
            err_cnt = err_cnt + 1;
        end
    endtask

    // =========================================================================
    // Common clocks
    // =========================================================================
    reg clk3x;
    reg clk1x_sync;
    reg clk2x_sync;
    reg clk_sdr;
    reg clk_aud;
    reg qnice_clk;
    reg clkvid;

    initial begin
        clk3x      = 1'b0;
        clk1x_sync = 1'b0;
        clk2x_sync = 1'b0;
        clk_sdr    = 1'b0;
        clk_aud    = 1'b0;
        qnice_clk  = 1'b0;
        clkvid     = 1'b0;
    end

    always #5.000  clk3x      = ~clk3x;      // 100 MHz (ratio 3:1 with clk1x)
    always #15.000 clk1x_sync = ~clk1x_sync; // 33.33 MHz exact 3x clk3x (aligned rising edge)
    always #7.500  clk2x_sync = ~clk2x_sync; // 66.67 MHz exact 2x clk1x
    always #4.545  clk_sdr    = ~clk_sdr;    // 110 MHz
    always #40.690 clk_aud    = ~clk_aud;    // 12.288 MHz
    always #10.000 qnice_clk  = ~qnice_clk;  // 50 MHz
    always #9.312  clkvid     = ~clkvid;     // 53.69 MHz

    // =========================================================================
    // 1. DUT: c2_cpu_bridge
    // =========================================================================
    reg         c2_rst_psx = 1'b1;
    reg         c2_rst_sdr = 1'b1;
    reg         c2_ram_ena = 1'b0;
    reg         c2_ram_rnw = 1'b1;
    reg         c2_ram_dma = 1'b0;
    reg         c2_ram_cache = 1'b0;
    reg  [1:0]  c2_ram_cntDMA = 2'd0;
    reg  [24:0] c2_ram_Adr = 25'd0;
    reg  [3:0]  c2_ram_be = 4'hF;
    reg  [31:0] c2_ram_wdata = 32'd0;
    wire        c2_ram_done;
    wire [31:0] c2_ram_rdata32;
    wire [3:0]  c2_cache_wr;
    wire [31:0] c2_cache_data;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [7:0]  c2_cache_addr;
    wire        c2_dmafifo_read;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        c2_dma_wr;
    wire        c2_dma_reqproc;
    wire [31:0] c2_dma_data;

    reg         c2_ldr_active = 1'b0;
    reg         c2_ldr_req_valid = 1'b0;
    reg         c2_ldr_req_write = 1'b0;
    reg         c2_ldr_req_last = 1'b1;
    reg  [23:3] c2_ldr_req_addr = 21'd0;
    reg  [63:0] c2_ldr_req_wdata = 64'd0;
    reg  [7:0]  c2_ldr_req_be = 8'hFF;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        c2_ldr_req_ready;
    wire [63:0] c2_ldr_rsp_data;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        c2_ldr_rsp_valid;
    wire        c2_ldr_wr_done;

    wire        c2_cpu_req_valid;
    wire        c2_cpu_req_write;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        c2_cpu_req_last;
    wire [23:3] c2_cpu_req_addr;
    wire [63:0] c2_cpu_req_wdata;
    wire [7:0]  c2_cpu_req_be;
    /* verilator lint_on UNUSEDSIGNAL */
    reg         c2_cpu_req_ready = 1'b1;
    reg         c2_cpu_rsp_valid = 1'b0;
    reg  [63:0] c2_cpu_rsp_data = 64'd0;
    reg         c2_cpu_wr_done = 1'b0;
    wire        c2_bridge_idle;

    c2_cpu_bridge dut_c2 (
        .clk1x(clk1x_sync),
        .clk3x(clk3x),
        .rst_psx(c2_rst_psx),
        .ram_ena(c2_ram_ena),
        .ram_rnw(c2_ram_rnw),
        .ram_dma(c2_ram_dma),
        .ram_cache(c2_ram_cache),
        .ram_cntDMA(c2_ram_cntDMA),
        .ram_Adr(c2_ram_Adr),
        .ram_be(c2_ram_be),
        .ram_dataWrite(c2_ram_wdata),
        .ram_done(c2_ram_done),
        .ram_dataRead32(c2_ram_rdata32),
        .cache_wr(c2_cache_wr),
        .cache_data(c2_cache_data),
        .cache_addr(c2_cache_addr),
        .ram_dmafifo_adr(23'd0),
        .ram_dmafifo_data(32'd0),
        .ram_dmafifo_empty(1'b1),
        .ram_dmafifo_read(c2_dmafifo_read),
        .dma_wr(c2_dma_wr),
        .dma_reqprocessed(c2_dma_reqproc),
        .dma_data(c2_dma_data),
        .loader_active(c2_ldr_active),
        .loader_req_valid(c2_ldr_req_valid),
        .loader_req_write(c2_ldr_req_write),
        .loader_req_last(c2_ldr_req_last),
        .loader_req_addr(c2_ldr_req_addr),
        .loader_req_wdata(c2_ldr_req_wdata),
        .loader_req_be(c2_ldr_req_be),
        .loader_req_ready(c2_ldr_req_ready),
        .loader_rsp_valid(c2_ldr_rsp_valid),
        .loader_rsp_data(c2_ldr_rsp_data),
        .loader_wr_done(c2_ldr_wr_done),
        .clk_sdr(clk_sdr),
        .rst_sdr(c2_rst_sdr),
        .cpu_req_valid(c2_cpu_req_valid),
        .cpu_req_write(c2_cpu_req_write),
        .cpu_req_last(c2_cpu_req_last),
        .cpu_req_addr(c2_cpu_req_addr),
        .cpu_req_wdata(c2_cpu_req_wdata),
        .cpu_req_be(c2_cpu_req_be),
        .cpu_req_ready(c2_cpu_req_ready),
        .cpu_rsp_valid(c2_cpu_rsp_valid),
        .cpu_rsp_data(c2_cpu_rsp_data),
        .cpu_wr_done(c2_cpu_wr_done),
        .bridge_idle(c2_bridge_idle)
    );

    // =========================================================================
    // 2. DUT: b2_arbiter
    // =========================================================================
    reg         b2_rst = 1'b1;
    reg         b2_vram_val = 1'b0;
    reg         b2_vram_wr = 1'b0;
    reg  [19:3] b2_vram_adr = 17'd0;
    wire        b2_vram_rdy;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        b2_vram_rsp_val;
    wire [63:0] b2_vram_rsp_data;
    wire        b2_vram_wdone;
    /* verilator lint_on UNUSEDSIGNAL */
    reg         b2_cpu_val = 1'b0;
    reg         b2_cpu_wr = 1'b0;
    reg  [23:3] b2_cpu_adr = 21'd0;
    wire        b2_cpu_rdy;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        b2_cpu_rsp_val;
    wire [63:0] b2_cpu_rsp_data;
    wire        b2_cpu_wdone;
    wire        b2_ctrl_val;
    wire [25:3] b2_ctrl_adr;
    wire        b2_ctrl_wr;
    wire [63:0] b2_ctrl_wdata;
    wire [7:0]  b2_ctrl_en;
    /* verilator lint_on UNUSEDSIGNAL */
    reg         b2_ctrl_rdy = 1'b0;
    reg         b2_ctrl_rd_d0, b2_ctrl_rd_done;

    always @(posedge clk_sdr) begin
        if (b2_rst) begin
            b2_ctrl_rd_d0   <= 1'b0;
            b2_ctrl_rd_done <= 1'b0;
        end else begin
            b2_ctrl_rd_d0   <= b2_ctrl_val && b2_ctrl_rdy && !b2_ctrl_wr;
            b2_ctrl_rd_done <= b2_ctrl_rd_d0;
        end
    end

    b2_arbiter #(.BANK_MODE(3), .CPU_QUOTA(5)) dut_b2 (
        .clk_sdr(clk_sdr),
        .rst_sdr(b2_rst),
        .vram_req_valid(b2_vram_val),
        .vram_req_write(b2_vram_wr),
        .vram_req_is_short(1'b0),
        .vram_req_addr(b2_vram_adr),
        .vram_req_wdata(64'h0123456789ABCDEF),
        .vram_req_be(8'hFF),
        .vram_req_ready(b2_vram_rdy),
        .vram_rsp_valid(b2_vram_rsp_val),
        .vram_rsp_data(b2_vram_rsp_data),
        .vram_wr_done(b2_vram_wdone),
        .cpu_req_valid(b2_cpu_val),
        .cpu_req_write(b2_cpu_wr),
        .cpu_req_last(1'b1),
        .cpu_req_addr(b2_cpu_adr),
        .cpu_req_wdata(64'hFEDCBA9876543210),
        .cpu_req_be(8'hFF),
        .cpu_req_ready(b2_cpu_rdy),
        .cpu_rsp_valid(b2_cpu_rsp_val),
        .cpu_rsp_data(b2_cpu_rsp_data),
        .cpu_wr_done(b2_cpu_wdone),
        .ctrl_valid(b2_ctrl_val),
        .ctrl_ready(b2_ctrl_rdy),
        .ctrl_addr(b2_ctrl_adr),
        .ctrl_write(b2_ctrl_wr),
        .ctrl_wdata(b2_ctrl_wdata),
        .ctrl_enables(b2_ctrl_en),
        .ctrl_read_done(b2_ctrl_rd_done),
        .ctrl_rdata(64'd0),
        .ctrl_initialized(1'b1)
    );

    // =========================================================================
    // 3. DUT: d1_audio_path
    // =========================================================================
    reg         d1_rst_1x = 1'b1;
    reg         d1_rst_aud = 1'b1;
    reg         d1_strobe = 1'b0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [15:0] d1_aud_l, d1_aud_r;
    wire        d1_aud_val;
    wire [31:0] d1_ur, d1_or;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [6:0]  d1_level;
    wire        d1_active;

    d1_audio_path #(.COEFF_FILE("phase-d/rtl/audio_coeff_112.hex")) dut_d1 (
        .clk1x(clk1x_sync),
        .rst_1x(d1_rst_1x),
        .core_paused(1'b0),
        .sound_left(16'h1234),
        .sound_right(16'h5678),
        .sample_strobe_en(1'b1),
        .sample_strobe_ext(d1_strobe),
        .clk_aud(clk_aud),
        .rst_aud(d1_rst_aud),
        .aud_left(d1_aud_l),
        .aud_right(d1_aud_r),
        .aud_valid(d1_aud_val),
        .underrun_cnt(d1_ur),
        .overrun_cnt(d1_or),
        .fifo_level(d1_level),
        .active(d1_active)
    );

    // =========================================================================
    // 4. DUT: d2_cd_ring
    // =========================================================================
    reg         d2_dma_rst = 1'b1;
    reg         d2_rst_1x = 1'b1;
    reg         d2_wr_en = 1'b0;
    reg  [4:0]  d2_wr_slot = 5'd0;
    reg  [10:0] d2_wr_idx = 11'd0;
    reg  [15:0] d2_wr_data = 16'd0;
    reg         d2_commit_req = 1'b0;
    reg  [4:0]  d2_commit_slot = 5'd0;
    reg  [23:0] d2_commit_lba = 24'd0;
    reg  [3:0]  d2_commit_gen = 4'd0;
    reg         d2_commit_inv = 1'b0;
    wire        d2_commit_busy;
    wire        d2_miss_valid;
    wire [23:0] d2_miss_lba;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        d2_toc_busy, d2_consume_pulse, d2_replay_busy;
    wire [23:0] d2_last_lba;
    wire [4:0]  d2_last_slot;
    wire        d2_ti_wr;
    wire [8:0]  d2_ti_addr;
    wire [31:0] d2_ti_data;
    /* verilator lint_on UNUSEDSIGNAL */
    reg         d2_hps_req = 1'b0;
    reg  [31:0] d2_hps_lba = 32'd0;
    wire        d2_hps_ack;
    wire        d2_hps_write;
    wire [15:0] d2_hps_data;

    d2_cd_ring dut_d2 (
        .dma_clk(qnice_clk),
        .dma_rst(d2_dma_rst),
        .dma_wr_en(d2_wr_en),
        .dma_wr_slot(d2_wr_slot),
        .dma_wr_idx(d2_wr_idx),
        .dma_wr_data(d2_wr_data),
        .host_commit_req(d2_commit_req),
        .host_commit_slot(d2_commit_slot),
        .host_commit_lba(d2_commit_lba),
        .host_commit_gen(d2_commit_gen),
        .host_commit_invalidate(d2_commit_inv),
        .host_commit_busy(d2_commit_busy),
        .host_toc_req(1'b0),
        .host_toc_addr(9'd0),
        .host_toc_data(32'd0),
        .host_toc_busy(d2_toc_busy),
        .host_miss_valid(d2_miss_valid),
        .host_miss_lba(d2_miss_lba),
        .host_consume_pulse(d2_consume_pulse),
        .host_last_lba(d2_last_lba),
        .host_last_slot(d2_last_slot),
        .host_replay_busy(d2_replay_busy),
        .clk1x(clk1x_sync),
        .rst_1x(d2_rst_1x),
        .cd_hps_req(d2_hps_req),
        .cd_hps_lba(d2_hps_lba),
        .cd_hps_ack(d2_hps_ack),
        .cd_hps_write(d2_hps_write),
        .cd_hps_data(d2_hps_data),
        .trackinfo_write(d2_ti_wr),
        .trackinfo_addr(d2_ti_addr),
        .trackinfo_data(d2_ti_data)
    );

    // =========================================================================
    // 5. DUT: d3_memcard_store
    // =========================================================================
    reg         d3_rst = 1'b1;
    reg         d3_mc_we = 1'b0;
    reg  [16:3] d3_mc_addr = 14'd0;
    reg  [63:0] d3_mc_din = 64'd0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        d3_mc_busy, d3_mc_dout_rdy;
    wire [63:0] d3_mc_dout;
    wire        d3_core_load, d3_core_save;
    wire [31:0] d3_exp_crc;
    wire [16:0] d3_exp_cnt;
    /* verilator lint_on UNUSEDSIGNAL */
    reg         d3_changed = 1'b0;
    reg         d3_saving = 1'b0;
    reg         d3_h_load = 1'b0;
    reg         d3_h_save = 1'b0;
    reg         d3_h_commit = 1'b0;
    reg         d3_h_abort = 1'b0;
    reg         d3_exp_val = 1'b0;
    reg  [15:0] d3_exp_data = 16'd0;
    wire        d3_dirty, d3_active_copy, d3_save_in_prog;
    wire [31:0] d3_gen, d3_comm_crc;

    d3_memcard_store dut_d3 (
        .clk2x(clk2x_sync),
        .rst_2x(d3_rst),
        .mc_we(d3_mc_we),
        .mc_rd(1'b0),
        .mc_addr(d3_mc_addr),
        .mc_burstcnt(8'd1),
        .mc_din(d3_mc_din),
        .mc_be(8'hFF),
        .mc_busy(d3_mc_busy),
        .mc_dout(d3_mc_dout),
        .mc_dout_ready(d3_mc_dout_rdy),
        .memcard_changed(d3_changed),
        .saving_memcard(d3_saving),
        .host_load_req(d3_h_load),
        .host_save_req(d3_h_save),
        .host_save_commit(d3_h_commit),
        .host_save_abort(d3_h_abort),
        .export_word_valid(d3_exp_val),
        .export_word_data(d3_exp_data),
        .core_memcard_load(d3_core_load),
        .core_memcard_save(d3_core_save),
        .dirty_latched(d3_dirty),
        .active_copy(d3_active_copy),
        .generation(d3_gen),
        .committed_crc(d3_comm_crc),
        .export_crc(d3_exp_crc),
        .export_word_cnt(d3_exp_cnt),
        .save_in_progress(d3_save_in_prog)
    );

    // =========================================================================
    // 6. DUT: e2_qnice_bridge
    // =========================================================================
    reg         q_rst = 1'b1;
    reg         e2_rst_1x_iso = 1'b0;
    reg         e2_rst_q_iso = 1'b0;
    reg         e2_rst_sdr_iso = 1'b0;
    reg  [27:0] q_addr = 28'd0;
    reg  [15:0] q_wdata = 16'd0;
    wire [15:0] q_rdata;
    reg         q_ce = 1'b0;
    reg         q_we = 1'b0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        q_wait;
    wire        e2_core_rst, e2_is_pal, e2_has_cd, e2_lid_open, e2_pad1_en;
    wire [1:0]  e2_bios_reg, e2_cd_reg_in;
    wire        e2_ldr_act, e2_ldr_req_wr, e2_ldr_req_last;
    wire [23:3] e2_ldr_req_addr;
    wire [63:0] e2_ldr_req_wdata;
    wire [7:0]  e2_ldr_req_be;
    wire        e2_cd_dma_en, e2_cd_commit_req, e2_cd_inv, e2_cd_toc_req;
    wire [4:0]  e2_cd_slot, e2_cd_cslot;
    wire [10:0] e2_cd_idx;
    wire [15:0] e2_cd_wdata;
    wire [23:0] e2_cd_clba;
    wire [3:0]  e2_cd_gen;
    wire [8:0]  e2_cd_toc_addr;
    wire [31:0] e2_cd_toc_data;
    wire        e2_mc_mounted, e2_mc_avail, e2_mc_load_req, e2_mc_save_req, e2_mc_comm_req;
    wire        e2_mc_write, e2_act_led;
    wire        e2_mc_dir_we, e2_mc_dir_done, e2_mc_dir_copy;
    wire [13:0] e2_mc_dir_addr;
    wire [63:0] e2_mc_dir_din;
    wire [8:0]  e2_mc_addr;
    wire [15:0] e2_mc_din;
    wire        e2_km_we, e2_km_rst, e2_m_db9, e2_remap_cap;
    wire [3:0]  e2_km_idx;
    wire [6:0]  e2_km_pri, e2_km_sec;
    wire [1:0]  e2_m_hw, e2_m_psx;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        e2_ldr_req_val;
    reg         e2_ldr_req_rdy = 1'b0;
    reg         e2_ldr_rsp_val = 1'b0;
    reg  [63:0] e2_ldr_rsp_data = 64'd0;
    reg         e2_ldr_wr_done = 1'b0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        e2_mc_abrt_req;
    wire [15:0] e2_mc_exp_data;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        e2_mc_exp_val;
    reg         e2_mc_wr = 1'b0;
    reg         e2_mc_saving = 1'b0;
    wire        e2_mc_ack;

    e2_qnice_bridge dut_e2 (
        .qnice_clk(qnice_clk),
        .qnice_rst(q_rst || e2_rst_q_iso),
        .dev_id_i(16'h0110),
        .addr_i(q_addr),
        .data_i(q_wdata),
        .data_o(q_rdata),
        .ce_i(q_ce),
        .we_i(q_we),
        .wait_o(q_wait),
        .clk1x(clk1x_sync),
        .rst1x(q_rst || e2_rst_1x_iso),
        .b1_locked_i(1'b1),
        .core_reset_req_o(e2_core_rst),
        .biosregion_o(e2_bios_reg),
        .is_pal_o(e2_is_pal),
        .has_cd_o(e2_has_cd),
        .lid_open_o(e2_lid_open),
        .cd_region_in_o(e2_cd_reg_in),
        .pad1_enable_o(e2_pad1_en),
        .cd_region_out_i(2'd0),
        .reset_from_cd_i(1'b0),
        .is_paused_i(1'b0),
        .scan_any_pressed_i(1'b0),
        .scan_key_code_i(7'd127),
        .dbg_pot_xy_i(16'h0000),
        .dbg_mouse_stat_i(16'h0000),
        .keymap_we_o(e2_km_we),
        .keymap_reset_o(e2_km_rst),
        .keymap_idx_o(e2_km_idx),
        .keymap_pri_o(e2_km_pri),
        .keymap_sec_o(e2_km_sec),
        .mouse_hw_mode_o(e2_m_hw),
        .mouse_psx_port_o(e2_m_psx),
        .mouse_db9_port_o(e2_m_db9),
        .remap_capture_en_o(e2_remap_cap),
        .clk3x(clk3x),
        .rst3x(q_rst),
        .bridge_idle_i(1'b1),
        .clk_sdr(clk_sdr),
        .rst_sdr(q_rst || e2_rst_sdr_iso),
        .ctrl_initialized_i(1'b1),
        .refresh_late_i(1'b0),
        .max_refresh_gap_i(11'd0),
        .loader_active_o(e2_ldr_act),
        .loader_req_valid_o(e2_ldr_req_val),
        .loader_req_write_o(e2_ldr_req_wr),
        .loader_req_last_o(e2_ldr_req_last),
        .loader_req_addr_o(e2_ldr_req_addr),
        .loader_req_wdata_o(e2_ldr_req_wdata),
        .loader_req_be_o(e2_ldr_req_be),
        .loader_req_ready_i(e2_ldr_req_rdy),
        .loader_rsp_valid_i(e2_ldr_rsp_val),
        .loader_rsp_data_i(e2_ldr_rsp_data),
        .loader_wr_done_i(e2_ldr_wr_done),
        .cd_dma_wr_en_o(e2_cd_dma_en),
        .cd_dma_wr_slot_o(e2_cd_slot),
        .cd_dma_wr_idx_o(e2_cd_idx),
        .cd_dma_wr_data_o(e2_cd_wdata),
        .cd_host_commit_req_o(e2_cd_commit_req),
        .cd_host_commit_slot_o(e2_cd_cslot),
        .cd_host_commit_lba_o(e2_cd_clba),
        .cd_host_commit_gen_o(e2_cd_gen),
        .cd_host_commit_invalidate_o(e2_cd_inv),
        .cd_host_commit_busy_i(1'b0),
        .cd_host_toc_req_o(e2_cd_toc_req),
        .cd_host_toc_addr_o(e2_cd_toc_addr),
        .cd_host_toc_data_o(e2_cd_toc_data),
        .cd_host_toc_busy_i(1'b0),
        .cd_host_miss_valid_i(1'b0),
        .cd_host_miss_lba_i(24'd0),
        .cd_host_consume_pulse_i(1'b0),
        .cd_host_last_lba_i(24'd0),
        .cd_host_last_slot_i(5'd0),
        .cd_host_replay_busy_i(1'b0),
        .clk2x(clk2x_sync),
        .rst2x(q_rst),
        .vram_drained_i(1'b1),
        .mc1_mounted_o(e2_mc_mounted),
        .mc1_available_o(e2_mc_avail),
        .mc1_host_load_req_o(e2_mc_load_req),
        .mc1_host_save_req_o(e2_mc_save_req),
        .mc1_host_save_commit_o(e2_mc_comm_req),
        .mc1_host_save_abort_o(e2_mc_abrt_req),
        .mc1_export_word_valid_o(e2_mc_exp_val),
        .mc1_export_word_data_o(e2_mc_exp_data),
        .mc1_direct_we_o(e2_mc_dir_we),
        .mc1_direct_addr_o(e2_mc_dir_addr),
        .mc1_direct_din_o(e2_mc_dir_din),
        .mc1_direct_done_o(e2_mc_dir_done),
        .mc1_direct_copy_o(e2_mc_dir_copy),
        .mc1_rd_i(1'b0),
        .mc1_wr_i(e2_mc_wr),
        .mc1_lba_i(7'd0),
        .mc1_ack_o(e2_mc_ack),
        .mc1_write_o(e2_mc_write),
        .mc1_addr_o(e2_mc_addr),
        .mc1_data_in_o(e2_mc_din),
        .mc1_data_out_i(16'hA55A),
        .mc1_dirty_i(1'b1),
        .mc1_active_copy_i(1'b0),
        .mc1_generation_i(32'd0),
        .mc1_committed_crc_i(32'd0),
        .mc1_export_crc_i(32'd0),
        .mc1_export_word_cnt_i(17'd0),
        .mc1_saving_i(e2_mc_saving),
        .clk_aud(clk_aud),
        .rst_aud(q_rst),
        .aud_active_i(1'b0),
        .aud_fifo_level_i(7'd0),
        .aud_underrun_cnt_i(32'd0),
        .aud_overrun_cnt_i(32'd0),
        .clkvid(clkvid),
        .rst_vid(q_rst),
        .tap_frame_valid_i(1'b0),
        .tap_frame_count_i(16'd0),
        .tap_frame_crc32_i(32'd0),
        .tap_frame_pixels_i(32'd0),
        .tap_frame_lines_i(12'd0),
        .tap_frame_field_i(1'b0),
        .tap_frame_pal_i(1'b0),
        .activity_led_o(e2_act_led)
    );

    // =========================================================================
    // Helper tasks
    // =========================================================================
    task automatic q_write(input [27:0] addr, input [15:0] val);
        begin
            @(posedge qnice_clk);
            q_addr  <= addr;
            q_wdata <= val;
            q_ce    <= 1'b1;
            q_we    <= 1'b1;
            @(posedge qnice_clk);
            q_ce <= 1'b0;
            q_we <= 1'b0;
        end
    endtask

    task automatic q_read(input [27:0] addr, output [15:0] val);
        begin
            @(posedge qnice_clk);
            q_addr <= addr;
            q_ce   <= 1'b1;
            q_we   <= 1'b0;
            #1;
            val = q_rdata;
            @(posedge qnice_clk);
            q_ce <= 1'b0;
        end
    endtask

    // Independent CRC-32 reference (reflected 0xEDB88320, inverted output), one 16-bit word at a time
    function automatic [31:0] ref_crc16(input [31:0] crc, input [15:0] w);
        reg [31:0] c;
        integer b;
        begin
            c = crc ^ {16'd0, w};
            for (b = 0; b < 16; b = b + 1) c = c[0] ? ((c >> 1) ^ 32'hEDB88320) : (c >> 1);
            ref_crc16 = c;
        end
    endfunction

    // One complete loader write: command, SDRAM accept, SDRAM done
    task automatic ldr_write_go;
        integer n;
        begin
            q_write(28'h0000016, 16'h0001);
            n = 0;
            while (!e2_ldr_req_val && n < 60) begin
                @(posedge clk_sdr);
                n = n + 1;
            end
            if (!e2_ldr_req_val) fail("loader request never reached clk_sdr");
            e2_ldr_req_rdy <= 1'b1;
            @(posedge clk_sdr);
            e2_ldr_req_rdy <= 1'b0;
            @(posedge clk_sdr);
            e2_ldr_wr_done <= 1'b1;
            @(posedge clk_sdr);
            e2_ldr_wr_done <= 1'b0;
            repeat (12) @(posedge qnice_clk);
        end
    endtask

    // Commands leaving the bridge while the test expects silence
    reg     phantom_arm = 1'b0;
    integer phantom_2x, phantom_sdr;
    always @(posedge clk2x_sync) begin
        if (!phantom_arm) phantom_2x <= 0;
        else if (e2_mc_load_req || e2_mc_save_req || e2_mc_comm_req || e2_mc_abrt_req || e2_mc_dir_done)
            phantom_2x <= phantom_2x + 1;
    end
    always @(posedge clk_sdr) begin
        if (!phantom_arm) phantom_sdr <= 0;
        else if (e2_ldr_req_val) phantom_sdr <= phantom_sdr + 1;
    end

    // =========================================================================
    // Main test sequence
    // =========================================================================
    integer i, j, k;
    integer sdr_req_cnt;
    integer dma_words_got, dma_ack_got;
    integer cpu_acc, vram_acc;
    integer exp_abort_seen, ack_seen;
    reg [31:0] dma_got_data [0:39];
    /* verilator lint_off UNUSEDSIGNAL */
    reg [15:0] rtmp;
    /* verilator lint_on UNUSEDSIGNAL */
    reg [15:0] rlo, rhi, rlo2, rhi2;
    reg [31:0] crc_ref;
    integer    cache_wr_cnt, start_cache_wr_cnt;
    reg [3:0]  seen_cache_wr;
    reg [31:0] seen_cache_data;
    reg        track_cache_wr;

    initial begin
        #50_000_000;
        $fatal(1, "Global TB watchdog timeout");
    end

    always @(posedge clk3x) begin
        if (c2_rst_psx) begin
            cache_wr_cnt    <= 0;
            seen_cache_wr   <= 4'h0;
            seen_cache_data <= 32'd0;
        end else if (track_cache_wr && (c2_cache_wr != 4'h0)) begin
            cache_wr_cnt    <= cache_wr_cnt + 1;
            seen_cache_wr   <= c2_cache_wr;
            seen_cache_data <= c2_cache_data;
        end
    end

    initial begin
        // Reset all DUTs
        #200;
        c2_rst_psx = 1'b0; c2_rst_sdr = 1'b0;
        b2_rst     = 1'b0;
        d1_rst_1x  = 1'b0; d1_rst_aud = 1'b0;
        d2_dma_rst = 1'b0; d2_rst_1x  = 1'b0;
        d3_rst     = 1'b0;
        q_rst      = 1'b0;
        #200;

        // ---------------------------------------------------------------------
        // Test 1a: B2 Cached BIOS I-cache single-word read (odd + even half)
        // ---------------------------------------------------------------------
        sdr_req_cnt        = 0;
        start_cache_wr_cnt = cache_wr_cnt;
        track_cache_wr     = 1'b1;
        @(posedge clk1x_sync);
        c2_ram_ena   <= 1'b1;
        c2_ram_rnw   <= 1'b1;
        c2_ram_cache <= 1'b1;
        c2_ram_dma   <= 1'b0;
        c2_ram_Adr   <= 25'h080_0014; // BIOS cached odd word (adr[3:2] == 2'b01)
        @(posedge clk1x_sync);
        c2_ram_ena <= 1'b0;

        for (i = 0; i < 60 && !c2_ram_done; i = i + 1) begin
            @(posedge clk_sdr);
            if (c2_cpu_req_valid && c2_cpu_req_ready) begin
                sdr_req_cnt = sdr_req_cnt + 1;
                @(posedge clk_sdr);
                c2_cpu_rsp_valid <= 1'b1;
                c2_cpu_rsp_data  <= 64'hAABBCCDD_11223344;
                @(posedge clk_sdr);
                c2_cpu_rsp_valid <= 1'b0;
            end
        end
        i = 0;
        while (!c2_ram_done && i < 20) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        track_cache_wr = 1'b0;
        if (sdr_req_cnt != 1) fail($sformatf("T1a odd expected 1 SDRAM req, got %0d", sdr_req_cnt));
        if ((cache_wr_cnt - start_cache_wr_cnt) != 1 || seen_cache_wr !== 4'b0010 || seen_cache_data !== 32'hAABBCCDD) begin
            fail($sformatf("T1a odd cache_wr expected 1x 4'b0010/AABBCCDD got cnt=%0d mask=%b data=%08X",
                 (cache_wr_cnt - start_cache_wr_cnt), seen_cache_wr, seen_cache_data));
        end
        if (!c2_ram_done || c2_ram_rdata32 !== 32'hAABBCCDD) begin
            fail($sformatf("T1a odd BIOS word expected AABBCCDD got %08X (done=%0b)", c2_ram_rdata32, c2_ram_done));
        end

        // Even BIOS cached word (25'h080_0010 -> adr[3:2] == 2'b00)
        repeat (4) @(posedge clk1x_sync);
        sdr_req_cnt        = 0;
        start_cache_wr_cnt = cache_wr_cnt;
        track_cache_wr     = 1'b1;
        @(posedge clk1x_sync);
        c2_ram_ena   <= 1'b1;
        c2_ram_rnw   <= 1'b1;
        c2_ram_cache <= 1'b1;
        c2_ram_dma   <= 1'b0;
        c2_ram_Adr   <= 25'h080_0010;
        @(posedge clk1x_sync);
        c2_ram_ena <= 1'b0;

        for (i = 0; i < 60 && !c2_ram_done; i = i + 1) begin
            @(posedge clk_sdr);
            if (c2_cpu_req_valid && c2_cpu_req_ready) begin
                sdr_req_cnt = sdr_req_cnt + 1;
                @(posedge clk_sdr);
                c2_cpu_rsp_valid <= 1'b1;
                c2_cpu_rsp_data  <= 64'hAABBCCDD_11223344;
                @(posedge clk_sdr);
                c2_cpu_rsp_valid <= 1'b0;
            end
        end
        i = 0;
        while (!c2_ram_done && i < 20) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        track_cache_wr = 1'b0;
        if (sdr_req_cnt != 1) fail($sformatf("T1a even expected 1 SDRAM req, got %0d", sdr_req_cnt));
        if ((cache_wr_cnt - start_cache_wr_cnt) != 1 || seen_cache_wr !== 4'b0001 || seen_cache_data !== 32'h11223344) begin
            fail($sformatf("T1a even cache_wr expected 1x 4'b0001/11223344 got cnt=%0d mask=%b data=%08X",
                 (cache_wr_cnt - start_cache_wr_cnt), seen_cache_wr, seen_cache_data));
        end
        if (!c2_ram_done || c2_ram_rdata32 !== 32'h11223344) begin
            fail($sformatf("T1a even BIOS word expected 11223344 got %08X (done=%0b)", c2_ram_rdata32, c2_ram_done));
        end
        $display("PASS T1a: B2 cached BIOS I-cache single-word read (odd+even)");

        // ---------------------------------------------------------------------
        // Test 1b: F04 loader_active mid-flight ownership protection
        // ---------------------------------------------------------------------
        #100;
        @(posedge clk1x_sync);
        c2_ram_ena   <= 1'b1;
        c2_ram_rnw   <= 1'b1;
        c2_ram_cache <= 1'b0;
        c2_ram_dma   <= 1'b0;
        c2_ram_Adr   <= 25'h000_0200;
        @(posedge clk1x_sync);
        c2_ram_ena <= 1'b0;

        // Wait until SDRAM request is accepted
        i = 0;
        while (!(c2_cpu_req_valid && c2_cpu_req_ready) && i < 100) begin
            @(posedge clk_sdr);
            i = i + 1;
        end
        if (i >= 100) fail("T1b CPU read req never appeared at SDRAM");
        @(posedge clk_sdr);
        c2_ldr_active <= 1'b1; // Flip loader_active mid-flight!
        repeat (4) @(posedge clk_sdr);
        c2_cpu_rsp_valid <= 1'b1;
        c2_cpu_rsp_data  <= 64'h00000000_DEAD1234;
        @(posedge clk_sdr);
        if (c2_ldr_rsp_valid) fail("T1b loader stole in-flight CPU read response!");
        c2_cpu_rsp_valid <= 1'b0;

        i = 0;
        while (!c2_ram_done && i < 40) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        if (!c2_ram_done || (c2_ram_rdata32 !== 32'hDEAD1234)) fail($sformatf("T1b CPU did not get DEAD1234 (got %08X)", c2_ram_rdata32));

        // Now test write ownership similarly + F05 bridge_idle
        c2_ldr_active <= 1'b0;
        repeat (4) @(posedge clk1x_sync);
        @(posedge clk1x_sync);
        c2_ram_ena   <= 1'b1;
        c2_ram_rnw   <= 1'b0;
        c2_ram_Adr   <= 25'h000_0220;
        c2_ram_wdata <= 32'h55AA1234;
        @(posedge clk1x_sync);
        c2_ram_ena <= 1'b0;

        i = 0;
        while (!(c2_cpu_req_valid && c2_cpu_req_ready && c2_cpu_req_write) && i < 100) begin
            @(posedge clk_sdr);
            i = i + 1;
        end
        if (i >= 100) fail("T1b CPU write req never appeared at SDRAM");
        @(posedge clk_sdr);
        c2_ldr_active <= 1'b1; // Flip mid-flight
        repeat (12) begin
            @(posedge clk_sdr);
            if (c2_bridge_idle) fail("T1d bridge_idle asserted while SDRAM write still in-flight!");
        end
        c2_cpu_wr_done <= 1'b1;
        @(posedge clk_sdr);
        if (c2_ldr_wr_done) fail("T1b loader stole in-flight CPU wr_done!");
        c2_cpu_wr_done <= 1'b0;
        c2_ldr_active  <= 1'b0;

        i = 0;
        while (!c2_bridge_idle && i < 40) begin
            @(posedge clk3x);
            i = i + 1;
        end
        if (!c2_bridge_idle) fail("T1d bridge_idle did not assert after SDRAM write completed");
        $display("PASS T1b/T1d: F04 ownership rings & F05 bridge_idle SDRAM-write wait");

        // ---------------------------------------------------------------------
        // Test 1c: R01 dma_fifo_will_full backpressure (10 back-to-back 4-word DMA bursts = 40 words)
        // ---------------------------------------------------------------------
        dma_words_got = 0;
        dma_ack_got   = 0;
        sdr_req_cnt   = 0;
        fork
            begin : p_dma_issue
                integer ack_tmo;
                for (j = 0; j < 10; j = j + 1) begin
                    @(posedge clk1x_sync);
                    c2_ram_ena    <= 1'b1;
                    c2_ram_rnw    <= 1'b1;
                    c2_ram_dma    <= 1'b1;
                    c2_ram_cache  <= 1'b0;
                    c2_ram_cntDMA <= 2'd3; // 4 words (2 QWORDs)
                    c2_ram_Adr    <= 25'h000_1000 + 25'(j * 16);
                    @(posedge clk1x_sync);
                    c2_ram_ena <= 1'b0;
                    c2_ram_dma <= 1'b0;
                    ack_tmo = 0;
                    while (!c2_dma_reqproc && ack_tmo < 150) begin
                        @(posedge clk1x_sync);
                        ack_tmo = ack_tmo + 1;
                    end
                    if (!c2_dma_reqproc) fail($sformatf("T1c DMA ack timeout on burst %0d", j));
                end
            end
            begin : p_dma_sdr
                integer qidx, sdr_tmo;
                qidx    = 0;
                sdr_tmo = 0;
                while (qidx < 20 && sdr_tmo < 3000) begin
                    @(posedge clk_sdr);
                    sdr_tmo = sdr_tmo + 1;
                    if (c2_cpu_req_valid && c2_cpu_req_ready) begin
                        c2_cpu_rsp_valid <= 1'b1;
                        c2_cpu_rsp_data  <= {32'hD0000000 + (qidx*2 + 1), 32'hD0000000 + (qidx*2)};
                        qidx = qidx + 1;
                    end else begin
                        c2_cpu_rsp_valid <= 1'b0;
                    end
                end
                if (qidx < 20) fail($sformatf("T1c SDRAM only saw %0d/20 beats", qidx));
                @(posedge clk_sdr);
                c2_cpu_rsp_valid <= 1'b0;
            end
            begin : p_dma_cap
                integer tmo;
                tmo = 0;
                while (dma_words_got < 40 && tmo < 800) begin
                    @(posedge clk1x_sync);
                    if (c2_dma_wr) begin
                        if (dma_words_got < 40) dma_got_data[dma_words_got] = c2_dma_data;
                        dma_words_got = dma_words_got + 1;
                    end
                    if (c2_dma_reqproc) dma_ack_got = dma_ack_got + 1;
                    tmo = tmo + 1;
                end
            end
        join
        if (dma_words_got != 40 || dma_ack_got != 10) begin
            fail($sformatf("T1c expected 40 DMA words & 10 acks, got %0d words / %0d acks", dma_words_got, dma_ack_got));
        end else begin
            for (i = 0; i < 40; i = i + 1) begin
                if (dma_got_data[i] !== (32'hD0000000 + i)) begin
                    fail($sformatf("T1c DMA word[%0d] expected %08X got %08X", i, 32'hD0000000 + i, dma_got_data[i]));
                end
            end
            $display("PASS T1c: R01 dma_fifo_will_full zero-drop 40-word back-to-back DMA");
        end

        // Test 1e: with SDRAM responses withheld the bridge must stop after DMA_MAX_INFLIGHT bursts. More than
        // 4 bursts would overrun the 16-word output FIFO, fewer than 3 cannot sustain 1 word/clk1x.
        begin : p_t1e
            integer beats, acks, n;
            beats = 0;
            acks  = 0;
            fork
                begin : p_t1e_issue
                    for (n = 0; n < 300; n = n + 1) begin
                        @(posedge clk1x_sync);
                        c2_ram_ena    <= (n == 0) || c2_dma_reqproc;
                        c2_ram_rnw    <= 1'b1;
                        c2_ram_dma    <= 1'b1;
                        c2_ram_cntDMA <= 2'd3;
                        c2_ram_Adr    <= 25'h000_2000;
                        if (c2_dma_reqproc) acks = acks + 1;
                    end
                    c2_ram_ena <= 1'b0;
                    c2_ram_dma <= 1'b0;
                end
                begin : p_t1e_count
                    repeat (900) begin
                        @(posedge clk_sdr);
                        if (c2_cpu_req_valid && c2_cpu_req_ready) beats = beats + 1;
                    end
                end
            join
            if (beats != 6 || acks != 3)
                fail($sformatf("T1e expected 3 bursts (6 beats) in flight, got %0d acks / %0d beats", acks, beats));
            else
                $display("PASS T1e: DMA read window stops at 3 bursts in flight");
            c2_rst_psx <= 1'b1; c2_rst_sdr <= 1'b1;
            repeat (8) @(posedge clk1x_sync);
            c2_rst_psx <= 1'b0; c2_rst_sdr <= 1'b0;
        end

        // ---------------------------------------------------------------------
        // Test 2: F07 b2_arbiter fairness under cmd_wait gaps
        // ---------------------------------------------------------------------
        b2_vram_val = 1'b1;
        b2_vram_wr  = 1'b1;
        b2_vram_adr = 17'h00100;
        b2_cpu_val  = 1'b1;
        b2_cpu_wr   = 1'b0;
        b2_cpu_adr  = 21'h000200;
        cpu_acc  = 0;
        vram_acc = 0;
        for (i = 0; i < 400; i = i + 1) begin
            @(negedge clk_sdr);
            b2_ctrl_rdy <= ((i % 4) == 0);
            @(posedge clk_sdr);
            if (b2_cpu_val && b2_cpu_rdy)   cpu_acc  = cpu_acc + 1;
            if (b2_vram_val && b2_vram_rdy) vram_acc = vram_acc + 1;
        end
        b2_vram_val = 1'b0;
        b2_cpu_val  = 1'b0;
        if (cpu_acc < 10 || vram_acc < 10) begin
            fail($sformatf("T2 F07 arbiter starvation (vram_wr+cpu_rd): cpu=%0d vram=%0d", cpu_acc, vram_acc));
        end else begin
            $display("PASS T2: F07 arbiter fairness (cpu=%0d, vram=%0d under cmd_wait gaps)", cpu_acc, vram_acc);
        end

        // Test 2b: inside a VRAM write batch a CPU/DMA read with credits left is served next, not after 8 writes
        begin : p_t2b
            integer run, lead, worst;
            worst       = 0;
            b2_ctrl_rdy = 1'b1;
            for (run = 0; run < 8; run = run + 1) begin
                b2_vram_val = 1'b1;
                b2_vram_wr  = 1'b1;
                // One read restarts the write streak, then the next read arrives inside a young batch
                b2_cpu_val = 1'b1;
                b2_cpu_wr  = 1'b0;
                #1;
                while (!b2_cpu_rdy) begin
                    @(negedge clk_sdr); #1;
                end
                @(negedge clk_sdr);
                b2_cpu_val = 1'b0;
                lead = 0;
                while (lead < 1 + (run % 4)) begin
                    #1;
                    if (b2_vram_rdy) lead = lead + 1;
                    @(negedge clk_sdr);
                end
                b2_cpu_val = 1'b1;
                lead = 0;
                #1;
                while (!b2_cpu_rdy && lead < 20) begin
                    if (b2_vram_rdy) lead = lead + 1;
                    @(negedge clk_sdr); #1;
                end
                if (lead > worst) worst = lead;
                @(negedge clk_sdr);
                b2_cpu_val = 1'b0;
                repeat (20) @(negedge clk_sdr);
            end
            b2_vram_val = 1'b0;
            if (worst > 1) fail($sformatf("T2b %0d VRAM writes overtook a credited CPU read", worst));
            else $display("PASS T2b: credited CPU read breaks into a VRAM write batch (overtaken by %0d)", worst);
        end

        // ---------------------------------------------------------------------
        // Test 3: AUD-01 d1_audio_path rst_1x -> clk_aud propagation
        // ---------------------------------------------------------------------
        for (i = 0; i < 24; i = i + 1) begin
            @(posedge clk1x_sync);
            d1_strobe <= 1'b1;
            @(posedge clk1x_sync);
            d1_strobe <= 1'b0;
            repeat (6) @(posedge clk1x_sync);
        end
        // Wait for clk_aud prefill to activate
        i = 0;
        while (!d1_active && i < 200) begin
            @(posedge clk_aud);
            i = i + 1;
        end
        if (!d1_active) fail("T3 audio did not become active before reset test");
        @(posedge clk1x_sync);
        d1_rst_1x <= 1'b1;
        repeat (10) @(posedge clk1x_sync);
        d1_rst_1x <= 1'b0;
        repeat (120) @(posedge clk_aud);
        if (d1_active || (d1_level != 7'd0)) begin
            fail($sformatf("T3 AUD-01 rst_1x failed to reset clk_aud domain (active=%0b level=%0d)", d1_active, d1_level));
        end else begin
            $display("PASS T3: AUD-01 rst_1x propagated cleanly to clk_aud");
        end

        // Test 3b: isolated rst_aud -> clk1x FIFO write-pointer reset (F06 symmetry)
        for (i = 0; i < 8; i = i + 1) begin
            @(posedge clk1x_sync);
            d1_strobe <= 1'b1;
            @(posedge clk1x_sync);
            d1_strobe <= 1'b0;
            repeat (4) @(posedge clk1x_sync);
        end
        if (d1_level == 7'd0) fail("T3b audio FIFO level did not rise before isolated rst_aud");
        @(posedge clk_aud);
        d1_rst_aud <= 1'b1;
        repeat (10) @(posedge clk_aud);
        d1_rst_aud <= 1'b0;
        repeat (40) @(posedge clk1x_sync);
        // fifo_level is a clk_aud counter that clears on its own; the pointers are what must agree again
        if (!dut_d1.fifo_r_empty) begin
            fail("T3b isolated rst_aud left the FIFO write pointer ahead of the read pointer");
        end
        if (d1_active || (d1_level != 7'd0)) begin
            fail($sformatf("T3b isolated rst_aud failed to reset FIFO level (active=%0b level=%0d)", d1_active, d1_level));
        end else begin
            $display("PASS T3b: F06 isolated rst_aud reset FIFO write pointer cleanly");
        end

        // ---------------------------------------------------------------------
        // Test 4: D2 CD Ring (idx>=1176 guard, slot-fill lock, mid-commit miss clear)
        // ---------------------------------------------------------------------
        // Pre-fill slot 1 word 0 with 16'hBEEF
        @(posedge qnice_clk);
        d2_wr_en <= 1'b1; d2_wr_slot <= 5'd1; d2_wr_idx <= 11'd0; d2_wr_data <= 16'hBEEF;
        @(posedge qnice_clk);
        d2_wr_en <= 1'b0;
        // Write slot 0 words 0..1175 and out-of-range 1176
        for (i = 0; i < 1176; i = i + 1) begin
            @(posedge qnice_clk);
            d2_wr_en <= 1'b1; d2_wr_slot <= 5'd0; d2_wr_idx <= i[10:0]; d2_wr_data <= 16'hA000 + i[15:0];
        end
        @(posedge qnice_clk);
        d2_wr_en <= 1'b1; d2_wr_slot <= 5'd0; d2_wr_idx <= 11'd1176; d2_wr_data <= 16'hDEAD; // Must be blocked!
        @(posedge qnice_clk);
        d2_wr_en <= 1'b0;

        // Commit slot 1 (LBA 1) first and check word 0 == 16'hBEEF (not clobbered by DEAD)
        d2_commit_req <= 1'b1; d2_commit_slot <= 5'd1; d2_commit_lba <= 24'd1; d2_commit_gen <= 4'd0; d2_commit_inv <= 1'b0;
        @(posedge qnice_clk);
        d2_commit_req <= 1'b0;
        i = 0;
        while (d2_commit_busy && i < 100) begin
            @(posedge qnice_clk);
            i = i + 1;
        end
        if (d2_commit_busy) fail("T4a commit slot 1 busy timeout");
        repeat (4) @(posedge clk1x_sync);

        d2_hps_req <= 1'b1; d2_hps_lba <= 32'd1;
        i = 0;
        while (!d2_hps_write && i < 20) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        if (!d2_hps_write || (d2_hps_data !== 16'hBEEF)) begin
            fail($sformatf("T4a CD-06 idx>=1176 corrupted slot 1 word 0 (got %04X)", d2_hps_data));
        end
        d2_hps_req <= 1'b0;
        i = 0;
        while (d2_hps_write && i < 1500) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        if (d2_hps_write) fail("T4a hps_write stuck after slot 1");
        repeat (8) @(posedge clk1x_sync);

        // Commit slot 0 (LBA 16)
        @(posedge qnice_clk);
        d2_commit_req <= 1'b1; d2_commit_slot <= 5'd0; d2_commit_lba <= 24'd16; d2_commit_gen <= 4'd0; d2_commit_inv <= 1'b0;
        @(posedge qnice_clk);
        d2_commit_req <= 1'b0;
        i = 0;
        while (d2_commit_busy && i < 100) begin
            @(posedge qnice_clk);
            i = i + 1;
        end
        if (d2_commit_busy) fail("T4b commit slot 0 busy timeout");
        repeat (4) @(posedge clk1x_sync);

        // Now start overwriting slot 0 BEFORE commit (slot-fill lock test)
        @(posedge qnice_clk);
        d2_wr_en <= 1'b1; d2_wr_slot <= 5'd0; d2_wr_idx <= 11'd0; d2_wr_data <= 16'h1111;
        @(posedge qnice_clk);
        d2_wr_en <= 1'b0;
        repeat (6) @(posedge clk1x_sync);

        // Query old LBA 16 -> MUST NOT hit while slot 0 is actively being refilled!
        d2_hps_req <= 1'b1; d2_hps_lba <= 32'd16;
        repeat (6) @(posedge clk1x_sync);
        if (d2_hps_ack) fail("T4b stale tag hit while slot 0 was mid-fill!");
        d2_hps_req <= 1'b0;
        repeat (8) @(posedge qnice_clk);
        if (!d2_miss_valid || (d2_miss_lba !== 24'd16)) fail("T4b miss did not propagate when slot locked");

        // Mid-commit miss clear (CD-05): commit LBA 51 and verify lock releases cleanly
        @(posedge qnice_clk);
        d2_commit_req <= 1'b1; d2_commit_slot <= 5'd0; d2_commit_lba <= 24'd51;
        @(posedge qnice_clk);
        d2_commit_req <= 1'b0;
        i = 0;
        while (d2_commit_busy && i < 100) begin
            @(posedge qnice_clk);
            i = i + 1;
        end
        if (d2_commit_busy) fail("T4c commit slot 0 (LBA 51) busy timeout");
        repeat (4) @(posedge clk1x_sync);
        d2_hps_req <= 1'b1; d2_hps_lba <= 32'd51;
        i = 0;
        while (!d2_hps_write && i < 20) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        if (!d2_hps_write || (d2_hps_data !== 16'h1111)) fail("T4c newly committed slot 0 did not release lock");
        d2_hps_req <= 1'b0;
        i = 0;
        while (d2_hps_write && i < 1500) begin
            @(posedge clk1x_sync);
            i = i + 1;
        end
        if (d2_hps_write) fail("T4c hps_write stuck after slot 0");
        // T4d: selecting a slot already locks it, before the first word changes. Slot 1 still holds LBA 1.
        @(posedge qnice_clk);
        d2_wr_slot <= 5'd1;
        repeat (8) @(posedge clk1x_sync);
        d2_hps_req <= 1'b1; d2_hps_lba <= 32'd1;
        repeat (6) @(posedge clk1x_sync);
        if (d2_hps_ack) fail("T4d slot 1 was replayed although the host had selected it for refill");
        d2_hps_req <= 1'b0;
        repeat (8) @(posedge clk1x_sync);
        $display("PASS T4: D2 CD Ring idx>=1176 guard & toggle slot-fill lock");

        // ---------------------------------------------------------------------
        // Test 5: D3 MemCard store (deferred dirty clear & same-cycle 65536th commit)
        // ---------------------------------------------------------------------
        @(posedge clk2x_sync);
        d3_changed <= 1'b1;
        @(posedge clk2x_sync);
        d3_changed <= 1'b0;
        @(posedge clk2x_sync);
        if (!d3_dirty) fail("T5a dirty_latched did not set");

        d3_h_load <= 1'b1;
        @(posedge clk2x_sync);
        d3_h_load <= 1'b0;
        // Write low address during load -> dirty must STAY 1 and host_save_req must be rejected
        d3_mc_we <= 1'b1; d3_mc_addr <= 14'h0002; d3_mc_din <= 64'h123456789ABCDEF0;
        d3_h_save <= 1'b1;
        @(posedge clk2x_sync);
        d3_mc_we  <= 1'b0;
        d3_h_save <= 1'b0;
        if (!d3_dirty || d3_save_in_prog) fail("T5a dirty cleared too early or save started during load");

        // Finish load at 14'h3FFF -> dirty must clear now!
        d3_mc_we <= 1'b1; d3_mc_addr <= 14'h3FFF; d3_mc_din <= 64'h0;
        @(posedge clk2x_sync);
        d3_mc_we <= 1'b0;
        @(posedge clk2x_sync);
        if (d3_dirty) fail("T5a dirty_latched did not clear after 14'h3FFF load completion");

        // Now mark dirty and test same-cycle 65536th word + commit (MC-03)
        d3_changed <= 1'b1;
        @(posedge clk2x_sync);
        d3_changed <= 1'b0;
        d3_h_save  <= 1'b1;
        @(posedge clk2x_sync);
        d3_h_save <= 1'b0;
        crc_ref = 32'hFFFFFFFF;
        for (i = 0; i < 65535; i = i + 1) begin
            @(posedge clk2x_sync);
            d3_exp_val  <= 1'b1;
            d3_exp_data <= i[15:0];
            crc_ref = ref_crc16(crc_ref, i[15:0]);
        end
        crc_ref = ~ref_crc16(crc_ref, 16'hFFFF);
        // 65,536th word AND host_save_commit in SAME cycle!
        @(posedge clk2x_sync);
        d3_exp_val  <= 1'b1;
        d3_exp_data <= 16'hFFFF;
        d3_h_commit <= 1'b1;
        @(posedge clk2x_sync);
        d3_exp_val  <= 1'b0;
        d3_h_commit <= 1'b0;
        @(posedge clk2x_sync);
        if (d3_gen !== 32'd1 || !d3_active_copy || d3_dirty || (d3_comm_crc !== crc_ref)) begin
            fail($sformatf("T5b same-cycle 65536th commit failed (gen=%0d copy=%0b dirty=%0b crc=%08X exp=%08X)",
                 d3_gen, d3_active_copy, d3_dirty, d3_comm_crc, crc_ref));
        end else begin
            $display("PASS T5: D3 MemCard deferred dirty clear & same-cycle 65536th commit");
        end

        // Test 5c: a short export must not commit, an abort must keep the card dirty, and a reset must not
        // discard the only hint that the BRAM is newer than the SD card.
        begin : p_t5c
            integer prev_err;
            prev_err = err_cnt;
            @(posedge clk2x_sync); d3_changed <= 1'b1;
            @(posedge clk2x_sync); d3_changed <= 1'b0; d3_h_save <= 1'b1;
            @(posedge clk2x_sync); d3_h_save  <= 1'b0;
            repeat (100) begin
                @(posedge clk2x_sync); d3_exp_val <= 1'b1;
            end
            @(posedge clk2x_sync); d3_exp_val <= 1'b0; d3_h_commit <= 1'b1;
            @(posedge clk2x_sync); d3_h_commit <= 1'b0;
            @(posedge clk2x_sync);
            if (d3_gen !== 32'd1 || !d3_dirty || !d3_save_in_prog) fail("T5c commit accepted after a 100-word export");
            d3_h_abort <= 1'b1;
            @(posedge clk2x_sync); d3_h_abort <= 1'b0;
            @(posedge clk2x_sync);
            if (d3_save_in_prog || !d3_dirty || d3_gen !== 32'd1) fail("T5c abort did not end the save with dirty kept");
            // Full export, game writes in the commit cycle: generation advances but the card stays dirty
            d3_h_save <= 1'b1;
            @(posedge clk2x_sync); d3_h_save <= 1'b0;
            repeat (65536) begin
                @(posedge clk2x_sync); d3_exp_val <= 1'b1;
            end
            @(posedge clk2x_sync); d3_exp_val <= 1'b0; d3_h_commit <= 1'b1; d3_changed <= 1'b1;
            @(posedge clk2x_sync); d3_h_commit <= 1'b0; d3_changed <= 1'b0;
            @(posedge clk2x_sync);
            if (d3_gen !== 32'd2 || !d3_dirty) fail("T5c game write during commit lost its dirty flag");
            d3_rst <= 1'b1;
            repeat (4) @(posedge clk2x_sync);
            d3_rst <= 1'b0;
            @(posedge clk2x_sync);
            if (!d3_dirty) fail("T5c reset dropped dirty_latched");
            if (err_cnt == prev_err) $display("PASS T5c: short commit, abort, write-during-commit and reset keep dirty");
        end

        // ---------------------------------------------------------------------
        // Test 6a: E2 QNICE bridge CRC-reset blocked while ldr_busy_q == 1 (F09/R5)
        // ---------------------------------------------------------------------
        // Enable loader mode (ctrl[1]=1) + MC mounted (ctrl[11]=1) -> write 0x0802 to 0x0002
        q_write(28'h0000002, 16'h0802);
        repeat (10) @(posedge qnice_clk);
        // Reset CRC first cleanly while idle
        q_write(28'h0000016, 16'h0004);
        // Write nonzero 64-bit data and start loader write (cmd = 0x0001) with req_ready stalled
        q_write(28'h0000012, 16'hCAFE);
        q_write(28'h0000013, 16'hBABE);
        q_write(28'h0000014, 16'hDEAD);
        q_write(28'h0000015, 16'hBEEF);
        // First word completes, so the accumulator no longer holds the value a CRC reset would load
        ldr_write_go();
        crc_ref = 32'hFFFFFFFF;
        repeat (2) begin
            crc_ref = ref_crc16(crc_ref, 16'hCAFE);
            crc_ref = ref_crc16(crc_ref, 16'hBABE);
            crc_ref = ref_crc16(crc_ref, 16'hDEAD);
            crc_ref = ref_crc16(crc_ref, 16'hBEEF);
        end
        crc_ref = ~crc_ref;
        q_write(28'h0000016, 16'h0001);
        // While ldr_busy_q==1 (SDRAM hasn't acked), attempt CRC reset via 0x0004! Must be ignored!
        q_write(28'h0000016, 16'h0004);
        q_read(28'h0000016, rtmp);
        if (!rtmp[0]) fail("T6a expected ldr_busy_q to stay asserted");
        // Now complete SDRAM write
        i = 0;
        while (!e2_ldr_req_val && i < 40) begin
            @(posedge clk_sdr);
            i = i + 1;
        end
        e2_ldr_req_rdy <= 1'b1;
        @(posedge clk_sdr);
        e2_ldr_req_rdy <= 1'b0;
        @(posedge clk_sdr);
        e2_ldr_wr_done <= 1'b1;
        @(posedge clk_sdr);
        e2_ldr_wr_done <= 1'b0;
        repeat (12) @(posedge qnice_clk);
        q_read(28'h0000017, rlo);
        q_read(28'h0000018, rhi);
        if ({rhi, rlo} !== crc_ref) begin
            fail($sformatf("T6a CRC over both words expected %08X got %08X", crc_ref, {rhi, rlo}));
        end else begin
            $display("PASS T6a: E2 QNICE CRC-reset blocked while ldr_busy_q==1 (crc=%08X)", {rhi, rlo});
        end

        // ---------------------------------------------------------------------
        // Test 6b: E2 QNICE MemCard mid-save abort drain without export/ack spoof (MC-02/R10)
        // ---------------------------------------------------------------------
        q_write(28'h0000030, 16'h0002); // Start MC save
        repeat (8) @(posedge clk2x_sync);
        e2_mc_saving <= 1'b1;
        e2_mc_wr     <= 1'b1; // Core presents leftover dirty block #0
        // QNICE requests xfer for block #0, then aborts immediately mid-save!
        q_write(28'h0000030, 16'h0010);
        q_write(28'h0000030, 16'h0008);
        exp_abort_seen = 0;
        ack_seen       = 0;
        for (k = 0; k < 4000; k = k + 1) begin : p_t6b_loop
            reg prev_ack;
            @(posedge clk2x_sync);
            if (k == 0) prev_ack = 1'b0;
            if (k > 20 && e2_mc_exp_val) exp_abort_seen = exp_abort_seen + 1;
            if (e2_mc_ack && !prev_ack) begin
                ack_seen   = ack_seen + 1;
                e2_mc_wr  <= 1'b0;
            end
            prev_ack = e2_mc_ack;
            if (k == 2000) e2_mc_wr <= 1'b1; // Simulate a second block arriving after abort
            if (k == 2500) e2_mc_saving <= 1'b0;
        end
        q_read(28'h0000030, rtmp);
        if (ack_seen != 2 || exp_abort_seen != 0 || rtmp[2]) begin
            fail($sformatf("T6b MC-02 abort drain issue: acks=%0d exp_after_abort=%0d xfer_busy=%0b", ack_seen, exp_abort_seen, rtmp[2]));
        end else begin
            $display("PASS T6b: E2 QNICE MemCard mid-save abort drained %0d blocks cleanly (xfer_busy=%0b)", ack_seen, rtmp[2]);
        end

        // ---------------------------------------------------------------------
        // Test 6c: R-H1 isolated rst1x recovery (even toggle) & R-H2 rst_sdr phantom-ACK guard
        // ---------------------------------------------------------------------
        q_write(28'h0000002, 16'h0782); // loader_active=1, core_reset_req=0 (first write)
        q_write(28'h0000002, 16'h0782); // second write ensures q2_ctrl_tog_q == 0 (even parity)
        repeat (16) @(posedge clk1x_sync);
        if (e2_core_rst !== 1'b0) fail("T6c expected core_reset_req_o == 0 before isolated rst1x");
        e2_rst_1x_iso <= 1'b1;
        repeat (8) @(posedge clk1x_sync);
        if (e2_core_rst !== 1'b1) fail("T6c expected core_reset_req_o == 1 during isolated rst1x");
        e2_rst_1x_iso <= 1'b0;
        repeat (16) @(posedge clk1x_sync);
        if (e2_core_rst !== 1'b0) begin
            fail("T6c R-H1 core_reset_req_o wedged after isolated rst1x with even q2_ctrl_tog_q");
        end
        // Start in-flight loader write and reset clk_sdr before ready/done
        q_write(28'h0000016, 16'h0004); // clean CRC while idle
        q_read(28'h0000017, rlo);
        q_read(28'h0000018, rhi);
        q_write(28'h0000016, 16'h0001); // launch write, ready stays 0
        repeat (4) @(posedge clk_sdr);
        e2_rst_sdr_iso <= 1'b1;
        repeat (8) @(posedge clk_sdr);
        e2_rst_sdr_iso <= 1'b0;
        repeat (24) @(posedge qnice_clk);
        q_read(28'h0000016, rtmp);
        q_read(28'h0000017, rlo2);
        q_read(28'h0000018, rhi2);
        if (rtmp[0] || rtmp[2] || ({rhi2, rlo2} !== {rhi, rlo})) begin
            fail($sformatf("T6c R-H2 rst_sdr phantom ACK: busy=%0b wr_done=%0b crc=%08X(exp %08X)",
                           rtmp[0], rtmp[2], {rhi2, rlo2}, {rhi, rlo}));
        end else begin
            $display("PASS T6c: R-H1/R-H2 isolated rst1x recovery & rst_sdr phantom-ACK guard passed");
        end

        // ---------------------------------------------------------------------
        // Test 6e: resets never look like commands; aborted requests and empty transfers report an error
        // ---------------------------------------------------------------------
        begin : p_t6e
            integer prev_err, n;
            prev_err = err_cnt;
            q_write(28'h0000002, 16'h0F82);
            // Bring every command toggle to an odd level once
            if (dut_e2.mc_load_tog_q == 1'b0)        q_write(28'h0000030, 16'h0001);
            if (dut_e2.mc_save_tog_q == 1'b0)        q_write(28'h0000030, 16'h0002);
            if (dut_e2.mc_commit_tog_q == 1'b0)      q_write(28'h0000030, 16'h0004);
            if (dut_e2.mc_abort_tog_q == 1'b0)       q_write(28'h0000030, 16'h0008);
            if (dut_e2.mc_direct_done_tog_q == 1'b0) q_write(28'h0000030, 16'h0040);
            if (dut_e2.ldr_req_tog_q == 1'b0)        ldr_write_go();
            repeat (40) @(posedge qnice_clk);
            phantom_arm = 1'b1;
            @(posedge qnice_clk); e2_rst_q_iso <= 1'b1;
            repeat (8) @(posedge qnice_clk);
            e2_rst_q_iso <= 1'b0;
            repeat (60) @(posedge qnice_clk);
            if (phantom_2x != 0 || phantom_sdr != 0)
                fail($sformatf("T6e qnice-only reset produced phantom commands (clk2x=%0d clk_sdr=%0d)", phantom_2x, phantom_sdr));
            phantom_arm = 1'b0;
            if (e2_core_rst !== 1'b1) fail("T6e core reset request did not follow the reg_ctrl default");

            // Loader request dropped because loader_active falls before SDRAM accepts it
            q_write(28'h0000002, 16'h0782);
            repeat (20) @(posedge qnice_clk);
            q_write(28'h0000016, 16'h0004);
            q_write(28'h0000016, 16'h0001);
            repeat (6) @(posedge clk_sdr);
            q_write(28'h0000002, 16'h0780);
            repeat (30) @(posedge qnice_clk);
            q_read(28'h0000016, rtmp);
            if (rtmp[3:0] !== 4'b1000) fail($sformatf("T6e aborted loader request status %b, expected 1000", rtmp[3:0]));
            q_write(28'h0000002, 16'h0782);
            repeat (20) @(posedge qnice_clk);
            q_write(28'h0000016, 16'h0004);
            ldr_write_go();
            q_read(28'h0000016, rtmp);
            if (rtmp[3:0] !== 4'b0100) fail($sformatf("T6e loader status after recovery %b, expected 0100", rtmp[3:0]));

            // Sector transfer without a pending core request must not pass as a sector
            e2_mc_wr <= 1'b0;
            q_write(28'h0000030, 16'h0010);
            n = 0; rtmp = 16'h0004;
            while (rtmp[2] && n < 200) begin
                q_read(28'h0000030, rtmp);
                n = n + 1;
            end
            if (rtmp[3:2] !== 2'b10) fail($sformatf("T6e empty transfer status %b, expected err=1 busy=0", rtmp[3:2]));
            if (err_cnt == prev_err) $display("PASS T6e: no phantom commands, aborted and empty transfers report an error");
        end

        // ---------------------------------------------------------------------
        // Test 6d: E2 QNICE CD-region translation (.p65 0/1/2/3 -> cd_top 00/01/10 + auto)
        // ---------------------------------------------------------------------
        begin : p_t6d
            integer prev_err;
            prev_err = err_cnt;
            q_write(28'h0000002, 16'h0180); // cd_region=1 (jp), biosregion=10 (eu)
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b01) fail($sformatf("T6d jp expected 01 got %b", e2_cd_reg_in));
            q_write(28'h0000002, 16'h0280); // cd_region=2 (us)
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b00) fail($sformatf("T6d us expected 00 got %b", e2_cd_reg_in));
            q_write(28'h0000002, 16'h0300); // cd_region=3 (eu), biosregion=00 (jp)
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b10) fail($sformatf("T6d eu expected 10 got %b", e2_cd_reg_in));
            q_write(28'h0000002, 16'h0000); // auto + biosregion=00 (jp) -> 01
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b01) fail($sformatf("T6d auto+jp expected 01 got %b", e2_cd_reg_in));
            q_write(28'h0000002, 16'h0040); // auto + biosregion=01 (us) -> 00
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b00) fail($sformatf("T6d auto+us expected 00 got %b", e2_cd_reg_in));
            q_write(28'h0000002, 16'h0080); // auto + biosregion=10 (eu) -> 10
            repeat (16) @(posedge clk1x_sync);
            if (e2_cd_reg_in !== 2'b10) fail($sformatf("T6d auto+eu expected 10 got %b", e2_cd_reg_in));
            if (err_cnt == prev_err)
                $display("PASS T6d: E2 CD region mapping (jp->01 us->00 eu->10 auto->bios) passed");
        end

        if (err_cnt == 0) begin
            $display("ALL_RTL_FIXES_PASSED");
        end else begin
            $display("FAILED with %0d errors", err_cnt);
            $fatal(1, "RTL fix verification failed");
        end
        $finish;
    end
endmodule
