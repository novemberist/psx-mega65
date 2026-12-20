// Unit testbench for e1_pad_mapper: verifies MEGA65 keyboard matrix indices,
// Joystick 1 ORing, active-high PSX button bit positions, pad_menu_lock gating,
// and negative control detection.
module e1_pad_tb;
    reg clk1x;
    initial clk1x = 1'b0;
    always #15 clk1x = ~clk1x;

    reg        rst1x = 1'b1;
    reg        pad_menu_lock = 1'b0;
    reg  [6:0] kb_key_num = 7'd127;
    reg        kb_key_pressed_n = 1'b1;
    reg        joy1_up_n = 1'b1, joy1_down_n = 1'b1, joy1_left_n = 1'b1, joy1_right_n = 1'b1, joy1_fire_n = 1'b1;
    wire [15:0] pad1_buttons;

    e1_pad_mapper dut (
        .clk1x             (clk1x),
        .rst1x             (rst1x),
        .pad_menu_lock_i   (pad_menu_lock),
        .kb_key_num_i      (kb_key_num),
        .kb_key_pressed_n_i(kb_key_pressed_n),
        .joy1_up_n_i       (joy1_up_n),
        .joy1_down_n_i     (joy1_down_n),
        .joy1_left_n_i     (joy1_left_n),
        .joy1_right_n_i    (joy1_right_n),
        .joy1_fire_n_i     (joy1_fire_n),
        .pad1_buttons_o    (pad1_buttons)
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
            @(negedge clk1x);
            kb_key_pressed_n <= 1'b1;
            repeat (2) @(posedge clk1x);
            #1;
            if (pad1_buttons !== 16'h0000) begin
                $fatal(1, "Key %0d release stuck (got %04x)", idx, pad1_buttons);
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

        // Verify Joystick 1 mapping (Cross + Right + Down)
        @(negedge clk1x);
        joy1_right_n <= 1'b0;
        joy1_down_n  <= 1'b0;
        joy1_fire_n  <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h4060) $fatal(1, "Joy1 failed got %04x", pad1_buttons);

        // Verify OSD menu lock clears active inputs and prevents bleed-through
        @(negedge clk1x);
        pad_menu_lock <= 1'b1;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "OSD lock failed got %04x", pad1_buttons);

        // Release joystick while OSD locked, then release lock -> must stay 0
        @(negedge clk1x);
        joy1_right_n <= 1'b1;
        joy1_down_n  <= 1'b1;
        joy1_fire_n  <= 1'b1;
        pad_menu_lock <= 1'b0;
        repeat (2) @(posedge clk1x);
        #1;
        if (pad1_buttons !== 16'h0000) $fatal(1, "Stuck button after OSD unlock got %04x", pad1_buttons);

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

        $display("PASS e1_pad keys=%0d joy1=ok osd_lock=ok combo=4028", keys_tested);
        $display("ALL_E1_PAD_PASSED");
        $finish;
    end
endmodule
