// Unit testbench for e1_pad_mapper: verifies MEGA65 keyboard matrix indices,
// Joystick 1 ORing, active-high PSX button bit positions, pad_menu_lock gating,
// joy1_mask gating, runtime 14x2 remapping & reset, and live key scanning while locked.
module e1_pad_tb;
    reg clk1x;
    initial clk1x = 1'b0;
    always #15 clk1x = ~clk1x;

    reg        rst1x = 1'b1;
    reg        pad_menu_lock = 1'b0;
    reg        joy1_mask = 1'b0;
    reg  [6:0] kb_key_num = 7'd127;
    reg        kb_key_pressed_n = 1'b1;
    reg        joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1, joy1_right_n = 1'b1, joy1_fire_n = 1'b1;
    reg        keymap_we = 1'b0, keymap_reset = 1'b0, remap_capture = 1'b0;
    reg  [3:0] keymap_idx = 4'd0;
    reg  [6:0] keymap_pri = 7'd127, keymap_sec = 7'd127;
    wire [15:0] pad1_buttons;
    wire        scan_any_pressed;
    wire [6:0]  scan_key_code;

    e1_pad_mapper #(
        .LOCK_SAMPLE_CYCLES(8)
    ) dut (
        .clk1x             (clk1x),
        .rst1x             (rst1x),
        .pad_menu_lock_i   (pad_menu_lock),
        .joy1_mask_i       (joy1_mask),
        .kb_key_num_i      (kb_key_num),
        .kb_key_pressed_n_i(kb_key_pressed_n),
        .joy1_up_n_i       (joy1_up_n),
        .joy1_down_n_i     (joy1_down_n),
        .joy1_left_n_i     (joy1_left_n),
        .joy1_right_n_i    (joy1_right_n),
        .joy1_fire_n_i     (joy1_fire_n),
        .keymap_we_i       (keymap_we),
        .keymap_reset_i    (keymap_reset),
        .remap_capture_i   (remap_capture),
        .keymap_idx_i      (keymap_idx),
        .keymap_pri_i      (keymap_pri),
        .keymap_sec_i      (keymap_sec),
        .pad1_buttons_o    (pad1_buttons),
        .scan_any_pressed_o(scan_any_pressed),
        .scan_key_code_o   (scan_key_code)
    );

    integer keys_tested = 0;

    task automatic press_key(input integer idx, input [15:0] expected_mask);
        begin
            @(negedge clk1x);
            kb_key_num       <= idx[6:0];
            kb_key_pressed_n <= 1'b0;
            repeat (2) @(posedge clk1x);
            #1;
            if ((pad1_buttons & expected_mask) !== expected_mask) begin
                $fatal(1, "Key %0d failed to set mask %04x (got %04x)", idx, expected_mask, pad1_buttons);
            end
            if (!scan_any_pressed || scan_key_code !== idx[6:0]) begin
                $fatal(1, "Scan failed on key %0d (any=%b code=%0d)", idx, scan_any_pressed, scan_key_code);
            end
            @(negedge clk1x);
            kb_key_pressed_n <= 1'b1;
            repeat (2) @(posedge clk1x);
            #1;
            if (pad1_buttons !== 16'h0000 || scan_any_pressed) begin
                $fatal(1, "Key %0d release stuck (got %04x scan=%b)", idx, pad1_buttons, scan_any_pressed);
            end
            keys_tested = keys_tested + 1;
        end
    endtask

    initial begin
        repeat (4) @(posedge clk1x);
        rst1x <= 1'b0;
        repeat (2) @(posedge clk1x);
        if (pad1_buttons !== 16'h0000) $fatal(1, "Non-zero idle pad %04x", pad1_buttons);

        // Verify keyboard mappings
        press_key(52, 16'h0001); // Right Shift -> Select
        press_key(1,  16'h0008); // Return -> Start
        press_key(73, 16'h0010); // Cursor Up -> Up
        press_key(2,  16'h0020); // Cursor Right -> Right
        press_key(7,  16'h0040); // Cursor Down -> Down
        press_key(74, 16'h0080); // Cursor Left -> Left
        press_key(56, 16'h0100); // 1 -> L2
        press_key(8,  16'h0200); // 3 -> R2
        press_key(62, 16'h0400); // Q -> L1
        press_key(14, 16'h0800); // E -> R1
        press_key(31, 16'h1000); // V -> Triangle
        press_key(23, 16'h2000); // X -> Circle
        press_key(12, 16'h4000); // Z -> Cross
        press_key(20, 16'h8000); // C -> Square

        // Verify the secondary key of every button that has one
        press_key(9,  16'h0010); // W -> Up
        press_key(13, 16'h0040); // S -> Down
        press_key(10, 16'h0080); // A -> Left
        press_key(18, 16'h0020); // D -> Right
        press_key(37, 16'h4000); // K -> Cross
        press_key(42, 16'h2000); // L -> Circle
        press_key(34, 16'h8000); // J -> Square
        press_key(33, 16'h1000); // I -> Triangle
        press_key(60, 16'h0008); // Space -> Start
        press_key(65, 16'h0001); // Tab -> Select

        // Verify Joystick 1 mapping (Cross + Right + Down)
        @(negedge clk1x);
        joy1_right_n <= 1'b0;
        joy1_down_n  <= 1'b0;
        joy1_fire_n  <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h4060) $fatal(1, "Joy1 failed got %04x", pad1_buttons);

        // Verify joy1_mask_i suppresses Joy1 while keeping keyboard active
        @(negedge clk1x);
        joy1_mask <= 1'b1;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "joy1_mask failed got %04x", pad1_buttons);
        @(negedge clk1x);
        joy1_mask    <= 1'b0;
        joy1_right_n <= 1'b1;
        joy1_down_n  <= 1'b1;
        joy1_fire_n  <= 1'b1;
        repeat (2) @(posedge clk1x);

        // Verify OSD menu lock clears active inputs & still allows scan_key_code capture
        @(negedge clk1x);
        pad_menu_lock    <= 1'b1;
        kb_key_num       <= 7'd12; // Z (Cross)
        kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "OSD lock failed got %04x", pad1_buttons);
        if (!scan_any_pressed || scan_key_code !== 7'd12) $fatal(1, "Scan blocked under lock");

        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b1;
        @(negedge clk1x);
        kb_key_num <= 7'd1;  kb_key_pressed_n <= 1'b1;
        @(negedge clk1x);
        kb_key_num <= 7'd2;  kb_key_pressed_n <= 1'b1;
        pad_menu_lock <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "Stuck button after OSD unlock got %04x", pad1_buttons);

        // Runtime remap Cross (index 4) from Z/K (12/37) to key 21 (F) + none (127)
        @(negedge clk1x);
        keymap_idx <= 4'd4;
        keymap_pri <= 7'd21;
        keymap_sec <= 7'd127;
        keymap_we  <= 1'b1;
        @(posedge clk1x);
        @(negedge clk1x);
        keymap_we  <= 1'b0;
        repeat (2) @(posedge clk1x);

        // Old key Z must now do nothing; new key 21 must trigger Cross (0x4000)
        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "Old key Z still active after rebind got %04x", pad1_buttons);
        @(negedge clk1x);
        kb_key_num <= 7'd21; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h4000) $fatal(1, "Rebound key 21 failed got %04x", pad1_buttons);
        @(negedge clk1x);
        kb_key_pressed_n <= 1'b1;
        repeat (2) @(posedge clk1x);

        // Remapping only the secondary key: Cross on key 26 (G) while the primary slot is empty
        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b1; // Z is still held from the check above
        @(negedge clk1x);
        keymap_idx <= 4'd4;
        keymap_pri <= 7'd127;
        keymap_sec <= 7'd26;
        keymap_we  <= 1'b1;
        @(posedge clk1x);
        @(negedge clk1x);
        keymap_we  <= 1'b0;
        repeat (2) @(posedge clk1x);
        press_key(26, 16'h4000);

        // Reset keymap back to defaults and verify Z triggers Cross again
        @(negedge clk1x);
        keymap_reset <= 1'b1;
        @(posedge clk1x);
        @(negedge clk1x);
        keymap_reset <= 1'b0;
        repeat (2) @(posedge clk1x);

        // Combined PSX target mask test: Cross(14) | Right(5) | Start(3) = 0x4028 (active-low 0xBFD7)
        @(negedge clk1x);
        kb_key_num <= 7'd1; kb_key_pressed_n <= 1'b0;
        @(negedge clk1x);
        kb_key_num <= 7'd2; kb_key_pressed_n <= 1'b0;
        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h4028) $fatal(1, "Combo 0x4028 failed got %04x", pad1_buttons);

        // Negative control: while locked by OSD, pressing Z must NOT set Cross
        @(negedge clk1x);
        pad_menu_lock <= 1'b1;
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if ((pad1_buttons & 16'h4000) !== 16'h0000) $fatal(1, "Negative control failed");
        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b1;
        @(negedge clk1x);
        kb_key_num <= 7'd1;  kb_key_pressed_n <= 1'b1;
        @(negedge clk1x);
        kb_key_num <= 7'd2;  kb_key_pressed_n <= 1'b1;
        pad_menu_lock <= 1'b0;
        repeat (2) @(posedge clk1x);

        // Lock-key masking: simulate M2M real-hardware order where m2m_keyb stays gated ('1')
        // when remap_capture rises, then unmasks Shift Lock (15) & Caps Lock (72) during settle window.
        @(negedge clk1x);
        remap_capture <= 1'b1;
        repeat (2) @(posedge clk1x);
        @(negedge clk1x);
        kb_key_num <= 7'd15; kb_key_pressed_n <= 1'b0;
        @(negedge clk1x);
        kb_key_num <= 7'd72; kb_key_pressed_n <= 1'b0;
        repeat (8) @(posedge clk1x);
        #1;
        if (scan_any_pressed !== 1'b0) $fatal(1, "Pre-latched Shift/Caps Lock leaked into remap capture code=%0d", scan_key_code);

        // Normal key (12) still captures while pre-latched locks are masked
        @(negedge clk1x);
        kb_key_num <= 7'd12; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (!scan_any_pressed || scan_key_code !== 7'd12) $fatal(1, "Key 12 blocked by masked locks (any=%b code=%0d)", scan_any_pressed, scan_key_code);
        @(negedge clk1x);
        kb_key_pressed_n <= 1'b1;

        // Releasing key 15 unmasks it so a fresh Left Shift press captures as key 15
        @(negedge clk1x);
        kb_key_num <= 7'd15; kb_key_pressed_n <= 1'b1;
        repeat (2) @(posedge clk1x);
        @(negedge clk1x);
        kb_key_num <= 7'd15; kb_key_pressed_n <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (!scan_any_pressed || scan_key_code !== 7'd15) $fatal(1, "Fresh Left Shift (15) failed to capture (any=%b code=%0d)", scan_any_pressed, scan_key_code);
        @(negedge clk1x);
        kb_key_pressed_n <= 1'b1;
        @(negedge clk1x);
        kb_key_num <= 7'd72; kb_key_pressed_n <= 1'b1;
        remap_capture <= 1'b0;
        repeat (2) @(posedge clk1x);

        $display("PASS e1_pad keys=%0d joy1=ok osd_lock=ok combo=4028 remap=ok lock_keys=ok", keys_tested);
        $display("ALL_E1_PAD_PASSED");
        $finish;
    end
endmodule
