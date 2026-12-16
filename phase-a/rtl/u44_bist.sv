// Separate write/read sweeps expose address aliases across banks.
// FAST is reserved for simulation and still crosses both ends of each bank.
module u44_bist #(
    parameter integer FAST = 0
) (
    input  wire clk,
    input  wire rst,
    input  wire go,
    input  wire inject,
    input  wire load_after,
    input  wire accept,
    output wire valid,
    output reg  write,
    output reg  [22:0] index,
    output reg  [63:0] data,
    output reg  [7:0]  enables,
    output reg  [3:0]  step
);
    `include "pattern.svh"
    localparam [3:0] IDLE=0, KNOWN_W=1, KNOWN_R=2, BASE=3, MASK=4, CHECK=5,
                     FILL=6, VERIFY=7, PREFILL=8;
    localparam [63:0] KNOWN = 64'h0123_4567_89ab_cdef;
    localparam [63:0] BACKGROUND = 64'h5aa5_3cc3_f00f_9669;
    reg [1:0] pass;
    reg [22:0] ptr;
    reg [9:0] trial;
    wire [22:0] position = (FAST != 0) ?
        {ptr[11:10], {12{ptr[9]}}, ptr[8:0]} : ptr;
    wire [31:0] address = {6'b0, position, 3'b0};
    wire last = (FAST != 0) ? ptr == 4095 : &ptr;
    assign valid = step != IDLE;

    always @* begin
        index = 23'h03ffff; // Last aligned word of the 2 MiB CPU window
        data = KNOWN;
        write = 1'b0;
        enables = 8'hff;
        case (step)
            KNOWN_W: write = 1;
            KNOWN_R: data = KNOWN ^ {63'b0, inject};
            BASE, MASK, CHECK: begin
                index = {trial[9:8], 21'h1fffff};
                write = step != CHECK;
                if (step == BASE) data = BACKGROUND;
                else if (step == MASK) begin
                    data = ~BACKGROUND;
                    enables = trial[7:0];
                end else data = BACKGROUND ^ lane_bits(trial[7:0]);
            end
            FILL, VERIFY: begin
                index = position;
                case (pass)
                    0: data = {~address, address};
                    1: data = {address, ~address};
                    default: data = pattern(position);
                endcase
                write = step == FILL;
            end
            PREFILL: begin
                // Fast load tests still use all 2 MiB CPU and 1 MiB VRAM.
                index = ptr[18] ? {2'b01, 4'b0, ptr[16:0]} : ptr;
                data = pattern(index);
                write = 1'b1;
            end
            default: ;
        endcase
    end
    always @(posedge clk) begin
        if (rst || go) begin
            step <= rst ? IDLE : KNOWN_W;
            pass <= 0;
            ptr <= 0;
            trial <= 0;
        end else if (accept) begin
            case (step)
                KNOWN_W: step <= KNOWN_R;
                KNOWN_R: step <= BASE;
                BASE: step <= MASK;
                MASK: step <= CHECK;
                CHECK: begin
                    trial <= trial + 1'b1;
                    step <= (&trial) ? FILL : BASE;
                end
                FILL, VERIFY: begin
                    if (!last) ptr <= ptr + 1'b1;
                    else begin
                        ptr <= 0;
                        if (step == FILL) step <= VERIFY;
                        else if (pass != 2) begin
                            pass <= pass + 1'b1;
                            step <= FILL;
                        end else step <= (FAST != 0 && load_after) ? PREFILL : IDLE;
                    end
                end
                PREFILL: begin
                    ptr <= ptr + 1'b1;
                    if (ptr == 23'h05ffff) step <= IDLE;
                end
                default: step <= IDLE;
            endcase
        end
    end
endmodule
