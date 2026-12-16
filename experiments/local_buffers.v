// Out-of-context feasibility probes. Port names refer to psx_mister.
// The existing spu_ram serves 0x00000..0x00fff and 0x70000..0x7ffff locally.
// Leave the first 4 KiB unused so that the seven banks have identical decoding.
module spu_local (
    input clk1x, reset,
    input [18:0] spuram_Adr,
    input [31:0] spuram_dataWrite,
    input [3:0] spuram_be,
    input spuram_rnw, spuram_ena,
    output [31:0] spuram_dataRead,
    output reg spuram_done
);
    wire [15:0] result [0:6];
    reg [2:0] selected;
    wire accept = spuram_ena && !reset && spuram_Adr[18:16] != 7 &&
                  spuram_Adr >= 19'h01000 && !spuram_Adr[0] && spuram_be == 4'b0011;
    genvar i;
    for (i = 0; i < 7; i=i+1) begin: bank
        (* ram_style="block" *) reg [15:0] data [0:32767];
        reg [15:0] value;
        always @(posedge clk1x) begin
            if (accept && spuram_Adr[18:16] == i) begin
                if (!spuram_rnw) data[spuram_Adr[15:1]] <= spuram_dataWrite[15:0];
                value <= data[spuram_Adr[15:1]];
            end
        end
        assign result[i] = value;
    end
    always @(posedge clk1x) begin
        selected <= spuram_Adr[18:16];
        spuram_done <= accept;
    end
    assign spuram_dataRead = {16'd0, result[selected]};
endmodule

// Payload storage and replay only. The DMA owns wr_word (absolute, 0..37631).
// A separate tag/ownership protocol must cross clock domains, publish a full
// slot in clk1x and prevent writes to it until replay is complete.
// A hit denotes a matching (disc generation, absolute frame), stable at start.
module cd_local (
    input dma_clk, dma_write,
    input [15:0] wr_word, wr_data,
    input clk1x, reset,
    input cd_hps_req, hit,
    input [4:0] slot,
    output reg cd_hps_ack, cd_hps_write,
    output reg [15:0] cd_hps_data
);
    localparam IDLE=0, SEND=1, DRAIN=2, RELEASE=3;
    reg [1:0] state;
    reg [10:0] index;
    reg [15:0] pointer;
    wire [15:0] first = slot * 16'd1176;
    wire [15:0] address = state == IDLE ? first : pointer;
    wire [15:0] result [0:18];
    reg [4:0] selected;
    wire start = state == IDLE && cd_hps_req && hit;
    wire fetch = !reset && (start || (state == SEND && index < 1175));
    genvar j;
    for (j = 0; j < 19; j=j+1) begin: page
        (* ram_style="block" *) reg [15:0] data [0:2047];
        reg [15:0] value;
        always @(posedge dma_clk) begin
            if (dma_write && wr_word < 37632 && wr_word[15:11] == j)
                data[wr_word[10:0]] <= wr_data;
        end
        always @(posedge clk1x) begin
            if (fetch && address[15:11] == j) value <= data[address[10:0]];
        end
        assign result[j] = value;
    end
    always @(posedge clk1x) begin
        selected <= address[15:11];
        cd_hps_write <= 0;
        if (reset) begin
            state <= IDLE;
            cd_hps_ack <= 0;
            cd_hps_data <= 0;
            index <= 0;
            pointer <= 0;
        end else case (state)
            IDLE: if (start) begin
                cd_hps_ack <= 1;
                index <= 0;
                pointer <= first + 1;
                state <= SEND;
            end
            SEND: begin
                cd_hps_write <= 1;
                cd_hps_data <= result[selected];
                pointer <= pointer + 1;
                index <= index + 1;
                if (index == 1175) state <= DRAIN;
            end
            DRAIN: begin
                cd_hps_ack <= 0;
                state <= RELEASE;
            end
            RELEASE: if (!cd_hps_req) state <= IDLE;
        endcase
    end
endmodule
