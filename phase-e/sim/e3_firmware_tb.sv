`timescale 1ns/1ps

// Phase E / B1 End-to-End Testbench: Real QNICE CPU + Real Assembled m2m-rom.rom
// + Real config.vhd + Real e2_qnice_bridge + c2_cpu_bridge + d2_cd_ring + d3_memcard_store
// backed by a live FAT32 SD image (e3_sdcard_sim.vhd).
module e3_firmware_tb #(
    parameter        G_FIRMWARE      = "m2m-rom.rom",
    parameter [31:0] EXP_BIOS_CRC    = 32'h00000000,
    parameter [63:0] EXP_BIOS_W0     = 64'h0000000000000000,
    parameter [63:0] EXP_BIOS_WLAST  = 64'h0000000000000000,
    parameter [15:0] EXP_LBA180_W0   = 16'h0000,
    parameter [31:0] EXP_LBA180_CRC  = 32'h00000000,
    parameter [31:0] EXP_MC_INIT_CRC = 32'h00000000,
    parameter [31:0] EXP_MC_MOD_CRC  = 32'h00000000,
    parameter [31:0] EXP_INDEX01_T1  = 32'h00000000
);
    // Clocks: qnice = 50 MHz, sdr = 110 MHz, clk1x/2x/3x synchronous 33.33 / 66.67 / 100 MHz
    reg clk50  = 1'b0;
    reg clk_sdr= 1'b0;
    reg clk3x  = 1'b0;
    reg clk2x  = 1'b0;
    reg clk1x  = 1'b0;
    reg clk_aud= 1'b0;
    reg clkvid = 1'b0;

    always #10.000 clk50   = ~clk50;
    always #4.545  clk_sdr = ~clk_sdr;
    always #5.000  clk3x   = ~clk3x;
    always #7.500  clk2x   = ~clk2x;
    always #15.000 clk1x   = ~clk1x;
    always #40.690 clk_aud = ~clk_aud;
    always #9.312  clkvid  = ~clkvid;

    reg rst_n = 1'b0;
    wire rst_hi = !rst_n;
    reg  neg_no_bios = 1'b0;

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
                              (q_dev_id == 16'h0110) ? e2_data       : 16'h0000;
    wire        q_wait_mux  = (q_dev_id == 16'h0110) ? e2_wait  : 1'b0;

    QNICE #(
        .G_FIRMWARE(G_FIRMWARE),
        .G_VGA_DX(720),
        .G_VGA_DY(576),
        .G_FONT_DX(16),
        .G_FONT_DY(16)
    ) dut_qnice (
        .clk50_i        (clk50),
        .reset_n_i      (rst_n),
        .uart_rxd_i     (1'b1),
        .uart_txd_o     (uart_txd),
        .sd_reset_o     (),
        .sd_clk_o       (),
        .sd_mosi_o      (),
        .sd_miso_i      (1'b1),
        .sd_cd_i        (1'b1), // no external card
        .sd2_reset_o    (),
        .sd2_clk_o      (),
        .sd2_mosi_o     (),
        .sd2_miso_i     (1'b1),
        .sd2_cd_i       (1'b0), // internal SD card inserted (active-low)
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
        .general_i      (16'h0001), // simulation fast-path (skips empty 333ms/2s delays, accepts 4KiB test BIOS)
        .ramrom_dev_o   (q_dev_id),
        .ramrom_addr_o  (q_addr),
        .ramrom_data_o  (q_wdata),
        .ramrom_data_i  (q_rdata_mux),
        .ramrom_ce_o    (q_ce),
        .ramrom_wait_i  (q_wait_mux),
        .ramrom_we_o    (q_we)
    );

    e3_cfg_shim dut_cfg (
        .clk_i     (clk50),
        .address_i (q_addr),
        .data_o    (cfg_data)
    );

    // Pulse Space (active-low bit 5) cleanly while Welcome Screen / OSM is active
    // so KEYB$SCAN observes a release ('1') before the press edge ('0').
    reg [15:0] osm_key_cnt = 16'd0;
    reg [15:0] help_cnt    = 16'd0;
    reg [1:0]  tb_help_mode = 2'd0; // 0=idle, 1=open(hold HELP low), 2=close(toggle HELP)
    always @(posedge clk50) begin
        if (!rst_n) begin
            osm_key_cnt <= 16'd0;
            help_cnt    <= 16'd0;
            q_keys_n    <= 16'hFFFF;
        end else if (tb_help_mode == 2'd1) begin
            osm_key_cnt <= 16'd0;
            help_cnt    <= 16'd0;
            q_keys_n    <= 16'hFFFF;
            q_keys_n[7] <= 1'b0; // M2M$KEY_HELP = 0x0080 (active low)
        end else if (tb_help_mode == 2'd2) begin
            osm_key_cnt <= 16'd0;
            help_cnt    <= help_cnt + 16'd1;
            q_keys_n    <= 16'hFFFF;
            q_keys_n[7] <= (help_cnt[15:14] == 2'b10) ? 1'b0 : 1'b1; // 1 for 0.98ms, 0 for 0.33ms
        end else if (!q_csr_osm) begin
            osm_key_cnt <= 16'd0;
            help_cnt    <= 16'd0;
            q_keys_n    <= 16'hFFFF;
        end else begin
            osm_key_cnt <= osm_key_cnt + 16'd1;
            help_cnt    <= 16'd0;
            q_keys_n    <= 16'hFFFF;
            q_keys_n[5] <= (osm_key_cnt[15:14] == 2'b10) ? 1'b0 : 1'b1; // Key_SPACE = bit 5 (low active)
        end
    end

    // -------------------------------------------------------------------------
    // UART RX logger (115740 baud, 8-N-1, bit time = 8640 ns)
    // -------------------------------------------------------------------------
    reg [8*128-1:0] uart_line_buf = 0;
    integer         uart_len = 0;
    reg             saw_uart_boot = 1'b0;
    reg             saw_uart_nobios_msg = 1'b0;
    reg             saw_uart_e101 = 1'b0;

    task automatic check_uart_str(input string s);
        integer k;
        begin
            if (s == "PSX: BIOS/MC/CD ready; boot released") saw_uart_boot = 1'b1;
            if (s.len() >= 21) begin
                for (k = 0; k <= s.len() - 21; k = k + 1) begin
                    if (s.substr(k, k + 20) == "Missing /psx/bios.bin") saw_uart_nobios_msg = 1'b1;
                end
            end
            if (s.len() >= 4) begin
                for (k = 0; k <= s.len() - 4; k = k + 1) begin
                    if (s.substr(k, k + 3) == "E101") saw_uart_e101 = 1'b1;
                end
            end
        end
    endtask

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
                        check_uart_str(cur);
                        cur = "";
                    end
                end else if (rx_b >= 8'h20 && rx_b < 8'h7F) begin
                    cur = {cur, string'(rx_b)};
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Real e2_qnice_bridge + c2_cpu_bridge + d2_cd_ring + d3_memcard_store
    // -------------------------------------------------------------------------
    wire        core_rst_req, is_pal, has_cd, lid_open, pad1_en, act_led;
    wire [1:0]  biosregion, cd_reg_in;
    wire        ldr_act, ldr_req_val, ldr_req_wr, ldr_req_last, ldr_req_rdy, ldr_rsp_val, ldr_wr_done;
    wire [23:3] ldr_req_addr;
    wire [63:0] ldr_req_wdata, ldr_rsp_data;
    wire [7:0]  ldr_req_be;

    wire        cd_dma_en, cd_comm_req, cd_inv, cd_comm_busy, cd_toc_req, cd_toc_busy;
    wire        cd_miss_val, cd_cons_pulse, cd_rep_busy;
    wire [4:0]  cd_slot, cd_cslot, cd_last_slot;
    wire [10:0] cd_idx;
    wire [15:0] cd_wdata;
    wire [23:0] cd_clba, cd_miss_lba, cd_last_lba;
    wire [3:0]  cd_gen;
    wire [8:0]  cd_toc_addr;
    wire [31:0] cd_toc_data;

    wire        mc_mounted, mc_avail, mc_load_req, mc_save_req, mc_comm_req, mc_abrt_req, mc_exp_val;
    wire [15:0] mc_exp_data;
    wire        mc_dir_we, mc_dir_done, mc_dir_copy;
    wire [13:0] mc_dir_addr;
    wire [63:0] mc_dir_din;
    localparam [2:0] MC_IDLE = 3'd0, MC_LD_REQ = 3'd1, MC_LD_PUSH = 3'd2, MC_SV_REQ = 3'd3;
    reg  [2:0]  mc_fsm = MC_IDLE;
    wire        mc_saving_active = (mc_fsm == MC_SV_REQ);
    reg         mc1_rd = 1'b0, mc1_wr = 1'b0, mc1_saving = 1'b0;
    reg  [6:0]  mc1_lba = 7'd0;
    wire        mc1_ack, mc1_write;
    wire [8:0]  mc1_addr;
    wire [15:0] mc1_din;
    reg  [15:0] mc1_dout = 16'd0;
    wire        mc1_dirty, mc1_active_copy, mc1_save_in_prog;
    wire [31:0] mc1_gen, mc1_comm_crc, mc1_exp_crc;
    wire [16:0] mc1_exp_cnt;

    wire        c2_ram_done, c2_dmafifo_rd, c2_dma_wr, c2_dma_reqproc;
    wire [31:0] c2_ram_rdata, c2_dma_data;
    wire [3:0]  c2_cache_wr;
    wire [31:0] c2_cache_data;
    wire [7:0]  c2_cache_addr;
    wire        c2_cpu_req_val, c2_cpu_req_wr, c2_cpu_req_last;
    wire [23:3] c2_cpu_req_addr;
    wire [63:0] c2_cpu_req_wdata;
    wire [7:0]  c2_cpu_req_be;
    reg         c2_cpu_rsp_val = 1'b0;
    reg  [63:0] c2_cpu_rsp_data = 64'd0;
    reg         c2_cpu_wr_done = 1'b0;
    wire        bridge_idle;

    e2_qnice_bridge dut_e2 (
        .qnice_clk(clk50), .qnice_rst(rst_hi),
        .dev_id_i(q_dev_id), .addr_i(q_addr), .data_i(q_wdata), .data_o(e2_data),
        .ce_i(q_ce), .we_i(q_we), .wait_o(e2_wait),
        .clk1x(clk1x), .rst1x(rst_hi), .b1_locked_i(1'b1),
        .core_reset_req_o(core_rst_req), .biosregion_o(biosregion), .is_pal_o(is_pal),
        .has_cd_o(has_cd), .lid_open_o(lid_open), .cd_region_in_o(cd_reg_in), .pad1_enable_o(pad1_en),
        .cd_region_out_i(2'd0), .reset_from_cd_i(1'b0), .is_paused_i(1'b0),
        .scan_any_pressed_i(1'b0), .scan_key_code_i(7'd127),
        .dbg_pot_xy_i(16'h0000), .dbg_mouse_stat_i(16'h0000),
        .keymap_we_o(), .keymap_reset_o(), .keymap_idx_o(), .keymap_pri_o(), .keymap_sec_o(),
        .mouse_hw_mode_o(), .mouse_psx_port_o(), .mouse_db9_port_o(), .remap_capture_en_o(),
        .clk3x(clk3x), .rst3x(rst_hi), .bridge_idle_i(bridge_idle),
        .clk_sdr(clk_sdr), .rst_sdr(rst_hi),
        .ctrl_initialized_i(1'b1), .refresh_late_i(1'b0), .max_refresh_gap_i(11'd400),
        .loader_active_o(ldr_act), .loader_req_valid_o(ldr_req_val), .loader_req_write_o(ldr_req_wr),
        .loader_req_last_o(ldr_req_last), .loader_req_addr_o(ldr_req_addr),
        .loader_req_wdata_o(ldr_req_wdata), .loader_req_be_o(ldr_req_be),
        .loader_req_ready_i(ldr_req_rdy), .loader_rsp_valid_i(ldr_rsp_val),
        .loader_rsp_data_i(ldr_rsp_data), .loader_wr_done_i(ldr_wr_done),
        .cd_dma_wr_en_o(cd_dma_en), .cd_dma_wr_slot_o(cd_slot), .cd_dma_wr_idx_o(cd_idx), .cd_dma_wr_data_o(cd_wdata),
        .cd_host_commit_req_o(cd_comm_req), .cd_host_commit_slot_o(cd_cslot), .cd_host_commit_lba_o(cd_clba),
        .cd_host_commit_gen_o(cd_gen), .cd_host_commit_invalidate_o(cd_inv), .cd_host_commit_busy_i(cd_comm_busy),
        .cd_host_toc_req_o(cd_toc_req), .cd_host_toc_addr_o(cd_toc_addr), .cd_host_toc_data_o(cd_toc_data),
        .cd_host_toc_busy_i(cd_toc_busy), .cd_host_miss_valid_i(cd_miss_val), .cd_host_miss_lba_i(cd_miss_lba),
        .cd_host_consume_pulse_i(cd_cons_pulse), .cd_host_last_lba_i(cd_last_lba),
        .cd_host_last_slot_i(cd_last_slot), .cd_host_replay_busy_i(cd_rep_busy),
        .clk2x(clk2x), .rst2x(rst_hi), .vram_drained_i(1'b1),
        .mc1_mounted_o(mc_mounted), .mc1_available_o(mc_avail),
        .mc1_host_load_req_o(mc_load_req), .mc1_host_save_req_o(mc_save_req),
        .mc1_host_save_commit_o(mc_comm_req), .mc1_host_save_abort_o(mc_abrt_req),
        .mc1_export_word_valid_o(mc_exp_val), .mc1_export_word_data_o(mc_exp_data),
        .mc1_direct_we_o(mc_dir_we), .mc1_direct_addr_o(mc_dir_addr),
        .mc1_direct_din_o(mc_dir_din), .mc1_direct_done_o(mc_dir_done), .mc1_direct_copy_o(mc_dir_copy),
        .mc1_rd_i(mc1_rd), .mc1_wr_i(mc1_wr), .mc1_lba_i(mc1_lba),
        .mc1_ack_o(mc1_ack), .mc1_write_o(mc1_write), .mc1_addr_o(mc1_addr),
        .mc1_data_in_o(mc1_din), .mc1_data_out_i(mc1_dout),
        .mc1_dirty_i(mc1_dirty), .mc1_active_copy_i(mc1_active_copy),
        .mc1_generation_i(mc1_gen), .mc1_committed_crc_i(mc1_comm_crc),
        .mc1_export_crc_i(mc1_exp_crc), .mc1_export_word_cnt_i(mc1_exp_cnt),
        .mc1_saving_i(mc1_save_in_prog || mc_saving_active), // as in e1_psx_m2m_core
        .clk_aud(clk_aud), .rst_aud(rst_hi), .aud_active_i(1'b0), .aud_fifo_level_i(7'd0),
        .aud_underrun_cnt_i(32'd0), .aud_overrun_cnt_i(32'd0),
        .clkvid(clkvid), .rst_vid(rst_hi), .tap_frame_valid_i(1'b0), .tap_frame_count_i(16'd0),
        .tap_frame_crc32_i(32'd0), .tap_frame_pixels_i(32'd0), .tap_frame_lines_i(12'd0),
        .tap_frame_field_i(1'b0), .tap_frame_pal_i(1'b0),
        .activity_led_o(act_led)
    );

    // CPU bridge + simple SDRAM Bank-0 backing store (4 MiB QWORD window)
    c2_cpu_bridge dut_c2 (
        .clk1x(clk1x), .clk3x(clk3x), .rst_psx(rst_hi),
        .ram_ena(1'b0), .ram_rnw(1'b1), .ram_dma(1'b0), .ram_cache(1'b0),
        .ram_cntDMA(2'd0), .ram_Adr(25'd0), .ram_be(4'hF), .ram_dataWrite(32'd0),
        .ram_done(c2_ram_done), .ram_dataRead32(c2_ram_rdata),
        .cache_wr(c2_cache_wr), .cache_data(c2_cache_data), .cache_addr(c2_cache_addr),
        .ram_dmafifo_adr(23'd0), .ram_dmafifo_data(32'd0), .ram_dmafifo_empty(1'b1), .ram_dmafifo_read(c2_dmafifo_rd),
        .dma_wr(c2_dma_wr), .dma_reqprocessed(c2_dma_reqproc), .dma_data(c2_dma_data),
        .loader_active(ldr_act), .loader_req_valid(ldr_req_val), .loader_req_write(ldr_req_wr),
        .loader_req_last(ldr_req_last), .loader_req_addr(ldr_req_addr),
        .loader_req_wdata(ldr_req_wdata), .loader_req_be(ldr_req_be),
        .loader_req_ready(ldr_req_rdy), .loader_rsp_valid(ldr_rsp_val),
        .loader_rsp_data(ldr_rsp_data), .loader_wr_done(ldr_wr_done),
        .clk_sdr(clk_sdr), .rst_sdr(rst_hi),
        .cpu_req_valid(c2_cpu_req_val), .cpu_req_write(c2_cpu_req_wr), .cpu_req_last(c2_cpu_req_last),
        .cpu_req_addr(c2_cpu_req_addr), .cpu_req_wdata(c2_cpu_req_wdata), .cpu_req_be(c2_cpu_req_be),
        .cpu_req_ready(1'b1), .cpu_rsp_valid(c2_cpu_rsp_val),
        .cpu_rsp_data(c2_cpu_rsp_data), .cpu_wr_done(c2_cpu_wr_done),
        .bridge_idle(bridge_idle)
    );

    reg [63:0] bios_sdram [0:1023];
    reg        jp_slot_written = 1'b0;
    always @(posedge clk_sdr) begin
        c2_cpu_rsp_val <= 1'b0;
        c2_cpu_wr_done <= 1'b0;
        if (rst_hi) begin
            jp_slot_written <= 1'b0;
        end else if (c2_cpu_req_val) begin
            if (c2_cpu_req_wr) begin
                if (c2_cpu_req_addr[23:13] == 11'h480) begin // 0x900000 >> 3 = 0x120000 (EU BIOS slot)
                    bios_sdram[c2_cpu_req_addr[12:3]] <= c2_cpu_req_wdata;
                end else if (c2_cpu_req_addr[23:13] == 11'h400) begin
                    jp_slot_written <= 1'b1;
                end
                c2_cpu_wr_done <= 1'b1;
            end else begin
                c2_cpu_rsp_val  <= 1'b1;
                c2_cpu_rsp_data <= (c2_cpu_req_addr[23:13] == 11'h480) ? bios_sdram[c2_cpu_req_addr[12:3]] : 64'd0;
            end
        end
    end

    // D2 CD Ring + TB replay probe
    reg         tb_cd_hps_req = 1'b0;
    reg  [31:0] tb_cd_hps_lba = 32'd0;
    wire        tb_cd_hps_ack, tb_cd_hps_wr;
    wire [15:0] tb_cd_hps_data;
    wire        tb_ti_wr;
    wire [8:0]  tb_ti_addr;
    wire [31:0] tb_ti_data;
    integer     toc_wr_cnt = 0;
    reg  [31:0] index01_t1 = 32'd0;

    always @(posedge clk1x) begin
        if (rst_hi) toc_wr_cnt <= 0;
        else if (tb_ti_wr) toc_wr_cnt <= toc_wr_cnt + 1;
        if (tb_ti_wr && (tb_ti_addr == 9'd7)) index01_t1 <= tb_ti_data;
    end

    d2_cd_ring dut_d2 (
        .dma_clk(clk50), .dma_rst(rst_hi),
        .dma_wr_en(cd_dma_en), .dma_wr_slot(cd_slot), .dma_wr_idx(cd_idx), .dma_wr_data(cd_wdata),
        .host_commit_req(cd_comm_req), .host_commit_slot(cd_cslot), .host_commit_lba(cd_clba),
        .host_commit_gen(cd_gen), .host_commit_invalidate(cd_inv), .host_commit_busy(cd_comm_busy),
        .host_toc_req(cd_toc_req), .host_toc_addr(cd_toc_addr), .host_toc_data(cd_toc_data), .host_toc_busy(cd_toc_busy),
        .host_miss_valid(cd_miss_val), .host_miss_lba(cd_miss_lba),
        .host_consume_pulse(cd_cons_pulse), .host_last_lba(cd_last_lba),
        .host_last_slot(cd_last_slot), .host_replay_busy(cd_rep_busy),
        .clk1x(clk1x), .rst_1x(rst_hi),
        .cd_hps_req(tb_cd_hps_req), .cd_hps_lba(tb_cd_hps_lba),
        .cd_hps_ack(tb_cd_hps_ack), .cd_hps_write(tb_cd_hps_wr), .cd_hps_data(tb_cd_hps_data),
        .trackinfo_write(tb_ti_wr), .trackinfo_addr(tb_ti_addr), .trackinfo_data(tb_ti_data)
    );

    // D3 MemCard 1 store + behavioral core memcard responder
    reg  [13:0] mc_push_qaddr = 14'd0;

    reg         tb_mc_we = 1'b0, tb_mc_changed = 1'b0;
    reg  [16:3] tb_mc_addr = 14'd0;
    reg  [63:0] tb_mc_din = 64'd0;
    wire        mc_busy, mc_dout_rdy;
    wire [63:0] mc_dout;
    wire        core_mc_load, core_mc_save;
    reg  [15:0] mc_mirror [0:65535];

    d3_memcard_store dut_d3 (
        .clk2x(clk2x), .rst_2x(rst_hi),
        .mc_we(tb_mc_we || (mc_fsm == MC_LD_PUSH)),
        .mc_rd(1'b0),
        .mc_addr((mc_fsm == MC_LD_PUSH) ? mc_push_qaddr : tb_mc_addr),
        .mc_burstcnt(8'd1),
        .mc_din((mc_fsm == MC_LD_PUSH) ? {mc_mirror[{mc_push_qaddr, 2'd3}], mc_mirror[{mc_push_qaddr, 2'd2}], mc_mirror[{mc_push_qaddr, 2'd1}], mc_mirror[{mc_push_qaddr, 2'd0}]} : tb_mc_din),
        .mc_be(8'hFF),
        .mc_busy(mc_busy), .mc_dout(mc_dout), .mc_dout_ready(mc_dout_rdy),
        .memcard_changed(tb_mc_changed), .saving_memcard(mc_saving_active),
        .host_load_req(mc_load_req), .host_save_req(mc_save_req),
        .host_save_commit(mc_comm_req), .host_save_abort(mc_abrt_req),
        .export_word_valid(mc_exp_val), .export_word_data(mc_exp_data),
        .host_direct_we(mc_dir_we), .host_direct_addr(mc_dir_addr),
        .host_direct_din(mc_dir_din), .host_direct_done(mc_dir_done), .host_direct_copy(mc_dir_copy),
        .core_memcard_load(core_mc_load), .core_memcard_save(core_mc_save),
        .dirty_latched(mc1_dirty), .active_copy(mc1_active_copy),
        .generation(mc1_gen), .committed_crc(mc1_comm_crc),
        .export_crc(mc1_exp_crc), .export_word_cnt(mc1_exp_cnt),
        .save_in_progress(mc1_save_in_prog)
    );

    always @(posedge clk2x) begin
        if (rst_hi) begin
            mc_fsm        <= MC_IDLE;
            mc1_rd        <= 1'b0;
            mc1_wr        <= 1'b0;
            mc1_lba       <= 7'd0;
            mc_push_qaddr <= 14'd0;
            mc1_dout      <= 16'd0;
        end else begin
            if (mc_dir_we) begin
                mc_mirror[{mc_dir_addr, 2'd0}] <= mc_dir_din[15:0];
                mc_mirror[{mc_dir_addr, 2'd1}] <= mc_dir_din[31:16];
                mc_mirror[{mc_dir_addr, 2'd2}] <= mc_dir_din[47:32];
                mc_mirror[{mc_dir_addr, 2'd3}] <= mc_dir_din[63:48];
            end
            if (mc1_write) begin
                mc_mirror[{mc1_lba, mc1_addr}] <= mc1_din;
            end
            mc1_dout <= mc_mirror[{mc1_lba, mc1_addr}];
            if (tb_mc_we) begin
                mc_mirror[{tb_mc_addr, 2'd0}] <= tb_mc_din[15:0];
                mc_mirror[{tb_mc_addr, 2'd1}] <= tb_mc_din[31:16];
                mc_mirror[{tb_mc_addr, 2'd2}] <= tb_mc_din[47:32];
                mc_mirror[{tb_mc_addr, 2'd3}] <= tb_mc_din[63:48];
            end

            case (mc_fsm)
                MC_IDLE: begin
                    mc1_rd <= 1'b0;
                    mc1_wr <= 1'b0;
                    if (core_mc_load) begin
                        mc1_lba <= 7'd0;
                        mc1_rd  <= 1'b1;
                        mc_fsm  <= MC_LD_REQ;
                    end else if (core_mc_save) begin
                        mc1_lba <= 7'd0;
                        mc1_wr  <= 1'b1;
                        mc_fsm  <= MC_SV_REQ;
                    end
                end
                MC_LD_REQ: begin
                    if (mc1_ack) begin
                        mc1_rd <= 1'b0;
                    end else if (!mc1_rd && !mc1_ack) begin
                        if (mc1_lba == 7'd127) begin
                            mc_push_qaddr <= 14'd0;
                            mc_fsm        <= MC_LD_PUSH;
                        end else begin
                            mc1_lba <= mc1_lba + 7'd1;
                            mc1_rd  <= 1'b1;
                        end
                    end
                end
                MC_LD_PUSH: begin
                    if (mc_push_qaddr == 14'h3FFF) mc_fsm <= MC_IDLE;
                    else                           mc_push_qaddr <= mc_push_qaddr + 14'd1;
                end
                MC_SV_REQ: begin
                    if (mc1_ack) begin
                        mc1_wr <= 1'b0;
                    end else if (!mc1_wr && !mc1_ack) begin
                        if (mc1_lba == 7'd127) mc_fsm <= MC_IDLE;
                        else begin
                            mc1_lba <= mc1_lba + 7'd1;
                            mc1_wr  <= 1'b1;
                        end
                    end
                end
                default: mc_fsm <= MC_IDLE;
            endcase
        end
    end

    // IEEE CRC-32 helper for CD sector verify
    function automatic [31:0] crc32_hw(input [31:0] c, input [15:0] hw);
        reg [31:0] x;
        integer b, bit_i;
        begin
            x = c;
            for (b = 0; b < 2; b = b + 1) begin
                x = x ^ {24'd0, (b == 0 ? hw[7:0] : hw[15:8])};
                for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                    x = x[0] ? ((x >> 1) ^ 32'hEDB88320) : (x >> 1);
                end
            end
            crc32_hw = x;
        end
    endfunction

    // Global watchdog
    initial begin
        #750_000_000; // 750 ms max sim time (covers M2M banner + BIOS + 65536w MC1 load + CD + 65536w MC1 flush)
        $fatal(1, "E3_FIRMWARE_TB watchdog timeout!");
    end

    // Main test orchestration
    integer i, bi, tmo, cd_wcnt;
    reg [31:0] cd_crc, bios_crc_got;
    reg [15:0] cd_w0_got;

    initial begin
        if ($test$plusargs("NEG_NO_BIOS")) neg_no_bios = 1'b1;
        #200;
        rst_n = 1'b1;

        if (neg_no_bios) begin
            // Expect core_reset_req to stay 1 forever and UART to emit exact Missing BIOS + E101
            tmo = 0;
            while (!(saw_uart_nobios_msg && saw_uart_e101) && tmo < 4_000_000) begin
                @(posedge clk50);
                tmo = tmo + 1;
                if (!core_rst_req) $fatal(1, "NEG_NO_BIOS failed: core_reset_req was released!");
            end
            if (!saw_uart_nobios_msg || !saw_uart_e101) begin
                $fatal(1, "NEG_NO_BIOS failed: missing exact 'Missing /psx/bios.bin' + 'E101' on UART (msg=%0b e101=%0b)",
                       saw_uart_nobios_msg, saw_uart_e101);
            end
            repeat (5000) begin
                @(posedge clk50);
                if (!core_rst_req) $fatal(1, "NEG_NO_BIOS failed: core_reset_req dropped after FATAL!");
            end
            $display("PASS_E3_NEG_NO_BIOS,reset_kept=1,uart_err=1");
            $finish;
        end

        // Positive run: wait for REAL QNICE firmware to release core_reset_req!
        tmo = 0;
        while (core_rst_req && tmo < 25_000_000) begin
            @(posedge clk50);
            tmo = tmo + 1;
        end
        if (core_rst_req) $fatal(1, "POS failed: QNICE firmware never released core_reset_req (t=%0t)", $time);
        repeat (50) @(posedge clk1x);

        if (jp_slot_written || biosregion !== 2'b10) begin
            $fatal(1, "BIOS region/slot mismatch: biosregion=%b jp_slot_written=%0b", biosregion, jp_slot_written);
        end
        bios_crc_got = 32'hFFFFFFFF;
        for (i = 0; i < 512; i = i + 1) begin
            for (bi = 0; bi < 4; bi = bi + 1) begin
                bios_crc_got = crc32_hw(bios_crc_got, bios_sdram[i][bi*16 +: 16]);
            end
        end
        bios_crc_got = ~bios_crc_got;
        if (bios_sdram[0] !== EXP_BIOS_W0 || bios_sdram[511] !== EXP_BIOS_WLAST || bios_crc_got !== EXP_BIOS_CRC) begin
            $fatal(1, "BIOS SDRAM EU slot (0x120000) mismatch: w0=%016X(exp %016X) w511=%016X(exp %016X) crc=%08X(exp %08X)",
                   bios_sdram[0], EXP_BIOS_W0, bios_sdram[511], EXP_BIOS_WLAST, bios_crc_got, EXP_BIOS_CRC);
        end
        // 400 table words plus 99 INDEX 01 words
        if (toc_wr_cnt != 499) $fatal(1, "Expected 499 TOC writes, got %0d", toc_wr_cnt);
        if (index01_t1 !== EXP_INDEX01_T1) $fatal(1, "INDEX 01 of track 1: got %0d expected %0d", index01_t1, EXP_INDEX01_T1);
        if (!has_cd || !mc_mounted || !mc_avail || mc1_dirty) begin
            $fatal(1, "Unexpected post-boot status has_cd=%0b mc_mnt=%0b mc_avl=%0b dirty=%0b",
                   has_cd, mc_mounted, mc_avail, mc1_dirty);
        end
        $display("[E3_TB] Boot released cleanly: BIOS 4KiB + 400w TOC + 16 CD sectors + 128 MC1 sectors verified");

        // Trigger live CD Miss Refill on LBA 180 (not in initial 150..165!)
        @(posedge clk1x);
        tb_cd_hps_req <= 1'b1;
        tb_cd_hps_lba <= 32'd180;
        tmo = 0;
        while (!tb_cd_hps_ack && tmo < 4_000_000) begin
            @(posedge clk1x);
            tmo = tmo + 1;
        end
        if (!tb_cd_hps_ack) $fatal(1, "Live CD miss refill LBA 180 timeout!");
        tb_cd_hps_req <= 1'b0;

        cd_wcnt   = 0;
        cd_crc    = 32'hFFFFFFFF;
        cd_w0_got = 16'd0;
        tmo       = 0;
        while (cd_wcnt < 1176 && tmo < 5000) begin
            @(posedge clk1x);
            tmo = tmo + 1;
            if (tb_cd_hps_wr) begin
                if (cd_wcnt == 0) cd_w0_got = tb_cd_hps_data;
                cd_crc  = crc32_hw(cd_crc, tb_cd_hps_data);
                cd_wcnt = cd_wcnt + 1;
            end
        end
        cd_crc = ~cd_crc;
        if (cd_wcnt != 1176 || cd_w0_got !== EXP_LBA180_W0 || cd_crc !== EXP_LBA180_CRC) begin
            $fatal(1, "Live CD miss LBA 180 mismatch: words=%0d w0=%04X(exp %04X) crc=%08X(exp %08X)",
                   cd_wcnt, cd_w0_got, EXP_LBA180_W0, cd_crc, EXP_LBA180_CRC);
        end
        $display("[E3_TB] Live CD miss refill LBA 180 verified: words=%0d crc=%08X", cd_wcnt, cd_crc);

        // Trigger live MemCard dirty modification + SD flush/commit via PSX_SERVICE_TICK
        @(posedge clk2x);
        tb_mc_we      <= 1'b1;
        tb_mc_addr    <= 14'd4;
        tb_mc_din     <= 64'hCAFEBABE_12345678;
        tb_mc_changed <= 1'b1;
        @(posedge clk2x);
        tb_mc_we      <= 1'b0;
        tb_mc_changed <= 1'b0;

        tmo = 0;
        while (mc1_gen == 32'd0 && tmo < 15_000_000) begin
            @(posedge clk50);
            tmo = tmo + 1;
        end
        if (mc1_gen !== 32'd1 || !mc1_active_copy || mc1_dirty || mc1_comm_crc !== EXP_MC_MOD_CRC) begin
            $fatal(1, "Live MC1 flush failed: gen=%0d copy=%0b dirty=%0b crc=%08X(exp %08X)",
                   mc1_gen, mc1_active_copy, mc1_dirty, mc1_comm_crc, EXP_MC_MOD_CRC);
        end
        // Open and close the M2M Options/HELP menu live via M2M$KEY_HELP to prove MENU_HEAP_SIZE fits cleanly
        tb_help_mode <= 2'd1;
        tmo = 0;
        while (!q_csr_osm && tmo < 5_000_000) begin
            @(posedge clk50);
            tmo = tmo + 1;
        end
        if (!q_csr_osm) $fatal(1, "HELP menu failed to open (MENU_HEAP_SIZE / ERR_FATAL_HEAP?)");
        tb_help_mode <= 2'd2;
        tmo = 0;
        while (q_csr_osm && tmo < 3_000_000) begin
            @(posedge clk50);
            tmo = tmo + 1;
        end
        if (q_csr_osm) $fatal(1, "HELP menu failed to close on second HELP press");
        tb_help_mode <= 2'd0;
        $display("[E3_TB] HELP menu opened and closed cleanly");

        $display("PASS_E3_FIRMWARE,bios_crc=%08x,toc=499,lba180_crc=%08x,mc_gen=%0d,mc_crc=%08x",
                 EXP_BIOS_CRC, cd_crc, mc1_gen, mc1_comm_crc);
        $finish;
    end
endmodule
