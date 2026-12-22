// Decodes Commodore 1351 proportional (POTX/POTY) or Amiga quadrature mice on
// MEGA65 DB9 port 1 or 2 into PSX Mouse (SCPH-1030) deltas/buttons in clk1x.
// Expects inverted M2M POT inputs (main_pot_i = 0xFF - raw_pot) and debounced
// active-low joystick lines (fast-debounced when Amiga quadrature mode is active).
module e1_mouse_decoder #(
    parameter integer AMIGA_FLUSH_BITS   = 14,
    parameter [7:0]   POT_STUCK_MAX      = 8'h18,
    parameter [7:0]   POT_VALID_MIN      = 8'h20,
    parameter [7:0]   POT_VALID_MAX      = 8'hE0,
    parameter [26:0]  WDT_ARM_CYCLES     = 27'd8467200,   // 0.25 s @ 33.8688 MHz
    parameter [26:0]  WDT_DETECT_CYCLES  = 27'd16934400,  // 0.50 s @ 33.8688 MHz
    parameter [26:0]  WDT_REL_CYCLES     = 27'd3386880,   // 0.10 s @ 33.8688 MHz
    parameter [26:0]  WDT_OFF_CYCLES     = 27'd13547520,  // 0.40 s @ 33.8688 MHz
    parameter [26:0]  WDT_RECOVER_MIN    = 27'd16934400,  // 0.50 s @ 33.8688 MHz
    parameter [26:0]  WDT_RECOVER_MAX    = 27'd101606400, // 3.00 s @ 33.8688 MHz
    parameter [28:0]  WDT_HEALTHY_CYCLES = 29'd338688000  // 10.0 s @ 33.8688 MHz
) (
    input  wire       clk1x,
    input  wire       rst1x,
    input  wire       pad_menu_lock_i,

    // Runtime configuration in clk1x
    // mouse_hw_mode_i: 0=Off, 1=1351 (POT), 2=Amiga (Quadrature)
    // mouse_psx_port_i: 0=Off, 1=PSX Port 1, 2=PSX Port 2
    // mouse_db9_port_i: 0=DB9 Port 1, 1=DB9 Port 2 (already flipped by M2M if enabled)
    // mouse_speed_i:    0=1.0x, 1=1.5x, 2=2.0x
    input  wire [1:0] mouse_hw_mode_i,
    input  wire [1:0] mouse_psx_port_i,
    input  wire       mouse_db9_port_i,
    input  wire [1:0] mouse_speed_i,

    // M2M debounced active-low joystick inputs & synchronized POT inputs
    input  wire       joy1_up_n_i,
    input  wire       joy1_down_n_i,
    input  wire       joy1_left_n_i,
    input  wire       joy1_right_n_i,
    input  wire       joy1_fire_n_i,
    input  wire       joy2_up_n_i,
    input  wire       joy2_down_n_i,
    input  wire       joy2_left_n_i,
    input  wire       joy2_right_n_i,
    input  wire       joy2_fire_n_i,
    input  wire [7:0] pot1_x_i,
    input  wire [7:0] pot1_y_i,
    input  wire [7:0] pot2_x_i,
    input  wire [7:0] pot2_y_i,

    // PSX core mouse interface + Joy1 pad masking + debug telemetry
    output wire       mouse_port1_en_o,
    output wire       mouse_port2_en_o,
    output reg        mouse_event_o,
    output reg        mouse_left_o,
    output reg        mouse_right_o,
    output reg  [8:0] mouse_x_o,
    output reg  [8:0] mouse_y_o,
    output wire       mask_joy1_o,
    /* verilator lint_off PROCASSINIT */
    output reg        db9_5v_disable_o = 1'b0,
    /* verilator lint_on PROCASSINIT */
    output wire [15:0] dbg_pot_xy_o,
    output wire [15:0] dbg_mouse_stat_o
);
    localparam [1:0]
        HW_OFF   = 2'd0,
        HW_1351  = 2'd1,
        HW_AMIGA = 2'd2;

    localparam [1:0]
        WDT_IDLE    = 2'd0,
        WDT_OFF     = 2'd1,
        WDT_RECOVER = 2'd2;

    reg  [1:0]  wdt_state;
    wire        wdt_busy = (wdt_state != WDT_IDLE);

    wire mouse_active = ((mouse_psx_port_i == 2'd1) || (mouse_psx_port_i == 2'd2)) &&
                        ((mouse_hw_mode_i == HW_1351) || (mouse_hw_mode_i == HW_AMIGA));

    assign mouse_port1_en_o = mouse_active && (mouse_psx_port_i == 2'd1);
    assign mouse_port2_en_o = mouse_active && (mouse_psx_port_i == 2'd2);
    assign mask_joy1_o      = (mouse_active && (mouse_db9_port_i == 1'b0)) || wdt_busy;

    // Select active DB9 port signals
    wire       sel_up_n    = mouse_db9_port_i ? joy2_up_n_i    : joy1_up_n_i;
    wire       sel_down_n  = mouse_db9_port_i ? joy2_down_n_i  : joy1_down_n_i;
    wire       sel_left_n  = mouse_db9_port_i ? joy2_left_n_i  : joy1_left_n_i;
    wire       sel_right_n = mouse_db9_port_i ? joy2_right_n_i : joy1_right_n_i;
    wire       sel_fire_n  = mouse_db9_port_i ? joy2_fire_n_i  : joy1_fire_n_i;
    wire [7:0] sel_pot_x   = mouse_db9_port_i ? pot2_x_i       : pot1_x_i;
    wire [7:0] sel_pot_y   = mouse_db9_port_i ? pot2_y_i       : pot1_y_i;

    // Undo M2M qnice_wrapper inversion (qnice_pot_n = 0xFF - raw_pot)
    wire [7:0] raw_px = 8'hFF - sel_pot_x;
    wire [7:0] raw_py = 8'hFF - sel_pot_y;

    // Independent 16-cycle clk1x stability filter to reject multi-bit CDC skew across xpm_cdc_array_single
    reg  [7:0] filt_px_cand, filt_py_cand;
    reg  [7:0] stable_px, stable_py;
    reg  [3:0] filt_px_cnt, filt_py_cnt;
    reg        stable_px_vld, stable_py_vld;

    // Button decode per hardware mode:
    //   1351 : Left = !fire_n (Pin 6), Right = !up_n (Pin 1)
    //   Amiga: Left = !fire_n (Pin 6), Right = !stable_px[7] (Pin 9 POTX active-low)
    wire eff_px7   = stable_px_vld ? stable_px[7] : raw_px[7];
    wire btn_left  = !sel_fire_n;
    wire btn_right = (mouse_hw_mode_i == HW_1351) ? !sel_up_n : !eff_px7;

    // 1351 signed 7-bit wraparound delta & deadband/spike filter (per-axis seeding)
    reg        pot_seeded_x, pot_seeded_y;
    reg  [7:0] prev_stable_px, prev_stable_py;
    reg  [6:0] base_px7, base_py7;

    wire [6:0] dx7_u   = stable_px[6:0] - base_px7;
    wire [6:0] dy7_u   = stable_py[6:0] - base_py7;
    wire signed [7:0] dx7_s = {dx7_u[6], dx7_u};
    wire signed [7:0] dy7_s = {dy7_u[6], dy7_u};
    wire [7:0] abs_dx  = dx7_u[6] ? (~dx7_s + 8'd1) : dx7_s;
    wire [7:0] abs_dy  = dy7_u[6] ? (~dy7_s + 8'd1) : dy7_s;
    wire       dx_ok   = (abs_dx >= 8'd2) && (abs_dx <= 8'd48);
    wire       dx_big  = (abs_dx > 8'd48);
    wire       dy_ok   = (abs_dy >= 8'd2) && (abs_dy <= 8'd48);
    wire       dy_big  = (abs_dy > 8'd48);

    wire x_moved = pot_seeded_x && (stable_px != prev_stable_px) && dx_ok;
    wire y_moved = pot_seeded_y && (stable_py != prev_stable_py) && dy_ok;
    reg  prev_left, prev_right;
    wire btn_chg = (btn_left != prev_left) || (btn_right != prev_right);

    // Amiga quadrature decoder (matches M2M mouse_input.vhdl:241-262 polarity)
    reg        quad_seeded;
    reg        prev_qu_n, prev_qd_n, prev_ql_n, prev_qr_n;
    reg signed [8:0] acc_x, acc_y;
    reg  [AMIGA_FLUSH_BITS-1:0] flush_cnt;

    function automatic signed [8:0] quad_x_step(input [3:0] st);
        case (st)
            4'b0010, 4'b1011, 4'b1101, 4'b0100: quad_x_step = 9'sd1;
            4'b1110, 4'b0111, 4'b0001, 4'b1000: quad_x_step = -9'sd1;
            default:                            quad_x_step = 9'sd0;
        endcase
    endfunction

    function automatic signed [8:0] quad_y_step(input [3:0] st);
        case (st)
            4'b1110, 4'b0111, 4'b0001, 4'b1000: quad_y_step = 9'sd1;  // UP (+Y)
            4'b0010, 4'b1011, 4'b1101, 4'b0100: quad_y_step = -9'sd1; // DOWN (-Y)
            default:                            quad_y_step = 9'sd0;
        endcase
    endfunction

    function automatic signed [8:0] clamp_acc(input signed [8:0] v);
        if (v > 9'sd127)      clamp_acc = 9'sd127;
        else if (v < -9'sd127) clamp_acc = -9'sd127;
        else                  clamp_acc = v;
    endfunction

    wire signed [8:0] qstep_x    = quad_x_step({sel_right_n, sel_down_n, prev_qr_n, prev_qd_n});
    wire signed [8:0] qstep_y    = quad_y_step({sel_left_n, sel_up_n, prev_ql_n, prev_qu_n});
    wire signed [8:0] next_acc_x = clamp_acc(acc_x + qstep_x);
    wire signed [8:0] next_acc_y = clamp_acc(acc_y + qstep_y);

    reg [1:0]        prev_hw_mode;
    reg              prev_db9_port;
    reg [1:0]        prev_mouse_speed;
    reg [8:0]        motion_cnt;
    reg signed [1:0] rem_x, rem_y;

    wire cfg_changed   = (mouse_hw_mode_i != prev_hw_mode) ||
                         (mouse_db9_port_i != prev_db9_port);
    wire speed_changed = (mouse_speed_i != prev_mouse_speed);

    // Symmetric signed fixed-point cursor scaling (1.0x / 1.5x / 2.0x) using zero-truncation
    // half-unit remainder tracking so small positive/negative motions do not drift.
    function automatic signed [8:0] clamp_mouse9(input signed [10:0] v);
        if (v > 11'sd255)       clamp_mouse9 = 9'sd255;
        else if (v < -11'sd255) clamp_mouse9 = -9'sd255;
        else                    clamp_mouse9 = v[8:0];
    endfunction

    // Packs {scaled_delta[8:0], rem_next[1:0]} into 11 bits.
    function automatic [10:0] scale_axis(
        input signed [8:0] d,
        input signed [1:0] rem,
        input        [1:0] spd
    );
        reg signed [10:0] d11;
        reg signed [10:0] rem11;
        reg signed [10:0] num;
        reg        [10:0] abs_num;
        reg signed [10:0] quot;
        reg signed [8:0]  out_d;
        reg signed [1:0]  out_r;
        begin
            d11 = { {2{d[8]}}, d };
            case (spd)
                2'd1: begin
                    if (d == 9'sd0) begin
                        out_d = 9'sd0;
                        out_r = rem;
                    end else begin
                        rem11 = { {9{rem[1]}}, rem };
                        num   = (d11 <<< 1) + d11 + rem11;
                        if (num >= 11'sd0) begin
                            quot  = $signed({1'b0, num[10:1]});
                            out_r = num[0] ? 2'sd1 : 2'sd0;
                        end else begin
                            abs_num = $unsigned(-num);
                            quot    = -$signed({1'b0, abs_num[10:1]});
                            out_r   = abs_num[0] ? -2'sd1 : 2'sd0;
                        end
                        out_d = clamp_mouse9(quot);
                    end
                end
                2'd2: begin
                    out_d = clamp_mouse9(d11 <<< 1);
                    out_r = 2'sd0;
                end
                default: begin
                    out_d = d;
                    out_r = 2'sd0;
                end
            endcase
            scale_axis = {out_d, out_r};
        end
    endfunction

    wire signed [1:0] eff_rem_x = speed_changed ? 2'sd0 : rem_x;
    wire signed [1:0] eff_rem_y = speed_changed ? 2'sd0 : rem_y;

    wire [10:0] sc_1351_x  = scale_axis($signed({dx7_s[7], dx7_s}), eff_rem_x, mouse_speed_i);
    wire [10:0] sc_1351_y  = scale_axis($signed({dy7_s[7], dy7_s}), eff_rem_y, mouse_speed_i);
    wire [10:0] sc_amiga_x = scale_axis(next_acc_x, eff_rem_x, mouse_speed_i);
    wire [10:0] sc_amiga_y = scale_axis(next_acc_y, eff_rem_y, mouse_speed_i);

    // Watchdog for 1351 USB-to-DB9 adapters (e.g. mouSTer) whose POT timer can lock low
    // (< POT_STUCK_MAX): once armed by sustained valid 1351 POT readings, briefly power-cycles
    // shared DB9 +5V after 0.5 s stuck-low (when OSD closed and buttons continuously released).
    reg         wdt_armed;
    reg         wdt_abort_pending;
    reg  [1:0]  wdt_trip_cnt;
    reg  [26:0] wdt_cnt;
    reg  [26:0] wdt_arm_cnt;
    reg  [26:0] wdt_rel_cnt;
    reg  [28:0] wdt_healthy_cnt;

    wire pot_1351_valid = stable_px_vld && stable_py_vld &&
                          (stable_px >= POT_VALID_MIN) && (stable_px <= POT_VALID_MAX) &&
                          (stable_py >= POT_VALID_MIN) && (stable_py <= POT_VALID_MAX);
    wire pot_1351_stuck = stable_px_vld && stable_py_vld &&
                          (stable_px < POT_STUCK_MAX) && (stable_py < POT_STUCK_MAX);
    wire wdt_1351_en    = mouse_active && (mouse_hw_mode_i == HW_1351) && !cfg_changed;

    assign dbg_pot_xy_o     = {stable_px_vld ? stable_px : raw_px, stable_py_vld ? stable_py : raw_py};
    assign dbg_mouse_stat_o = {mouse_hw_mode_i, mouse_psx_port_i, mouse_db9_port_i, btn_left, btn_right, motion_cnt};

    always @(posedge clk1x) begin
        if (rst1x) begin
            mouse_event_o     <= 1'b0;
            mouse_left_o      <= 1'b0;
            mouse_right_o     <= 1'b0;
            mouse_x_o         <= 9'd0;
            mouse_y_o         <= 9'd0;
            filt_px_cand      <= 8'd0;
            filt_py_cand      <= 8'd0;
            stable_px         <= 8'd0;
            stable_py         <= 8'd0;
            filt_px_cnt       <= 4'd0;
            filt_py_cnt       <= 4'd0;
            stable_px_vld     <= 1'b0;
            stable_py_vld     <= 1'b0;
            pot_seeded_x      <= 1'b0;
            pot_seeded_y      <= 1'b0;
            prev_stable_px    <= 8'd0;
            prev_stable_py    <= 8'd0;
            base_px7          <= 7'd0;
            base_py7          <= 7'd0;
            quad_seeded       <= 1'b0;
            prev_qu_n         <= 1'b1;
            prev_qd_n         <= 1'b1;
            prev_ql_n         <= 1'b1;
            prev_qr_n         <= 1'b1;
            acc_x             <= 9'sd0;
            acc_y             <= 9'sd0;
            flush_cnt         <= {AMIGA_FLUSH_BITS{1'b0}};
            prev_hw_mode      <= HW_OFF;
            prev_db9_port     <= 1'b0;
            prev_mouse_speed  <= 2'd0;
            prev_left         <= 1'b0;
            prev_right        <= 1'b0;
            motion_cnt        <= 9'd0;
            rem_x             <= 2'sd0;
            rem_y             <= 2'sd0;
            wdt_state         <= WDT_IDLE;
            wdt_armed         <= 1'b0;
            wdt_abort_pending <= 1'b0;
            wdt_trip_cnt      <= 2'd0;
            wdt_cnt           <= 27'd0;
            wdt_arm_cnt       <= 27'd0;
            wdt_rel_cnt       <= 27'd0;
            wdt_healthy_cnt   <= 29'd0;
            db9_5v_disable_o  <= 1'b0;
        end else begin
            prev_hw_mode     <= mouse_hw_mode_i;
            prev_db9_port    <= mouse_db9_port_i;
            prev_mouse_speed <= mouse_speed_i;

            // 1351 DB9 +5V recovery watchdog FSM (WDT_OFF runs to completion unless rst1x)
            case (wdt_state)
                WDT_IDLE: begin
                    db9_5v_disable_o  <= 1'b0;
                    wdt_abort_pending <= 1'b0;
                    if (!wdt_1351_en) begin
                        wdt_armed       <= 1'b0;
                        wdt_cnt         <= 27'd0;
                        wdt_arm_cnt     <= 27'd0;
                        wdt_rel_cnt     <= 27'd0;
                        wdt_healthy_cnt <= 29'd0;
                        wdt_trip_cnt    <= 2'd0;
                    end else begin
                        if (!btn_left && !btn_right && !pad_menu_lock_i) begin
                            if (wdt_rel_cnt < WDT_REL_CYCLES)
                                wdt_rel_cnt <= wdt_rel_cnt + 27'd1;
                        end else begin
                            wdt_rel_cnt <= 27'd0;
                        end

                        if (pot_1351_valid) begin
                            wdt_cnt <= 27'd0;
                            if (wdt_arm_cnt >= WDT_ARM_CYCLES)
                                wdt_armed <= 1'b1;
                            else
                                wdt_arm_cnt <= wdt_arm_cnt + 27'd1;

                            if (wdt_healthy_cnt >= WDT_HEALTHY_CYCLES)
                                wdt_trip_cnt <= 2'd0;
                            else
                                wdt_healthy_cnt <= wdt_healthy_cnt + 29'd1;
                        end else begin
                            wdt_arm_cnt     <= 27'd0;
                            wdt_healthy_cnt <= 29'd0;
                            if (wdt_armed && pot_1351_stuck && (wdt_trip_cnt < 2'd3)) begin
                                if (wdt_cnt < WDT_DETECT_CYCLES) begin
                                    wdt_cnt <= wdt_cnt + 27'd1;
                                end else if (!pad_menu_lock_i && (wdt_rel_cnt >= WDT_REL_CYCLES)) begin
                                    wdt_state         <= WDT_OFF;
                                    wdt_cnt           <= 27'd0;
                                    wdt_armed         <= 1'b0;
                                    wdt_rel_cnt       <= 27'd0;
                                    wdt_abort_pending <= 1'b0;
                                    wdt_trip_cnt      <= wdt_trip_cnt + 2'd1;
                                    db9_5v_disable_o  <= 1'b1;
                                end
                            end else begin
                                wdt_cnt <= 27'd0;
                            end
                        end
                    end
                end

                WDT_OFF: begin
                    db9_5v_disable_o <= 1'b1;
                    if (!wdt_1351_en)
                        wdt_abort_pending <= 1'b1;
                    if (wdt_cnt >= WDT_OFF_CYCLES) begin
                        db9_5v_disable_o <= 1'b0;
                        wdt_cnt          <= 27'd0;
                        if (wdt_abort_pending || !wdt_1351_en) begin
                            wdt_state         <= WDT_IDLE;
                            wdt_abort_pending <= 1'b0;
                            wdt_trip_cnt      <= 2'd0;
                        end else begin
                            wdt_state <= WDT_RECOVER;
                        end
                    end else begin
                        wdt_cnt <= wdt_cnt + 27'd1;
                    end
                end

                WDT_RECOVER: begin
                    db9_5v_disable_o <= 1'b0;
                    if (!wdt_1351_en) begin
                        wdt_state    <= WDT_IDLE;
                        wdt_cnt      <= 27'd0;
                        wdt_trip_cnt <= 2'd0;
                    end else if (((wdt_cnt >= WDT_RECOVER_MIN) && pot_1351_valid && !btn_left && !btn_right && !pad_menu_lock_i) ||
                                 (wdt_cnt >= WDT_RECOVER_MAX)) begin
                        wdt_state   <= WDT_IDLE;
                        wdt_cnt     <= 27'd0;
                        wdt_arm_cnt <= 27'd0;
                        wdt_rel_cnt <= 27'd0;
                    end else begin
                        wdt_cnt <= wdt_cnt + 27'd1;
                    end
                end

                default: begin
                    wdt_state         <= WDT_IDLE;
                    wdt_armed         <= 1'b0;
                    wdt_abort_pending <= 1'b0;
                    wdt_trip_cnt      <= 2'd0;
                    wdt_cnt           <= 27'd0;
                    wdt_arm_cnt       <= 27'd0;
                    wdt_rel_cnt       <= 27'd0;
                    wdt_healthy_cnt   <= 29'd0;
                    db9_5v_disable_o  <= 1'b0;
                end
            endcase

            // Keep POT stability filter active even when OSD/menu lock is open for telemetry
            if (cfg_changed) begin
                filt_px_cand  <= raw_px;
                filt_py_cand  <= raw_py;
                filt_px_cnt   <= 4'd0;
                filt_py_cnt   <= 4'd0;
                stable_px_vld <= 1'b0;
                stable_py_vld <= 1'b0;
            end else begin
                if (raw_px == filt_px_cand) begin
                    if (filt_px_cnt == 4'd15) begin
                        stable_px     <= filt_px_cand;
                        stable_px_vld <= 1'b1;
                    end else begin
                        filt_px_cnt <= filt_px_cnt + 4'd1;
                    end
                end else begin
                    filt_px_cand <= raw_px;
                    filt_px_cnt  <= 4'd0;
                end

                if (raw_py == filt_py_cand) begin
                    if (filt_py_cnt == 4'd15) begin
                        stable_py     <= filt_py_cand;
                        stable_py_vld <= 1'b1;
                    end else begin
                        filt_py_cnt <= filt_py_cnt + 4'd1;
                    end
                end else begin
                    filt_py_cand <= raw_py;
                    filt_py_cnt  <= 4'd0;
                end
            end

            if (!mouse_active || pad_menu_lock_i || cfg_changed || wdt_busy) begin
                pot_seeded_x <= 1'b0;
                pot_seeded_y <= 1'b0;
                quad_seeded  <= 1'b0;
                acc_x        <= 9'sd0;
                acc_y        <= 9'sd0;
                rem_x        <= 2'sd0;
                rem_y        <= 2'sd0;
                flush_cnt    <= {AMIGA_FLUSH_BITS{1'b0}};
                prev_left    <= 1'b0;
                prev_right   <= 1'b0;
                if (mouse_left_o || mouse_right_o) begin
                    mouse_left_o  <= 1'b0;
                    mouse_right_o <= 1'b0;
                    mouse_x_o     <= 9'd0;
                    mouse_y_o     <= 9'd0;
                    mouse_event_o <= ~mouse_event_o;
                end
            end else if (mouse_hw_mode_i == HW_1351) begin
                quad_seeded <= 1'b0;
                acc_x       <= 9'sd0;
                acc_y       <= 9'sd0;

                if (!pot_seeded_x) begin
                    if (stable_px_vld) begin
                        pot_seeded_x   <= 1'b1;
                        prev_stable_px <= stable_px;
                        base_px7       <= stable_px[6:0];
                    end
                end else if (stable_px != prev_stable_px) begin
                    prev_stable_px <= stable_px;
                    if (dx_ok || dx_big) base_px7 <= stable_px[6:0];
                end

                if (!pot_seeded_y) begin
                    if (stable_py_vld) begin
                        pot_seeded_y   <= 1'b1;
                        prev_stable_py <= stable_py;
                        base_py7       <= stable_py[6:0];
                    end
                end else if (stable_py != prev_stable_py) begin
                    prev_stable_py <= stable_py;
                    if (dy_ok || dy_big) base_py7 <= stable_py[6:0];
                end

                if (speed_changed) begin
                    rem_x <= 2'sd0;
                    rem_y <= 2'sd0;
                end

                if (x_moved || y_moved || btn_chg) begin
                    mouse_x_o     <= x_moved ? sc_1351_x[10:2] : 9'sd0;
                    mouse_y_o     <= y_moved ? sc_1351_y[10:2] : 9'sd0;
                    rem_x         <= x_moved ? $signed(sc_1351_x[1:0]) :
                                               ((mouse_speed_i == 2'd1 && !speed_changed) ? rem_x : 2'sd0);
                    rem_y         <= y_moved ? $signed(sc_1351_y[1:0]) :
                                               ((mouse_speed_i == 2'd1 && !speed_changed) ? rem_y : 2'sd0);
                    mouse_left_o  <= btn_left;
                    mouse_right_o <= btn_right;
                    mouse_event_o <= ~mouse_event_o;
                    prev_left     <= btn_left;
                    prev_right    <= btn_right;
                    if (x_moved || y_moved) motion_cnt <= motion_cnt + 9'd1;
                end
            end else if (mouse_hw_mode_i == HW_AMIGA) begin
                pot_seeded_x <= 1'b0;
                pot_seeded_y <= 1'b0;
                prev_qu_n    <= sel_up_n;
                prev_qd_n    <= sel_down_n;
                prev_ql_n    <= sel_left_n;
                prev_qr_n    <= sel_right_n;
                if (!quad_seeded) begin
                    quad_seeded <= 1'b1;
                    acc_x       <= 9'sd0;
                    acc_y       <= 9'sd0;
                    if (speed_changed) begin
                        rem_x <= 2'sd0;
                        rem_y <= 2'sd0;
                    end
                    flush_cnt   <= {{(AMIGA_FLUSH_BITS-1){1'b0}}, 1'b1};
                    if (btn_chg) begin
                        mouse_left_o  <= btn_left;
                        mouse_right_o <= btn_right;
                        mouse_x_o     <= 9'd0;
                        mouse_y_o     <= 9'd0;
                        mouse_event_o <= ~mouse_event_o;
                        prev_left     <= btn_left;
                        prev_right    <= btn_right;
                    end
                end else begin
                    flush_cnt <= flush_cnt + {{(AMIGA_FLUSH_BITS-1){1'b0}}, 1'b1};
                    if (speed_changed) begin
                        rem_x <= 2'sd0;
                        rem_y <= 2'sd0;
                    end
                    if (flush_cnt == {AMIGA_FLUSH_BITS{1'b0}}) begin
                        if ((next_acc_x != 9'sd0) || (next_acc_y != 9'sd0) || btn_chg) begin
                            mouse_x_o     <= (next_acc_x != 9'sd0) ? sc_amiga_x[10:2] : 9'sd0;
                            mouse_y_o     <= (next_acc_y != 9'sd0) ? sc_amiga_y[10:2] : 9'sd0;
                            rem_x         <= (next_acc_x != 9'sd0) ? $signed(sc_amiga_x[1:0]) :
                                                                     ((mouse_speed_i == 2'd1 && !speed_changed) ? rem_x : 2'sd0);
                            rem_y         <= (next_acc_y != 9'sd0) ? $signed(sc_amiga_y[1:0]) :
                                                                     ((mouse_speed_i == 2'd1 && !speed_changed) ? rem_y : 2'sd0);
                            mouse_left_o  <= btn_left;
                            mouse_right_o <= btn_right;
                            mouse_event_o <= ~mouse_event_o;
                            acc_x         <= 9'sd0;
                            acc_y         <= 9'sd0;
                            prev_left     <= btn_left;
                            prev_right    <= btn_right;
                            if ((next_acc_x != 9'sd0) || (next_acc_y != 9'sd0))
                                motion_cnt <= motion_cnt + 9'd1;
                        end else begin
                            acc_x <= 9'sd0;
                            acc_y <= 9'sd0;
                        end
                    end else begin
                        acc_x <= next_acc_x;
                        acc_y <= next_acc_y;
                    end
                end
            end
        end
    end
endmodule
