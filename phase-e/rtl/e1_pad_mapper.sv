// Maps M2M MEGA65 keyboard matrix scans and Joystick 1 active-low inputs
// to the 16-bit active-high PSX digital Pad Port 1 vector in clk1x.
// When pad_menu_lock_i is asserted (e.g. OSD open), clears key state and forces 0.
module e1_pad_mapper (
    input  wire        clk1x,
    input  wire        rst1x,
    input  wire        pad_menu_lock_i,

    // M2M keyboard scanner (active in clk1x domain)
    input  wire [6:0]  kb_key_num_i,
    input  wire        kb_key_pressed_n_i,

    // M2M debounced active-low Joystick 1
    input  wire        joy1_up_n_i,
    input  wire        joy1_down_n_i,
    input  wire        joy1_left_n_i,
    input  wire        joy1_right_n_i,
    input  wire        joy1_fire_n_i,

    // Active-high PSX digital pad vector matching d_psx_core.pad1_buttons
    output reg  [15:0] pad1_buttons_o
);
    // MEGA65 M2M keyboard key indices (matching CORE/vhdl/keyboard.vhd)
    localparam integer KEY_RETURN      = 1;
    localparam integer KEY_HORZ_CRSR   = 2;
    localparam integer KEY_VERT_CRSR   = 7;
    localparam integer KEY_3           = 8;
    localparam integer KEY_W           = 9;
    localparam integer KEY_A           = 10;
    localparam integer KEY_Z           = 12;
    localparam integer KEY_S           = 13;
    localparam integer KEY_E           = 14;
    localparam integer KEY_D           = 18;
    localparam integer KEY_C           = 20;
    localparam integer KEY_X           = 23;
    localparam integer KEY_V           = 31;
    localparam integer KEY_I           = 33;
    localparam integer KEY_J           = 34;
    localparam integer KEY_K           = 37;
    localparam integer KEY_L           = 42;
    localparam integer KEY_RIGHT_SHIFT = 52;
    localparam integer KEY_1           = 56;
    localparam integer KEY_SPACE       = 60;
    localparam integer KEY_Q           = 62;
    localparam integer KEY_TAB         = 65;
    localparam integer KEY_UP_CRSR     = 73;
    localparam integer KEY_LEFT_CRSR   = 74;

    reg [79:0] key_pressed_n;
    reg        joy1_up_r, joy1_down_r, joy1_left_r, joy1_right_r, joy1_fire_r;

    wire [15:0] mapped_next;
    assign mapped_next[0]  = !key_pressed_n[KEY_RIGHT_SHIFT] || !key_pressed_n[KEY_TAB]; // Select
    assign mapped_next[1]  = 1'b0; // L3 (unused on digital pad)
    assign mapped_next[2]  = 1'b0; // R3 (unused on digital pad)
    assign mapped_next[3]  = !key_pressed_n[KEY_RETURN] || !key_pressed_n[KEY_SPACE];     // Start
    assign mapped_next[4]  = !key_pressed_n[KEY_UP_CRSR]   || !key_pressed_n[KEY_W] || !joy1_up_r;    // Up
    assign mapped_next[5]  = !key_pressed_n[KEY_HORZ_CRSR] || !key_pressed_n[KEY_D] || !joy1_right_r; // Right
    assign mapped_next[6]  = !key_pressed_n[KEY_VERT_CRSR] || !key_pressed_n[KEY_S] || !joy1_down_r;  // Down
    assign mapped_next[7]  = !key_pressed_n[KEY_LEFT_CRSR] || !key_pressed_n[KEY_A] || !joy1_left_r;  // Left
    assign mapped_next[8]  = !key_pressed_n[KEY_1];                                       // L2
    assign mapped_next[9]  = !key_pressed_n[KEY_3];                                       // R2
    assign mapped_next[10] = !key_pressed_n[KEY_Q];                                       // L1
    assign mapped_next[11] = !key_pressed_n[KEY_E];                                       // R1
    assign mapped_next[12] = !key_pressed_n[KEY_V] || !key_pressed_n[KEY_I];              // Triangle
    assign mapped_next[13] = !key_pressed_n[KEY_X] || !key_pressed_n[KEY_L];              // Circle
    assign mapped_next[14] = !key_pressed_n[KEY_Z] || !key_pressed_n[KEY_K] || !joy1_fire_r; // Cross
    assign mapped_next[15] = !key_pressed_n[KEY_C] || !key_pressed_n[KEY_J];              // Square

    always @(posedge clk1x) begin
        if (rst1x || pad_menu_lock_i) begin
            key_pressed_n  <= {80{1'b1}};
            joy1_up_r      <= 1'b1;
            joy1_down_r    <= 1'b1;
            joy1_left_r    <= 1'b1;
            joy1_right_r   <= 1'b1;
            joy1_fire_r    <= 1'b1;
            pad1_buttons_o <= 16'd0;
        end else begin
            if (kb_key_num_i < 7'd80) begin
                key_pressed_n[kb_key_num_i] <= kb_key_pressed_n_i;
            end
            joy1_up_r      <= joy1_up_n_i;
            joy1_down_r    <= joy1_down_n_i;
            joy1_left_r    <= joy1_left_n_i;
            joy1_right_r   <= joy1_right_n_i;
            joy1_fire_r    <= joy1_fire_n_i;
            pad1_buttons_o <= mapped_next;
        end
    end
endmodule
