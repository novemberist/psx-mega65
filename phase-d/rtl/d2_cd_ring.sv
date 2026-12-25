// 32-sector P65CD BRAM ring buffer (19 x RAMB36E1 = 37,632 x 16-bit halfwords)
// bridging 100 MHz host/DMA writes (dma_clk) to PSX cd_top reads (clk1x = 33.8688 MHz).
module d2_cd_ring (
    // Host / DMA write & control domain (100 MHz)
    input  wire        dma_clk,
    input  wire        dma_rst,

    input  wire        dma_wr_en,
    input  wire [4:0]  dma_wr_slot,
    input  wire [10:0] dma_wr_idx,     // 0 .. 1175 halfwords per sector
    input  wire [15:0] dma_wr_data,

    input  wire        host_commit_req,
    input  wire [4:0]  host_commit_slot,
    input  wire [23:0] host_commit_lba,
    input  wire [3:0]  host_commit_gen,
    input  wire        host_commit_invalidate,
    output wire        host_commit_busy,

    input  wire        host_toc_req,
    input  wire [8:0]  host_toc_addr,
    input  wire [31:0] host_toc_data,
    output wire        host_toc_busy,

    output reg         host_miss_valid,
    output reg  [23:0] host_miss_lba,
    output reg         host_consume_pulse,
    output reg  [23:0] host_last_lba,
    output reg  [4:0]  host_last_slot,
    output wire        host_replay_busy,

    // PSX CD controller domain (clk1x = 33.8688 MHz)
    input  wire        clk1x,
    input  wire        rst_1x,

    input  wire        cd_hps_req,
    input  wire [31:0] cd_hps_lba,
    output reg         cd_hps_ack,
    output reg         cd_hps_write,
    output reg  [15:0] cd_hps_data,

    output reg         trackinfo_write,
    output reg  [8:0]  trackinfo_addr,
    output reg  [31:0] trackinfo_data
);
    localparam integer SECTORS = 32;
    localparam integer SECTOR_WORDS = 1176;
    localparam integer TOTAL_WORDS = SECTORS * SECTOR_WORDS; // 37,632 -> 19 pages x 2048

    localparam [1:0]
        ST_IDLE    = 2'd0,
        ST_SEND    = 2'd1,
        ST_DRAIN   = 2'd2,
        ST_RELEASE = 2'd3;

    // ------------------------------------------------------------------------
    // 19 x 2048 x 16-bit True Dual-Port BRAM array (dma_clk write / clk1x read)
    // ------------------------------------------------------------------------
    wire [15:0] wr_word = ({11'd0, dma_wr_slot} * 16'd1176) + {5'd0, dma_wr_idx};

    reg [1:0]  state;
    reg [10:0] word_idx;
    reg [15:0] pointer;
    reg [4:0]  selected_page;
    reg [4:0]  active_slot;
    reg [23:0] active_lba;

    reg [31:0] tag_valid;
    reg [3:0]  tag_gen [0:SECTORS-1];
    reg [23:0] tag_lba [0:SECTORS-1];
    reg [3:0]  cur_gen_1x;

    // Host slot-fill lock (prevents reading stale tag while host overwrites same slot).
    // Armed as soon as the host selects a slot, i.e. several QNICE instructions before the first word is
    // written, so the clk1x side has dropped the old tag before its data changes.
    reg        fill_busy_host;
    reg [4:0]  slot_sel_prev;
    (* DONT_TOUCH = "TRUE" *) reg       fill_tog_host;
    (* DONT_TOUCH = "TRUE" *) reg [4:0] fill_slot_host;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg fill_tog_s1, fill_tog_s2;
    reg        fill_tog_s3;
    reg        fill_active_1x;
    reg [4:0]  fill_slot_1x;

    // Combinational 32-way tag lookup in clk1x (33.87 MHz)
    reg        hit_found;
    reg [4:0]  hit_slot;
    integer ti;
    always @(*) begin
        hit_found = 1'b0;
        hit_slot  = 5'd0;
        for (ti = 0; ti < SECTORS; ti = ti + 1) begin
            if (tag_valid[ti] && (tag_gen[ti] == cur_gen_1x) &&
                !(fill_active_1x && (5'(ti) == fill_slot_1x)) &&
                (cd_hps_lba[31:24] == 8'd0) && (tag_lba[ti] == cd_hps_lba[23:0])) begin
                hit_found = 1'b1;
                hit_slot  = 5'(ti);
            end
        end
    end

    wire [15:0] first_word   = ({11'd0, hit_slot} * 16'd1176);
    wire [15:0] bram_address = (state == ST_IDLE) ? first_word : pointer;
    wire        start_hit    = (state == ST_IDLE) && cd_hps_req && hit_found;
    wire        bram_fetch   = !rst_1x && (start_hit || ((state == ST_SEND) && (word_idx < 11'd1175)));

    wire [15:0] page_q [0:18];
    genvar j;
    generate
        for (j = 0; j < 19; j = j + 1) begin : g_page
            (* ram_style = "block" *) reg [15:0] mem [0:2047];
            reg [15:0] q_reg;
            always @(posedge dma_clk) begin
                if (dma_wr_en && (dma_wr_idx < 11'(SECTOR_WORDS)) &&
                    (wr_word < 16'(TOTAL_WORDS)) && (wr_word[15:11] == 5'(j))) begin
                    mem[wr_word[10:0]] <= dma_wr_data;
                end
            end
            always @(posedge clk1x) begin
                if (bram_fetch && (bram_address[15:11] == 5'(j))) begin
                    q_reg <= mem[bram_address[10:0]];
                end
            end
            assign page_q[j] = q_reg;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Host (dma_clk) -> Core (clk1x) CDC payloads and toggle handshakes
    // ------------------------------------------------------------------------
    (* DONT_TOUCH = "TRUE" *) reg [33:0] commit_pay_host;
    (* DONT_TOUCH = "TRUE" *) reg        commit_req_tog_host;
    reg        commit_busy_host;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg commit_ack_s1, commit_ack_s2;
    reg        commit_ack_d;

    (* DONT_TOUCH = "TRUE" *) reg [40:0] toc_pay_host;
    (* DONT_TOUCH = "TRUE" *) reg        toc_req_tog_host;
    reg        toc_busy_host;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg toc_ack_s1, toc_ack_s2;
    reg        toc_ack_d;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg commit_req_s1, commit_req_s2;
    reg        commit_req_d;
    (* DONT_TOUCH = "TRUE" *) reg [33:0] commit_pay_1x;
    reg        commit_apply_1x;
    (* DONT_TOUCH = "TRUE" *) reg commit_ack_tog_1x;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg toc_req_s1, toc_req_s2;
    reg        toc_req_d;
    (* DONT_TOUCH = "TRUE" *) reg toc_ack_tog_1x;

    // Core (clk1x) -> Host (dma_clk) CDC payloads and synchronizers
    (* DONT_TOUCH = "TRUE" *) reg [23:0] miss_lba_1x;
    (* DONT_TOUCH = "TRUE" *) reg        miss_tog_1x;
    (* DONT_TOUCH = "TRUE" *) reg [23:0] last_lba_1x;
    (* DONT_TOUCH = "TRUE" *) reg [4:0]  last_slot_1x;
    (* DONT_TOUCH = "TRUE" *) reg        consume_tog_1x;
    (* DONT_TOUCH = "TRUE" *) reg        replay_busy_1x;

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg miss_s1, miss_s2;
    reg        miss_d;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg consume_s1, consume_s2;
    reg        consume_d;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg replay_s1, replay_s2;

    assign host_commit_busy = commit_busy_host;
    assign host_toc_busy    = toc_busy_host;
    assign host_replay_busy = replay_s2;

    reg [23:0] pending_clear_lba;
    reg        pending_clear_match;

    always @(posedge dma_clk) begin
        host_consume_pulse <= 1'b0;
        if (dma_rst) begin
            commit_pay_host     <= 34'd0;
            commit_req_tog_host <= 1'b0;
            commit_busy_host    <= 1'b0;
            commit_ack_s1       <= 1'b0;
            commit_ack_s2       <= 1'b0;
            commit_ack_d        <= 1'b0;
            pending_clear_lba   <= 24'd0;
            pending_clear_match <= 1'b0;

            toc_pay_host        <= 41'd0;
            toc_req_tog_host    <= 1'b0;
            toc_busy_host       <= 1'b0;
            toc_ack_s1          <= 1'b0;
            toc_ack_s2          <= 1'b0;
            toc_ack_d           <= 1'b0;

            miss_s1             <= 1'b0;
            miss_s2             <= 1'b0;
            miss_d              <= 1'b0;
            consume_s1          <= 1'b0;
            consume_s2          <= 1'b0;
            consume_d           <= 1'b0;
            replay_s1           <= 1'b0;
            replay_s2           <= 1'b0;

            host_miss_valid     <= 1'b0;
            host_miss_lba       <= 24'd0;
            host_last_lba       <= 24'd0;
            host_last_slot      <= 5'd0;
            fill_busy_host      <= 1'b0;
            fill_tog_host       <= 1'b0;
            fill_slot_host      <= 5'd0;
            slot_sel_prev       <= 5'd0;
        end else begin
            slot_sel_prev <= dma_wr_slot;
            if (host_commit_req && !commit_busy_host) begin
                fill_busy_host <= 1'b0;
            end else if (((dma_wr_en && (dma_wr_idx < 11'(SECTOR_WORDS))) || (slot_sel_prev != dma_wr_slot)) &&
                         (!fill_busy_host || (fill_slot_host != dma_wr_slot))) begin
                fill_busy_host <= 1'b1;
                fill_tog_host  <= ~fill_tog_host;
                fill_slot_host <= dma_wr_slot;
            end
            commit_ack_s1 <= commit_ack_tog_1x;
            commit_ack_s2 <= commit_ack_s1;
            commit_ack_d  <= commit_ack_s2;

            toc_ack_s1    <= toc_ack_tog_1x;
            toc_ack_s2    <= toc_ack_s1;
            toc_ack_d     <= toc_ack_s2;

            miss_s1       <= miss_tog_1x;
            miss_s2       <= miss_s1;
            miss_d        <= miss_s2;

            consume_s1    <= consume_tog_1x;
            consume_s2    <= consume_s1;
            consume_d     <= consume_s2;

            replay_s1     <= replay_busy_1x;
            replay_s2     <= replay_s1;

            if (host_commit_req && !commit_busy_host) begin
                commit_pay_host     <= {host_commit_invalidate, host_commit_gen, host_commit_slot, host_commit_lba};
                commit_req_tog_host <= ~commit_req_tog_host;
                commit_busy_host    <= 1'b1;
                pending_clear_match <= host_commit_invalidate || (host_miss_valid && (host_commit_lba == host_miss_lba));
                pending_clear_lba   <= host_commit_lba;
            end else if (commit_ack_s2 ^ commit_ack_d) begin
                commit_busy_host    <= 1'b0;
                if ((pending_clear_match && (commit_pay_host[33] || (host_miss_lba == pending_clear_lba))) ||
                    (host_miss_valid && (commit_pay_host[33] || (host_miss_lba == commit_pay_host[23:0])))) begin
                    host_miss_valid <= 1'b0;
                end
                pending_clear_match <= 1'b0;
            end

            if (miss_s2 ^ miss_d) begin
                host_miss_valid <= 1'b1;
                host_miss_lba   <= miss_lba_1x;
            end

            if (consume_s2 ^ consume_d) begin
                host_consume_pulse <= 1'b1;
                host_last_lba      <= last_lba_1x;
                host_last_slot     <= last_slot_1x;
            end

            if (host_toc_req && !toc_busy_host) begin
                toc_pay_host     <= {host_toc_addr, host_toc_data};
                toc_req_tog_host <= ~toc_req_tog_host;
                toc_busy_host    <= 1'b1;
            end else if (toc_ack_s2 ^ toc_ack_d) begin
                toc_busy_host    <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------------
    // clk1x (33.8688 MHz) state machine: tag update, TOC write, sector replay
    // ------------------------------------------------------------------------
    reg miss_latched_1x;
    wire [15:0] selected_word = (selected_page < 5'd19) ? page_q[selected_page] : 16'd0;

    always @(posedge clk1x) begin
        cd_hps_write    <= 1'b0;
        trackinfo_write <= 1'b0;
        if (rst_1x) begin
            commit_req_s1     <= 1'b0;
            commit_req_s2     <= 1'b0;
            commit_req_d      <= 1'b0;
            commit_pay_1x     <= 34'd0;
            commit_apply_1x   <= 1'b0;
            commit_ack_tog_1x <= 1'b0;

            toc_req_s1        <= 1'b0;
            toc_req_s2        <= 1'b0;
            toc_req_d         <= 1'b0;
            toc_ack_tog_1x    <= 1'b0;
            trackinfo_addr    <= 9'd0;
            trackinfo_data    <= 32'd0;

            state             <= ST_IDLE;
            word_idx          <= 11'd0;
            pointer           <= 16'd0;
            selected_page     <= 5'd0;
            active_slot       <= 5'd0;
            active_lba        <= 24'd0;
            cd_hps_ack        <= 1'b0;
            cd_hps_data       <= 16'd0;

            tag_valid         <= 32'd0;
            cur_gen_1x        <= 4'd0;
            for (ti = 0; ti < SECTORS; ti = ti + 1) begin
                tag_gen[ti] <= 4'd0;
                tag_lba[ti] <= 24'd0;
            end

            miss_latched_1x   <= 1'b0;
            miss_lba_1x       <= 24'd0;
            miss_tog_1x       <= 1'b0;
            last_lba_1x       <= 24'd0;
            last_slot_1x      <= 5'd0;
            consume_tog_1x    <= 1'b0;
            replay_busy_1x    <= 1'b0;
            fill_tog_s1       <= 1'b0;
            fill_tog_s2       <= 1'b0;
            fill_tog_s3       <= 1'b0;
            fill_active_1x    <= 1'b0;
            fill_slot_1x      <= 5'd0;
        end else begin
            fill_tog_s1 <= fill_tog_host;
            fill_tog_s2 <= fill_tog_s1;
            fill_tog_s3 <= fill_tog_s2;
            commit_req_s1 <= commit_req_tog_host;
            commit_req_s2 <= commit_req_s1;
            commit_req_d  <= commit_req_s2;

            toc_req_s1    <= toc_req_tog_host;
            toc_req_s2    <= toc_req_s1;
            toc_req_d     <= toc_req_s2;

            if (toc_req_s2 ^ toc_req_d) begin
                trackinfo_write <= 1'b1;
                trackinfo_addr  <= toc_pay_host[40:32];
                trackinfo_data  <= toc_pay_host[31:0];
                toc_ack_tog_1x  <= ~toc_ack_tog_1x;
            end

            commit_apply_1x <= 1'b0;
            if (commit_req_s2 ^ commit_req_d) begin
                commit_pay_1x   <= commit_pay_host;
                commit_apply_1x <= 1'b1;
            end

            if (commit_apply_1x) begin
                if (commit_pay_1x[33]) begin
                    tag_valid  <= 32'd0;
                    cur_gen_1x <= commit_pay_1x[32:29];
                end else begin
                    tag_valid[commit_pay_1x[28:24]] <= 1'b1;
                    tag_gen[commit_pay_1x[28:24]]   <= commit_pay_1x[32:29];
                    tag_lba[commit_pay_1x[28:24]]   <= commit_pay_1x[23:0];
                end
                miss_latched_1x   <= 1'b0;
                commit_ack_tog_1x <= ~commit_ack_tog_1x;
                if (commit_pay_1x[33] || (commit_pay_1x[28:24] == fill_slot_1x)) begin
                    fill_active_1x <= 1'b0;
                end
            end else if (!cd_hps_req) begin
                miss_latched_1x <= 1'b0;
            end

            if (fill_tog_s2 ^ fill_tog_s3) begin
                fill_active_1x <= 1'b1;
                fill_slot_1x   <= fill_slot_host;
            end

            case (state)
                ST_IDLE: begin
                    cd_hps_ack     <= 1'b0;
                    replay_busy_1x <= 1'b0;
                    if (cd_hps_req && !(commit_req_s2 ^ commit_req_d) && !commit_apply_1x) begin
                        if (hit_found) begin
                            state          <= ST_SEND;
                            cd_hps_ack     <= 1'b1;
                            replay_busy_1x <= 1'b1;
                            active_slot    <= hit_slot;
                            active_lba     <= cd_hps_lba[23:0];
                            selected_page  <= first_word[15:11];
                            pointer        <= first_word + 16'd1;
                            word_idx       <= 11'd0;
                            miss_latched_1x <= 1'b0;
                        end else if (!miss_latched_1x) begin
                            miss_latched_1x <= 1'b1;
                            miss_lba_1x     <= cd_hps_lba[23:0];
                            miss_tog_1x     <= ~miss_tog_1x;
                        end
                    end
                end

                ST_SEND: begin
                    cd_hps_write  <= 1'b1;
                    cd_hps_data   <= selected_word;
                    selected_page <= pointer[15:11];
                    pointer       <= pointer + 16'd1;
                    word_idx      <= word_idx + 11'd1;
                    if (word_idx == 11'(SECTOR_WORDS - 1)) begin
                        state <= ST_DRAIN;
                    end
                end

                ST_DRAIN: begin
                    cd_hps_ack     <= 1'b0;
                    last_lba_1x    <= active_lba;
                    last_slot_1x   <= active_slot;
                    consume_tog_1x <= ~consume_tog_1x;
                    state          <= ST_RELEASE;
                end

                ST_RELEASE: begin
                    replay_busy_1x <= 1'b0;
                    if (!cd_hps_req) begin
                        state <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
