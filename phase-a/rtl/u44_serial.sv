// 115200 baud 8N1. Boot runs integrity automatically. A burst contains
// 320 x uint64 LE, sequence uint32 LE, then CRC-32/ISO-HDLC over both.
// Repeat completed reports while idle so a late receiver can synchronize.
module u44_serial #(
    parameter integer MHZ = 100,
    parameter integer BIT_TICKS = (MHZ * 1000000 + 57600) / 115200,
    parameter integer IDLE_TICKS = MHZ * 1000000
) (
    input  wire clk, rst,
    input  wire rx,
    output wire tx,
    output reg go,
    output reg [2:0] mode,
    input  wire busy, finished,
    output wire [8:0] select_word,
    input  wire [63:0] result
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] rx_pipe;
    reg [10:0] rx_wait;
    reg [3:0] rx_pos;
    reg [7:0] rx_byte;
    reg rx_strobe;
    always @(posedge clk) begin
        rx_pipe <= {rx_pipe[0], rx};
        rx_strobe <= 0;
        if (rst) begin
            rx_pos <= 0;
            rx_wait <= 0;
            rx_byte <= 0;
        end else if (rx_pos == 0) begin
            if (!rx_pipe[1]) begin
                rx_wait <= 11'(BIT_TICKS/2-1);
                rx_pos <= 1;
            end
        end else if (rx_wait != 0) rx_wait <= rx_wait - 1'b1;
        else begin
            rx_wait <= 11'(BIT_TICKS-1);
            if (rx_pos == 1) rx_pos <= rx_pipe[1] ? 0 : 2;
            else if (rx_pos == 10) begin
                rx_strobe <= rx_pipe[1];
                rx_pos <= 0;
            end else begin
                rx_byte <= {rx_pipe[1], rx_byte[7:1]};
                rx_pos <= rx_pos + 1'b1;
            end
        end
    end

    function automatic [31:0] crc_byte(input [31:0] previous, input [7:0] octet);
        reg [31:0] value;
        integer bit_no;
        begin
            value = previous ^ {24'b0, octet};
            for (bit_no=0; bit_no<8; bit_no=bit_no+1)
                value = (value >> 1) ^ (value[0] ? 32'hedb88320 : 32'd0);
            crc_byte = value;
        end
    endfunction

    reg [11:0] pos;
    reg [31:0] crc, run_id;
    reg [27:0] cooldown;
    reg [9:0] shift;
    reg [10:0] tx_wait;
    reg [3:0] tx_left;
    reg sending, boot;
    wire [8:0] word_no = pos[11:3];
    assign select_word = word_no < 64 ? word_no : word_no + 9'd192;
    wire [7:0] octet = pos < 2560 ? result[pos[2:0]*8 +: 8] :
                       pos < 2564 ? run_id[pos[1:0]*8 +: 8] : ~crc[pos[1:0]*8 +: 8];
    assign tx = shift[0];

    always @(posedge clk) begin
        if (rst) begin
            boot <= 1;
            go <= 0;
            mode <= 0;
            run_id <= 0;
            sending <= 0;
            cooldown <= 0;
            tx_left <= 0;
            tx_wait <= 0;
            pos <= 0;
            shift <= 10'h3ff;
            crc <= 32'hffff_ffff;
        end else begin
            go <= 0;
            if (tx_left != 0) begin
                if (tx_wait != 0) tx_wait <= tx_wait - 1'b1;
                else begin
                    shift <= {1'b1, shift[9:1]};
                    tx_left <= tx_left - 1'b1;
                    tx_wait <= 11'(BIT_TICKS-1);
                end
            end else if (sending) begin
                shift <= {1'b1, octet, 1'b0};
                tx_left <= 10;
                tx_wait <= 11'(BIT_TICKS-1);
                if (pos < 2564) crc <= crc_byte(crc, octet);
                if (pos == 2567) begin
                    sending <= 0;
                    cooldown <= 28'(IDLE_TICKS);
                    pos <= 0;
                end else pos <= pos + 1'b1;
            end else if (boot) begin
                boot <= 0;
                go <= 1;
            end else if (!go && !busy && finished) begin
                if (rx_strobe) begin
                    case (rx_byte)
                        "I": begin mode <= 0; go <= 1; end
                        "M": begin mode <= 1; go <= 1; end
                        "S": begin mode <= 2; go <= 1; end
                        "D": begin mode <= 3; go <= 1; end
                        "F": begin mode <= 4; go <= 1; end
                        default: ;
                    endcase
                end else if (cooldown == 0) begin
                    sending <= 1;
                    crc <= 32'hffff_ffff;
                end else cooldown <= cooldown - 1'b1;
            end
            if (go) begin
                run_id <= run_id + 1'b1;
                // Keep the address stable through the result pipeline.
                cooldown <= 8;
            end
        end
    end
endmodule
