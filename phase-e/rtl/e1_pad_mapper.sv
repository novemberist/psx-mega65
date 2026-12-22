// Maps M2M MEGA65 keyboard matrix scans and Joystick 1 active-low inputs
// to the 16-bit active-high PSX digital Pad Port 1 vector in clk1x.
// Supports runtime 14x2 key remapping (with default reset), optional Joy1 masking
// when a mouse occupies DB9 Port 1, and live 80-key scanning for interactive binding.
module e1_pad_mapper #(
    // Settle window (~62 ms at 33.8688 MHz, inside firmware WAIT333MS) so M2M$CSR_KBD
    // unmasks m2m_keyb before latching pre-held Shift Lock (15) / Caps Lock (72).
    parameter integer LOCK_SAMPLE_CYCLES = 2097152
) (
    input  wire        clk1x,
    input  wire        rst1x,
    input  wire        pad_menu_lock_i,
    input  wire        joy1_mask_i,

    // M2M keyboard scanner (active in clk1x domain)
    input  wire [6:0]  kb_key_num_i,
    input  wire        kb_key_pressed_n_i,

    // M2M debounced active-low Joystick 1
    input  wire        joy1_up_n_i,
    input  wire        joy1_down_n_i,
    input  wire        joy1_left_n_i,
    input  wire        joy1_right_n_i,
    input  wire        joy1_fire_n_i,

    // Runtime remapping LUT control (clk1x synchronous pulses)
    input  wire        remap_capture_i,
    input  wire        keymap_we_i,
    input  wire        keymap_reset_i,
    input  wire [3:0]  keymap_idx_i,
    input  wire [6:0]  keymap_pri_i,
    input  wire [6:0]  keymap_sec_i,

    // Active-high PSX digital pad vector matching d_psx_core.pad1_buttons
    output reg  [15:0] pad1_buttons_o,

    // Live keyboard state (works even when pad_menu_lock_i=1 for M2M remap capture)
    output reg         scan_any_pressed_o,
    output reg  [6:0]  scan_key_code_o
);
    // MEGA65 M2M keyboard key indices (matching CORE/vhdl/keyboard.vhd / matrix_to_keynum.vhdl)
    localparam [6:0] KEY_NONE        = 7'd127;
    localparam [6:0] KEY_RETURN      = 7'd1;
    localparam [6:0] KEY_HORZ_CRSR   = 7'd2;
    localparam [6:0] KEY_VERT_CRSR   = 7'd7;
    localparam [6:0] KEY_3           = 7'd8;
    localparam [6:0] KEY_W           = 7'd9;
    localparam [6:0] KEY_A           = 7'd10;
    localparam [6:0] KEY_Z           = 7'd12;
    localparam [6:0] KEY_S           = 7'd13;
    localparam [6:0] KEY_E           = 7'd14;
    localparam [6:0] KEY_D           = 7'd18;
    localparam [6:0] KEY_C           = 7'd20;
    localparam [6:0] KEY_X           = 7'd23;
    localparam [6:0] KEY_V           = 7'd31;
    localparam [6:0] KEY_I           = 7'd33;
    localparam [6:0] KEY_J           = 7'd34;
    localparam [6:0] KEY_K           = 7'd37;
    localparam [6:0] KEY_L           = 7'd42;
    localparam [6:0] KEY_RIGHT_SHIFT = 7'd52;
    localparam [6:0] KEY_1           = 7'd56;
    localparam [6:0] KEY_SPACE       = 7'd60;
    localparam [6:0] KEY_Q           = 7'd62;
    localparam [6:0] KEY_TAB         = 7'd65;
    localparam [6:0] KEY_UP_CRSR     = 7'd73;
    localparam [6:0] KEY_LEFT_CRSR   = 7'd74;

    localparam integer LOCK_CNT_W = (LOCK_SAMPLE_CYCLES > 1) ? $clog2(LOCK_SAMPLE_CYCLES + 1) : 2;

    reg [79:0] scan_pressed_n;
    reg [6:0]  lut_pri [0:13];
    reg [6:0]  lut_sec [0:13];
    reg        joy1_up_r, joy1_down_r, joy1_left_r, joy1_right_r, joy1_fire_r;
    reg [LOCK_CNT_W-1:0] lock_sample_cnt;
    reg                  lock15_ignore_q, lock72_ignore_q;

    function automatic key_hit(input [6:0] code, input [79:0] keys_n);
        key_hit = (code < 7'd80) ? !keys_n[code] : 1'b0;
    endfunction

    wire [15:0] mapped_next;
    assign mapped_next[0]  = key_hit(lut_pri[13], scan_pressed_n) || key_hit(lut_sec[13], scan_pressed_n);                 // Select
    assign mapped_next[1]  = 1'b0;                                                                                           // L3
    assign mapped_next[2]  = 1'b0;                                                                                           // R3
    assign mapped_next[3]  = key_hit(lut_pri[12], scan_pressed_n) || key_hit(lut_sec[12], scan_pressed_n);                 // Start
    assign mapped_next[4]  = key_hit(lut_pri[0],  scan_pressed_n) || key_hit(lut_sec[0],  scan_pressed_n) || !joy1_up_r;   // Up
    assign mapped_next[5]  = key_hit(lut_pri[3],  scan_pressed_n) || key_hit(lut_sec[3],  scan_pressed_n) || !joy1_right_r;// Right
    assign mapped_next[6]  = key_hit(lut_pri[1],  scan_pressed_n) || key_hit(lut_sec[1],  scan_pressed_n) || !joy1_down_r; // Down
    assign mapped_next[7]  = key_hit(lut_pri[2],  scan_pressed_n) || key_hit(lut_sec[2],  scan_pressed_n) || !joy1_left_r; // Left
    assign mapped_next[8]  = key_hit(lut_pri[10], scan_pressed_n) || key_hit(lut_sec[10], scan_pressed_n);                 // L2
    assign mapped_next[9]  = key_hit(lut_pri[11], scan_pressed_n) || key_hit(lut_sec[11], scan_pressed_n);                 // R2
    assign mapped_next[10] = key_hit(lut_pri[8],  scan_pressed_n) || key_hit(lut_sec[8],  scan_pressed_n);                 // L1
    assign mapped_next[11] = key_hit(lut_pri[9],  scan_pressed_n) || key_hit(lut_sec[9],  scan_pressed_n);                 // R1
    assign mapped_next[12] = key_hit(lut_pri[7],  scan_pressed_n) || key_hit(lut_sec[7],  scan_pressed_n);                 // Triangle
    assign mapped_next[13] = key_hit(lut_pri[5],  scan_pressed_n) || key_hit(lut_sec[5],  scan_pressed_n);                 // Circle
    assign mapped_next[14] = key_hit(lut_pri[4],  scan_pressed_n) || key_hit(lut_sec[4],  scan_pressed_n) || !joy1_fire_r; // Cross
    assign mapped_next[15] = key_hit(lut_pri[6],  scan_pressed_n) || key_hit(lut_sec[6],  scan_pressed_n);                 // Square

    reg        any_key_c;
    reg  [6:0] first_key_c;
    integer    k;
    always @* begin
        any_key_c   = 1'b0;
        first_key_c = KEY_NONE;
        for (k = 79; k >= 0; k = k - 1) begin
            // Ignore latching keys (15 Shift/ShiftLock, 72 CapsLock) only if held before remap capture started.
            if (!scan_pressed_n[k] && !(k == 15 && lock15_ignore_q) && !(k == 72 && lock72_ignore_q)) begin
                any_key_c   = 1'b1;
                first_key_c = k[6:0];
            end
        end
    end

    task automatic load_default_lut;
        begin
            lut_pri[0]  <= KEY_UP_CRSR;     lut_sec[0]  <= KEY_W;
            lut_pri[1]  <= KEY_VERT_CRSR;   lut_sec[1]  <= KEY_S;
            lut_pri[2]  <= KEY_LEFT_CRSR;   lut_sec[2]  <= KEY_A;
            lut_pri[3]  <= KEY_HORZ_CRSR;   lut_sec[3]  <= KEY_D;
            lut_pri[4]  <= KEY_Z;           lut_sec[4]  <= KEY_K;
            lut_pri[5]  <= KEY_X;           lut_sec[5]  <= KEY_L;
            lut_pri[6]  <= KEY_C;           lut_sec[6]  <= KEY_J;
            lut_pri[7]  <= KEY_V;           lut_sec[7]  <= KEY_I;
            lut_pri[8]  <= KEY_Q;           lut_sec[8]  <= KEY_NONE;
            lut_pri[9]  <= KEY_E;           lut_sec[9]  <= KEY_NONE;
            lut_pri[10] <= KEY_1;           lut_sec[10] <= KEY_NONE;
            lut_pri[11] <= KEY_3;           lut_sec[11] <= KEY_NONE;
            lut_pri[12] <= KEY_RETURN;      lut_sec[12] <= KEY_SPACE;
            lut_pri[13] <= KEY_RIGHT_SHIFT; lut_sec[13] <= KEY_TAB;
        end
    endtask

    always @(posedge clk1x) begin
        if (rst1x) begin
            scan_pressed_n     <= {80{1'b1}};
            joy1_up_r          <= 1'b1;
            joy1_down_r        <= 1'b1;
            joy1_left_r        <= 1'b1;
            joy1_right_r       <= 1'b1;
            joy1_fire_r        <= 1'b1;
            pad1_buttons_o     <= 16'd0;
            scan_any_pressed_o <= 1'b0;
            scan_key_code_o    <= KEY_NONE;
            lock_sample_cnt    <= {LOCK_CNT_W{1'b0}};
            lock15_ignore_q    <= 1'b0;
            lock72_ignore_q    <= 1'b0;
            load_default_lut();
        end else begin
            // Sample latching lock keys (15, 72) once after LOCK_SAMPLE_CYCLES so M2M$CSR_KBD
            // unmasks m2m_keyb while pad_menu_lock stays continuously active; clear on release.
            if (!remap_capture_i) begin
                lock_sample_cnt <= {LOCK_CNT_W{1'b0}};
                lock15_ignore_q <= 1'b0;
                lock72_ignore_q <= 1'b0;
            end else if (lock_sample_cnt < LOCK_SAMPLE_CYCLES[LOCK_CNT_W-1:0]) begin
                lock_sample_cnt <= lock_sample_cnt + {{(LOCK_CNT_W-1){1'b0}}, 1'b1};
                if (lock_sample_cnt == (LOCK_SAMPLE_CYCLES[LOCK_CNT_W-1:0] - {{(LOCK_CNT_W-1){1'b0}}, 1'b1})) begin
                    lock15_ignore_q <= !scan_pressed_n[15];
                    lock72_ignore_q <= !scan_pressed_n[72];
                end
            end else begin
                if (scan_pressed_n[15]) lock15_ignore_q <= 1'b0;
                if (scan_pressed_n[72]) lock72_ignore_q <= 1'b0;
            end

            // Always maintain live 80-key matrix state (for M2M remap key capture)
            if (kb_key_num_i < 7'd80) begin
                scan_pressed_n[kb_key_num_i] <= kb_key_pressed_n_i;
            end
            scan_any_pressed_o <= any_key_c;
            scan_key_code_o    <= first_key_c;

            // Runtime remapping updates
            if (keymap_reset_i) begin
                load_default_lut();
            end else if (keymap_we_i && (keymap_idx_i < 4'd14)) begin
                lut_pri[keymap_idx_i] <= keymap_pri_i;
                lut_sec[keymap_idx_i] <= keymap_sec_i;
            end

            // Pad outputs gated by pad_menu_lock_i and optional DB9-1 mouse mask
            if (pad_menu_lock_i) begin
                joy1_up_r      <= 1'b1;
                joy1_down_r    <= 1'b1;
                joy1_left_r    <= 1'b1;
                joy1_right_r   <= 1'b1;
                joy1_fire_r    <= 1'b1;
                pad1_buttons_o <= 16'd0;
            end else begin
                joy1_up_r      <= joy1_mask_i ? 1'b1 : joy1_up_n_i;
                joy1_down_r    <= joy1_mask_i ? 1'b1 : joy1_down_n_i;
                joy1_left_r    <= joy1_mask_i ? 1'b1 : joy1_left_n_i;
                joy1_right_r   <= joy1_mask_i ? 1'b1 : joy1_right_n_i;
                joy1_fire_r    <= joy1_mask_i ? 1'b1 : joy1_fire_n_i;
                pad1_buttons_o <= mapped_next;
            end
        end
    end
endmodule
