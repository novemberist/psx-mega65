// Synthesizable GP0/GP1 command sequencer and IEEE CRC-32 readback verifier.
// Supports mode 0 (full integrity suite) and workload modes 7, 10, 11, 13 matching
// experiments/gpu_probe.vhd, usable both in simulation and on the MEGA65 R6.
module b2_sequencer (
    input  wire        clk1x,
    input  wire        rst1x,
    input  wire        start,
    input  wire [3:0]  mode,         // 0=integrity, 7/10/11/13=workloads
    input  wire        gpu_idle,
    input  wire        bridge_drained,
    input  wire        irq_vblank,
    input  wire        bus_stall,
    input  wire [31:0] bus_data_read,

    output reg  [3:0]  bus_addr,
    output reg         bus_read,
    output reg         bus_write,
    output reg  [31:0] bus_data_write,
    output reg         video_enable,
    output reg         measuring,
    output reg         done,
    output reg  [31:0] draw_cycles,
    output reg  [7:0]  fields_crossed,
    output reg  [31:0] crc32_out,
    output reg  [31:0] readback_w0,
    output reg  [31:0] readback_w1,
    output reg  [31:0] readback_w2
);
    // -------------------------------------------------------------------------
    // Command ROM tables
    // -------------------------------------------------------------------------
    function automatic [32:0] integrity_rom(input [6:0] idx);
        // Bit 32 = 1 -> GP1 (addr=4), Bit 32 = 0 -> GP0 (addr=0)
        begin
            case (idx)
                7'd0:  integrity_rom = {1'b1, 32'h00000000}; // GP1 reset
                7'd1:  integrity_rom = {1'b1, 32'h03000001}; // Display off during setup
                7'd2:  integrity_rom = {1'b0, 32'hE3000000}; // Draw area TL (0,0)
                7'd3:  integrity_rom = {1'b0, 32'hE407FFFF}; // Draw area BR (1023,511)
                7'd4:  integrity_rom = {1'b0, 32'hE5000000}; // Draw offset (0,0)
                7'd5:  integrity_rom = {1'b0, 32'hE6000000}; // Mask bit 0
                // Fill background (0,0) 128x64 with 0x1084 -> 0x108410 in 24-bit GP0?
                // GP0 0x02 fills RGB888 converted to BGR555: (0x10>>3)=2, (0x84>>3)=16, (0x10>>3)=2
                7'd6:  integrity_rom = {1'b0, 32'h02108410};
                7'd7:  integrity_rom = {1'b0, 32'h00000000};
                7'd8:  integrity_rom = {1'b0, 32'h00400080};
                // Clear texture/CLUT area (0,256) 128x32
                7'd9:  integrity_rom = {1'b0, 32'h02000000};
                7'd10: integrity_rom = {1'b0, 32'h01000000};
                7'd11: integrity_rom = {1'b0, 32'h00200080};
                // Clipped red triangle (-4,9), (6,12), (0,19) -> 30 visible pixels
                7'd12: integrity_rom = {1'b0, 32'h200000FF};
                7'd13: integrity_rom = {1'b0, 32'h000907FC};
                7'd14: integrity_rom = {1'b0, 32'h000C0006};
                7'd15: integrity_rom = {1'b0, 32'h00130000};
                // Unaligned opaque rectangle (1,2) 15x8, tests partial byte enables
                7'd16: integrity_rom = {1'b0, 32'h6030A050};
                7'd17: integrity_rom = {1'b0, 32'h00020001};
                7'd18: integrity_rom = {1'b0, 32'h0008000F};
                // Semi-transparent rectangle (4,4) 16x8, tests RaW read-modify-write
                7'd19: integrity_rom = {1'b0, 32'hE1000400};
                7'd20: integrity_rom = {1'b0, 32'h624080C0};
                7'd21: integrity_rom = {1'b0, 32'h00040004};
                7'd22: integrity_rom = {1'b0, 32'h00080010};
                // 4-bit indexed textured rectangle (16,2) 16x16 using CLUT (0,256) & texpage (0,1)
                7'd23: integrity_rom = {1'b0, 32'hE1000010}; // texpage Y=1 (bit4), 4-bit (bits7..8=0)
                7'd24: integrity_rom = {1'b0, 32'h65808080};
                7'd25: integrity_rom = {1'b0, 32'h00020010}; // dst (16,2)
                7'd26: integrity_rom = {1'b0, 32'h40000100}; // CLUT (0,256) | UV (0,1)
                7'd27: integrity_rom = {1'b0, 32'h00100010}; // 16x16
                // 15-bit direct semi-transparent textured rectangle (36,2) 16x16 using texpage (1,1)
                7'd28: integrity_rom = {1'b0, 32'hE1000111}; // texpage X=1, Y=1, 15-bit (bits7..8=2)
                7'd29: integrity_rom = {1'b0, 32'h67808080};
                7'd30: integrity_rom = {1'b0, 32'h00020024}; // dst (36,2)
                7'd31: integrity_rom = {1'b0, 32'h00000000}; // UV (0,0)
                7'd32: integrity_rom = {1'b0, 32'h00100010}; // 16x16
                // Non-overlapping VRAM2VRAM copy (0,0) -> (48,8) 16x16
                7'd33: integrity_rom = {1'b0, 32'h80000000};
                7'd34: integrity_rom = {1'b0, 32'h00000000};
                7'd35: integrity_rom = {1'b0, 32'h00080030};
                7'd36: integrity_rom = {1'b0, 32'h00100010};
                default: integrity_rom = {1'b0, 32'h00000000};
            endcase
        end
    endfunction

    // Sequential workload ROMs matching experiments/gpu_probe.vhd (320x240 active)
    function automatic [32:0] workload_rom(input [3:0] wmode, input [5:0] idx);
        reg [2:0] op;
        reg [2:0] step;
        begin
            // Encode draw ops at 6 words per op; caller skips unused indices via length
            workload_rom = {1'b0, 32'h00000000};
            case (wmode)
                4'd7: begin
                    case (idx)
                        6'd0: workload_rom = {1'b0, 32'hE1000108};
                        6'd1: workload_rom = {1'b0, 32'h65808080};
                        6'd2: workload_rom = {1'b0, 32'h00000000};
                        6'd3: workload_rom = {1'b0, 32'h40000000};
                        6'd4: workload_rom = {1'b0, 32'h00F00140};
                        default: ;
                    endcase
                end
                4'd10: begin
                    // draw(0) [0..2], draw(9) [3..7], draw(8) [8..12], draw(3) [13..15]
                    case (idx)
                        6'd0:  workload_rom = {1'b0, 32'h020000FF};
                        6'd1:  workload_rom = {1'b0, 32'h00000000};
                        6'd2:  workload_rom = {1'b0, 32'h00F00140};
                        6'd3:  workload_rom = {1'b0, 32'hE1000008};
                        6'd4:  workload_rom = {1'b0, 32'h65808080};
                        6'd5:  workload_rom = {1'b0, 32'h00000000};
                        6'd6:  workload_rom = {1'b0, 32'h40000000};
                        6'd7:  workload_rom = {1'b0, 32'h00F00140};
                        6'd8:  workload_rom = {1'b0, 32'hE1000108};
                        6'd9:  workload_rom = {1'b0, 32'h67808080};
                        6'd10: workload_rom = {1'b0, 32'h00000000};
                        6'd11: workload_rom = {1'b0, 32'h40000000};
                        6'd12: workload_rom = {1'b0, 32'h00F00140};
                        6'd13: workload_rom = {1'b0, 32'h600000FF};
                        6'd14: workload_rom = {1'b0, 32'h00000001};
                        6'd15: workload_rom = {1'b0, 32'h00F00140};
                        default: ;
                    endcase
                end
                default: begin // 11 or 13: draw(0), draw(9), draw(8), draw(8), draw(1)
                    op = (idx >= 6'd18) ? 3'd4 :
                         (idx >= 6'd13) ? 3'd3 :
                         (idx >= 6'd8)  ? 3'd2 :
                         (idx >= 6'd3)  ? 3'd1 : 3'd0;
                    step = (op == 3'd0) ? idx[2:0] :
                           (op == 3'd1) ? (idx[2:0] - 3'd3) :
                           (op == 3'd2) ? (idx[3:0] - 4'd8) :
                           (op == 3'd3) ? (idx[4:0] - 5'd13) : (idx[4:0] - 5'd18);
                    case (op)
                        3'd0: case (step)
                            3'd0: workload_rom = {1'b0, 32'h020000FF};
                            3'd1: workload_rom = {1'b0, 32'h00000000};
                            default: workload_rom = {1'b0, 32'h00F00140};
                        endcase
                        3'd1: case (step)
                            3'd0: workload_rom = {1'b0, (wmode == 4'd13) ? 32'hE1000408 : 32'hE1000008};
                            3'd1: workload_rom = {1'b0, 32'h65808080};
                            3'd2: workload_rom = {1'b0, 32'h00000000};
                            3'd3: workload_rom = {1'b0, 32'h40000000};
                            default: workload_rom = {1'b0, 32'h00F00140};
                        endcase
                        3'd2, 3'd3: case (step)
                            3'd0: workload_rom = {1'b0, (wmode == 4'd13) ? 32'hE1000508 : 32'hE1000108};
                            3'd1: workload_rom = {1'b0, 32'h67808080};
                            3'd2: workload_rom = {1'b0, 32'h00000000};
                            3'd3: workload_rom = {1'b0, 32'h40000000};
                            default: workload_rom = {1'b0, 32'h00F00140};
                        endcase
                        default: case (step) // draw(1): VRAM2VRAM copy
                            3'd0: workload_rom = {1'b0, 32'h80000000};
                            3'd1: workload_rom = {1'b0, 32'h00000000};
                            3'd2: workload_rom = {1'b0, 32'h01000000};
                            default: workload_rom = {1'b0, 32'h00F00140};
                        endcase
                    endcase
                end
            endcase
        end
    endfunction

    function automatic [15:0] clut_entry(input [3:0] k);
        case (k)
            4'd0:  clut_entry = 16'h0000;
            4'd1:  clut_entry = 16'h001F;
            4'd2:  clut_entry = 16'h03E0;
            4'd3:  clut_entry = 16'h7C00;
            4'd4:  clut_entry = 16'h7FFF;
            4'd5:  clut_entry = 16'h03FF;
            4'd6:  clut_entry = 16'h7C1F;
            4'd7:  clut_entry = 16'h7FE0;
            4'd8:  clut_entry = 16'h4210;
            4'd9:  clut_entry = 16'h2108;
            4'd10: clut_entry = 16'h1084;
            4'd11: clut_entry = 16'h6318;
            4'd12: clut_entry = 16'h0200;
            4'd13: clut_entry = 16'h0010;
            4'd14: clut_entry = 16'h4000;
            default: clut_entry = 16'h5AD6;
        endcase
    endfunction

    function automatic [31:0] cpu2vram_word(input [1:0] region, input [7:0] widx);
        reg [15:0] p0, p1;
        reg [4:0]  x0, x1, y;
        begin
            if (region == 2'd0) begin
                // CLUT 16x1 (8 words)
                p0 = clut_entry({widx[2:0], 1'b0});
                p1 = clut_entry({widx[2:0], 1'b1});
                cpu2vram_word = {p1, p0};
            end else if (region == 2'd1) begin
                // 4-bit texture 16x16px (4x16 halfwords -> 32 words)
                y = {1'b0, widx[4:1]};
                if (widx[0] == 1'b0) begin
                    p0 = {y[3:0] ^ 4'd3, y[3:0] ^ 4'd2, y[3:0] ^ 4'd1, y[3:0] ^ 4'd0};
                    p1 = {y[3:0] ^ 4'd7, y[3:0] ^ 4'd6, y[3:0] ^ 4'd5, y[3:0] ^ 4'd4};
                end else begin
                    p0 = {y[3:0] ^ 4'd11, y[3:0] ^ 4'd10, y[3:0] ^ 4'd9, y[3:0] ^ 4'd8};
                    p1 = {y[3:0] ^ 4'd15, y[3:0] ^ 4'd14, y[3:0] ^ 4'd13, y[3:0] ^ 4'd12};
                end
                cpu2vram_word = {p1, p0};
            end else begin
                // 15-bit texture 16x16 (128 words)
                y  = {1'b0, widx[6:3]};
                x0 = {widx[2:0], 2'b00};
                x1 = {widx[2:0], 2'b01};
                p0 = {(x0[0] ^ y[0]), (x0[3:0] + y[3:0]), 1'b0, y[3:0], 1'b0, x0[3:0], 1'b1};
                p1 = {(x1[0] ^ y[0]), (x1[3:0] + y[3:0]), 1'b0, y[3:0], 1'b0, x1[3:0], 1'b1};
                cpu2vram_word = {p1, p0};
            end
        end
    endfunction

    function automatic [31:0] crc32_step(input [31:0] crc, input [31:0] data);
        integer b;
        reg [31:0] c;
        begin
            c = crc;
            for (b = 0; b < 32; b = b + 1) begin
                if ((c[0] ^ data[b]) == 1'b1)
                    c = (c >> 1) ^ 32'hEDB88320;
                else
                    c = (c >> 1);
            end
            crc32_step = c;
        end
    endfunction

    localparam [4:0]
        S_IDLE         = 5'd0,
        S_PRE_SETUP    = 5'd1,
        S_C2V_HDR      = 5'd2,
        S_C2V_DATA     = 5'd3,
        S_DRAIN        = 5'd4,
        S_VID_CFG      = 5'd5,
        S_WARMUP       = 5'd6,
        S_PRE_DRAW13   = 5'd7,
        S_CMD_SEND     = 5'd8,
        S_CMD_WAIT     = 5'd9,
        S_PARTIAL_CMD  = 5'd10,
        S_PARTIAL_SETTLE = 5'd11,
        S_PARTIAL_RD   = 5'd12,
        S_PARTIAL_ACK  = 5'd13,
        S_PARTIAL_WAIT = 5'd14,
        S_CRC_CMD      = 5'd15,
        S_CRC_SETTLE   = 5'd16,
        S_CRC_RD       = 5'd17,
        S_CRC_ACK      = 5'd18,
        S_CRC_WAIT     = 5'd19,
        S_DONE         = 5'd20;

    reg [4:0]  state, next_after_drain;
    reg [6:0]  idx;
    reg [1:0]  c2v_reg;
    reg [7:0]  c2v_len;
    reg [3:0]  wait_cnt;
    reg [2:0]  vid_step;
    reg [1:0]  vblank_cnt;
    reg        prev_vblank;
    reg [10:0] rd_rem;
    reg [1:0]  p_idx;
    reg [31:0] crc_reg;
    reg        pace;

    wire is_integrity = (mode == 4'd0);
    wire [5:0] w_end = (mode == 4'd7)  ? 6'd5 :
                       (mode == 4'd10) ? 6'd16 : 6'd22;

    always @(posedge clk1x) begin
        if (rst1x) begin
            state            <= S_IDLE;
            next_after_drain <= S_IDLE;
            bus_addr         <= 4'd0;
            bus_read         <= 1'b0;
            bus_write        <= 1'b0;
            bus_data_write   <= 32'd0;
            video_enable     <= 1'b0;
            measuring        <= 1'b0;
            done             <= 1'b0;
            draw_cycles      <= 32'd0;
            fields_crossed   <= 8'd0;
            crc32_out        <= 32'd0;
            readback_w0      <= 32'd0;
            readback_w1      <= 32'd0;
            readback_w2      <= 32'd0;
            idx              <= 7'd0;
            c2v_reg          <= 2'd0;
            c2v_len          <= 8'd0;
            wait_cnt         <= 4'd0;
            vid_step         <= 3'd0;
            vblank_cnt       <= 2'd0;
            prev_vblank      <= 1'b0;
            rd_rem           <= 11'd0;
            p_idx            <= 2'd0;
            crc_reg          <= 32'hFFFFFFFF;
            pace             <= 1'b0;
        end else begin
            bus_write <= 1'b0;
            bus_read  <= 1'b0;
            prev_vblank <= irq_vblank;
            pace <= ~pace;

            if (measuring) begin
                // Count 2x cycles (2 per clk1x cycle)
                draw_cycles <= draw_cycles + 32'd2;
                if (!prev_vblank && irq_vblank) begin
                    fields_crossed <= fields_crossed + 8'd1;
                end
            end

            case (state)
                S_IDLE: begin
                    if (start) begin
                        done           <= 1'b0;
                        draw_cycles    <= 32'd0;
                        fields_crossed <= 8'd0;
                        crc_reg        <= 32'hFFFFFFFF;
                        video_enable   <= 1'b0;
                        measuring      <= 1'b0;
                        pace           <= 1'b0;
                        idx            <= 7'd0;
                        state          <= S_PRE_SETUP;
                    end
                end

                // First 12 words of integrity_rom (reset, display off, draw area, fills)
                S_PRE_SETUP: begin
                    if (!pace) begin
                        bus_addr       <= integrity_rom(idx)[32] ? 4'd4 : 4'd0;
                        bus_data_write <= integrity_rom(idx)[31:0];
                        bus_write      <= 1'b1;
                        if (idx == 7'd11) begin
                            wait_cnt         <= 4'd15;
                            c2v_reg          <= 2'd0;
                            idx              <= 7'd0;
                            state            <= S_DRAIN;
                            next_after_drain <= S_C2V_HDR;
                        end else begin
                            idx <= idx + 7'd1;
                        end
                    end
                end

                S_C2V_HDR: begin
                    if (!pace) begin
                        bus_addr  <= 4'd0;
                        bus_write <= 1'b1;
                        if (idx == 7'd0) begin
                            bus_data_write <= 32'hA0000000;
                            idx <= 7'd1;
                        end else if (idx == 7'd1) begin
                            if (c2v_reg == 2'd0)      bus_data_write <= 32'h01000000; // (0,256)
                            else if (c2v_reg == 2'd1) bus_data_write <= 32'h01010000; // (0,257)
                            else                      bus_data_write <= 32'h01000040; // (64,256)
                            idx <= 7'd2;
                        end else begin
                            if (c2v_reg == 2'd0) begin
                                bus_data_write <= 32'h00010010; // 16x1
                                c2v_len        <= 8'd8;
                            end else if (c2v_reg == 2'd1) begin
                                bus_data_write <= 32'h00100004; // 4x16 halfwords (16x16 4-bit)
                                c2v_len        <= 8'd32;
                            end else begin
                                bus_data_write <= 32'h00100010; // 16x16 15-bit
                                c2v_len        <= 8'd128;
                            end
                            idx   <= 7'd0;
                            state <= S_C2V_DATA;
                        end
                    end
                end

                S_C2V_DATA: begin
                    if (!pace) begin
                        bus_addr       <= 4'd0;
                        bus_data_write <= cpu2vram_word(c2v_reg, {1'b0, idx});
                        bus_write      <= 1'b1;
                        if (idx == (c2v_len[6:0] - 7'd1)) begin
                            wait_cnt <= 4'd15;
                            state    <= S_DRAIN;
                            if (c2v_reg != 2'd2) begin
                                c2v_reg          <= c2v_reg + 2'd1;
                                idx              <= 7'd0;
                                next_after_drain <= S_C2V_HDR;
                            end else if (is_integrity) begin
                                idx              <= 7'd12;
                                next_after_drain <= S_CMD_SEND;
                            end else if (mode >= 4'd10) begin
                                vid_step         <= 3'd0;
                                next_after_drain <= S_VID_CFG;
                            end else begin
                                idx              <= 7'd0;
                                next_after_drain <= S_CMD_SEND;
                            end
                        end else begin
                            idx <= idx + 7'd1;
                        end
                    end
                end

                S_DRAIN: begin
                    if (wait_cnt != 4'd0) begin
                        wait_cnt <= wait_cnt - 4'd1;
                    end else if (gpu_idle && bridge_drained) begin
                        if (next_after_drain == S_CMD_SEND && !is_integrity && mode == 4'd7) begin
                            measuring <= 1'b1;
                        end
                        state <= next_after_drain;
                    end
                end

                S_VID_CFG: begin
                    if (!pace) begin
                        bus_addr  <= 4'd4;
                        bus_write <= 1'b1;
                        case (vid_step)
                            3'd0: bus_data_write <= (mode == 4'd11 || mode == 4'd13) ? 32'h08000037 : 32'h08000001;
                            3'd1: bus_data_write <= 32'h06C60260;
                            3'd2: bus_data_write <= 32'h07040010;
                            default: bus_data_write <= 32'h03000000;
                        endcase
                        if (vid_step == 3'd3) begin
                            video_enable <= 1'b1;
                            vblank_cnt   <= 2'd0;
                            state        <= S_WARMUP;
                        end else begin
                            vid_step <= vid_step + 3'd1;
                        end
                    end
                end

                S_WARMUP: begin
                    if (!prev_vblank && irq_vblank) begin
                        if (vblank_cnt == 2'd1) begin
                            idx       <= 7'd0;
                            measuring <= 1'b1;
                            if (mode == 4'd13) state <= S_PRE_DRAW13;
                            else state <= S_CMD_SEND;
                        end else begin
                            vblank_cnt <= vblank_cnt + 2'd1;
                        end
                    end
                end

                S_PRE_DRAW13: begin
                    if (!pace) begin
                        bus_addr       <= 4'd0;
                        bus_data_write <= 32'hE1000400;
                        bus_write      <= 1'b1;
                        state          <= S_CMD_SEND;
                    end
                end

                S_CMD_SEND: begin
                    if (!pace) begin
                        if (is_integrity) begin
                            bus_addr       <= integrity_rom(idx)[32] ? 4'd4 : 4'd0;
                            bus_data_write <= integrity_rom(idx)[31:0];
                            bus_write      <= 1'b1;
                            if (idx == 7'd15 || idx == 7'd18 || idx == 7'd22 ||
                                idx == 7'd27 || idx == 7'd32 || idx == 7'd36) begin
                                wait_cnt <= 4'd15;
                                state    <= S_CMD_WAIT;
                            end else begin
                                idx <= idx + 7'd1;
                            end
                        end else begin
                            bus_addr       <= 4'd0;
                            bus_data_write <= workload_rom(mode, idx[5:0])[31:0];
                            bus_write      <= 1'b1;
                            // Wait after each draw(op) just like gpu_probe.vhd
                            if ((mode == 4'd7  && idx == 7'd4) ||
                                (mode == 4'd10 && (idx == 7'd2 || idx == 7'd7 || idx == 7'd12 || idx == 7'd15)) ||
                                ((mode == 4'd11 || mode == 4'd13) && (idx == 7'd2 || idx == 7'd7 || idx == 7'd12 || idx == 7'd17 || idx == 7'd21))) begin
                                wait_cnt <= 4'd15;
                                state    <= S_CMD_WAIT;
                            end else begin
                                idx <= idx + 7'd1;
                            end
                        end
                    end
                end

                S_CMD_WAIT: begin
                    if (wait_cnt != 4'd0) begin
                        wait_cnt <= wait_cnt - 4'd1;
                    end else if (gpu_idle && bridge_drained) begin
                        if (is_integrity) begin
                            if (idx == 7'd36) begin
                                idx   <= 7'd0;
                                state <= S_PARTIAL_CMD;
                            end else begin
                                idx   <= idx + 7'd1;
                                state <= S_CMD_SEND;
                            end
                        end else begin
                            if (idx[5:0] == (w_end - 6'd1)) begin
                                measuring <= 1'b0;
                                idx       <= 7'd0;
                                state     <= S_CRC_CMD;
                            end else begin
                                idx   <= idx + 7'd1;
                                state <= S_CMD_SEND;
                            end
                        end
                    end
                end

                // Partial-lane GPUREAD: (1,0) 6x1 -> 3 32-bit words
                S_PARTIAL_CMD: begin
                    if (!pace) begin
                        bus_addr  <= 4'd0;
                        bus_write <= 1'b1;
                        if (idx == 7'd0) begin
                            bus_data_write <= 32'hC0000000;
                            idx <= 7'd1;
                        end else if (idx == 7'd1) begin
                            bus_data_write <= 32'h00000001; // x=1, y=0
                            idx <= 7'd2;
                        end else begin
                            bus_data_write <= 32'h00010006; // w=6, h=1
                            p_idx    <= 2'd0;
                            wait_cnt <= 4'd8;
                            state    <= S_PARTIAL_SETTLE;
                        end
                    end
                end

                S_PARTIAL_SETTLE: begin
                    if (wait_cnt != 4'd0) begin
                        wait_cnt <= wait_cnt - 4'd1;
                    end else begin
                        state <= S_PARTIAL_RD;
                    end
                end

                S_PARTIAL_RD: begin
                    bus_addr <= 4'd0;
                    bus_read <= 1'b1;
                    state    <= S_PARTIAL_ACK;
                end

                S_PARTIAL_ACK: begin
                    state <= S_PARTIAL_WAIT;
                end

                S_PARTIAL_WAIT: begin
                    if (!bus_stall) begin
                        case (p_idx)
                            2'd0: readback_w0 <= bus_data_read;
                            2'd1: readback_w1 <= bus_data_read;
                            default: readback_w2 <= bus_data_read;
                        endcase
                        if (p_idx == 2'd2) begin
                            idx   <= 7'd0;
                            state <= S_CRC_CMD;
                        end else begin
                            p_idx <= p_idx + 2'd1;
                            state <= S_PARTIAL_RD;
                        end
                    end
                end

                // Full CRC-32 GPUREAD: (0,0) 64x24 (768 words) for mode 0, or 64x32 (1024 words) for workloads
                S_CRC_CMD: begin
                    if (!pace) begin
                        bus_addr  <= 4'd0;
                        bus_write <= 1'b1;
                        if (idx == 7'd0) begin
                            bus_data_write <= 32'hC0000000;
                            idx <= 7'd1;
                        end else if (idx == 7'd1) begin
                            bus_data_write <= 32'h00000000;
                            idx <= 7'd2;
                        end else begin
                            bus_data_write <= is_integrity ? 32'h00180040 : 32'h00200040;
                            rd_rem         <= is_integrity ? 11'd768 : 11'd1024;
                            wait_cnt       <= 4'd8;
                            state          <= S_CRC_SETTLE;
                        end
                    end
                end

                S_CRC_SETTLE: begin
                    if (wait_cnt != 4'd0) begin
                        wait_cnt <= wait_cnt - 4'd1;
                    end else begin
                        state <= S_CRC_RD;
                    end
                end

                S_CRC_RD: begin
                    bus_addr <= 4'd0;
                    bus_read <= 1'b1;
                    state    <= S_CRC_ACK;
                end

                S_CRC_ACK: begin
                    state <= S_CRC_WAIT;
                end

                S_CRC_WAIT: begin
                    if (!bus_stall) begin
                        crc_reg <= crc32_step(crc_reg, bus_data_read);
                        if (rd_rem == 11'd1) begin
                            crc32_out <= ~crc32_step(crc_reg, bus_data_read);
                            done      <= 1'b1;
                            state     <= S_DONE;
                        end else begin
                            rd_rem <= rd_rem - 11'd1;
                            state  <= S_CRC_RD;
                        end
                    end
                end

                S_DONE: begin
                    done <= 1'b1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
