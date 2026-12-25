// Synthesizable QNICE ramrom MMIO bridge (qnice_clk = 50 MHz) for PSX-MEGA65 Phase E.
// Matches M2M QNICE bus convention: writes and BRAM/bounce reads on negedge qnice_clk;
// register reads combinational with wait_o=0. Implements explicit toggle/2-FF CDCs
// across qnice_clk <-> {clk_sdr, clk1x, clk2x, clk3x, clk_aud, clkvid}.
module e2_qnice_bridge #(
    parameter [15:0] DEV_ID = 16'h0110
) (
    // QNICE ramrom MMIO bus (50 MHz)
    input  wire        qnice_clk,
    input  wire        qnice_rst,
    input  wire [15:0] dev_id_i,
    input  wire [27:0] addr_i,
    input  wire [15:0] data_i,
    output reg  [15:0] data_o,
    input  wire        ce_i,
    input  wire        we_i,
    output wire        wait_o,

    // Hardware reset request from M2M (in clk1x)
    input  wire        clk1x,
    input  wire        rst1x,
    input  wire        b1_locked_i,

    // PSX core control/status in clk1x
    output reg         core_reset_req_o,
    output reg  [1:0]  biosregion_o,
    output reg         is_pal_o,
    output reg         has_cd_o,
    output reg         lid_open_o,
    output reg  [1:0]  cd_region_in_o,
    output reg         pad1_enable_o,
    input  wire [1:0]  cd_region_out_i,
    input  wire        reset_from_cd_i,
    input  wire        is_paused_i,

    // Mouse / Keymap / Live key scan (clk1x <-> qnice_clk)
    input  wire        scan_any_pressed_i,
    input  wire [6:0]  scan_key_code_i,
    input  wire [15:0] dbg_pot_xy_i,
    input  wire [15:0] dbg_mouse_stat_i,
    output reg         keymap_we_o,
    output reg         keymap_reset_o,
    output reg  [3:0]  keymap_idx_o,
    output reg  [6:0]  keymap_pri_o,
    output reg  [6:0]  keymap_sec_o,
    output reg  [1:0]  mouse_hw_mode_o,
    output reg  [1:0]  mouse_psx_port_o,
    output reg         mouse_db9_port_o,
    output reg         remap_capture_en_o,

    // PSX bridge_idle in clk3x
    input  wire        clk3x,
    input  wire        rst3x,
    input  wire        bridge_idle_i,

    // SDRAM / BIOS Loader in clk_sdr
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    input  wire        ctrl_initialized_i,
    input  wire        refresh_late_i,
    input  wire [10:0] max_refresh_gap_i,
    output reg         loader_active_o,
    output reg         loader_req_valid_o,
    output reg         loader_req_write_o,
    output wire        loader_req_last_o,
    output reg  [23:3] loader_req_addr_o,
    output reg  [63:0] loader_req_wdata_o,
    output wire [7:0]  loader_req_be_o,
    input  wire        loader_req_ready_i,
    input  wire        loader_rsp_valid_i,
    input  wire [63:0] loader_rsp_data_i,
    input  wire        loader_wr_done_i,

    // CD-ROM 32-sector ring host interface (direct dma_clk = qnice_clk)
    output reg         cd_dma_wr_en_o,
    output wire [4:0]  cd_dma_wr_slot_o,
    output reg  [10:0] cd_dma_wr_idx_o,
    output reg  [15:0] cd_dma_wr_data_o,
    output reg         cd_host_commit_req_o,
    output wire [4:0]  cd_host_commit_slot_o,
    output reg  [23:0] cd_host_commit_lba_o,
    output wire [3:0]  cd_host_commit_gen_o,
    output wire        cd_host_commit_invalidate_o,
    input  wire        cd_host_commit_busy_i,
    output reg         cd_host_toc_req_o,
    output wire [8:0]  cd_host_toc_addr_o,
    output reg  [31:0] cd_host_toc_data_o,
    input  wire        cd_host_toc_busy_i,
    input  wire        cd_host_miss_valid_i,
    input  wire [23:0] cd_host_miss_lba_i,
    input  wire        cd_host_consume_pulse_i,
    input  wire [23:0] cd_host_last_lba_i,
    input  wire [4:0]  cd_host_last_slot_i,
    input  wire        cd_host_replay_busy_i,

    // MemCard 1 store & block streaming in clk2x
    input  wire        clk2x,
    input  wire        rst2x,
    input  wire        vram_drained_i,
    output reg         mc1_mounted_o,
    output reg         mc1_available_o,
    output reg         mc1_host_load_req_o,
    output reg         mc1_host_save_req_o,
    output reg         mc1_host_save_commit_o,
    output reg         mc1_host_save_abort_o,
    output reg         mc1_export_word_valid_o,
    output reg  [15:0] mc1_export_word_data_o,
    output reg         mc1_direct_we_o,
    output reg  [13:0] mc1_direct_addr_o,
    output reg  [63:0] mc1_direct_din_o,
    output reg         mc1_direct_done_o,
    (* EXTRACT_ENABLE = "yes" *) output reg         mc1_direct_copy_o,
    input  wire        mc1_rd_i,
    input  wire        mc1_wr_i,
    input  wire [6:0]  mc1_lba_i,
    output reg         mc1_ack_o,
    output reg         mc1_write_o,
    output reg  [8:0]  mc1_addr_o,
    output reg  [15:0] mc1_data_in_o,
    input  wire [15:0] mc1_data_out_i,
    input  wire        mc1_dirty_i,
    input  wire        mc1_active_copy_i,
    input  wire [31:0] mc1_generation_i,
    input  wire [31:0] mc1_committed_crc_i,
    input  wire [31:0] mc1_export_crc_i,
    input  wire [16:0] mc1_export_word_cnt_i,
    input  wire        mc1_saving_i,

    // Audio telemetry (clk_aud)
    input  wire        clk_aud,
    input  wire        rst_aud,
    input  wire        aud_active_i,
    input  wire [6:0]  aud_fifo_level_i,
    input  wire [31:0] aud_underrun_cnt_i,
    input  wire [31:0] aud_overrun_cnt_i,

    // Video tap telemetry (clkvid)
    input  wire        clkvid,
    input  wire        rst_vid,
    input  wire        tap_frame_valid_i,
    input  wire [15:0] tap_frame_count_i,
    input  wire [31:0] tap_frame_crc32_i,
    input  wire [31:0] tap_frame_pixels_i,
    input  wire [11:0] tap_frame_lines_i,
    input  wire        tap_frame_field_i,
    input  wire        tap_frame_pal_i,

    // Activity summary in clk1x for M2M drive LED
    output reg         activity_led_o
);
    // -------------------------------------------------------------------------
    // IEEE CRC-32 helpers (LSB-first, poly 0xEDB88320)
    // -------------------------------------------------------------------------
    function automatic [31:0] crc32_byte(input [31:0] crc, input [7:0] data_b);
        reg [31:0] c;
        integer k;
        begin
            c = crc ^ {24'd0, data_b};
            for (k = 0; k < 8; k = k + 1) begin
                if (c[0]) c = (c >> 1) ^ 32'hEDB88320;
                else      c = (c >> 1);
            end
            crc32_byte = c;
        end
    endfunction

    function automatic [31:0] crc32_qword(input [31:0] crc, input [63:0] qw);
        reg [31:0] c;
        integer b;
        begin
            c = crc;
            for (b = 0; b < 8; b = b + 1) begin
                c = crc32_byte(c, qw[b*8 +: 8]);
            end
            crc32_qword = c;
        end
    endfunction

    wire        dev_hit = ce_i && (dev_id_i == DEV_ID);
    wire [15:0] win_sel = addr_i[27:12];
    wire [11:0] win_off = addr_i[11:0];

    assign wait_o            = 1'b0;
    assign loader_req_last_o = 1'b1;
    assign loader_req_be_o   = 8'hFF;

    // -------------------------------------------------------------------------
    // QNICE Domain Registers & CD Ring Direct Controls (negedge qnice_clk)
    // -------------------------------------------------------------------------
    reg [15:0] reg_ctrl;
    reg        ctrl_reset_pulse_tog_q;
    reg        q2_ctrl_tog_q;

    // Input / Mouse / Remap control registers (Win0 0x040..0x043)
    reg [5:0]  reg_mouse_cfg;
    reg        q2_mcfg_tog_q;
    reg [3:0]  km_idx_q;
    reg [18:0] km_pay_q;
    reg        q2_km_tog_q;
    reg        scan_any_q;
    reg [6:0]  scan_code_q;

    // Loader control registers
    reg [20:0] ldr_addr_q;
    reg [63:0] ldr_wdata_q;
    reg [63:0] ldr_rdata_q;
    reg [31:0] ldr_wr_crc_acc_q;
    reg [31:0] ldr_rd_crc_acc_q;
    reg        ldr_busy_q;
    reg        ldr_pending_write_q;
    reg        ldr_pending_inc_q;
    reg        ldr_wr_done_seen_q;
    reg        ldr_rsp_seen_q;
    reg        ldr_ack_pend_q;      // acknowledge captured, evaluated one cycle later
    reg        ldr_err_q;           // last loader request was aborted (status 0x016 bit 3)
    reg        ldr_req_tog_q;
    reg [20:0] ldr_pay_addr_q;
    reg [63:0] ldr_pay_wdata_q;

    // CD Ring registers
    reg [8:0]  cd_toc_addr_q;
    reg [8:0]  cd_toc_req_addr_q;
    reg [15:0] cd_toc_data_lo_q;
    reg [4:0]  cd_slot_sel_q;
    reg [3:0]  cd_gen_sel_q;
    reg        cd_invalidate_sel_q;
    reg [15:0] cd_commit_lba_lo_q;
    reg [15:0] cd_consume_cnt_q;
    reg [15:0] cd_miss_cnt_q;
    reg        cd_miss_prev_q;
    reg [23:0] cd_miss_lba_latched_q;

    assign cd_dma_wr_slot_o            = cd_slot_sel_q;
    assign cd_host_commit_slot_o       = cd_slot_sel_q;
    assign cd_host_commit_gen_o        = cd_gen_sel_q;
    assign cd_host_commit_invalidate_o = cd_invalidate_sel_q;
    assign cd_host_toc_addr_o          = cd_toc_req_addr_q;

    // MemCard 1 QNICE registers & commands
    reg        mc_load_tog_q;
    reg        mc_save_tog_q;
    reg        mc_commit_tog_q;
    reg        mc_abort_tog_q;
    reg        mc_xfer_tog_q;
    reg        mc_direct_tog_q;
    reg [6:0]  mc_direct_lba_q;
    reg        mc_direct_done_tog_q;
    reg        mc_direct_copy_q;
    reg        mc_xfer_busy_q;
    reg        mc_xfer_pend_q;      // transfer acknowledge captured, evaluated one cycle later
    reg        mc_xfer_err_q;       // last sector transfer moved no data (status 0x030 bit 3)
    reg [15:0] mc_host_rd_q;

    // Distributed 512 x 16 bounce buffers (written sequentially per handshaken sector)
    (* ram_style = "distributed" *) reg [15:0] mc_to_core [0:511];
    (* ram_style = "distributed" *) reg [15:0] mc_to_host [0:511];

    // -------------------------------------------------------------------------
    // CDC Synchronization Signals
    // -------------------------------------------------------------------------
    // 1) qnice_clk -> clk1x control + reset pulse + mouse/keymap
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_ctrl_s1_reg, q2_1x_ctrl_s2_reg, q2_1x_ctrl_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_rstp_s1_reg, q2_1x_rstp_s2_reg, q2_1x_rstp_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_mcfg_s1_reg, q2_1x_mcfg_s2_reg, q2_1x_mcfg_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_km_s1_reg,   q2_1x_km_s2_reg,   q2_1x_km_s3_reg;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [15:0] ctrl_pay_1x_reg;
    /* verilator lint_on UNUSEDSIGNAL */
    reg [5:0]  mcfg_pay_1x_reg;
    reg [18:0] km_pay_1x_reg;
    reg        km_pulse_1x_reg;
    reg [4:0]  rst_pulse_cnt_1x;

    // 2) qnice_clk -> clk_sdr loader active + loader request
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_sdr_act_s1_reg, q2_sdr_act_s2_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_sdr_req_s1_reg, q2_sdr_req_s2_reg, q2_sdr_req_s3_reg;
    reg        sdr_ack_tog_reg;
    reg [63:0] sdr_pay_rdata_reg;
    reg        sdr_pay_err_reg;     // request dropped because loader_active fell before it was accepted
    reg [1:0]  sdr_ldr_fsm;
    localparam [1:0]
        LDR_IDLE     = 2'd0,
        LDR_WAIT_RDY = 2'd1,
        LDR_WAIT_RSP = 2'd2;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr2q_ack_s1_reg, sdr2q_ack_s2_reg, sdr2q_ack_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr2q_perr_s1_reg, sdr2q_perr_s2_reg;

    // 3) Slow telemetry snapshots into qnice_clk
    // 3a) clk_sdr -> qnice_clk
    reg        sdr_stat_tog_reg;
    reg [12:0] sdr_stat_pay_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr2q_stat_s1_reg, sdr2q_stat_s2_reg, sdr2q_stat_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_sdr_stat_ack_s1_reg, q2_sdr_stat_ack_s2_reg;
    reg        q_sdr_stat_ack_reg;
    reg        ctrl_initialized_q, refresh_late_q;
    reg [10:0] max_refresh_gap_q;

    // 3b) clk1x -> qnice_clk
    reg        stat1x_tog_reg;
    reg [44:0] stat1x_pay_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c1x2q_stat_s1_reg, c1x2q_stat_s2_reg, c1x2q_stat_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_stat_ack_s1_reg, q2_1x_stat_ack_s2_reg;
    reg        q_1x_stat_ack_reg;
    reg        b1_locked_q, is_paused_q, reset_from_cd_q;
    reg [1:0]  cd_region_out_q;
    reg [15:0] dbg_pot_xy_q, dbg_mouse_stat_q;

    // 3c) clk3x -> qnice_clk (bridge_idle, registered in clk3x before synchronizer)
    (* DONT_TOUCH = "TRUE" *) reg c3x_bridge_idle_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c3x2q_idle_s1_reg, c3x2q_idle_s2_reg;

    always @(posedge clk3x) begin
        if (rst3x) c3x_bridge_idle_reg <= 1'b1;
        else       c3x_bridge_idle_reg <= bridge_idle_i;
    end

    // 3d) clk2x -> qnice_clk (vram_drained + mc1 telemetry + mc commands)
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_ctrl_s1_reg, q2_2x_ctrl_s2_reg, q2_2x_ctrl_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_load_s1_reg, q2_2x_load_s2_reg, q2_2x_load_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_save_s1_reg, q2_2x_save_s2_reg, q2_2x_save_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_comm_s1_reg, q2_2x_comm_s2_reg, q2_2x_comm_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_abrt_s1_reg, q2_2x_abrt_s2_reg, q2_2x_abrt_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_xfer_s1_reg, q2_2x_xfer_s2_reg, q2_2x_xfer_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_dir_s1_reg, q2_2x_dir_s2_reg, q2_2x_dir_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_ddone_s1_reg, q2_2x_ddone_s2_reg, q2_2x_ddone_s3_reg;

    reg        mc_xfer_ack_tog_reg;
    reg        mc_xfer_err_reg;     // transfer acknowledged without moving a sector
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c2x2q_xfer_s1_reg, c2x2q_xfer_s2_reg, c2x2q_xfer_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c2x2q_xerr_s1_reg, c2x2q_xerr_s2_reg;

    reg        stat2x_tog_reg;
    reg [125:0] stat2x_pay_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c2x2q_stat_s1_reg, c2x2q_stat_s2_reg, c2x2q_stat_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_2x_stat_ack_s1_reg, q2_2x_stat_ack_s2_reg;
    reg        q_2x_stat_ack_reg;
    reg        vram_drained_q, mc1_rd_q, mc1_wr_q, mc1_dirty_q, mc1_saving_q, mc1_active_copy_q;
    reg [6:0]  mc1_lba_q;
    reg [31:0] mc1_generation_q, mc1_committed_crc_q, mc1_export_crc_q;
    reg [16:0] mc1_export_word_cnt_q;

    // 3e) clk_aud -> qnice_clk
    reg        aud_stat_tog_reg;
    reg [71:0] aud_stat_pay_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg aud2q_stat_s1_reg, aud2q_stat_s2_reg, aud2q_stat_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_aud_stat_ack_s1_reg, q2_aud_stat_ack_s2_reg;
    reg        q_aud_stat_ack_reg;
    reg        aud_active_q;
    reg [6:0]  aud_fifo_level_q;
    reg [31:0] aud_underrun_cnt_q, aud_overrun_cnt_q;

    // 3f) clkvid -> qnice_clk
    reg        vid_stat_tog_reg;
    reg [94:0] vid_stat_pay_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg vid2q_stat_s1_reg, vid2q_stat_s2_reg, vid2q_stat_s3_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_vid_stat_ack_s1_reg, q2_vid_stat_ack_s2_reg;
    reg        q_vid_stat_ack_reg;
    reg        tap_frame_valid_q, tap_frame_field_q, tap_frame_pal_q;
    reg [15:0] tap_frame_count_q;
    reg [31:0] tap_frame_crc32_q, tap_frame_pixels_q;
    reg [11:0] tap_frame_lines_q;

    // Reset-status indicators & release alignment so isolated domain resets never wedge toggles or synthesize phantom ACKs
    reg        sdr_in_rst_q, c2x_in_rst_q;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_rst_q_s1_reg, sdr_rst_q_s2_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg c2x_rst_q_s1_reg, c2x_rst_q_s2_reg;
    reg [1:0]  sdr_rst_q_hold, c2x_rst_q_hold;
    reg [1:0]  rst1x_age, rst_sdr_age, rst2x_age;

    // -------------------------------------------------------------------------
    // QNICE Clock Domain (negedge qnice_clk)
    // -------------------------------------------------------------------------
    wire sdr_ack_masked  = sdr_rst_q_s2_reg || (sdr_rst_q_hold != 2'd0);
    wire c2x_ack_masked  = c2x_rst_q_s2_reg || (c2x_rst_q_hold != 2'd0);
    wire sdr_ack_pulse_q = !sdr_ack_masked && (sdr2q_ack_s2_reg ^ sdr2q_ack_s3_reg);
    wire mc_xfer_done_q  = !c2x_ack_masked && (c2x2q_xfer_s2_reg ^ c2x2q_xfer_s3_reg);

    // Command and acknowledge toggles only get a power-up value and never a reset: returning a toggle to 0 in
    // one clock domain is indistinguishable from a new command or acknowledge in the other one.
    initial begin
        ctrl_reset_pulse_tog_q = 1'b0;
        q2_ctrl_tog_q          = 1'b0;
        q2_mcfg_tog_q          = 1'b0;
        q2_km_tog_q            = 1'b0;
        ldr_req_tog_q          = 1'b0;
        mc_load_tog_q          = 1'b0;
        mc_save_tog_q          = 1'b0;
        mc_commit_tog_q        = 1'b0;
        mc_abort_tog_q         = 1'b0;
        mc_xfer_tog_q          = 1'b0;
        mc_direct_tog_q        = 1'b0;
        mc_direct_done_tog_q   = 1'b0;
        sdr_ack_tog_reg        = 1'b0;
        mc_xfer_ack_tog_reg    = 1'b0;
    end

    always @(negedge qnice_clk) begin
        cd_dma_wr_en_o       <= 1'b0;
        cd_host_commit_req_o <= 1'b0;
        cd_host_toc_req_o    <= 1'b0;

        if (qnice_rst) begin
            // bit[2]=1 (core_reset_hold), bit[7:6]=2'b10 (EU BIOS), bit[9:8]=2'b11 (cd_region), bit[10]=1 (pad1_enable)
            reg_ctrl              <= 16'h0784;
            q2_ctrl_tog_q         <= ~q2_ctrl_tog_q; // make the receivers adopt the reg_ctrl defaults
            reg_mouse_cfg         <= 6'd0;
            q2_mcfg_tog_q         <= ~q2_mcfg_tog_q;
            km_idx_q              <= 4'd0;
            km_pay_q              <= 19'd0;
            scan_any_q            <= 1'b0;
            scan_code_q           <= 7'd127;
            ldr_addr_q            <= 21'd0;
            ldr_wdata_q           <= 64'd0;
            ldr_rdata_q           <= 64'd0;
            ldr_wr_crc_acc_q      <= 32'hFFFFFFFF;
            ldr_rd_crc_acc_q      <= 32'hFFFFFFFF;
            ldr_busy_q            <= 1'b0;
            ldr_pending_write_q   <= 1'b0;
            ldr_pending_inc_q     <= 1'b0;
            ldr_wr_done_seen_q    <= 1'b0;
            ldr_rsp_seen_q        <= 1'b0;
            ldr_ack_pend_q        <= 1'b0;
            ldr_err_q             <= 1'b0;
            ldr_pay_addr_q        <= 21'd0;
            ldr_pay_wdata_q       <= 64'd0;
            cd_toc_addr_q         <= 9'd0;
            cd_toc_req_addr_q     <= 9'd0;
            cd_toc_data_lo_q      <= 16'd0;
            cd_slot_sel_q         <= 5'd0;
            cd_gen_sel_q          <= 4'd1;
            cd_invalidate_sel_q   <= 1'b0;
            cd_commit_lba_lo_q    <= 16'd0;
            cd_host_commit_lba_o  <= 24'd0;
            cd_host_toc_data_o    <= 32'd0;
            cd_dma_wr_idx_o       <= 11'd0;
            cd_dma_wr_data_o      <= 16'd0;
            cd_consume_cnt_q      <= 16'd0;
            cd_miss_cnt_q         <= 16'd0;
            cd_miss_prev_q        <= 1'b0;
            cd_miss_lba_latched_q <= 24'd0;
            mc_direct_lba_q       <= 7'd0;
            mc_direct_copy_q      <= 1'b0;
            mc_xfer_busy_q        <= 1'b0;
            mc_xfer_pend_q        <= 1'b0;
            mc_xfer_err_q         <= 1'b0;
            mc_host_rd_q          <= 16'd0;

            sdr2q_ack_s1_reg      <= 1'b0;
            sdr2q_ack_s2_reg      <= 1'b0;
            sdr2q_ack_s3_reg      <= 1'b0;
            sdr2q_perr_s1_reg     <= 1'b0;
            sdr2q_perr_s2_reg     <= 1'b0;
            sdr_rst_q_s1_reg      <= 1'b1;
            sdr_rst_q_s2_reg      <= 1'b1;
            sdr_rst_q_hold        <= 2'd3;
            c2x2q_xfer_s1_reg     <= 1'b0;
            c2x2q_xfer_s2_reg     <= 1'b0;
            c2x2q_xfer_s3_reg     <= 1'b0;
            c2x2q_xerr_s1_reg     <= 1'b0;
            c2x2q_xerr_s2_reg     <= 1'b0;
            c2x_rst_q_s1_reg      <= 1'b1;
            c2x_rst_q_s2_reg      <= 1'b1;
            c2x_rst_q_hold        <= 2'd3;

            sdr2q_stat_s1_reg     <= 1'b0; sdr2q_stat_s2_reg <= 1'b0; sdr2q_stat_s3_reg <= 1'b0;
            q_sdr_stat_ack_reg    <= 1'b0;
            ctrl_initialized_q    <= 1'b0; refresh_late_q <= 1'b0; max_refresh_gap_q <= 11'd0;

            c1x2q_stat_s1_reg     <= 1'b0; c1x2q_stat_s2_reg <= 1'b0; c1x2q_stat_s3_reg <= 1'b0;
            q_1x_stat_ack_reg     <= 1'b0;
            b1_locked_q           <= 1'b0; is_paused_q <= 1'b0; reset_from_cd_q <= 1'b0; cd_region_out_q <= 2'b00;
            dbg_pot_xy_q          <= 16'd0; dbg_mouse_stat_q <= 16'd0;

            c3x2q_idle_s1_reg     <= 1'b0; c3x2q_idle_s2_reg <= 1'b0;

            c2x2q_stat_s1_reg     <= 1'b0; c2x2q_stat_s2_reg <= 1'b0; c2x2q_stat_s3_reg <= 1'b0;
            q_2x_stat_ack_reg     <= 1'b0;
            vram_drained_q        <= 1'b0; mc1_rd_q <= 1'b0; mc1_wr_q <= 1'b0;
            mc1_dirty_q           <= 1'b0; mc1_saving_q <= 1'b0; mc1_active_copy_q <= 1'b0;
            mc1_lba_q             <= 7'd0;
            mc1_generation_q      <= 32'd0; mc1_committed_crc_q <= 32'd0;
            mc1_export_crc_q      <= 32'd0; mc1_export_word_cnt_q <= 17'd0;

            aud2q_stat_s1_reg     <= 1'b0; aud2q_stat_s2_reg <= 1'b0; aud2q_stat_s3_reg <= 1'b0;
            q_aud_stat_ack_reg    <= 1'b0;
            aud_active_q          <= 1'b0; aud_fifo_level_q <= 7'd0;
            aud_underrun_cnt_q    <= 32'd0; aud_overrun_cnt_q <= 32'd0;

            vid2q_stat_s1_reg     <= 1'b0; vid2q_stat_s2_reg <= 1'b0; vid2q_stat_s3_reg <= 1'b0;
            q_vid_stat_ack_reg    <= 1'b0;
            tap_frame_valid_q     <= 1'b0; tap_frame_field_q <= 1'b0; tap_frame_pal_q <= 1'b0;
            tap_frame_count_q     <= 16'd0; tap_frame_crc32_q <= 32'd0;
            tap_frame_pixels_q    <= 32'd0; tap_frame_lines_q <= 12'd0;
        end else begin
            // Domain reset monitors & CDC synchronizers
            sdr_rst_q_s1_reg <= sdr_in_rst_q;
            sdr_rst_q_s2_reg <= sdr_rst_q_s1_reg;
            if (sdr_rst_q_s2_reg)              sdr_rst_q_hold <= 2'd3;
            else if (sdr_rst_q_hold != 2'd0)   sdr_rst_q_hold <= sdr_rst_q_hold - 2'd1;

            c2x_rst_q_s1_reg <= c2x_in_rst_q;
            c2x_rst_q_s2_reg <= c2x_rst_q_s1_reg;
            if (c2x_rst_q_s2_reg)              c2x_rst_q_hold <= 2'd3;
            else if (c2x_rst_q_hold != 2'd0)   c2x_rst_q_hold <= c2x_rst_q_hold - 2'd1;

            sdr2q_ack_s1_reg  <= sdr_ack_tog_reg;
            sdr2q_ack_s2_reg  <= sdr2q_ack_s1_reg;
            sdr2q_ack_s3_reg  <= sdr2q_ack_s2_reg;
            // The error flags change together with their acknowledge toggle. Each has its own synchronizer and is
            // read one cycle after the toggle edge, so a one-cycle difference between the two cannot matter.
            sdr2q_perr_s1_reg <= sdr_pay_err_reg;
            sdr2q_perr_s2_reg <= sdr2q_perr_s1_reg;

            c2x2q_xfer_s1_reg <= mc_xfer_ack_tog_reg;
            c2x2q_xfer_s2_reg <= c2x2q_xfer_s1_reg;
            c2x2q_xfer_s3_reg <= c2x2q_xfer_s2_reg;
            c2x2q_xerr_s1_reg <= mc_xfer_err_reg;
            c2x2q_xerr_s2_reg <= c2x2q_xerr_s1_reg;

            c3x2q_idle_s1_reg <= c3x_bridge_idle_reg;
            c3x2q_idle_s2_reg <= c3x2q_idle_s1_reg;

            // Slow snapshot consumers
            sdr2q_stat_s1_reg <= sdr_stat_tog_reg;
            sdr2q_stat_s2_reg <= sdr2q_stat_s1_reg;
            sdr2q_stat_s3_reg <= sdr2q_stat_s2_reg;
            if (sdr2q_stat_s2_reg ^ sdr2q_stat_s3_reg) begin
                {ctrl_initialized_q, refresh_late_q, max_refresh_gap_q} <= sdr_stat_pay_reg;
                q_sdr_stat_ack_reg <= sdr2q_stat_s2_reg;
            end

            c1x2q_stat_s1_reg <= stat1x_tog_reg;
            c1x2q_stat_s2_reg <= c1x2q_stat_s1_reg;
            c1x2q_stat_s3_reg <= c1x2q_stat_s2_reg;
            if (c1x2q_stat_s2_reg ^ c1x2q_stat_s3_reg) begin
                {dbg_pot_xy_q, dbg_mouse_stat_q, scan_any_q, scan_code_q, b1_locked_q, is_paused_q, reset_from_cd_q, cd_region_out_q} <= stat1x_pay_reg;
                q_1x_stat_ack_reg <= c1x2q_stat_s2_reg;
            end

            c2x2q_stat_s1_reg <= stat2x_tog_reg;
            c2x2q_stat_s2_reg <= c2x2q_stat_s1_reg;
            c2x2q_stat_s3_reg <= c2x2q_stat_s2_reg;
            if (c2x2q_stat_s2_reg ^ c2x2q_stat_s3_reg) begin
                {vram_drained_q, mc1_rd_q, mc1_wr_q, mc1_dirty_q, mc1_saving_q, mc1_active_copy_q,
                 mc1_lba_q, mc1_generation_q, mc1_committed_crc_q, mc1_export_crc_q, mc1_export_word_cnt_q} <= stat2x_pay_reg;
                q_2x_stat_ack_reg <= c2x2q_stat_s2_reg;
            end

            aud2q_stat_s1_reg <= aud_stat_tog_reg;
            aud2q_stat_s2_reg <= aud2q_stat_s1_reg;
            aud2q_stat_s3_reg <= aud2q_stat_s2_reg;
            if (aud2q_stat_s2_reg ^ aud2q_stat_s3_reg) begin
                {aud_active_q, aud_fifo_level_q, aud_underrun_cnt_q, aud_overrun_cnt_q} <= aud_stat_pay_reg;
                q_aud_stat_ack_reg <= aud2q_stat_s2_reg;
            end

            vid2q_stat_s1_reg <= vid_stat_tog_reg;
            vid2q_stat_s2_reg <= vid2q_stat_s1_reg;
            vid2q_stat_s3_reg <= vid2q_stat_s2_reg;
            if (vid2q_stat_s2_reg ^ vid2q_stat_s3_reg) begin
                {tap_frame_valid_q, tap_frame_field_q, tap_frame_pal_q,
                 tap_frame_count_q, tap_frame_crc32_q, tap_frame_pixels_q, tap_frame_lines_q} <= vid_stat_pay_reg;
                q_vid_stat_ack_reg <= vid2q_stat_s2_reg;
            end

            // Direct CD ring counters
            if (cd_host_consume_pulse_i) begin
                cd_consume_cnt_q <= cd_consume_cnt_q + 16'd1;
            end
            cd_miss_prev_q <= cd_host_miss_valid_i;
            if (cd_host_miss_valid_i) begin
                cd_miss_lba_latched_q <= cd_host_miss_lba_i;
                if (!cd_miss_prev_q) begin
                    cd_miss_cnt_q <= cd_miss_cnt_q + 16'd1;
                end
            end

            if (sdr_ack_masked) begin
                // Abort interrupted loader request cleanly without emitting a phantom ACK or advancing CRCs
                if (ldr_busy_q) ldr_err_q <= 1'b1;
                ldr_busy_q        <= 1'b0;
                ldr_ack_pend_q    <= 1'b0;
            end else if (ldr_ack_pend_q) begin
                // Stage 2: evaluate the captured acknowledge, CRC-32 stays wholly inside qnice_clk
                ldr_ack_pend_q <= 1'b0;
                ldr_busy_q     <= 1'b0;
                if (sdr2q_perr_s2_reg) begin
                    ldr_err_q <= 1'b1;
                end else begin
                    if (ldr_pending_write_q) begin
                        ldr_wr_done_seen_q <= 1'b1;
                        ldr_wr_crc_acc_q   <= crc32_qword(ldr_wr_crc_acc_q, ldr_pay_wdata_q);
                    end else begin
                        ldr_rsp_seen_q     <= 1'b1;
                        ldr_rd_crc_acc_q   <= crc32_qword(ldr_rd_crc_acc_q, ldr_rdata_q);
                    end
                    if (ldr_pending_inc_q) begin
                        ldr_addr_q <= ldr_addr_q + 21'd1;
                    end
                end
            end else if (sdr_ack_pulse_q) begin
                // Stage 1: register the CDC payload cleanly
                ldr_ack_pend_q <= 1'b1;
                if (!ldr_pending_write_q) begin
                    ldr_rdata_q <= sdr_pay_rdata_reg;
                end
            end

            // MemCard sector transfer completion (or clean abort on clk2x reset)
            if (c2x_ack_masked) begin
                if (mc_xfer_busy_q) mc_xfer_err_q <= 1'b1;
                mc_xfer_busy_q <= 1'b0;
                mc_xfer_pend_q <= 1'b0;
            end else if (mc_xfer_pend_q) begin
                mc_xfer_err_q  <= c2x2q_xerr_s2_reg;
                mc_xfer_busy_q <= 1'b0;
                mc_xfer_pend_q <= 1'b0;
            end else if (mc_xfer_done_q && mc_xfer_busy_q) begin
                mc_xfer_pend_q <= 1'b1;
            end

            // Registered read of bounce RAM on negedge qnice_clk (available before next posedge)
            if (dev_hit && !we_i && (win_sel == 16'h0002)) begin
                mc_host_rd_q <= (win_off < 12'd512) ? mc_to_host[win_off[8:0]] : 16'h0000;
            end

            // QNICE MMIO writes
            if (dev_hit && we_i) begin
                case (win_sel)
                    16'h0000: begin
                        case (win_off)
                            12'h002: begin
                                reg_ctrl[12:0] <= data_i[12:0];
                                q2_ctrl_tog_q  <= ~q2_ctrl_tog_q;
                                if (data_i[13]) begin
                                    ctrl_reset_pulse_tog_q <= ~ctrl_reset_pulse_tog_q;
                                end
                            end
                            12'h010: ldr_addr_q[15:0]  <= data_i;
                            12'h011: ldr_addr_q[20:16] <= data_i[4:0];
                            12'h012: ldr_wdata_q[15:0] <= data_i;
                            12'h013: ldr_wdata_q[31:16]<= data_i;
                            12'h014: ldr_wdata_q[47:32]<= data_i;
                            12'h015: ldr_wdata_q[63:48]<= data_i;
                            12'h016: begin
                                if (data_i[2]) begin
                                    if (!ldr_busy_q && !ldr_ack_pend_q) begin
                                        ldr_wr_crc_acc_q   <= 32'hFFFFFFFF;
                                        ldr_rd_crc_acc_q   <= 32'hFFFFFFFF;
                                        ldr_wr_done_seen_q <= 1'b0;
                                        ldr_rsp_seen_q     <= 1'b0;
                                        ldr_err_q          <= 1'b0;
                                    end
                                end else if (reg_ctrl[1] && !ldr_busy_q && !ldr_ack_pend_q && !sdr_ack_masked) begin
                                    ldr_busy_q          <= 1'b1;
                                    ldr_pending_write_q <= data_i[0];
                                    ldr_pending_inc_q   <= data_i[1];
                                    ldr_pay_addr_q      <= ldr_addr_q;
                                    ldr_pay_wdata_q     <= ldr_wdata_q;
                                    ldr_req_tog_q       <= ~ldr_req_tog_q;
                                    if (data_i[0]) ldr_wr_done_seen_q <= 1'b0;
                                    else           ldr_rsp_seen_q     <= 1'b0;
                                end
                            end
                            12'h020: cd_toc_addr_q      <= data_i[8:0];
                            12'h021: cd_toc_data_lo_q   <= data_i;
                            12'h022: begin
                                if (!cd_host_toc_busy_i) begin
                                    cd_toc_req_addr_q  <= cd_toc_addr_q;
                                    cd_host_toc_data_o <= {data_i, cd_toc_data_lo_q};
                                    cd_host_toc_req_o  <= 1'b1;
                                    if (cd_toc_addr_q != 9'd511) begin
                                        cd_toc_addr_q <= cd_toc_addr_q + 9'd1;
                                    end
                                end
                            end
                            12'h023: begin
                                cd_slot_sel_q       <= data_i[4:0];
                                cd_gen_sel_q        <= data_i[11:8];
                                cd_invalidate_sel_q <= data_i[12];
                            end
                            12'h024: cd_commit_lba_lo_q <= data_i;
                            12'h025: begin
                                if (!cd_host_commit_busy_i) begin
                                    cd_host_commit_lba_o <= {data_i[7:0], cd_commit_lba_lo_q};
                                    cd_host_commit_req_o <= 1'b1;
                                end
                            end
                            12'h030: begin
                                if (data_i[0]) mc_load_tog_q   <= ~mc_load_tog_q;
                                if (data_i[1] && reg_ctrl[11]) mc_save_tog_q <= ~mc_save_tog_q;
                                if (data_i[2]) mc_commit_tog_q <= ~mc_commit_tog_q;
                                if (data_i[3]) mc_abort_tog_q  <= ~mc_abort_tog_q;
                                if (data_i[4] && !mc_xfer_busy_q && !c2x_ack_masked) begin
                                    mc_xfer_busy_q <= 1'b1;
                                    mc_xfer_err_q  <= 1'b0;
                                    mc_xfer_tog_q  <= ~mc_xfer_tog_q;
                                end
                                if (data_i[5] && !mc_xfer_busy_q && !c2x_ack_masked) begin
                                    mc_xfer_busy_q  <= 1'b1;
                                    mc_xfer_err_q   <= 1'b0;
                                    mc_direct_lba_q <= data_i[15:9];
                                    mc_direct_tog_q <= ~mc_direct_tog_q;
                                end
                                if (data_i[6]) begin
                                    mc_direct_copy_q     <= data_i[8];
                                    mc_direct_done_tog_q <= ~mc_direct_done_tog_q;
                                end
                            end
                            12'h041: begin
                                km_idx_q <= data_i[3:0];
                                if (data_i[15]) begin
                                    km_pay_q    <= {1'b1, 4'd0, 7'd127, 7'd127};
                                    q2_km_tog_q <= ~q2_km_tog_q;
                                end
                            end
                            12'h042: begin
                                km_pay_q    <= {1'b0, km_idx_q, data_i[14:8], data_i[6:0]};
                                q2_km_tog_q <= ~q2_km_tog_q;
                            end
                            12'h043: begin
                                reg_mouse_cfg <= data_i[5:0];
                                q2_mcfg_tog_q <= ~q2_mcfg_tog_q;
                            end
                            default: ;
                        endcase
                    end
                    16'h0001: begin
                        cd_dma_wr_en_o   <= (win_off < 12'd1176);
                        cd_dma_wr_idx_o  <= win_off[10:0];
                        cd_dma_wr_data_o <= data_i;
                    end
                    16'h0002: begin
                        if (win_off < 12'd512) begin
                            mc_to_core[win_off[8:0]] <= data_i;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

    // Combinational read mux
    always @* begin
        data_o = 16'hEEEE;
        if (dev_hit) begin
            case (win_sel)
                16'h0000: begin
                    case (win_off)
                        12'h000: data_o = 16'h5053;
                        12'h001: data_o = 16'h0E01;
                        12'h002: data_o = reg_ctrl;
                        12'h003: data_o = {b1_locked_q, reset_from_cd_q, ldr_busy_q, mc1_active_copy_q,
                                           mc1_saving_q, mc1_dirty_q, cd_host_replay_busy_i, cd_host_miss_valid_i,
                                           cd_host_toc_busy_i, cd_host_commit_busy_i, aud_active_q, refresh_late_q,
                                           is_paused_q, vram_drained_q, c3x2q_idle_s2_reg, ctrl_initialized_q};
                        12'h004: data_o = {5'd0, max_refresh_gap_q};
                        12'h005: data_o = {cd_region_out_q, 7'd0, aud_fifo_level_q};
                        12'h006: data_o = aud_underrun_cnt_q[15:0];
                        12'h007: data_o = aud_underrun_cnt_q[31:16];
                        12'h008: data_o = aud_overrun_cnt_q[15:0];
                        12'h009: data_o = aud_overrun_cnt_q[31:16];
                        12'h010: data_o = ldr_addr_q[15:0];
                        12'h011: data_o = {11'd0, ldr_addr_q[20:16]};
                        12'h012: data_o = ldr_rdata_q[15:0];
                        12'h013: data_o = ldr_rdata_q[31:16];
                        12'h014: data_o = ldr_rdata_q[47:32];
                        12'h015: data_o = ldr_rdata_q[63:48];
                        12'h016: data_o = {12'd0, ldr_err_q, ldr_wr_done_seen_q, ldr_rsp_seen_q, ldr_busy_q};
                        12'h017: data_o = ~ldr_wr_crc_acc_q[15:0];
                        12'h018: data_o = ~ldr_wr_crc_acc_q[31:16];
                        12'h019: data_o = ~ldr_rd_crc_acc_q[15:0];
                        12'h01A: data_o = ~ldr_rd_crc_acc_q[31:16];
                        12'h020: data_o = {7'd0, cd_toc_addr_q};
                        12'h021: data_o = cd_toc_data_lo_q;
                        12'h023: data_o = {3'd0, cd_invalidate_sel_q, cd_gen_sel_q, 3'd0, cd_slot_sel_q};
                        12'h024: data_o = cd_commit_lba_lo_q;
                        12'h025: data_o = {8'd0, cd_host_commit_lba_o[23:16]};
                        12'h026: data_o = cd_miss_lba_latched_q[15:0];
                        12'h027: data_o = {8'd0, cd_miss_lba_latched_q[23:16]};
                        12'h028: data_o = cd_host_last_lba_i[15:0];
                        12'h029: data_o = {8'd0, cd_host_last_lba_i[23:16]};
                        12'h02A: data_o = {11'd0, cd_host_last_slot_i};
                        12'h02B: data_o = cd_consume_cnt_q;
                        12'h02C: data_o = cd_miss_cnt_q;
                        12'h030: data_o = {12'd0, mc_xfer_err_q, mc_xfer_busy_q, mc1_wr_q, mc1_rd_q};
                        12'h031: data_o = {mc1_lba_q, 3'b000, mc_xfer_busy_q, mc1_active_copy_q,
                                           mc1_saving_q, mc1_dirty_q, mc1_wr_q, mc1_rd_q};
                        12'h032: data_o = mc1_generation_q[15:0];
                        12'h033: data_o = mc1_generation_q[31:16];
                        12'h034: data_o = mc1_committed_crc_q[15:0];
                        12'h035: data_o = mc1_committed_crc_q[31:16];
                        12'h036: data_o = mc1_export_crc_q[15:0];
                        12'h037: data_o = mc1_export_crc_q[31:16];
                        12'h038: data_o = mc1_export_word_cnt_q[15:0];
                        12'h039: data_o = {15'd0, mc1_export_word_cnt_q[16]};
                        12'h040: data_o = {scan_any_q, 8'd0, scan_code_q};
                        12'h041: data_o = {12'd0, km_idx_q};
                        12'h042: data_o = {1'b0, km_pay_q[13:7], 1'b0, km_pay_q[6:0]};
                        12'h043: data_o = {10'd0, reg_mouse_cfg};
                        12'h044: data_o = dbg_pot_xy_q;
                        12'h045: data_o = dbg_mouse_stat_q;
                        default: data_o = 16'h0000;
                    endcase
                end
                16'h0002: data_o = mc_host_rd_q;
                16'h0003: begin
                    case (win_off)
                        12'h000: data_o = tap_frame_count_q;
                        12'h001: data_o = tap_frame_crc32_q[15:0];
                        12'h002: data_o = tap_frame_crc32_q[31:16];
                        12'h003: data_o = tap_frame_pixels_q[15:0];
                        12'h004: data_o = tap_frame_pixels_q[31:16];
                        12'h005: data_o = {tap_frame_valid_q, tap_frame_field_q, tap_frame_pal_q, 1'b0, tap_frame_lines_q};
                        default: data_o = 16'h0000;
                    endcase
                end
                default: data_o = 16'h0000;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // clk1x Domain (PSX core controls + telemetry snapshot)
    // -------------------------------------------------------------------------
    reg [15:0] stat1x_hold_cnt;
    reg        stat1x_pend_reg;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg q2_1x_mc_dirty_s1_reg, q2_1x_mc_dirty_s2_reg;

    always @(posedge clk1x) begin
        if (rst1x) begin
            rst1x_age <= 2'd0;
            q2_1x_ctrl_s1_reg <= 1'b0; q2_1x_ctrl_s2_reg <= 1'b0; q2_1x_ctrl_s3_reg <= 1'b0;
            q2_1x_rstp_s1_reg <= 1'b0; q2_1x_rstp_s2_reg <= 1'b0; q2_1x_rstp_s3_reg <= 1'b0;
            q2_1x_mcfg_s1_reg <= 1'b0; q2_1x_mcfg_s2_reg <= 1'b0; q2_1x_mcfg_s3_reg <= 1'b0;
            q2_1x_km_s1_reg   <= 1'b0; q2_1x_km_s2_reg   <= 1'b0; q2_1x_km_s3_reg   <= 1'b0;
            q2_1x_stat_ack_s1_reg <= 1'b0; q2_1x_stat_ack_s2_reg <= 1'b0;
            q2_1x_mc_dirty_s1_reg <= 1'b0; q2_1x_mc_dirty_s2_reg <= 1'b0;
            ctrl_pay_1x_reg   <= 16'h0784;
            mcfg_pay_1x_reg   <= 6'd0;
            km_pay_1x_reg     <= 19'd0;
            km_pulse_1x_reg   <= 1'b0;
            rst_pulse_cnt_1x  <= 5'd0;
            core_reset_req_o  <= 1'b1;
            biosregion_o      <= 2'b10;
            is_pal_o          <= 1'b0;
            has_cd_o          <= 1'b0;
            lid_open_o        <= 1'b0;
            cd_region_in_o    <= 2'b11;
            pad1_enable_o     <= 1'b1;
            keymap_we_o       <= 1'b0;
            keymap_reset_o    <= 1'b0;
            keymap_idx_o      <= 4'd0;
            keymap_pri_o      <= 7'd127;
            keymap_sec_o      <= 7'd127;
            mouse_hw_mode_o   <= 2'd0;
            mouse_psx_port_o  <= 2'd0;
            mouse_db9_port_o  <= 1'b0;
            remap_capture_en_o<= 1'b0;
            stat1x_tog_reg    <= 1'b0;
            stat1x_pay_reg    <= 45'd0;
            stat1x_pend_reg   <= 1'b0;
            stat1x_hold_cnt   <= 16'd0;
            activity_led_o    <= 1'b0;
        end else begin
            if (rst1x_age != 2'd3) begin
                rst1x_age <= rst1x_age + 2'd1;
            end
            q2_1x_ctrl_s1_reg <= q2_ctrl_tog_q;
            q2_1x_ctrl_s2_reg <= q2_1x_ctrl_s1_reg;
            q2_1x_ctrl_s3_reg <= q2_1x_ctrl_s2_reg;

            q2_1x_rstp_s1_reg <= ctrl_reset_pulse_tog_q;
            q2_1x_rstp_s2_reg <= q2_1x_rstp_s1_reg;
            q2_1x_rstp_s3_reg <= q2_1x_rstp_s2_reg;

            q2_1x_mcfg_s1_reg <= q2_mcfg_tog_q;
            q2_1x_mcfg_s2_reg <= q2_1x_mcfg_s1_reg;
            q2_1x_mcfg_s3_reg <= q2_1x_mcfg_s2_reg;

            q2_1x_km_s1_reg   <= q2_km_tog_q;
            q2_1x_km_s2_reg   <= q2_1x_km_s1_reg;
            q2_1x_km_s3_reg   <= q2_1x_km_s2_reg;

            q2_1x_stat_ack_s1_reg <= q_1x_stat_ack_reg;
            q2_1x_stat_ack_s2_reg <= q2_1x_stat_ack_s1_reg;

            q2_1x_mc_dirty_s1_reg <= mc1_dirty_i;
            q2_1x_mc_dirty_s2_reg <= q2_1x_mc_dirty_s1_reg;

            // On rst1x release (age==2), recover live reg_ctrl & reg_mouse_cfg snapshots regardless of toggle parity
            if ((rst1x_age == 2'd2) || ((rst1x_age == 2'd3) && (q2_1x_ctrl_s2_reg ^ q2_1x_ctrl_s3_reg))) begin
                ctrl_pay_1x_reg <= reg_ctrl;
            end
            if ((rst1x_age == 2'd2) || ((rst1x_age == 2'd3) && (q2_1x_mcfg_s2_reg ^ q2_1x_mcfg_s3_reg))) begin
                mcfg_pay_1x_reg <= reg_mouse_cfg;
            end
            {remap_capture_en_o, mouse_db9_port_o, mouse_psx_port_o, mouse_hw_mode_o} <= mcfg_pay_1x_reg;

            // Two-stage CDC capture + pulse so only km_pay_1x_reg crosses qnice_clk -> clk1x
            keymap_we_o     <= 1'b0;
            keymap_reset_o  <= 1'b0;
            km_pulse_1x_reg <= 1'b0;
            if ((rst1x_age == 2'd3) && (q2_1x_km_s2_reg ^ q2_1x_km_s3_reg)) begin
                km_pay_1x_reg   <= km_pay_q;
                km_pulse_1x_reg <= 1'b1;
            end
            if (km_pulse_1x_reg) begin
                keymap_reset_o <= km_pay_1x_reg[18];
                keymap_we_o    <= !km_pay_1x_reg[18];
                keymap_idx_o   <= km_pay_1x_reg[17:14];
                keymap_sec_o   <= km_pay_1x_reg[13:7];
                keymap_pri_o   <= km_pay_1x_reg[6:0];
            end

            if ((rst1x_age == 2'd3) && (q2_1x_rstp_s2_reg ^ q2_1x_rstp_s3_reg)) begin
                rst_pulse_cnt_1x <= 5'd31;
            end else if (rst_pulse_cnt_1x != 5'd0) begin
                rst_pulse_cnt_1x <= rst_pulse_cnt_1x - 5'd1;
            end

            has_cd_o         <= ctrl_pay_1x_reg[3];
            lid_open_o       <= ctrl_pay_1x_reg[4];
            is_pal_o         <= ctrl_pay_1x_reg[5];
            biosregion_o     <= ctrl_pay_1x_reg[7:6];
            // .p65 header encodes 0=auto, 1=jp, 2=us, 3=eu; cd_top expects 00=US, 01=JP, 10=EU.
            case (ctrl_pay_1x_reg[9:8])
                2'd1: cd_region_in_o <= 2'b01; // .p65 jp -> cd_top NTSC-J
                2'd2: cd_region_in_o <= 2'b00; // .p65 us -> cd_top NTSC-U
                2'd3: cd_region_in_o <= 2'b10; // .p65 eu -> cd_top PAL
                default: begin                 // .p65 auto -> follow active BIOS region
                    case (ctrl_pay_1x_reg[7:6])
                        2'b00:   cd_region_in_o <= 2'b01; // BIOS JP -> NTSC-J
                        2'b01:   cd_region_in_o <= 2'b00; // BIOS US -> NTSC-U
                        default: cd_region_in_o <= 2'b10; // BIOS EU -> PAL
                    endcase
                end
            endcase
            pad1_enable_o    <= ctrl_pay_1x_reg[10];
            core_reset_req_o <= (rst1x_age != 2'd3) ||
                                ctrl_pay_1x_reg[2] ||
                                (rst_pulse_cnt_1x != 5'd0) ||
                                (q2_1x_rstp_s2_reg ^ q2_1x_rstp_s3_reg);
            activity_led_o   <= q2_1x_mc_dirty_s2_reg;

            if (stat1x_pend_reg) begin
                if (q2_1x_stat_ack_s2_reg == stat1x_tog_reg) begin
                    stat1x_pend_reg <= 1'b0;
                    stat1x_hold_cnt <= 16'd0;
                end
            end else if (stat1x_hold_cnt < 16'd512) begin
                stat1x_hold_cnt <= stat1x_hold_cnt + 16'd1;
            end else begin
                stat1x_pay_reg  <= {dbg_pot_xy_i, dbg_mouse_stat_i, scan_any_pressed_i, scan_key_code_i, b1_locked_i, is_paused_i, reset_from_cd_i, cd_region_out_i};
                stat1x_tog_reg  <= ~stat1x_tog_reg;
                stat1x_pend_reg <= 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // clk_sdr Domain (BIOS/RAM Loader + SDRAM telemetry snapshot)
    // -------------------------------------------------------------------------
    reg [15:0] sdr_stat_hold_cnt;
    reg        sdr_stat_pend_reg;

    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            sdr_in_rst_q       <= 1'b1;
            rst_sdr_age        <= 2'd0;
            q2_sdr_act_s1_reg  <= 1'b0; q2_sdr_act_s2_reg <= 1'b0;
            q2_sdr_req_s1_reg  <= 1'b0; q2_sdr_req_s2_reg <= 1'b0; q2_sdr_req_s3_reg <= 1'b0;
            q2_sdr_stat_ack_s1_reg <= 1'b0; q2_sdr_stat_ack_s2_reg <= 1'b0;
            loader_active_o    <= 1'b0;
            loader_req_valid_o <= 1'b0;
            loader_req_write_o <= 1'b0;
            loader_req_addr_o  <= 21'd0;
            loader_req_wdata_o <= 64'd0;
            sdr_pay_err_reg    <= 1'b0;
            sdr_pay_rdata_reg  <= 64'd0;
            sdr_ldr_fsm        <= LDR_IDLE;
            sdr_stat_tog_reg   <= 1'b0;
            sdr_stat_pay_reg   <= 13'd0;
            sdr_stat_pend_reg  <= 1'b0;
            sdr_stat_hold_cnt  <= 16'd0;
        end else begin
            sdr_in_rst_q <= 1'b0;
            if (rst_sdr_age != 2'd3) begin
                rst_sdr_age <= rst_sdr_age + 2'd1;
            end
            q2_sdr_act_s1_reg <= reg_ctrl[1];
            q2_sdr_act_s2_reg <= q2_sdr_act_s1_reg;
            loader_active_o   <= q2_sdr_act_s2_reg;

            q2_sdr_req_s1_reg <= ldr_req_tog_q;
            q2_sdr_req_s2_reg <= q2_sdr_req_s1_reg;
            q2_sdr_req_s3_reg <= q2_sdr_req_s2_reg;

            q2_sdr_stat_ack_s1_reg <= q_sdr_stat_ack_reg;
            q2_sdr_stat_ack_s2_reg <= q2_sdr_stat_ack_s1_reg;

            case (sdr_ldr_fsm)
                LDR_IDLE: begin
                    loader_req_valid_o <= 1'b0;
                    if ((rst_sdr_age == 2'd3) && (q2_sdr_req_s2_reg ^ q2_sdr_req_s3_reg)) begin
                        sdr_pay_err_reg    <= 1'b0;
                        loader_req_valid_o <= 1'b1;
                        loader_req_write_o <= ldr_pending_write_q;
                        loader_req_addr_o  <= ldr_pay_addr_q;
                        loader_req_wdata_o <= ldr_pay_wdata_q;
                        sdr_ldr_fsm        <= LDR_WAIT_RDY;
                    end
                end
                LDR_WAIT_RDY: begin
                    if (loader_req_ready_i) begin
                        loader_req_valid_o <= 1'b0;
                        sdr_ldr_fsm        <= LDR_WAIT_RSP;
                    end else if (!loader_active_o) begin
                        loader_req_valid_o <= 1'b0;
                        sdr_pay_err_reg    <= 1'b1;
                        sdr_ack_tog_reg    <= ~sdr_ack_tog_reg;
                        sdr_ldr_fsm        <= LDR_IDLE;
                    end
                end
                LDR_WAIT_RSP: begin
                    if (loader_req_write_o && loader_wr_done_i) begin
                        sdr_ack_tog_reg <= ~sdr_ack_tog_reg;
                        sdr_ldr_fsm     <= LDR_IDLE;
                    end else if (!loader_req_write_o && loader_rsp_valid_i) begin
                        sdr_pay_rdata_reg <= loader_rsp_data_i;
                        sdr_ack_tog_reg   <= ~sdr_ack_tog_reg;
                        sdr_ldr_fsm       <= LDR_IDLE;
                    end
                end
                default: sdr_ldr_fsm <= LDR_IDLE;
            endcase

            if (sdr_stat_pend_reg) begin
                if (q2_sdr_stat_ack_s2_reg == sdr_stat_tog_reg) begin
                    sdr_stat_pend_reg <= 1'b0;
                    sdr_stat_hold_cnt <= 16'd0;
                end
            end else if (sdr_stat_hold_cnt < 16'd1024) begin
                sdr_stat_hold_cnt <= sdr_stat_hold_cnt + 16'd1;
            end else begin
                sdr_stat_pay_reg  <= {ctrl_initialized_i, refresh_late_i, max_refresh_gap_i};
                sdr_stat_tog_reg  <= ~sdr_stat_tog_reg;
                sdr_stat_pend_reg <= 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // clk2x Domain (MemCard 1 sector streamer + persistence/VRAM telemetry)
    // -------------------------------------------------------------------------
    /* verilator lint_off UNUSEDSIGNAL */
    (* EXTRACT_ENABLE = "yes" *) reg [15:0] ctrl_pay_2x_reg;
    reg [2:0]  mc_state;
    reg [8:0]  mc_idx_2x;
    reg [15:0] mc_rd_word_2x;
    reg [1:0]  mc_wait_2x;
    reg        mc_dir_wr_2x;
    /* verilator lint_on UNUSEDSIGNAL */
    reg        mc_drain_abort_2x;
    reg [3:0]  mc_save_settle_2x;   // a save request needs a few clk1x cycles to show up in mc1_saving_i
    reg        mc_host_xfer_active_2x;
    reg        mc_xfer_pend_2x;
    reg        mc_direct_pend_2x;
    reg [6:0]  mc_direct_lba_2x;
    reg [15:0] stat2x_hold_cnt;
    reg        stat2x_pend_reg;

    localparam [2:0]
        MC_ST_IDLE      = 3'd0,
        MC_ST_RD_FETCH  = 3'd1,
        MC_ST_RD_PUSH   = 3'd2,
        MC_ST_WR_WAIT   = 3'd3,
        MC_ST_WR_CAP    = 3'd4,
        MC_ST_DONE      = 3'd5,
        MC_ST_DIR_FETCH = 3'd6,
        MC_ST_DIR_PUSH  = 3'd7;

    always @(posedge clk2x) begin
        mc1_host_load_req_o     <= 1'b0;
        mc1_host_save_req_o     <= 1'b0;
        mc1_host_save_commit_o  <= 1'b0;
        mc1_host_save_abort_o   <= 1'b0;
        mc1_export_word_valid_o <= 1'b0;
        mc1_write_o             <= 1'b0;
        mc1_direct_we_o         <= 1'b0;
        mc1_direct_done_o       <= 1'b0;

        if (rst2x) begin
            c2x_in_rst_q      <= 1'b1;
            rst2x_age         <= 2'd0;
            q2_2x_ctrl_s1_reg <= 1'b0; q2_2x_ctrl_s2_reg <= 1'b0; q2_2x_ctrl_s3_reg <= 1'b0;
            q2_2x_load_s1_reg <= 1'b0; q2_2x_load_s2_reg <= 1'b0; q2_2x_load_s3_reg <= 1'b0;
            q2_2x_save_s1_reg <= 1'b0; q2_2x_save_s2_reg <= 1'b0; q2_2x_save_s3_reg <= 1'b0;
            q2_2x_comm_s1_reg <= 1'b0; q2_2x_comm_s2_reg <= 1'b0; q2_2x_comm_s3_reg <= 1'b0;
            q2_2x_abrt_s1_reg <= 1'b0; q2_2x_abrt_s2_reg <= 1'b0; q2_2x_abrt_s3_reg <= 1'b0;
            q2_2x_xfer_s1_reg <= 1'b0; q2_2x_xfer_s2_reg <= 1'b0; q2_2x_xfer_s3_reg <= 1'b0;
            q2_2x_dir_s1_reg  <= 1'b0; q2_2x_dir_s2_reg  <= 1'b0; q2_2x_dir_s3_reg  <= 1'b0;
            q2_2x_ddone_s1_reg<= 1'b0; q2_2x_ddone_s2_reg<= 1'b0; q2_2x_ddone_s3_reg<= 1'b0;
            q2_2x_stat_ack_s1_reg <= 1'b0; q2_2x_stat_ack_s2_reg <= 1'b0;
            ctrl_pay_2x_reg   <= 16'h0784;
            mc1_mounted_o     <= 1'b0;
            mc1_available_o   <= 1'b0;
            mc1_ack_o         <= 1'b0;
            mc1_addr_o        <= 9'd0;
            mc1_data_in_o     <= 16'd0;
            mc1_export_word_data_o <= 16'd0;
            mc1_direct_addr_o <= 14'd0;
            mc1_direct_din_o  <= 64'd0;
            mc1_direct_copy_o <= 1'b0;
            mc_xfer_err_reg   <= 1'b0;
            mc_save_settle_2x <= 4'd0;
            mc_state          <= MC_ST_IDLE;
            mc_idx_2x         <= 9'd0;
            mc_rd_word_2x     <= 16'd0;
            mc_wait_2x        <= 2'd0;
            mc_dir_wr_2x      <= 1'b0;
            mc_drain_abort_2x <= 1'b0;
            mc_host_xfer_active_2x <= 1'b0;
            mc_xfer_pend_2x   <= 1'b0;
            mc_direct_pend_2x <= 1'b0;
            mc_direct_lba_2x  <= 7'd0;
            stat2x_tog_reg    <= 1'b0;
            stat2x_pay_reg    <= 126'd0;
            stat2x_pend_reg   <= 1'b0;
            stat2x_hold_cnt   <= 16'd0;
        end else begin
            c2x_in_rst_q <= 1'b0;
            if (rst2x_age != 2'd3) begin
                rst2x_age <= rst2x_age + 2'd1;
            end
            q2_2x_ctrl_s1_reg <= q2_ctrl_tog_q;
            q2_2x_ctrl_s2_reg <= q2_2x_ctrl_s1_reg;
            q2_2x_ctrl_s3_reg <= q2_2x_ctrl_s2_reg;
            if ((rst2x_age == 2'd2) || ((rst2x_age == 2'd3) && (q2_2x_ctrl_s2_reg ^ q2_2x_ctrl_s3_reg))) begin
                ctrl_pay_2x_reg <= reg_ctrl;
            end
            mc1_mounted_o   <= ctrl_pay_2x_reg[11];
            mc1_available_o <= ctrl_pay_2x_reg[12];

            q2_2x_load_s1_reg <= mc_load_tog_q;   q2_2x_load_s2_reg <= q2_2x_load_s1_reg;   q2_2x_load_s3_reg <= q2_2x_load_s2_reg;
            q2_2x_save_s1_reg <= mc_save_tog_q;   q2_2x_save_s2_reg <= q2_2x_save_s1_reg;   q2_2x_save_s3_reg <= q2_2x_save_s2_reg;
            q2_2x_comm_s1_reg <= mc_commit_tog_q; q2_2x_comm_s2_reg <= q2_2x_comm_s1_reg;   q2_2x_comm_s3_reg <= q2_2x_comm_s2_reg;
            q2_2x_abrt_s1_reg <= mc_abort_tog_q;  q2_2x_abrt_s2_reg <= q2_2x_abrt_s1_reg;   q2_2x_abrt_s3_reg <= q2_2x_abrt_s2_reg;
            q2_2x_xfer_s1_reg <= mc_xfer_tog_q;   q2_2x_xfer_s2_reg <= q2_2x_xfer_s1_reg;   q2_2x_xfer_s3_reg <= q2_2x_xfer_s2_reg;
            q2_2x_dir_s1_reg  <= mc_direct_tog_q; q2_2x_dir_s2_reg  <= q2_2x_dir_s1_reg;    q2_2x_dir_s3_reg  <= q2_2x_dir_s2_reg;
            q2_2x_ddone_s1_reg<= mc_direct_done_tog_q; q2_2x_ddone_s2_reg <= q2_2x_ddone_s1_reg; q2_2x_ddone_s3_reg <= q2_2x_ddone_s2_reg;
            q2_2x_stat_ack_s1_reg <= q_2x_stat_ack_reg; q2_2x_stat_ack_s2_reg <= q2_2x_stat_ack_s1_reg;

            if (rst2x_age == 2'd3) begin
                if (q2_2x_load_s2_reg ^ q2_2x_load_s3_reg) mc1_host_load_req_o    <= 1'b1;
                if (q2_2x_save_s2_reg ^ q2_2x_save_s3_reg) mc1_host_save_req_o    <= 1'b1;
                if (q2_2x_comm_s2_reg ^ q2_2x_comm_s3_reg) mc1_host_save_commit_o <= 1'b1;
                if (q2_2x_ddone_s2_reg ^ q2_2x_ddone_s3_reg) begin
                    mc1_direct_copy_o <= mc_direct_copy_q;
                    mc1_direct_done_o <= 1'b1;
                end
                if (q2_2x_xfer_s2_reg ^ q2_2x_xfer_s3_reg) mc_xfer_pend_2x   <= 1'b1;
                if (q2_2x_dir_s2_reg  ^ q2_2x_dir_s3_reg)  mc_direct_pend_2x <= 1'b1;
            end

            if (mc1_host_save_req_o)               mc_save_settle_2x <= 4'd15;
            else if (mc_save_settle_2x != 4'd0)    mc_save_settle_2x <= mc_save_settle_2x - 4'd1;

            if ((rst2x_age == 2'd3) && (q2_2x_abrt_s2_reg ^ q2_2x_abrt_s3_reg)) begin
                mc1_host_save_abort_o <= 1'b1;
                if (mc1_saving_i || mc1_host_save_req_o || (mc_save_settle_2x != 4'd0) || mc1_wr_i || (mc_state == MC_ST_WR_WAIT) || (mc_state == MC_ST_WR_CAP)) begin
                    mc_drain_abort_2x <= 1'b1;
                end
            end else if (!mc1_saving_i && (mc_state == MC_ST_IDLE) && (mc_save_settle_2x == 4'd0)) begin
                mc_drain_abort_2x <= 1'b0;
            end

            case (mc_state)
                MC_ST_IDLE: begin
                    mc1_ack_o <= 1'b0;
                    if (mc_drain_abort_2x) begin
                        if (mc_xfer_pend_2x) begin
                            mc_xfer_err_reg     <= 1'b1;
                            mc_xfer_ack_tog_reg <= ~mc_xfer_ack_tog_reg;
                            mc_xfer_pend_2x     <= 1'b0;
                        end
                        if (mc1_wr_i) begin
                            mc1_ack_o    <= 1'b1;
                            mc_dir_wr_2x <= 1'b1;
                            mc_wait_2x   <= 2'd2;
                            mc_host_xfer_active_2x <= 1'b0;
                            mc_state     <= MC_ST_DONE;
                        end
                    end else if (mc_direct_pend_2x) begin
                        mc_direct_pend_2x      <= 1'b0;
                        mc_direct_lba_2x       <= mc_direct_lba_q;
                        mc_idx_2x              <= 9'd0;
                        mc_host_xfer_active_2x <= 1'b1;
                        mc_state               <= MC_ST_DIR_FETCH;
                    end else if (mc_xfer_pend_2x) begin
                        mc_xfer_pend_2x <= 1'b0;
                        mc_idx_2x       <= 9'd0;
                        if (mc1_rd_i) begin
                            mc1_ack_o    <= 1'b1;
                            mc_dir_wr_2x <= 1'b0;
                            mc_host_xfer_active_2x <= 1'b1;
                            mc_state     <= MC_ST_RD_FETCH;
                        end else if (mc1_wr_i) begin
                            mc1_ack_o    <= 1'b1;
                            mc_dir_wr_2x <= 1'b1;
                            mc1_addr_o   <= 9'd0;
                            mc_wait_2x   <= 2'd2;
                            mc_host_xfer_active_2x <= 1'b1;
                            mc_state     <= MC_ST_WR_WAIT;
                        end else begin
                            mc_xfer_err_reg        <= 1'b1;
                            mc_xfer_ack_tog_reg    <= ~mc_xfer_ack_tog_reg;
                            mc_host_xfer_active_2x <= 1'b0;
                        end
                    end
                end
                MC_ST_DIR_FETCH: begin
                    mc_rd_word_2x <= mc_to_core[mc_idx_2x];
                    mc_state      <= MC_ST_DIR_PUSH;
                end
                MC_ST_DIR_PUSH: begin
                    case (mc_idx_2x[1:0])
                        2'd0: mc1_direct_din_o[15: 0] <= mc_rd_word_2x;
                        2'd1: mc1_direct_din_o[31:16] <= mc_rd_word_2x;
                        2'd2: mc1_direct_din_o[47:32] <= mc_rd_word_2x;
                        2'd3: begin
                            mc1_direct_din_o[63:48] <= mc_rd_word_2x;
                            mc1_direct_addr_o       <= {mc_direct_lba_2x, mc_idx_2x[8:2]};
                            mc1_direct_we_o         <= 1'b1;
                        end
                    endcase
                    if (mc_idx_2x == 9'd511) begin
                        mc_wait_2x <= 2'd2;
                        mc_state   <= MC_ST_DONE;
                    end else begin
                        mc_idx_2x <= mc_idx_2x + 9'd1;
                        mc_state  <= MC_ST_DIR_FETCH;
                    end
                end
                MC_ST_RD_FETCH: begin
                    mc_rd_word_2x <= mc_to_core[mc_idx_2x];
                    mc_state      <= MC_ST_RD_PUSH;
                end
                MC_ST_RD_PUSH: begin
                    mc1_addr_o    <= mc_idx_2x;
                    mc1_data_in_o <= mc_rd_word_2x;
                    mc1_write_o   <= 1'b1;
                    if (mc_idx_2x == 9'd511) begin
                        mc_wait_2x <= 2'd2;
                        mc_state   <= MC_ST_DONE;
                    end else begin
                        mc_idx_2x <= mc_idx_2x + 9'd1;
                        mc_state  <= MC_ST_RD_FETCH;
                    end
                end
                MC_ST_WR_WAIT: begin
                    mc1_addr_o <= mc_idx_2x;
                    if (mc_wait_2x != 2'd0) begin
                        mc_wait_2x <= mc_wait_2x - 2'd1;
                    end else begin
                        mc_state <= MC_ST_WR_CAP;
                    end
                end
                MC_ST_WR_CAP: begin
                    mc_to_host[mc_idx_2x]   <= mc1_data_out_i;
                    if (!mc_drain_abort_2x) begin
                        mc1_export_word_valid_o <= 1'b1;
                        mc1_export_word_data_o  <= mc1_data_out_i;
                    end
                    if (mc_idx_2x == 9'd511) begin
                        mc_wait_2x <= 2'd2;
                        mc_state   <= MC_ST_DONE;
                    end else begin
                        mc_idx_2x  <= mc_idx_2x + 9'd1;
                        mc1_addr_o <= mc_idx_2x + 9'd1;
                        mc_wait_2x <= 2'd2;
                        mc_state   <= MC_ST_WR_WAIT;
                    end
                end
                MC_ST_DONE: begin
                    mc1_ack_o <= 1'b0;
                    if (mc_wait_2x != 2'd0) begin
                        mc_wait_2x <= mc_wait_2x - 2'd1;
                    end else begin
                        if (mc_host_xfer_active_2x) begin
                            mc_xfer_err_reg     <= 1'b0;
                            mc_xfer_ack_tog_reg <= ~mc_xfer_ack_tog_reg;
                        end
                        mc_host_xfer_active_2x <= 1'b0;
                        mc_state        <= MC_ST_IDLE;
                        stat2x_hold_cnt <= 16'd512;
                    end
                end
                default: mc_state <= MC_ST_IDLE;
            endcase

            if (stat2x_pend_reg) begin
                if (q2_2x_stat_ack_s2_reg == stat2x_tog_reg) begin
                    stat2x_pend_reg <= 1'b0;
                    stat2x_hold_cnt <= 16'd0;
                end
            end else if ((stat2x_hold_cnt < 16'd64) && !(mc1_rd_i || mc1_wr_i)) begin
                stat2x_hold_cnt <= stat2x_hold_cnt + 16'd1;
            end else begin
                stat2x_pay_reg <= {vram_drained_i, mc1_rd_i, mc1_wr_i, mc1_dirty_i, (mc1_saving_i || mc_drain_abort_2x), mc1_active_copy_i,
                                   mc1_lba_i, mc1_generation_i, mc1_committed_crc_i, mc1_export_crc_i, mc1_export_word_cnt_i};
                stat2x_tog_reg  <= ~stat2x_tog_reg;
                stat2x_pend_reg <= 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // clk_aud Domain -> qnice_clk Audio Telemetry Snapshot
    // -------------------------------------------------------------------------
    reg [15:0] aud_stat_hold_cnt;
    reg        aud_stat_pend_reg;

    always @(posedge clk_aud) begin
        if (rst_aud) begin
            q2_aud_stat_ack_s1_reg <= 1'b0; q2_aud_stat_ack_s2_reg <= 1'b0;
            aud_stat_tog_reg  <= 1'b0;
            aud_stat_pay_reg  <= 72'd0;
            aud_stat_pend_reg <= 1'b0;
            aud_stat_hold_cnt <= 16'd0;
        end else begin
            q2_aud_stat_ack_s1_reg <= q_aud_stat_ack_reg;
            q2_aud_stat_ack_s2_reg <= q2_aud_stat_ack_s1_reg;

            if (aud_stat_pend_reg) begin
                if (q2_aud_stat_ack_s2_reg == aud_stat_tog_reg) begin
                    aud_stat_pend_reg <= 1'b0;
                    aud_stat_hold_cnt <= 16'd0;
                end
            end else if (aud_stat_hold_cnt < 16'd256) begin
                aud_stat_hold_cnt <= aud_stat_hold_cnt + 16'd1;
            end else begin
                aud_stat_pay_reg  <= {aud_active_i, aud_fifo_level_i, aud_underrun_cnt_i, aud_overrun_cnt_i};
                aud_stat_tog_reg  <= ~aud_stat_tog_reg;
                aud_stat_pend_reg <= 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // clkvid Domain -> qnice_clk Video Tap Telemetry Snapshot
    // -------------------------------------------------------------------------
    reg [15:0] vid_stat_hold_cnt;
    reg        vid_stat_pend_reg;
    reg        tap_frame_seen_vid;

    always @(posedge clkvid) begin
        if (rst_vid) begin
            q2_vid_stat_ack_s1_reg <= 1'b0; q2_vid_stat_ack_s2_reg <= 1'b0;
            vid_stat_tog_reg   <= 1'b0;
            vid_stat_pay_reg   <= 95'd0;
            vid_stat_pend_reg  <= 1'b0;
            vid_stat_hold_cnt  <= 16'd0;
            tap_frame_seen_vid <= 1'b0;
        end else begin
            q2_vid_stat_ack_s1_reg <= q_vid_stat_ack_reg;
            q2_vid_stat_ack_s2_reg <= q2_vid_stat_ack_s1_reg;

            if (tap_frame_valid_i) begin
                tap_frame_seen_vid <= 1'b1;
            end

            if (vid_stat_pend_reg) begin
                if (q2_vid_stat_ack_s2_reg == vid_stat_tog_reg) begin
                    vid_stat_pend_reg <= 1'b0;
                    vid_stat_hold_cnt <= 16'd0;
                end
            end else if (vid_stat_hold_cnt < 16'd512) begin
                vid_stat_hold_cnt <= vid_stat_hold_cnt + 16'd1;
            end else begin
                vid_stat_pay_reg <= {(tap_frame_valid_i || tap_frame_seen_vid), tap_frame_field_i, tap_frame_pal_i,
                                     tap_frame_count_i, tap_frame_crc32_i, tap_frame_pixels_i, tap_frame_lines_i};
                tap_frame_seen_vid <= 1'b0;
                vid_stat_tog_reg   <= ~vid_stat_tog_reg;
                vid_stat_pend_reg  <= 1'b1;
            end
        end
    end
endmodule
