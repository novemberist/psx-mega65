// Ideal golden 1 MiB storing VRAM model (clk2x) matching the B1 GPU VRAM protocol.
`timescale 1ns/1ps
module vram_ideal (
    input  wire        clk2x,
    input  wire        rst2x,
    input  wire        vram_rd,
    input  wire        vram_we,
    input  wire [27:0] vram_addr,
    input  wire [7:0]  vram_burstcnt,
    input  wire [7:0]  vram_be,
    input  wire [63:0] vram_din,
    output wire        vram_busy,
    output reg  [63:0] vram_dout,
    output reg         vram_dout_ready,
    output wire        bridge_drained
);
    reg [63:0] mem [0:131071];
    integer i;
    initial begin
        for (i = 0; i < 131072; i = i + 1) begin
            mem[i] = 64'd0;
        end
    end

    reg        reading;
    reg [19:3] rd_addr;
    reg [7:0]  rd_rem;

    assign vram_busy = reading;
    assign bridge_drained = !reading && !vram_dout_ready && !vram_we && !vram_rd;

    always @(posedge clk2x) begin
        if (rst2x) begin
            reading         <= 1'b0;
            rd_addr         <= 17'd0;
            rd_rem          <= 8'd0;
            vram_dout       <= 64'd0;
            vram_dout_ready <= 1'b0;
        end else begin
            vram_dout_ready <= 1'b0;
            if (reading) begin
                vram_dout       <= mem[rd_addr];
                vram_dout_ready <= 1'b1;
                if (rd_rem == 8'd1) begin
                    reading <= 1'b0;
                end else begin
                    rd_addr <= rd_addr + 17'd1;
                    rd_rem  <= rd_rem - 8'd1;
                end
            end else if (vram_we) begin
                for (i = 0; i < 8; i = i + 1) begin
                    if (vram_be[i]) begin
                        mem[vram_addr[19:3]][i*8 +: 8] <= vram_din[i*8 +: 8];
                    end
                end
            end else if (vram_rd) begin
                reading <= 1'b1;
                rd_addr <= vram_addr[19:3];
                rd_rem  <= vram_burstcnt;
            end
        end
    end
endmodule
