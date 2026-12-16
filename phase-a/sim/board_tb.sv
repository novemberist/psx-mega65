// Idealized 100 MHz / 180 degree pin wrapper. These test-only abstractions
// preserve pin directions and the clock polarity. No timing model is implied.
module board_tb (
    input wire clk, reference_i, reset_button_i,
    output wire tx, ck,
    output wire [12:0] a,
    output wire [1:0] ba,
    output wire cke, cs_n,
    output wire [2:0] command,
    output wire [1:0] dqm,
    output wire [15:0] dq_out, dq_oe,
    input wire [15:0] dq_in
);
    tri [15:0] pins;
    u44_r6 dut (
        .clk_i(clk), .reference_i(reference_i), .reset_button_i(reset_button_i),
        .uart_rxd_i(1'b1), .uart_txd_o(tx), .sdram_clk_o(ck),
        .sdram_cke_o(cke), .sdram_cs_n_o(cs_n),
        .sdram_ras_n_o(command[2]), .sdram_cas_n_o(command[1]), .sdram_we_n_o(command[0]),
        .sdram_ba_o(ba), .sdram_a_o(a),
        .sdram_dqml_o(dqm[0]), .sdram_dqmh_o(dqm[1]), .sdram_dq_io(pins)
    );
    for (genvar n=0; n<16; n=n+1) begin : monitor
        assign dq_oe[n] = ~dut.lane[n].u_dq.T;
        assign pins[n] = dq_oe[n] ? 1'bz : dq_in[n];
    end
    assign dq_out = pins;
endmodule

module IOBUF(input wire T, I, output wire O, inout wire IO);
    assign IO = T ? 1'bz : I;
    assign O = IO;
endmodule

module BUFG(input wire I, output wire O);
    assign O = I;
endmodule

module ODDR #(parameter DDR_CLK_EDGE="", INIT=0, SRTYPE="") (
    input wire C, CE, D1, D2, R, S, output wire Q
);
    assign Q = CE && !R && (S || (C ? D1 : D2));
endmodule

module MMCME2_BASE #(
    parameter BANDWIDTH="", real CLKIN1_PERIOD=0.0, integer DIVCLK_DIVIDE=1,
    real CLKFBOUT_MULT_F=1.0, real CLKOUT0_DIVIDE_F=1.0, integer CLKOUT1_DIVIDE=1,
    real CLKOUT1_PHASE=0.0, STARTUP_WAIT=""
) (
    input wire CLKIN1, CLKFBIN, PWRDWN, RST,
    output wire CLKFBOUT, CLKFBOUTB, CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B,
                CLKOUT2, CLKOUT2B, CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6, LOCKED
);
    initial begin
        if (CLKIN1_PERIOD != 10.0 || CLKOUT1_PHASE != 180.0 ||
            CLKFBOUT_MULT_F != DIVCLK_DIVIDE * CLKOUT0_DIVIDE_F ||
            CLKFBOUT_MULT_F != DIVCLK_DIVIDE * CLKOUT1_DIVIDE) $fatal(1, "Unsupported MMCM");
    end
    assign CLKFBOUT = CLKIN1;
    assign CLKOUT0 = CLKIN1;
    assign CLKOUT1 = !CLKIN1;
    assign LOCKED = !RST && !PWRDWN;
endmodule
