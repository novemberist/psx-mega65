// Unit testbench for e1_mouse_decoder: verifies 1351 proportional POT decoding
// (including 7-bit wraparound, +/-1 dither rejection, 1-cycle CDC glitch immunity,
// full-range 0x00/0xFF wraparound, L/R buttons, debug telemetry), Amiga quadrature X/Y
// decoding and POTX right button, 1351 DB9 +5V recovery watchdog, DB9/PSX port selection,
// Joy1 masking, and pad_menu_lock.
module e1_mouse_tb;
    reg clk1x;
    initial clk1x = 1'b0;
    always #15 clk1x = ~clk1x;

    reg        rst1x = 1'b1;
    reg        pad_menu_lock = 1'b0;
    reg  [1:0] mouse_hw_mode = 2'd0;
    reg  [1:0] mouse_psx_port = 2'd0;
    reg        mouse_db9_port = 1'b0;
    reg  [1:0] mouse_speed = 2'd0;

    reg        joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1, joy1_right_n = 1'b1, joy1_fire_n = 1'b1;
    reg        joy2_up_n = 1'b1, joy2_down_n = 1'b1, joy2_left_n = 1'b1, joy2_right_n = 1'b1, joy2_fire_n = 1'b1;
    reg  [7:0] pot1_x = 8'hFF - 8'h80, pot1_y = 8'hFF - 8'h80;
    reg  [7:0] pot2_x = 8'hFF - 8'h80, pot2_y = 8'hFF - 8'h80;

    wire       mouse_port1_en, mouse_port2_en, mouse_event, mouse_left, mouse_right, mask_joy1;
    wire       db9_5v_disable;
    wire [8:0] mouse_x, mouse_y;
    wire [15:0] dbg_pot_xy, dbg_mouse_stat;

    e1_mouse_decoder #(
        .AMIGA_FLUSH_BITS  (6),
        .WDT_ARM_CYCLES    (27'd40),
        .WDT_DETECT_CYCLES (27'd80),
        .WDT_REL_CYCLES    (27'd16),
        .WDT_OFF_CYCLES    (27'd32),
        .WDT_RECOVER_MIN   (27'd24),
        .WDT_RECOVER_MAX   (27'd96),
        .WDT_HEALTHY_CYCLES(29'd120)
    ) dut (
        .clk1x            (clk1x),
        .rst1x            (rst1x),
        .pad_menu_lock_i  (pad_menu_lock),
        .mouse_hw_mode_i  (mouse_hw_mode),
        .mouse_psx_port_i (mouse_psx_port),
        .mouse_db9_port_i (mouse_db9_port),
        .mouse_speed_i    (mouse_speed),
        .joy1_up_n_i      (joy1_up_n),
        .joy1_down_n_i    (joy1_down_n),
        .joy1_left_n_i    (joy1_left_n),
        .joy1_right_n_i   (joy1_right_n),
        .joy1_fire_n_i    (joy1_fire_n),
        .joy2_up_n_i      (joy2_up_n),
        .joy2_down_n_i    (joy2_down_n),
        .joy2_left_n_i    (joy2_left_n),
        .joy2_right_n_i   (joy2_right_n),
        .joy2_fire_n_i    (joy2_fire_n),
        .pot1_x_i         (pot1_x),
        .pot1_y_i         (pot1_y),
        .pot2_x_i         (pot2_x),
        .pot2_y_i         (pot2_y),
        .mouse_port1_en_o (mouse_port1_en),
        .mouse_port2_en_o (mouse_port2_en),
        .mouse_event_o    (mouse_event),
        .mouse_left_o     (mouse_left),
        .mouse_right_o    (mouse_right),
        .mouse_x_o        (mouse_x),
        .mouse_y_o        (mouse_y),
        .mask_joy1_o      (mask_joy1),
        .db9_5v_disable_o (db9_5v_disable),
        .dbg_pot_xy_o     (dbg_pot_xy),
        .dbg_mouse_stat_o (dbg_mouse_stat)
    );

    integer evt_cnt;
    reg     prev_evt;
    always @(posedge clk1x) begin
        if (rst1x) begin
            prev_evt <= mouse_event;
            evt_cnt  <= 0;
        end else if (mouse_event !== prev_evt) begin
            prev_evt <= mouse_event;
            evt_cnt  <= evt_cnt + 1;
        end
    end

    task automatic set_raw_pot1(input [7:0] rx, input [7:0] ry);
        begin
            @(negedge clk1x);
            pot1_x <= 8'hFF - rx;
            pot1_y <= 8'hFF - ry;
            repeat (20) @(posedge clk1x);
        end
    endtask

    task automatic set_raw_pot2(input [7:0] rx, input [7:0] ry);
        begin
            @(negedge clk1x);
            pot2_x <= 8'hFF - rx;
            pot2_y <= 8'hFF - ry;
            repeat (20) @(posedge clk1x);
        end
    endtask

    reg         chk_no_wdt = 1'b1;
    always @(posedge clk1x) begin
        if (!rst1x && chk_no_wdt && db9_5v_disable)
            $fatal(1, "Unexpected db9_5v_disable pulse during non-WDT test phase");
    end

    integer base_evt;

    initial begin
        repeat (4) @(posedge clk1x);
        rst1x <= 1'b0;
        repeat (2) @(posedge clk1x);

        // 1. Mode Off: enables and Joy1 mask must be 0
        if (mouse_port1_en || mouse_port2_en || mask_joy1 || evt_cnt != 0)
            $fatal(1, "Idle state non-zero");

        // 2. 1351 mode on PSX Port 1 / DB9 Port 1
        @(negedge clk1x);
        mouse_hw_mode  <= 2'd1;
        mouse_psx_port <= 2'd1;
        mouse_db9_port <= 1'b0;
        set_raw_pot1(8'h80, 8'h80);
        if (!mouse_port1_en || mouse_port2_en || !mask_joy1)
            $fatal(1, "PSX P1/DB9 P1 enables wrong");

        // Jitter (+/-1) must be ignored
        base_evt = evt_cnt;
        set_raw_pot1(8'h81, 8'h7F);
        if (evt_cnt != base_evt) $fatal(1, "1351 +/-1 jitter was not filtered");

        // 1-cycle multi-bit CDC glitch immunity: drive 0x00 for 1 cycle before settling at 0x85 (+5)
        base_evt = evt_cnt;
        @(negedge clk1x);
        pot1_x <= 8'hFF - 8'h00;
        pot1_y <= 8'hFF - 8'h3F;
        @(posedge clk1x);
        set_raw_pot1(8'h85, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd5 || $signed(mouse_y) !== 9'sd0)
            $fatal(1, "1351 CDC glitch immunity failed evt=%0d x=%0d y=%0d",
                   evt_cnt - base_evt, $signed(mouse_x), $signed(mouse_y));

        // Move +10 X, -6 Y from 0x85, 0x80 -> 0x8F, 0x7A
        base_evt = evt_cnt;
        set_raw_pot1(8'h8F, 8'h7A);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd10 || $signed(mouse_y) !== -9'sd6)
            $fatal(1, "1351 move failed evt=%0d x=%0d y=%0d", evt_cnt, $signed(mouse_x), $signed(mouse_y));

        // 7-bit wraparound across 0xBE -> 0x42 (+4) and reverse 0x42 -> 0xBE (-4)
        set_raw_pot1(8'hBE, 8'h80);
        base_evt = evt_cnt;
        set_raw_pot1(8'h42, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd4)
            $fatal(1, "1351 wrap +4 failed x=%0d", $signed(mouse_x));
        base_evt = evt_cnt;
        set_raw_pot1(8'hBE, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== -9'sd4)
            $fatal(1, "1351 wrap -4 failed x=%0d", $signed(mouse_x));

        // Full-range 0x00/0xFF wraparound & independent X/Y axis seeding:
        // Hold Y at 0x00 while X moves across 0xFE -> 0xFF -> 0x01 -> 0x03
        set_raw_pot1(8'hFE, 8'h00);
        base_evt = evt_cnt;
        set_raw_pot1(8'h01, 8'h00); // 0xFE -> 0x01 (+3 in 7-bit wrap)
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd3 || $signed(mouse_y) !== 9'sd0)
            $fatal(1, "1351 0xFE->0x01 wrap failed evt=%0d x=%0d y=%0d",
                   evt_cnt - base_evt, $signed(mouse_x), $signed(mouse_y));
        base_evt = evt_cnt;
        set_raw_pot1(8'h03, 8'h00); // 0x01 -> 0x03 (+2)
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd2 || dbg_mouse_stat[8:0] == 9'd0)
            $fatal(1, "1351 0x01->0x03 delta failed x=%0d mcnt=%0d", $signed(mouse_x), dbg_mouse_stat[8:0]);

        // 1351 buttons: Left=fire_n, Right=up_n; then pad_menu_lock releases cleanly while dbg_pot_xy stays live
        @(negedge clk1x);
        joy1_fire_n <= 1'b0;
        joy1_up_n   <= 1'b0;
        repeat (3) @(posedge clk1x);
        if (!mouse_left || !mouse_right) $fatal(1, "1351 L/R buttons failed");
        if (dbg_mouse_stat[15:9] !== 7'b01_01_0_11)
            $fatal(1, "dbg_mouse_stat[15:9] mismatch: %b", dbg_mouse_stat[15:9]);
        @(negedge clk1x);
        pad_menu_lock <= 1'b1;
        set_raw_pot1(8'h2A, 8'h5C);
        if (mouse_left || mouse_right) $fatal(1, "pad_menu_lock failed to release buttons");
        if (dbg_pot_xy !== 16'h2A5C) $fatal(1, "dbg_pot_xy failed under lock: %04x", dbg_pot_xy);
        @(negedge clk1x);
        joy1_fire_n   <= 1'b1;
        joy1_up_n     <= 1'b1;
        pad_menu_lock <= 1'b0;
        repeat (3) @(posedge clk1x);

        // 3. Amiga quadrature mode on PSX Port 2 / DB9 Port 2 (mask_joy1 must be 0!)
        @(negedge clk1x);
        mouse_hw_mode  <= 2'd2;
        mouse_psx_port <= 2'd2;
        mouse_db9_port <= 1'b1;
        set_raw_pot2(8'h80, 8'h80); // raw_px[7]=1 -> right button released
        repeat (4) @(posedge clk1x);
        if (mouse_port1_en || !mouse_port2_en || mask_joy1)
            $fatal(1, "PSX P2/DB9 P2 enables wrong");

        // Quadrature X +4 steps: {r,d} = 11 -> 10 -> 00 -> 01 -> 11
        // Quadrature Y -2 steps (DOWN): {l,u} = 11 -> 10 -> 00
        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b0; joy2_left_n <= 1'b1; joy2_up_n <= 1'b0; // r,d=10 (+1x), l,u=10 (-1y)
        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b0; joy2_left_n <= 1'b0; joy2_up_n <= 1'b0; // r,d=00 (+1x), l,u=00 (-1y)
        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b1;                                          // r,d=01 (+1x)
        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b1;                                          // r,d=11 (+1x)
        // Amiga Right button = !stable_px[7] -> set raw_px=0x00 (pot2_x=0xFF)
        joy2_fire_n <= 1'b0;
        pot2_x      <= 8'hFF;
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt == base_evt || $signed(mouse_x) !== 9'sd4 || $signed(mouse_y) !== -9'sd2 || !mouse_left || !mouse_right) begin
            $fatal(1, "Amiga quad/btns failed evt=%0d x=%0d y=%0d l=%b r=%b",
                   evt_cnt - base_evt, $signed(mouse_x), $signed(mouse_y), mouse_left, mouse_right);
        end

        // Reverse Quadrature X -2 steps: {r,d} = 11 -> 01 -> 00; Y +2 steps (UP): {l,u} = 00 -> 10 -> 11
        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b1; joy2_left_n <= 1'b1; joy2_up_n <= 1'b0; // r,d=01 (-1x), l,u=10 (+1y)
        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b0; joy2_left_n <= 1'b1; joy2_up_n <= 1'b1; // r,d=00 (-1x), l,u=11 (+1y)
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt == base_evt || $signed(mouse_x) !== -9'sd2 || $signed(mouse_y) !== 9'sd2) begin
            $fatal(1, "Amiga quad reverse failed evt=%0d x=%0d y=%0d",
                   evt_cnt - base_evt, $signed(mouse_x), $signed(mouse_y));
        end

        // 4. 1351 DB9 +5V recovery watchdog tests
        chk_no_wdt <= 1'b0;
        @(negedge clk1x);
        mouse_hw_mode  <= 2'd1;
        mouse_psx_port <= 2'd1;
        mouse_db9_port <= 1'b0;
        joy1_fire_n    <= 1'b1;
        joy1_up_n      <= 1'b1;
        joy2_fire_n    <= 1'b1;
        joy2_up_n      <= 1'b1;

        // 4a. Unarmed 1351 mode stuck at 0x07/0x00 AND brief valid glitch (< WDT_ARM_CYCLES) must NOT arm/trip
        set_raw_pot1(8'h07, 8'h00);
        repeat (120) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Unarmed watchdog tripped on 0x07/0x00");
        end
        set_raw_pot1(8'h80, 8'h80); // 20 cycles total (< 16 + 40 = 56 cycles needed)
        set_raw_pot1(8'h07, 8'h00);
        repeat (120) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Brief POT glitch armed watchdog prematurely");
        end

        // 4b. Sustain valid 1351 (> WDT_ARM_CYCLES) -> open port 0xFF/0xFF must NOT trip
        set_raw_pot1(8'h80, 8'h80);
        repeat (60) @(posedge clk1x);
        set_raw_pot1(8'hFF, 8'hFF);
        repeat (120) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Watchdog tripped on open port 0xFF/0xFF");
        end

        // 4c. Stuck 0x07/0x00 while buttons held OR pad_menu_lock=1 must NOT trip; wait WDT_REL_CYCLES after release
        set_raw_pot1(8'h80, 8'h80);
        repeat (60) @(posedge clk1x);
        @(negedge clk1x);
        joy1_fire_n <= 1'b0;
        joy1_up_n   <= 1'b0;
        set_raw_pot1(8'h07, 8'h00);
        repeat (120) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Watchdog tripped while buttons held");
        end
        @(negedge clk1x);
        joy1_fire_n   <= 1'b1;
        joy1_up_n     <= 1'b1;
        pad_menu_lock <= 1'b1;
        repeat (60) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Watchdog tripped while pad_menu_lock=1");
        end
        @(negedge clk1x);
        pad_menu_lock <= 1'b0;
        // Must wait >= WDT_REL_CYCLES (16) before asserting db9_5v_disable
        repeat (10) begin
            @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Watchdog tripped before WDT_REL_CYCLES elapsed");
        end
        begin : wdt_p1_off_chk
            integer wait_cyc, off_cyc;
            wait_cyc = 0;
            while (!db9_5v_disable && wait_cyc < 30) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (!db9_5v_disable) $fatal(1, "Watchdog failed to trip after button+OSD release");
            off_cyc = 0;
            while (db9_5v_disable && off_cyc < 60) begin
                @(posedge clk1x);
                off_cyc = off_cyc + 1;
            end
            if (db9_5v_disable || off_cyc < 30 || off_cyc > 36)
                $fatal(1, "Watchdog off pulse width out of range: %0d", off_cyc);
        end
        // Finish recovery via valid POT return
        set_raw_pot1(8'h80, 8'h80);
        repeat (40) @(posedge clk1x);

        // 4d. DB9 Port 2 trip: verify mask_joy1=1 during WDT_OFF & WDT_RECOVER, recover hold until valid+released, no cursor jump
        @(negedge clk1x);
        mouse_db9_port <= 1'b1;
        set_raw_pot2(8'h80, 8'h80);
        repeat (60) @(posedge clk1x);
        if (mask_joy1) $fatal(1, "mask_joy1 unexpectedly 1 on idle DB9 Port 2");
        set_raw_pot2(8'h07, 8'h00);
        begin : wdt_p2_chk
            integer wait_cyc;
            wait_cyc = 0;
            while (!db9_5v_disable && wait_cyc < 140) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (!db9_5v_disable) $fatal(1, "DB9 Port 2 watchdog did not trip");
            if (!mask_joy1) $fatal(1, "K2: mask_joy1 not asserted during DB9 Port 2 WDT_OFF");
            // Wait past WDT_OFF_CYCLES (32) -> WDT_RECOVER
            while (db9_5v_disable) @(posedge clk1x);
            if (!mask_joy1) $fatal(1, "K2: mask_joy1 dropped during DB9 Port 2 WDT_RECOVER");
            // Hold stuck + past WDT_RECOVER_MIN (24): mask_joy1 must remain 1 until valid POT returns
            repeat (35) begin
                @(posedge clk1x);
                if (!mask_joy1) $fatal(1, "M1: exited WDT_RECOVER early while still stuck");
            end
            // Return valid POT with button pressed -> still in WDT_RECOVER until button released
            @(negedge clk1x);
            joy2_fire_n <= 1'b0;
            set_raw_pot2(8'h80, 8'h80);
            repeat (10) @(posedge clk1x);
            if (!mask_joy1 || mouse_left) $fatal(1, "M1: button unmasked before release in WDT_RECOVER");
            @(negedge clk1x);
            joy2_fire_n <= 1'b1;
            @(posedge clk1x);
            @(posedge clk1x);
            if (mask_joy1) $fatal(1, "Did not exit WDT_RECOVER to WDT_IDLE after valid+released");
        end
        // Verify ZERO phantom jump on re-seed at 0x80/0x80, then clean +8 X motion
        base_evt = evt_cnt;
        repeat (5) @(posedge clk1x);
        if (evt_cnt != base_evt) $fatal(1, "Phantom cursor event on WDT_RECOVER exit");
        set_raw_pot2(8'h88, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd8)
            $fatal(1, "1351 move after Port 2 watchdog recovery failed evt=%0d x=%0d",
                   evt_cnt - base_evt, $signed(mouse_x));

        // 4e. Switching to HW_AMIGA mid-WDT_OFF completes full WDT_OFF_CYCLES (no runt pulse, M3)
        @(negedge clk1x);
        mouse_db9_port <= 1'b0;
        set_raw_pot1(8'h80, 8'h80);
        repeat (60) @(posedge clk1x);
        set_raw_pot1(8'h07, 8'h00);
        begin : wdt_no_runt_chk
            integer wait_cyc, rem_cyc;
            wait_cyc = 0;
            while (!db9_5v_disable && wait_cyc < 140) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (!db9_5v_disable) $fatal(1, "Watchdog did not trip for no-runt test");
            repeat (5) @(posedge clk1x);
            @(negedge clk1x);
            mouse_hw_mode <= 2'd2; // Switch to HW_AMIGA after 5 cycles of WDT_OFF
            rem_cyc = 0;
            while (db9_5v_disable && rem_cyc < 60) begin
                @(posedge clk1x);
                rem_cyc = rem_cyc + 1;
            end
            if (db9_5v_disable || rem_cyc < 24 || rem_cyc > 30)
                $fatal(1, "M3: WDT_OFF cut short or hung on HW_AMIGA switch: rem=%0d still=%b", rem_cyc, db9_5v_disable);
            if (!mask_joy1) $fatal(1, "mask_joy1 dropped in HW_AMIGA DB9 Port 1");
            @(negedge clk1x);
            mouse_hw_mode <= 2'd0;
            @(posedge clk1x);
            if (mask_joy1) $fatal(1, "mask_joy1 stayed 1 after switching to HW_OFF");
        end

        // 4f. Max 3 consecutive trips without healthy operation (M1), then healthy interval resets trip counter
        @(negedge clk1x);
        mouse_hw_mode <= 2'd1;
        begin : wdt_cap_chk
            integer t, wait_cyc;
            // Trip 1 (fails recovery -> hits WDT_RECOVER_MAX)
            // Trip 2 & 3 (succeed arming briefly < WDT_HEALTHY_CYCLES, then stick again)
            for (t = 0; t < 3; t = t + 1) begin
                set_raw_pot1(8'h80, 8'h80);
                repeat (45) @(posedge clk1x); // Arms (40), well below WDT_HEALTHY_CYCLES (120)
                set_raw_pot1(8'h07, 8'h00);
                wait_cyc = 0;
                while (!db9_5v_disable && wait_cyc < 140) begin
                    @(posedge clk1x);
                    wait_cyc = wait_cyc + 1;
                end
                if (!db9_5v_disable) $fatal(1, "Cap test trip %0d failed", t + 1);
                // Let WDT_OFF (32) + WDT_RECOVER_MAX (96) complete while stuck
                repeat (150) @(posedge clk1x);
                if (db9_5v_disable) $fatal(1, "db9_5v_disable stuck high in cap test %0d", t + 1);
            end
            // 4th attempt after brief arm must be BLOCKED (trip_cnt == 3)
            set_raw_pot1(8'h80, 8'h80);
            repeat (45) @(posedge clk1x);
            set_raw_pot1(8'h07, 8'h00);
            repeat (140) begin
                @(posedge clk1x);
                if (db9_5v_disable) $fatal(1, "M1: 4th consecutive trip was not blocked");
            end
            // Sustained healthy interval (> WDT_HEALTHY_CYCLES = 120) resets trip_cnt and allows tripping again
            set_raw_pot1(8'h80, 8'h80);
            repeat (140) @(posedge clk1x);
            set_raw_pot1(8'h07, 8'h00);
            wait_cyc = 0;
            while (!db9_5v_disable && wait_cyc < 140) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (!db9_5v_disable) $fatal(1, "M1: healthy interval did not reset trip cap");
            // Wait recovery, then prove toggling mouse_speed while armed & during WDT_OFF does NOT disarm/cut short WDT
            set_raw_pot1(8'h80, 8'h80);
            repeat (140) @(posedge clk1x);
            @(negedge clk1x);
            mouse_speed <= 2'd2; // switch speed while armed & healthy (must stay armed!)
            @(posedge clk1x);
            set_raw_pot1(8'h07, 8'h00);
            wait_cyc = 0;
            while (!db9_5v_disable && wait_cyc < 140) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (!db9_5v_disable) $fatal(1, "M2: mouse_speed change disarmed watchdog");
            repeat (5) @(posedge clk1x);
            @(negedge clk1x);
            mouse_speed <= 2'd1; // switch speed mid-WDT_OFF (must complete full WDT_OFF_CYCLES!)
            wait_cyc = 0;
            while (db9_5v_disable && wait_cyc < 60) begin
                @(posedge clk1x);
                wait_cyc = wait_cyc + 1;
            end
            if (db9_5v_disable || wait_cyc < 24 || wait_cyc > 30)
                $fatal(1, "M2: WDT_OFF cut short on mouse_speed change: rem=%0d still=%b", wait_cyc, db9_5v_disable);
            // Abort back to HW_OFF cleanly
            @(negedge clk1x);
            mouse_speed   <= 2'd0;
            mouse_hw_mode <= 2'd0;
            repeat (50) @(posedge clk1x);
            if (db9_5v_disable) $fatal(1, "Watchdog failed to finish cleanly on HW_OFF");
        end

        // 5. Cursor speed scaling (1.0x / 1.5x symmetric remainder / 2.0x)
        // 5a. 1351 mode at 1.5x: +3 -> +4, +3 -> +5; -3 -> -4, -3 -> -5; +3/-3 zero-drift
        @(negedge clk1x);
        chk_no_wdt     <= 1'b1;
        mouse_hw_mode  <= 2'd1;
        mouse_psx_port <= 2'd1;
        mouse_db9_port <= 1'b0;
        mouse_speed    <= 2'd1;
        set_raw_pot1(8'h80, 8'h80);

        base_evt = evt_cnt;
        set_raw_pot1(8'h83, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd4)
            $fatal(1, "1351 1.5x step1 (+3) failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));
        base_evt = evt_cnt;
        set_raw_pot1(8'h86, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd5)
            $fatal(1, "1351 1.5x step2 (+3) failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));
        base_evt = evt_cnt;
        set_raw_pot1(8'h83, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== -9'sd4)
            $fatal(1, "1351 1.5x step3 (-3) failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));
        base_evt = evt_cnt;
        set_raw_pot1(8'h80, 8'h80);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== -9'sd5)
            $fatal(1, "1351 1.5x step4 (-3) failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));
        // Oscillate +3 then -3 -> exact +4 then -4 (zero drift)
        set_raw_pot1(8'h83, 8'h80);
        if ($signed(mouse_x) !== 9'sd4) $fatal(1, "1351 1.5x osc +3 failed x=%0d", $signed(mouse_x));
        set_raw_pot1(8'h80, 8'h80);
        if ($signed(mouse_x) !== -9'sd4) $fatal(1, "1351 1.5x osc -3 drift x=%0d", $signed(mouse_x));

        // 5b. 1351 mode at 2.0x: (+5, -4) -> (+10, -8)
        @(negedge clk1x);
        mouse_speed <= 2'd2;
        set_raw_pot1(8'h80, 8'h80);
        base_evt = evt_cnt;
        set_raw_pot1(8'h85, 8'h7C);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd10 || $signed(mouse_y) !== -9'sd8)
            $fatal(1, "1351 2.0x failed evt=%0d x=%0d y=%0d", evt_cnt - base_evt, $signed(mouse_x), $signed(mouse_y));

        // 5c. Amiga quadrature at 1.5x (+1 -> +1, +1 -> +2, -1 -> -1, -1 -> -2) and 2.0x (+2 -> +4)
        @(negedge clk1x);
        mouse_hw_mode  <= 2'd2;
        mouse_psx_port <= 2'd2;
        mouse_db9_port <= 1'b1;
        mouse_speed    <= 2'd1;
        joy2_up_n <= 1'b1; joy2_down_n <= 1'b1; joy2_left_n <= 1'b1; joy2_right_n <= 1'b1; joy2_fire_n <= 1'b1;
        set_raw_pot2(8'h80, 8'h80);
        repeat (4) @(posedge clk1x);

        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b0; // +1x
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd1)
            $fatal(1, "Amiga 1.5x +1a failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));

        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b0; // +1x
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd2)
            $fatal(1, "Amiga 1.5x +1b failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));

        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b0; // -1x
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== -9'sd1)
            $fatal(1, "Amiga 1.5x -1a failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));

        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b1; // -1x
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== -9'sd2)
            $fatal(1, "Amiga 1.5x -1b failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));

        @(negedge clk1x);
        mouse_speed <= 2'd2;
        repeat (4) @(posedge clk1x);
        @(negedge clk1x); joy2_right_n <= 1'b1; joy2_down_n <= 1'b0; // +1x
        @(negedge clk1x); joy2_right_n <= 1'b0; joy2_down_n <= 1'b0; // +1x
        base_evt = evt_cnt;
        repeat (80) @(posedge clk1x);
        if (evt_cnt != base_evt + 1 || $signed(mouse_x) !== 9'sd4)
            $fatal(1, "Amiga 2.0x +2 failed evt=%0d x=%0d", evt_cnt - base_evt, $signed(mouse_x));

        @(negedge clk1x);
        mouse_hw_mode <= 2'd0;
        mouse_speed   <= 2'd0;
        repeat (4) @(posedge clk1x);

        $display("PASS e1_mouse pot1351=ok cdc_glitch=ok wrap=ok jitter=ok amiga_quad=ok btns=ok dbg=ok lock=ok wdt=ok speed=ok");
        $display("ALL_E1_MOUSE_PASSED");
        $finish;
    end
endmodule
