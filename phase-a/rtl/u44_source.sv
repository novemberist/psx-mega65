// Four independent arrival streams. Only debt counters grow when blocked.
// Each address is determined by the number issued, so no queue entries
// need to be discarded or overwritten when the SDRAM is slower than S.
module u44_source #(
    parameter integer MHZ = 100,
    parameter integer CPU_QUOTA = 5
) (
    input  wire clk,
    input  wire rst,
    input  wire run,
    input  wire window,
    input  wire stress,
    input  wire accept,
    output wire [3:0] offer,
    output wire empty,
    output reg  overflow,
    output reg  valid,
    output reg  [1:0] kind,
    output reg  [22:0] index,
    output reg  write,
    output wire [63:0] data,
    output reg  [7:0] enables,
    output reg  last,
    output reg  half
);
    `include "pattern.svh"
    localparam [17:0] PERIOD = 18'(MHZ * 1000);
    localparam [1:0] CPU=0, SHORT=1, STREAM=2, DRAW=3;
    wire [17:0] rate [0:3];
    assign rate[CPU]    = stress ? 7500 : 5000;
    assign rate[SHORT]  = stress ? 2592 : 1440;
    assign rate[STREAM] = stress ? 864  : 288;
    assign rate[DRAW]   = stress ? 720  : 578;
    reg [17:0] phase [0:3];
    reg [33:0] debt [0:3]; // Up to 9,000,000,000 CPU requests in a 30-min run
    wire [3:0] pending, bad;
    genvar i;
    generate for (i = 0; i < 4; i = i+1) begin : arrivals
        wire [17:0] sum = phase[i] + rate[i];
        wire taken = accept && (kind == 2'(i)) && last;
        assign pending[i] = debt[i] != 0;
        assign offer[i] = run && window && sum >= PERIOD;
        assign bad[i] = (taken && !pending[i]) || (offer[i] && (&debt[i]) && !taken);
        always @(posedge clk) begin
            if (rst || !run) begin
                debt[i] <= 0;
                phase[i] <= PERIOD - rate[i]; // first arrival is at tick zero
            end else begin
                if (window) phase[i] <= offer[i] ? sum - PERIOD : sum;
                if (offer[i] && !taken) debt[i] <= debt[i] + 1'b1;
                if (!offer[i] && taken) debt[i] <= debt[i] - 1'b1;
            end
        end
    end endgenerate
    assign empty = !(|pending) && !valid;

    reg [12:0] cpu_number;
    reg [2:0] cpu_op;
    reg cpu_tail;
    reg [15:0] short_pos;
    reg [14:0] stream_pos, draw_pos;
    reg [1:0] priority_next;
    reg [3:0] credits;
    reg draw_first;
    reg [1:0] chosen;
    // Preempt at BL4 boundaries for the latency-critical eight-byte reads.
    // Remaining classes rotate after a full CPU or 64-byte request.
    always @* begin
        if (pending[SHORT]) chosen = SHORT;
        else if (cpu_tail) chosen = CPU;
        else if (stream_pos[2:0] != 0) chosen = STREAM;
        else if (draw_pos[2:0] != 0) chosen = DRAW;
        else if (CPU_QUOTA != 0) begin
            // Count CPU requests, not individual BL4 commands. Within a
            // group of five CPU requests the two writes naturally coalesce.
            if (pending[CPU] && (credits != 0 || !pending[STREAM] && !pending[DRAW]))
                chosen = CPU;
            else if (pending[DRAW] && (draw_first || !pending[STREAM])) chosen = DRAW;
            else chosen = STREAM;
        end else case (priority_next)
            STREAM: chosen = pending[STREAM] ? STREAM : (pending[DRAW] ? DRAW : CPU);
            DRAW: chosen = pending[DRAW] ? DRAW : (pending[CPU] ? CPU : STREAM);
            default: chosen = pending[CPU] ? CPU : (pending[STREAM] ? STREAM : DRAW);
        endcase
    end
    wire [63:0] value = pattern(index);
    assign data = write ? ~value : value;

    always @(posedge clk) begin
        if (rst || !run) begin
            valid <= 0;
            kind <= CPU;
            index <= 0;
            write <= 0;
            enables <= 0;
            last <= 0;
            half <= 0;
            priority_next <= CPU;
            credits <= 4'(CPU_QUOTA);
            draw_first <= 0;
            cpu_number <= 0;
            cpu_op <= 0;
            cpu_tail <= 0;
            short_pos <= 0;
            stream_pos <= 0;
            draw_pos <= 0;
            if (rst) overflow <= 0;
        end else begin
            if (|bad) overflow <= 1;
            if (!valid && |pending) begin
                valid <= 1;
                kind <= chosen;
                write <= 0;
                enables <= 8'hff;
                last <= 1;
                half <= 0;
                case (chosen)
                    CPU: begin
                        // Eight requests per 2 KiB row. Reads and writes use
                        // disjoint halves. Even and odd slots use different lanes.
                        index <= {2'b00, 3'b000, cpu_number[12:3],
                                  (cpu_op >= 3), 3'b000, cpu_number[2:0], cpu_tail};
                        write <= cpu_op >= 3;
                        last <= cpu_op != 0 || cpu_tail;
                        half <= cpu_op != 0;
                        if (cpu_op >= 3) enables <= cpu_number[0] ? 8'hf0 : 8'h0f;
                    end
                    SHORT: index <= {2'b01, 5'b0, short_pos};
                    STREAM: begin
                        index <= {2'b01, 4'b0, 2'b10, stream_pos};
                        last <= &stream_pos[2:0];
                    end
                    DRAW: begin
                        index <= {2'b01, 4'b0, 2'b11, draw_pos};
                        last <= &draw_pos[2:0];
                        write <= 1;
                    end
                endcase
            end
            if (accept) begin
                valid <= 0;
                if (kind == CPU && last && credits != 0) credits <= credits - 1'b1;
                if ((kind == STREAM || kind == DRAW) && last) begin
                    credits <= 4'(CPU_QUOTA);
                    draw_first <= kind == STREAM;
                end
                case (kind)
                    CPU: begin
                        cpu_tail <= !last;
                        if (last) begin
                            cpu_number <= cpu_number + 1'b1;
                            cpu_op <= cpu_op == 4 ? 3'b0 : cpu_op + 1'b1;
                            priority_next <= STREAM;
                        end
                    end
                    SHORT: short_pos <= short_pos + 1'b1;
                    STREAM: begin
                        stream_pos <= stream_pos + 1'b1;
                        if (last) priority_next <= DRAW;
                    end
                    DRAW: begin
                        draw_pos <= draw_pos + 1'b1;
                        if (last) priority_next <= CPU;
                    end
                endcase
            end
        end
    end
endmodule
