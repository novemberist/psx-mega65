// Synthesizable test engine, shared without modifications by the board and simulator.
// Modes 0/1/2/3/4: integrity, mixed, stress, 30 min mixed, comparator fault.
module u44_probe #(
    parameter integer MHZ = 100,
    parameter integer FAST = 0,
    parameter integer CPU_QUOTA = 5,
    parameter integer SHORT_MS = 10,
    parameter integer LONG_MS = 1800000,
    parameter integer PHASE_STEPS = 0
) (
    input  wire clk, rst, go,
    input  wire [2:0] mode,
    output wire finished, busy,
    input  wire [8:0] select_word,
    output reg  [63:0] result,
    output wire [12:0] a,
    output wire [1:0] ba,
    output wire cke, cs_n,
    output wire [2:0] command,
    output wire [1:0] dqm,
    output wire [15:0] dq_out, dq_oe,
    input  wire [15:0] dq_in
);
    `include "pattern.svh"
    localparam [2:0] IDLE=0, TEST=1, LOAD=2, AUDIT=3, FINISH=4;
    reg [2:0] state, selected;
    assign finished = state == FINISH;
    assign busy = state != IDLE && !finished;
    wire start = go && !busy && !rst;
    wire clear = rst || start;
    wire stress = selected == 2;
    wire with_load = selected >= 1 && selected <= 3;

    wire issue, done, read_done, initialized, refresh, activate, precharge, refresh_late;
    wire [10:0] max_refresh_gap;
    wire [63:0] rdata;
    wire test_valid, test_write;
    wire [22:0] test_addr;
    wire [63:0] test_data;
    wire [7:0] test_mask;
    wire [3:0] step;
    u44_bist #(.FAST(FAST)) bist (
        .clk(clk), .rst(rst), .go(start), .inject(selected == 4), .load_after(with_load),
        .accept(issue && state == TEST), .valid(test_valid), .write(test_write),
        .index(test_addr), .data(test_data), .enables(test_mask), .step(step)
    );

    reg [20:0] ms_left;
    reg [17:0] ms_tick;
    wire ms_end = ms_tick == 18'(MHZ * 1000 - 1);
    wire window = state == LOAD && ms_left != 0;
    wire [3:0] offer;
    wire source_empty, debt_error, source_valid, source_write, source_last, source_half;
    wire [1:0] source_kind;
    wire [22:0] source_addr;
    wire [63:0] source_data;
    wire [7:0] source_mask;
    u44_source #(.MHZ(MHZ), .CPU_QUOTA(CPU_QUOTA)) sources (
        .clk(clk), .rst(clear), .run(state == LOAD), .window(window), .stress(stress),
        .accept(issue && state == LOAD), .offer(offer), .empty(source_empty), .overflow(debt_error),
        .valid(source_valid), .kind(source_kind), .index(source_addr), .write(source_write),
        .data(source_data), .enables(source_mask), .last(source_last), .half(source_half)
    );

    // A 10 ms window covers all 8192 CPU slots, for all five CPU phases
    // (5 and 8192 are coprime), and at least one full 256 KiB VRAM write sweep.
    reg [15:0] audit_pos;
    wire audit_cpu = audit_pos < 8192;
    wire [22:0] audit_addr = audit_cpu ?
        {2'b00, 3'b000, audit_pos[12:3], 1'b1, 3'b000, audit_pos[2:0], 1'b0} :
        {2'b01, 4'b0, 2'b11, (audit_pos[14:0] - 15'd8192)};
    wire [63:0] audit_data = pattern(audit_addr) ^
        (audit_cpu ? lane_bits(audit_pos[0] ? 8'hf0 : 8'h0f) : 64'hffff_ffff_ffff_ffff);
    wire audit_end = audit_pos == 40960;
    wire valid = state == TEST ? test_valid :
                 state == LOAD ? source_valid : state == AUDIT && !audit_end;
    wire write = (state == TEST && test_write) || (state == LOAD && source_write);
    wire [22:0] index = state == TEST ? test_addr : state == LOAD ? source_addr : audit_addr;
    wire [63:0] payload = state == TEST ? test_data : state == LOAD ? source_data : audit_data;
    wire [7:0] enables = state == TEST ? test_mask : source_mask;

    u44_controller #(.MHZ(MHZ)) controller (
        .clk(clk), .rst(rst), .valid(valid), .ready(issue), .addr(index), .write(write),
        .wdata(payload), .enables(enables), .done(done), .read_done(read_done), .rdata(rdata),
        .initialized(initialized), .refresh(refresh), .activate(activate), .precharge(precharge),
        .refresh_late(refresh_late), .max_refresh_gap(max_refresh_gap), .a(a), .ba(ba),
        .cke(cke), .cs_n(cs_n), .command(command), .dqm(dqm), .dq_out(dq_out),
        .dq_oe(dq_oe), .dq_in(dq_in)
    );

    // CL3, BL4 permit up to three reads in flight. All retire in issue order.
    reg [1:0] head, tail;
    reg [2:0] used, high_water;
    reg [63:0] expected [0:3];
    reg [22:0] location [0:3];
    reg [3:0] stage [0:3];
    reg [4:0] tag [0:3];
    wire [1:0] returned_kind;
    wire returned_last, returned_half, returned_write;
    assign {returned_kind, returned_last, returned_half, returned_write} = tag[head];
    wire bad_tag = (done && (used == 0 || read_done == returned_write)) ||
                   (issue && used == 4 && !done);
    wire mismatch = read_done && rdata != expected[head];
    wire empty = used == 0;
    wire drained = state == LOAD && !window && source_empty && empty;
    wire count_error;
    wire [63:0] metrics_word;
    u44_metrics #(.MHZ(MHZ)) metrics (
        .clk(clk), .rst(clear), .run(state == LOAD && !drained), .window(window),
        .ms_end(ms_end), .stress(stress), .offer(offer), .retire(done),
        .kind(returned_kind), .last(returned_last), .half(returned_half),
        .writing(returned_write), .refresh(refresh), .activate(activate), .precharge(precharge),
        .select_word(select_word), .result(metrics_word), .count_fault(count_error)
    );

    reg [63:0] issued, retired, errors;
    reg [63:0] first_expected, first_actual;
    reg [22:0] first_index;
    reg [3:0] first_step;
    reg fifo_error;
    reg [63:0] elapsed, refreshes, activations, precharges, bist_reads, audit_reads;
    reg [10:0] recorded_gap;
    reg recorded_late;
    always @(posedge clk) begin
        if (clear) begin
            recorded_gap <= 0;
            recorded_late <= 0;
            head <= 0;
            tail <= 0;
            used <= 0;
            high_water <= 0;
            fifo_error <= 0;
            issued <= 0;
            retired <= 0;
            errors <= 0;
            first_index <= 0;
            first_expected <= 0;
            first_actual <= 0;
            first_step <= 0;
            elapsed <= 0;
            refreshes <= 0;
            activations <= 0;
            precharges <= 0;
            bist_reads <= 0;
            audit_reads <= 0;
        end else if (busy) begin
            recorded_gap <= max_refresh_gap;
            recorded_late <= refresh_late;
            elapsed <= elapsed + 1'b1;
            if (refresh) refreshes <= refreshes + 1'b1;
            if (activate) activations <= activations + 1'b1;
            if (precharge) precharges <= precharges + 1'b1;
            if (bad_tag || count_error) fifo_error <= 1;
            if (used > high_water) high_water <= used;
            if (issue && !done) used <= used + 1'b1;
            if (!issue && done) used <= used - 1'b1;
            if (issue) begin
                issued <= issued + 1'b1;
                expected[tail] <= payload;
                location[tail] <= index;
                stage[tail] <= state == TEST ? step : state == LOAD ? 4'd9 : 4'd10;
                tag[tail] <= {source_kind, source_last, source_half, write};
                tail <= tail + 1'b1;
            end
            if (done) begin
                retired <= retired + 1'b1;
                head <= head + 1'b1;
                if (read_done && state == TEST) bist_reads <= bist_reads + 1'b1;
                if (read_done && state == AUDIT) audit_reads <= audit_reads + 1'b1;
                if (mismatch) begin
                    errors <= errors + 1'b1;
                    if (errors == 0) begin
                        first_index <= location[head];
                        first_expected <= expected[head];
                        first_actual <= rdata;
                        first_step <= stage[head];
                    end
                end
            end
        end
    end

    always @(posedge clk) begin
        if (clear) begin
            state <= rst ? IDLE : TEST;
            selected <= mode;
            audit_pos <= 0;
            ms_tick <= 0;
            ms_left <= mode == 3 ? 21'(LONG_MS) : 21'(SHORT_MS);
        end else case (state)
            TEST: if (!test_valid && empty) begin
                if (with_load && errors == 0 && !fifo_error && !refresh_late) state <= LOAD;
                else state <= FINISH;
            end
            LOAD: begin
                if (window) begin
                    ms_tick <= ms_end ? 0 : ms_tick + 1'b1;
                    if (ms_end) ms_left <= ms_left - 1'b1;
                end
                if (drained) state <= AUDIT;
            end
            AUDIT: begin
                if (issue) audit_pos <= audit_pos + 1'b1;
                if (audit_end && empty) state <= FINISH;
            end
            default: ;
        endcase
    end

    // Hold select_word for at least three clocks. 0..63: fixed counters,
    // 256..511: delay histogram. The board transmitter reads only in FINISH.
    always @(posedge clk) begin
        case (select_word)
            0: result <= 64'h315f_4134_3455_3652; // "R6U44A_1" in little endian
            1: result <= 64'(MHZ);
            2: result <= {61'b0, selected};
            3: result <= {57'b0, (FAST != 0), initialized, debt_error, recorded_late,
                         fifo_error, (issued != retired), (errors != 0)};
            4: result <= issued;
            5: result <= retired;
            6: result <= errors;
            7: result <= {38'b0, first_index, 3'b0};
            8: result <= first_expected;
            9: result <= first_actual;
            10: result <= {60'b0, first_step};
            11: result <= bist_reads;
            12: result <= refreshes;
            13: result <= {53'b0, recorded_gap};
            14: result <= activations;
            15: result <= precharges;
            16: result <= {32'(PHASE_STEPS), 32'h65a1_5eed};
            17: result <= elapsed;
            30: result <= audit_reads;
            31: result <= {61'b0, high_water};
            default: result <= metrics_word;
        endcase
    end
endmodule
