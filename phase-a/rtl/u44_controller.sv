// R6 U44, IS42S16320F-6BL, x16 SDR SDRAM. One request = one BL4 command.
// Requests must be held until accepted. Completions stay in order.
// All cycle numbers in this module refer to the outgoing register edge.
// The separate forwarded clock samples the pins about half a cycle later.
module u44_controller #(
    parameter integer MHZ = 100
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         valid,
    output wire         ready,
    input  wire [25:3]  addr,
    input  wire         write,
    input  wire [63:0]  wdata,
    input  wire [7:0]   enables,
    output wire         done,
    output wire         read_done,
    output wire [63:0]  rdata,
    output wire         initialized,
    output wire         refresh,
    output wire         activate,
    output wire         precharge,
    output reg          refresh_late,
    output reg  [10:0]  max_refresh_gap,

    (* IOB = "TRUE" *) output reg  [12:0] a,
    (* IOB = "TRUE" *) output reg  [1:0]  ba,
    (* IOB = "TRUE" *) output reg         cke,
    (* IOB = "TRUE" *) output reg         cs_n,
    (* IOB = "TRUE" *) output reg  [2:0]  command,
    (* IOB = "TRUE" *) output reg  [1:0]  dqm,
    (* IOB = "TRUE" *) output reg  [15:0] dq_out,
    output wire [15:0] dq_oe,
    input  wire [15:0] dq_in
);
    // ISSI Rev. B1, -6 timing at CL3. Round every minimum up independently.
    localparam integer RP  = (18 * MHZ + 999) / 1000;
    localparam integer RCD = (18 * MHZ + 999) / 1000;
    localparam integer RC  = (60 * MHZ + 999) / 1000;
    localparam integer RAS = (42 * MHZ + 999) / 1000;
    localparam integer WR  = (12 * MHZ + 999) / 1000;
    localparam integer MRD = (12 * MHZ + 999) / 1000;
    localparam integer LIMIT = (1000 * MHZ) / 128;
    localparam integer STARTUP = 120 * MHZ;
    localparam [2:0] NOP = 3'b111, PRE = 3'b010, REF = 3'b001, MRS = 3'b000,
                     ACT = 3'b011, RD = 3'b101, WRIT = 3'b100;
    localparam [2:0] POWER = 0, INIT_PRE = 1, REF1 = 2, REF2 = 3,
                     MODE = 4, RUN = 5, DO_REF = 6;
    reg [2:0] state;
    reg [14:0] startup;
    reg [3:0] command_gap, pre_gap, write_gap;
    reg [10:0] refresh_age;
    reg [3:0] opened;
    reg [12:0] row [0:3];
    wire [1:0] bank = addr[25:24];
    wire row_hit = opened[bank] && row[bank] == addr[23:11];
    wire refresh_needed = refresh_age >= 11'(LIMIT - 32);
    reg [2:0] cmd;
    reg [12:0] next_a;
    reg [1:0] next_ba;

    assign initialized = (state == RUN || state == DO_REF);
    assign refresh = cmd == REF && state == DO_REF;
    assign activate = cmd == ACT;
    assign precharge = cmd == PRE && initialized;
    assign ready = cmd == RD || cmd == WRIT;

    // A single conservative precharge guard covers all banks. Commands to
    // different banks are also separated by at least tRCD, exceeding tRRD.
    always @* begin
        cmd = NOP;
        next_a = 13'b0;
        next_ba = 2'b0;
        if (!rst && command_gap == 0) begin
            case (state)
                INIT_PRE: begin cmd = PRE; next_a[10] = 1'b1; end
                REF1, REF2, DO_REF: cmd = REF;
                MODE: begin cmd = MRS; next_a = 13'h032; end // CL3, sequential BL4
                RUN: begin
                    if (refresh_needed) begin
                        if (pre_gap == 0) begin cmd = PRE; next_a[10] = 1'b1; end
                    end else if (valid) begin
                        next_ba = bank;
                        if (!opened[bank]) begin
                            cmd = ACT;
                            next_a = addr[23:11];
                        end else if (!row_hit) begin
                            if (pre_gap == 0) cmd = PRE;
                        end else if (!write || write_gap == 0) begin
                            cmd = write ? WRIT : RD;
                            next_a = {3'b0, addr[10:3], 2'b0}; // A10=0: keep page open
                        end
                    end
                end
                default: cmd = NOP;
            endcase
        end
    end

    // The device sees W0 at WRITE, then W1..3 on the next three edges.
    // Read DQM is sampled two clocks before data. Keep it low on NOPs.
    reg [47:0] tail;
    reg [5:0] tail_mask;
    reg [2:0] sending;
    // OLOGIC shares control pins between its data and three-state registers.
    // Put reset in the D equation and start with all DQ drivers disabled.
    (* KEEP = "TRUE" *) wire release_bus;
    assign release_bus = rst || !(cmd == WRIT || sending[0]);
    (* IOB = "TRUE", KEEP = "TRUE", EXTRACT_RESET = "NO" *)
    reg [15:0] tristate;
    initial tristate = 16'hffff;
    assign dq_oe = ~tristate;
    always @(posedge clk) begin
        cke <= !rst;
        cs_n <= rst;
        command <= cmd;
        a <= next_a;
        ba <= next_ba;
        dq_out <= (cmd == WRIT) ? wdata[15:0] : tail[15:0];
        tristate <= {16{release_bus}};
        dqm <= !initialized ? 2'b11 : (cmd == WRIT ? ~enables[1:0] :
               (sending[0] ? tail_mask[1:0] : 2'b00));
        if (rst) begin
            sending <= 0;
            tail <= 0;
            tail_mask <= 0;
        end else if (cmd == WRIT) begin
            sending <= 3'b111;
            tail <= wdata[63:16];
            tail_mask <= ~enables[7:2];
        end else begin
            sending <= sending >> 1;
            tail <= tail >> 16;
            tail_mask <= tail_mask >> 2;
        end
    end

    // ISSI Rev. B1 p.26: CL3 starts driving D0 after CK(n+2) so it is
    // valid by CK(n+3). The IOB captures D0..D3 at logic(n+4..n+7).
    // Register the complete word at n+8; the client consumes it at n+9.
    // The assembler and comparator must share the same physical capture.
    // A duplicated first stage in fabric has a different sampling aperture.
    (* IOB = "TRUE", DONT_TOUCH = "TRUE", KEEP = "TRUE" *) reg [15:0] sample;
    reg [47:0] assembly;
    reg [63:0] read_payload;
    reg [8:0] reads;
    reg [3:0] writes;
    always @(posedge clk) begin
        sample <= dq_in;
        assembly <= {sample, assembly[47:16]};
        read_payload <= {sample, assembly};
        reads <= rst ? 9'b0 : {reads[7:0], cmd == RD};
        writes <= rst ? 4'b0 : {writes[2:0], cmd == WRIT};
    end
    assign read_done = reads[8];
    assign done = read_done || writes[3];
    assign rdata = read_payload;

    always @(posedge clk) begin
        if (rst) begin
            state <= POWER;
            startup <= 15'(STARTUP);
            opened <= 0;
            command_gap <= 0;
            pre_gap <= 0;
            write_gap <= 0;
            refresh_age <= 0;
            max_refresh_gap <= 0;
            refresh_late <= 0;
        end else begin
            if (state == POWER) begin
                if (startup != 0) startup <= startup - 1'b1;
                else state <= INIT_PRE;
            end
            if (command_gap != 0) command_gap <= command_gap - 1'b1;
            if (write_gap != 0) write_gap <= write_gap - 1'b1;
            if (pre_gap != 0) pre_gap <= pre_gap - 1'b1;
            if (initialized || state == MODE) begin
                if (refresh_age != 11'h7ff) refresh_age <= refresh_age + 1'b1;
                if (refresh_age >= 11'(LIMIT)) refresh_late <= 1;
            end
            case (cmd)
                PRE: begin
                    command_gap <= 4'(RP-1);
                    if (next_a[10]) begin
                        opened <= 0;
                        state <= (state == INIT_PRE) ? REF1 : DO_REF;
                    end else opened[bank] <= 0;
                end
                REF: begin
                    if (state == DO_REF && refresh_age + 1'b1 > max_refresh_gap)
                        max_refresh_gap <= refresh_age + 1'b1;
                    refresh_age <= 0;
                    command_gap <= 4'(RC-1);
                    if (state == REF1) state <= REF2;
                    else if (state == REF2) state <= MODE;
                    else state <= RUN;
                end
                MRS: begin
                    command_gap <= 4'(MRD-1);
                    state <= RUN;
                end
                ACT: begin
                    command_gap <= 4'(RCD-1);
                    // Do not shorten a guard left by an earlier transfer.
                    if (pre_gap <= 4'(RAS)) pre_gap <= 4'(RAS-1);
                    row[bank] <= next_a;
                    opened[bank] <= 1;
                end
                RD: begin
                    command_gap <= 3;
                    pre_gap <= 6;
                    write_gap <= 8; // CL3 + BL4 + two high-Z guard cycles
                end
                WRIT: begin
                    command_gap <= 3;
                    pre_gap <= 4'(3+WR-1);
                end
                default: ;
            endcase
        end
    end
endmodule
