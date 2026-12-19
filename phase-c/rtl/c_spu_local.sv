// Local 448 KiB BRAM SPU auxiliary memory for MEGA65 XC7A200T (0x01000..0x6FFFF).
// spu_ram.vhd handles 0x00000..0x00FFF (4 KiB) and 0x70000..0x7FFFF (64 KiB) internally;
// keeping bank 0's lower 4 KiB unaddressed maintains uniform 7 x 64 KiB bank decode.
module c_spu_local (
    input  wire        clk1x,
    input  wire        reset,
    input  wire [18:0] spuram_Adr,
    input  wire [31:0] spuram_dataWrite,
    input  wire [3:0]  spuram_be,
    input  wire        spuram_rnw,
    input  wire        spuram_ena,
    output wire [31:0] spuram_dataRead,
    output reg         spuram_done
);
    wire _unused_spuram = &{1'b0, spuram_dataWrite[31:16]};
    wire [15:0] bank_q [0:6];
    reg  [2:0]  sel_bank;

    wire accept = spuram_ena && !reset &&
                  (spuram_Adr[18:16] != 3'd7) &&
                  (spuram_Adr >= 19'h01000) &&
                  !spuram_Adr[0] &&
                  (spuram_be == 4'b0011);

    genvar i;
    generate
        for (i = 0; i < 7; i = i + 1) begin : bank
            (* ram_style = "block" *) reg [15:0] data [0:32767];
            reg [15:0] value;
            always @(posedge clk1x) begin
                if (accept && (spuram_Adr[18:16] == i[2:0])) begin
                    if (!spuram_rnw) begin
                        data[spuram_Adr[15:1]] <= spuram_dataWrite[15:0];
                    end
                    value <= data[spuram_Adr[15:1]];
                end
            end
            assign bank_q[i] = value;
        end
    endgenerate

    always @(posedge clk1x) begin
        if (reset) begin
            sel_bank    <= 3'd0;
            spuram_done <= 1'b0;
        end else begin
            sel_bank    <= spuram_Adr[18:16];
            spuram_done <= accept;
        end
    end

    assign spuram_dataRead = (sel_bank < 3'd7) ? {16'd0, bank_q[sel_bank]} : 32'd0;
endmodule
