// Dual-clock PSX audio path: clk1x (33.8688 MHz / 44.1 kHz) -> b2_async_fifo -> d1_audio_fir -> clk_aud (12.288 MHz / 48 kHz).
// Includes prefill startup gating and watermark-based crystal-ppm drift absorption.
module d1_audio_path #(
    parameter integer TAPS = 112,
    parameter         COEFF_FILE = "audio_coeff_112.hex"
) (
    input  wire        clk1x,
    input  wire        rst_1x,
    input  wire        core_paused,
    input  wire [15:0] sound_left,
    input  wire [15:0] sound_right,
    input  wire        sample_strobe_en,
    input  wire        sample_strobe_ext,

    input  wire        clk_aud,
    input  wire        rst_aud,
    output reg  [15:0] aud_left,
    output reg  [15:0] aud_right,
    output reg         aud_valid,
    output reg  [31:0] underrun_cnt,
    output reg  [31:0] overrun_cnt,
    output wire [6:0]  fifo_level,
    output reg         active
);
    localparam integer PREFILL_SAMPLES = 16;

    // ------------------------------------------------------------------------
    // clk1x (33.8688 MHz) domain: 44.1 kHz strobe (/768) + high-watermark drop
    // ------------------------------------------------------------------------
    reg [9:0]  div44k_cnt;
    reg [31:0] push_data;
    reg        push_en;
    (* DONT_TOUCH = "TRUE" *) reg push_tog_1x;
    (* DONT_TOUCH = "TRUE" *) reg overrun_tog_1x;
    (* DONT_TOUCH = "TRUE" *) reg paused_1x;
    reg [2:0] rst1x_stretch_cnt;
    (* DONT_TOUCH = "TRUE" *) reg rst1x_aud_req;

    wire        fifo_w_full;
    wire        fifo_w_almost_full;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [6:0]  fifo_w_used;
    wire        fifo_w_empty;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [31:0] fifo_r_data;
    wire        fifo_r_empty;
    wire        fifo_r_en;

    // Plain synchronous reset FFs (no async preset/clear) avoid REQP-1839/1840 on FIR BRAMs; INIT=1 covers cycle-0 GSR (L1)
    /* verilator lint_off PROCASSINIT */
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg rst1x_aud_s1 = 1'b1, rst1x_aud_s2 = 1'b1;
    (* DONT_TOUCH = "TRUE" *) reg aud_local_rst_q = 1'b1;
    (* DONT_TOUCH = "TRUE" *) reg rst_aud_req_q   = 1'b1;
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk_aud) begin
        if (rst_aud) begin
            rst1x_aud_s1 <= 1'b1;
            rst1x_aud_s2 <= 1'b1;
        end else begin
            rst1x_aud_s1 <= rst1x_aud_req;
            rst1x_aud_s2 <= rst1x_aud_s1;
        end
        rst_aud_req_q   <= rst_aud;
        aud_local_rst_q <= rst_aud || rst1x_aud_s2;
    end
    wire aud_local_rst = aud_local_rst_q;

    // Symmetric clk_aud -> clk1x reset propagation so isolated audio reset resets FIFO write pointer
    /* verilator lint_off PROCASSINIT */
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg aud_rst_1x_s1 = 1'b1, aud_rst_1x_s2 = 1'b1;
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk1x) begin
        {aud_rst_1x_s2, aud_rst_1x_s1} <= {aud_rst_1x_s1, rst_aud_req_q};
    end
    wire w_local_rst = rst_1x || aud_rst_1x_s2;

    wire strobe_44k = sample_strobe_en ? sample_strobe_ext : (div44k_cnt == 10'd767);

    // The SPU sample counter stops while the core is paused, the divider does not. Re-centre the strobe
    // half a sample after each output change so it never drifts into the L/R update window.
    reg  [31:0] sound_prev;
    wire        sound_changed = ({sound_left, sound_right} != sound_prev);

    always @(posedge clk1x) begin
        push_en <= 1'b0;
        if (rst_1x) begin
            rst1x_stretch_cnt <= 3'd5;
            rst1x_aud_req     <= 1'b1;
        end else if (rst1x_stretch_cnt != 3'd0) begin
            rst1x_stretch_cnt <= rst1x_stretch_cnt - 3'd1;
            rst1x_aud_req     <= 1'b1;
        end else begin
            rst1x_aud_req     <= 1'b0;
        end

        if (w_local_rst) begin
            div44k_cnt     <= 10'd0;
            sound_prev     <= 32'd0;
            push_data      <= 32'd0;
            push_tog_1x    <= 1'b0;
            overrun_tog_1x <= 1'b0;
            paused_1x      <= 1'b0;
        end else begin
            paused_1x  <= core_paused;
            sound_prev <= {sound_left, sound_right};
            div44k_cnt <= sound_changed ? 10'd384 :
                          (div44k_cnt == 10'd767) ? 10'd0 : (div44k_cnt + 10'd1);
            if (strobe_44k && !core_paused) begin
                if (!fifo_w_full && !fifo_w_almost_full) begin
                    push_en     <= 1'b1;
                    push_data   <= {sound_left, sound_right};
                    push_tog_1x <= ~push_tog_1x;
                end else begin
                    overrun_tog_1x <= ~overrun_tog_1x;
                end
            end
        end
    end

    b2_async_fifo #(
        .WIDTH(32),
        .DEPTH_LOG2(6),
        .ALMOST_FULL_MARGIN(8),
        .REG_OUT(1)
    ) u_aud_fifo (
        .w_clk        (clk1x),
        .w_rst        (w_local_rst),
        .w_en         (push_en),
        .w_data       (push_data),
        .w_full       (fifo_w_full),
        .w_almost_full(fifo_w_almost_full),
        .w_empty      (fifo_w_empty),
        .w_used       (fifo_w_used),
        .r_clk        (clk_aud),
        .r_rst        (aud_local_rst),
        .r_en         (fifo_r_en),
        .r_data       (fifo_r_data),
        .r_empty      (fifo_r_empty)
    );

    // ------------------------------------------------------------------------
    // clk_aud (12.288 MHz) domain: 48 kHz tick (/256), level tracking & FIR
    // ------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg push_s1, push_s2;
    reg push_d;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg overrun_s1, overrun_s2;
    reg overrun_d;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg paused_s1, paused_s2;

    reg [7:0]  div48k_cnt;
    reg [6:0]  r_level;
    reg [31:0] last_pcm;
    reg        prefill_done;

    wire push_pulse    = (push_s2 ^ push_d);
    wire overrun_pulse = (overrun_s2 ^ overrun_d);
    wire tick_48k      = (div48k_cnt == 8'd255);

    wire        fir_pop;
    wire [31:0] fir_pcm_out;
    wire        fir_valid;
    wire        fir_fault;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        fir_busy;
    /* verilator lint_on UNUSEDSIGNAL */
    wire        fir_tick = tick_48k && prefill_done;

    assign fifo_r_en  = fir_pop && !fifo_r_empty;
    assign fifo_level = r_level;

    d1_audio_fir #(
        .TAPS(TAPS),
        .COEFF_FILE(COEFF_FILE)
    ) u_fir (
        .clk      (clk_aud),
        .reset    (aud_local_rst),
        .tick     (fir_tick),
        .pcm_in   (fifo_r_empty ? last_pcm : fifo_r_data),
        .available(1'b1),
        .pop      (fir_pop),
        .pcm_out  (fir_pcm_out),
        .valid    (fir_valid),
        .busy     (fir_busy),
        .fault    (fir_fault)
    );

    always @(posedge clk_aud) begin
        aud_valid <= 1'b0;
        if (aud_local_rst) begin
            push_s1      <= 1'b0;
            push_s2      <= 1'b0;
            push_d       <= 1'b0;
            overrun_s1   <= 1'b0;
            overrun_s2   <= 1'b0;
            overrun_d    <= 1'b0;
            paused_s1    <= 1'b0;
            paused_s2    <= 1'b0;
            div48k_cnt   <= 8'd0;
            r_level      <= 7'd0;
            last_pcm     <= 32'd0;
            prefill_done <= 1'b0;
            active       <= 1'b0;
            aud_left     <= 16'd0;
            aud_right    <= 16'd0;
            underrun_cnt <= 32'd0;
            overrun_cnt  <= 32'd0;
        end else begin
            push_s1    <= push_tog_1x;
            push_s2    <= push_s1;
            push_d     <= push_s2;

            overrun_s1 <= overrun_tog_1x;
            overrun_s2 <= overrun_s1;
            overrun_d  <= overrun_s2;

            paused_s1  <= paused_1x;
            paused_s2  <= paused_s1;

            div48k_cnt <= div48k_cnt + 8'd1;

            if (overrun_pulse) begin
                overrun_cnt <= overrun_cnt + 32'd1;
            end

            case ({push_pulse, fifo_r_en})
                2'b10: if (r_level < 7'd64) r_level <= r_level + 7'd1;
                2'b01: if (r_level > 7'd0)  r_level <= r_level - 7'd1;
                default: ;
            endcase

            if (fifo_r_en) begin
                last_pcm <= fifo_r_data;
            end

            if (paused_s2) begin
                prefill_done <= 1'b0;
            end else if (!prefill_done && (r_level >= PREFILL_SAMPLES[6:0])) begin
                prefill_done <= 1'b1;
                active       <= 1'b1;
            end

            if ((fir_pop && fifo_r_empty && !paused_s2) || fir_fault) begin
                underrun_cnt <= underrun_cnt + 32'd1;
            end

            if (fir_valid) begin
                aud_left  <= fir_pcm_out[31:16];
                aud_right <= fir_pcm_out[15:0];
                aud_valid <= 1'b1;
            end else if (tick_48k && !prefill_done) begin
                // Hold the last level (as the SPU output itself does); jumping to 0 would click on every pause.
                aud_valid <= 1'b1;
            end
        end
    end
endmodule
