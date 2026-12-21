// Unit testbench for e1_mouse_decoder: verifies 1351 proportional POT decoding
// (including 7-bit wraparound, +/-1 dither rejection, 1-cycle CDC glitch immunity,
// full-range 0x00/0xFF wraparound, L/R buttons, debug telemetry), Amiga quadrature X/Y
// decoding and POTX right button, DB9/PSX port selection, Joy1 masking, and pad_menu_lock.
module e1_mouse_tb;
    reg clk1x;
    initial clk1x = 1'b0;
    always #15 clk1x = ~clk1x;

    reg        rst1x = 1'b1;
    reg        pad_menu_lock = 1'b0;
    reg  [1:0] mouse_hw_mode = 2'd0;
    reg  [1:0] mouse_psx_port = 2'd0;
    reg        mouse_db9_port = 1'b0;

    reg        joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1, joy1_right_n = 1'b1, joy1_fire_n = 1'b1;
    reg        joy2_up_n = 1'b1, joy2_down_n = 1'b1, joy2_left_n = 1'b1, joy2_right_n = 1'b1, joy2_fire_n = 1'b1;
    reg  [7:0] pot1_x = 8'hFF - 8'h80, pot1_y = 8'hFF - 8'h80;
    reg  [7:0] pot2_x = 8'hFF - 8'h80, pot2_y = 8'hFF - 8'h80;

    wire       mouse_port1_en, mouse_port2_en, mouse_event, mouse_left, mouse_right, mask_joy1;
    wire [8:0] mouse_x, mouse_y;
    wire [15:0] dbg_pot_xy, dbg_mouse_stat;

    e1_mouse_decoder #(.AMIGA_FLUSH_BITS(6)) dut (
        .clk1x            (clk1x),
        .rst1x            (rst1x),
        .pad_menu_lock_i  (pad_menu_lock),
        .mouse_hw_mode_i  (mouse_hw_mode),
        .mouse_psx_port_i (mouse_psx_port),
        .mouse_db9_port_i (mouse_db9_port),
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

        $display("PASS e1_mouse pot1351=ok cdc_glitch=ok wrap=ok jitter=ok amiga_quad=ok btns=ok dbg=ok lock=ok");
        $display("ALL_E1_MOUSE_PASSED");
        $finish;
    end
endmodule
