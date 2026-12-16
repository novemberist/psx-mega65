// Workload-only metrics. Offers are clocked independently of acknowledgements.
// Read counters after the drain and the write verification sweep are complete.
module u44_metrics #(
    parameter integer MHZ = 100
) (
    input  wire clk, rst, run, window, ms_end, stress,
    input  wire [3:0] offer,
    input  wire retire,
    input  wire [1:0] kind,
    input  wire last, half, writing,
    input  wire refresh, activate, precharge,
    input  wire [8:0] select_word,
    output reg  [63:0] result,
    output wire count_fault
);
    localparam integer PERIOD = 1000 * MHZ;
    reg [63:0] active_ticks, drain_ticks;
    reg [63:0] physical_bytes, masked_bytes;
    reg [63:0] refresh_count, activation_count, precharge_count, turns;
    reg seen_direction, prior_write;
    reg [63:0] offered [0:3], in_count [0:3], useful [0:3], peak [0:3];
    reg [63:0] depth [0:3], at_end [0:3], finished [0:3], all_bytes [0:3], ms_peak [0:3];
    wire [3:0] bad;
    assign count_fault = |bad;
    wire [6:0] credit = kind == 0 ? (half ? 7'd4 : 7'd16) :
                        kind == 1 ? 7'd8 : 7'd64;

    genvar i;
    generate for (i=0; i<4; i=i+1) begin : counters
        wire take = run && retire && last && kind == 2'(i);
        wire [63:0] next_depth = (offer[i] == take) ? depth[i] :
                                 (offer[i] ? depth[i] + 1'b1 : depth[i] - 1'b1);
        assign bad[i] = take && depth[i] == 0;
        always @(posedge clk) begin
            if (rst) begin
                offered[i] <= 0;
                in_count[i] <= 0;
                useful[i] <= 0;
                peak[i] <= 0;
                depth[i] <= 0;
                at_end[i] <= 0;
                finished[i] <= 0;
                all_bytes[i] <= 0;
                ms_peak[i] <= 0;
            end else if (run) begin
                if (offer[i]) offered[i] <= offered[i] + 1'b1;
                if (take) begin
                    finished[i] <= finished[i] + 1'b1;
                    all_bytes[i] <= all_bytes[i] + {57'b0, credit};
                    if (window) begin
                        in_count[i] <= in_count[i] + 1'b1;
                        useful[i] <= useful[i] + {57'b0, credit};
                    end
                end
                depth[i] <= next_depth;
                if (depth[i] > peak[i]) peak[i] <= depth[i];
                if (window && ms_end) at_end[i] <= next_depth;
                if (at_end[i] > ms_peak[i]) ms_peak[i] <= at_end[i];
            end
        end
    end endgenerate

    // The kth offer is at ceil(k * PERIOD / RATE). Recover it exactly in
    // retirement order, including all queueing delays and the post-window tail.
    reg [63:0] oldest, nshort, sum_latency, max_latency, overflow_bins;
    reg [12:0] remainder;
    wire [12:0] rate = stress ? 2592 : 1440;
    wire [12:0] extra = stress ? 13'(PERIOD % 2592) : 13'(PERIOD % 1440);
    wire [12:0] interval = stress ? 13'(PERIOD / 2592) : 13'(PERIOD / 1440);
    wire [12:0] combined = remainder + extra;
    reg [63:0] ticks;
    wire [63:0] latency = ticks - oldest;
    wire sample = run && retire && kind == 1;
    reg sample_q;
    reg [63:0] latency_q;
    always @(posedge clk) begin
        sample_q <= !rst && sample;
        latency_q <= latency;
        if (rst) begin
            ticks <= 0;
            active_ticks <= 0;
            drain_ticks <= 0;
            physical_bytes <= 0;
            masked_bytes <= 0;
            refresh_count <= 0;
            activation_count <= 0;
            precharge_count <= 0;
            turns <= 0;
            seen_direction <= 0;
            prior_write <= 0;
            oldest <= 0;
            remainder <= 0;
            nshort <= 0;
            sum_latency <= 0;
            max_latency <= 0;
            overflow_bins <= 0;
        end else begin
            if (!run) remainder <= rate - 1'b1;
            if (run) begin
                ticks <= ticks + 1'b1;
                if (window) begin
                    active_ticks <= active_ticks + 1'b1;
                    if (refresh) refresh_count <= refresh_count + 1'b1;
                    if (activate) activation_count <= activation_count + 1'b1;
                    if (precharge) precharge_count <= precharge_count + 1'b1;
                    if (retire) begin
                        physical_bytes <= physical_bytes + 8;
                        if (half && writing) masked_bytes <= masked_bytes + 4;
                        if (seen_direction && writing != prior_write) turns <= turns + 1'b1;
                        seen_direction <= 1;
                        prior_write <= writing;
                    end
                end else drain_ticks <= drain_ticks + 1'b1;
                if (sample) begin
                    oldest <= oldest + {51'b0, interval} + 64'(combined >= rate);
                    remainder <= (combined >= rate) ? combined - rate : combined;
                    nshort <= nshort + 1'b1;
                end
            end
            if (sample_q) begin
                sum_latency <= sum_latency + latency_q;
                if (latency_q > max_latency) max_latency <= latency_q;
                if (latency_q > 255) overflow_bins <= overflow_bins + 1'b1;
            end
        end
    end

    // One sample per four clocks at most. A two-cycle update therefore has
    // no read-after-write conflict, even for consecutive identical latencies.
    (* ram_style = "block" *) reg [63:0] histogram [0:255];
    reg [63:0] bin_value;
    reg [8:0] clear_pos;
    reg [7:0] update_addr;
    reg update;
    wire [7:0] bucket = latency_q > 255 ? 8'hff : latency_q[7:0];
    always @(posedge clk) begin
        bin_value <= histogram[sample_q ? bucket : select_word[7:0]];
        update <= !rst && sample_q;
        update_addr <= bucket;
        if (rst) clear_pos <= 0;
        else if (!clear_pos[8]) begin
            histogram[clear_pos[7:0]] <= 0;
            clear_pos <= clear_pos + 1'b1;
        end else if (update) histogram[update_addr] <= bin_value + 1'b1;
    end

    wire [1:0] c = select_word[4:3];
    always @(posedge clk) begin
        if (select_word[8]) result <= bin_value;
        else if (select_word[5]) begin
            case (select_word[2:0])
                0: result <= offered[c];
                1: result <= in_count[c];
                2: result <= useful[c];
                3: result <= peak[c];
                4: result <= at_end[c];
                5: result <= finished[c];
                6: result <= all_bytes[c];
                7: result <= ms_peak[c];
            endcase
        end else case (select_word[4:0])
            18: result <= active_ticks;
            19: result <= drain_ticks;
            20: result <= nshort;
            21: result <= sum_latency;
            22: result <= max_latency;
            23: result <= overflow_bins;
            24: result <= physical_bytes;
            25: result <= masked_bytes;
            26: result <= refresh_count;
            27: result <= activation_count;
            28: result <= precharge_count;
            29: result <= turns;
            default: result <= 0;
        endcase
    end
endmodule
