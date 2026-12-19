module d1_audio_tb (
    // Port A: synchronous 12.288 MHz FIR exact-vector check
    input  wire        fir_clk,
    input  wire        fir_reset,
    input  wire        fir_tick,
    input  wire [31:0] fir_pcm_in,
    input  wire        fir_available,
    output wire        fir_pop,
    output wire [31:0] fir_pcm_out,
    output wire        fir_valid,
    output wire        fir_busy,
    output wire        fir_fault,

    // Port B: dual-clock full audio path check (clk1x <-> clk_aud)
    input  wire        clk1x,
    input  wire        rst_1x,
    input  wire        core_paused,
    input  wire [15:0] sound_left,
    input  wire [15:0] sound_right,
    input  wire        clk_aud,
    input  wire        rst_aud,
    output wire [15:0] aud_left,
    output wire [15:0] aud_right,
    output wire        aud_valid,
    output wire [31:0] underrun_cnt,
    output wire [31:0] overrun_cnt,
    output wire [6:0]  fifo_level,
    output wire        active
);
    d1_audio_fir #(
        .TAPS(112),
        .COEFF_FILE("phase-d/rtl/audio_coeff_112.hex")
    ) u_fir_exact (
        .clk      (fir_clk),
        .reset    (fir_reset),
        .tick     (fir_tick),
        .pcm_in   (fir_pcm_in),
        .available(fir_available),
        .pop      (fir_pop),
        .pcm_out  (fir_pcm_out),
        .valid    (fir_valid),
        .busy     (fir_busy),
        .fault    (fir_fault)
    );

    d1_audio_path #(
        .TAPS(112),
        .COEFF_FILE("phase-d/rtl/audio_coeff_112.hex")
    ) u_path (
        .clk1x            (clk1x),
        .rst_1x           (rst_1x),
        .core_paused      (core_paused),
        .sound_left       (sound_left),
        .sound_right      (sound_right),
        .sample_strobe_en (1'b0),
        .sample_strobe_ext(1'b0),
        .clk_aud          (clk_aud),
        .rst_aud          (rst_aud),
        .aud_left         (aud_left),
        .aud_right        (aud_right),
        .aud_valid        (aud_valid),
        .underrun_cnt     (underrun_cnt),
        .overrun_cnt      (overrun_cnt),
        .fifo_level       (fifo_level),
        .active           (active)
    );
endmodule
