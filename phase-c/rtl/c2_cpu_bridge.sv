// Phase C2: PSX CPU / I-Cache / DMA Bank-0 SDRAM Bridge.
// Connects psx_mister RAM/BIOS/Cache/DMA ports (clk1x & synchronous 3x clock clk3x from stage_b)
// to b2_arbiter's 64-bit Bank 0 client (clk_sdr = 110 MHz) via b2_async_fifo.
// Supports Main RAM (0..2 MiB -> 0x000000..0x1FFFFF) and BIOS slots (4x 512 KiB -> 0x800000..0x9FFFFF),
// strict DMA-write-FIFO -> read RaW ordering, 1..4 word DMA reads, and reset-time BIOS/RAM loader.
module c2_cpu_bridge #(
    parameter integer CMD_DEPTH_LOG2 = 4,
    parameter integer RSP_DEPTH_LOG2 = 5,
    // 4-word DMA read bursts in flight. The round trip is ~11 clk1x, so 3 bursts sustain ~1 word/clk1x.
    // Upper bound 4: dma_fifo (16 words) and meta_fifo (3 beats per burst) must hold all of them.
    parameter integer DMA_MAX_INFLIGHT = 3
) (
    // PSX clocks & synchronous reset
    input  wire        clk1x,
    input  wire        clk3x,
    input  wire        rst_psx,

    // psx_mister RAM/BIOS/Cache/DMA request interface (clk1x)
    input  wire        ram_ena,
    input  wire        ram_rnw,
    input  wire        ram_dma,
    input  wire        ram_cache,
    input  wire [1:0]  ram_cntDMA,
    input  wire [24:0] ram_Adr,
    input  wire [3:0]  ram_be,
    input  wire [31:0] ram_dataWrite,
    output reg         ram_done,
    output reg  [31:0] ram_dataRead32,

    // psx_mister I-cache fill interface (clk3x)
    output reg  [3:0]  cache_wr,
    output reg  [31:0] cache_data,
    output reg  [7:0]  cache_addr,

    // psx_mister DMA write FIFO drain (clk3x, connected to SyncFifoFallThrough DMAfifoOut)
    input  wire [22:0] ram_dmafifo_adr,
    input  wire [31:0] ram_dmafifo_data,
    input  wire        ram_dmafifo_empty,
    output wire        ram_dmafifo_read,

    // psx_mister DMA read stream (clk1x)
    output reg         dma_wr,
    output reg         dma_reqprocessed,
    output reg  [31:0] dma_data,

    // Reset-time loader port (clk_sdr domain, active when loader_active == 1)
    input  wire        loader_active,
    input  wire        loader_req_valid,
    input  wire        loader_req_write,
    input  wire        loader_req_last,
    input  wire [23:3] loader_req_addr,
    input  wire [63:0] loader_req_wdata,
    input  wire [7:0]  loader_req_be,
    output wire        loader_req_ready,
    output wire        loader_rsp_valid,
    output wire [63:0] loader_rsp_data,
    output wire        loader_wr_done,

    // b2_arbiter Bank 0 client (clk_sdr domain)
    input  wire        clk_sdr,
    input  wire        rst_sdr,
    output wire        cpu_req_valid,
    output wire        cpu_req_write,
    output wire        cpu_req_last,
    output wire [23:3] cpu_req_addr,
    output wire [63:0] cpu_req_wdata,
    output wire [7:0]  cpu_req_be,
    input  wire        cpu_req_ready,
    input  wire        cpu_rsp_valid,
    input  wire [63:0] cpu_rsp_data,
    input  wire        cpu_wr_done,

    output wire        bridge_idle
);
    // -------------------------------------------------------------------------
    // 1. Synchronous 1x/3x phase tracker (same stage_b MMCM: clk3x = 3 x clk1x)
    // -------------------------------------------------------------------------
    reg clk1x_toggle;
    always @(posedge clk1x) begin
        if (rst_psx) begin
            clk1x_toggle <= 1'b0;
        end else begin
            clk1x_toggle <= ~clk1x_toggle;
        end
    end

    reg clk1x_tog_d0;
    reg clk1x_tog_d1;
    always @(posedge clk3x) begin
        if (rst_psx) begin
            clk1x_tog_d0 <= 1'b0;
            clk1x_tog_d1 <= 1'b0;
        end else begin
            clk1x_tog_d0 <= clk1x_toggle;
            clk1x_tog_d1 <= clk1x_tog_d0;
        end
    end
    // High for exactly one clk3x cycle right before each clk1x rising edge
    wire clk3x_index = (clk1x_tog_d0 ^ clk1x_tog_d1);

    // Address translation matching tools/memory_map.py:
    //   adr_is_bios == 0 -> Main RAM 0x000000..0x1FFFFF
    //   adr_is_bios == 1 -> BIOS slots 0x800000..0x9FFFFF
    function automatic [23:3] map_psx_word_addr(input adr_is_bios, input [20:3] word_off);
        begin
            map_psx_word_addr = {adr_is_bios, 2'b00, word_off};
        end
    endfunction

    // -------------------------------------------------------------------------
    // 2. Async Command & Response FIFOs (clk3x <-> clk_sdr)
    // -------------------------------------------------------------------------
    localparam integer CMD_WIDTH = 1 + 1 + 21 + 64 + 8; // 95 bits
    localparam integer RSP_DEPTH = 1 << RSP_DEPTH_LOG2;
    localparam [RSP_DEPTH_LOG2+1:0] RSP_ACCEPT_LIMIT = (RSP_DEPTH_LOG2+2)'(RSP_DEPTH - 4);

    reg                  cmd_push;
    reg  [CMD_WIDTH-1:0] cmd_wdata;
    wire                 cmd_w_full_unused;
    wire                 cmd_w_almost_full;
    wire                 cmd_w_empty;
    wire [CMD_DEPTH_LOG2:0] cmd_w_used_unused;

    wire                 cmd_pop;
    wire [CMD_WIDTH-1:0] cmd_rdata;
    wire                 cmd_r_empty;

    b2_async_fifo #(
        .WIDTH(CMD_WIDTH),
        .DEPTH_LOG2(CMD_DEPTH_LOG2),
        .ALMOST_FULL_MARGIN(4),
        .REG_OUT(1)
    ) u_cmd_fifo (
        .w_clk        (clk3x),
        .w_rst        (rst_psx),
        .w_en         (cmd_push),
        .w_data       (cmd_wdata),
        .w_full       (cmd_w_full_unused),
        .w_almost_full(cmd_w_almost_full),
        .w_empty      (cmd_w_empty),
        .w_used       (cmd_w_used_unused),
        .r_clk        (clk_sdr),
        .r_rst        (rst_sdr),
        .r_en         (cmd_pop),
        .r_data       (cmd_rdata),
        .r_empty      (cmd_r_empty)
    );

    wire                    rsp_w_full_unused;
    wire                    rsp_w_almost_full_unused;
    wire                    rsp_w_empty_unused;
    wire [RSP_DEPTH_LOG2:0] rsp_w_used;
    wire                    rsp_r_empty;
    wire [63:0]             rsp_r_data;
    wire                    rsp_pop;

    wire                    b_cmd_write = cmd_rdata[CMD_WIDTH-1];
    wire                    b_cmd_last  = cmd_rdata[CMD_WIDTH-2];
    wire [23:3]             b_cmd_addr  = cmd_rdata[72 +: 21];
    wire [63:0]             b_cmd_wdata = cmd_rdata[8 +: 64];
    wire [7:0]              b_cmd_be    = cmd_rdata[0 +: 8];

    reg  [RSP_DEPTH_LOG2:0] bridge_rd_inflight;
    reg  [3:0]              sdr_wr_inflight;
    reg  [7:0]              rd_owner_is_ldr;
    reg  [2:0]              rd_own_wptr, rd_own_rptr;
    reg  [7:0]              wr_owner_is_ldr;
    reg  [2:0]              wr_own_wptr, wr_own_rptr;

    wire                    rsp_is_ldr  = rd_owner_is_ldr[rd_own_rptr];
    wire                    wr_is_ldr   = wr_owner_is_ldr[wr_own_rptr];
    wire                    rsp_fifo_wr = cpu_rsp_valid && !rsp_is_ldr && (bridge_rd_inflight != {(RSP_DEPTH_LOG2+1){1'b0}});

    b2_async_fifo #(
        .WIDTH(64),
        .DEPTH_LOG2(RSP_DEPTH_LOG2),
        .ALMOST_FULL_MARGIN(4),
        .REG_OUT(1)
    ) u_rsp_fifo (
        .w_clk        (clk_sdr),
        .w_rst        (rst_sdr),
        .w_en         (rsp_fifo_wr),
        .w_data       (cpu_rsp_data),
        .w_full       (rsp_w_full_unused),
        .w_almost_full(rsp_w_almost_full_unused),
        .w_empty      (rsp_w_empty_unused),
        .w_used       (rsp_w_used),
        .r_clk        (clk3x),
        .r_rst        (rst_psx),
        .r_en         (rsp_pop),
        .r_data       (rsp_r_data),
        .r_empty      (rsp_r_empty)
    );

    // clk_sdr side: registered response-FIFO backpressure + per-transaction loader/CPU owner tracking
    reg rsp_can_accept_reg;
    reg sdr_idle_sdr_reg;
    wire bridge_rd_issue = cmd_pop && !b_cmd_write;
    wire bridge_wr_issue = cmd_pop &&  b_cmd_write;
    wire cpu_req_fire    = cpu_req_valid && cpu_req_ready;
    wire bridge_wr_done  = cpu_wr_done && !wr_is_ldr && (sdr_wr_inflight != 4'd0);
    wire [RSP_DEPTH_LOG2+1:0] rsp_reserved = {1'b0, rsp_w_used} + {1'b0, bridge_rd_inflight};
    always @(posedge clk_sdr) begin
        if (rst_sdr) begin
            bridge_rd_inflight <= {(RSP_DEPTH_LOG2+1){1'b0}};
            sdr_wr_inflight    <= 4'd0;
            rsp_can_accept_reg <= 1'b1;
            sdr_idle_sdr_reg   <= 1'b1;
            rd_owner_is_ldr    <= 8'd0;
            rd_own_wptr        <= 3'd0;
            rd_own_rptr        <= 3'd0;
            wr_owner_is_ldr    <= 8'd0;
            wr_own_wptr        <= 3'd0;
            wr_own_rptr        <= 3'd0;
        end else begin
            bridge_rd_inflight <= bridge_rd_inflight + {{RSP_DEPTH_LOG2{1'b0}}, bridge_rd_issue}
                                                     - {{RSP_DEPTH_LOG2{1'b0}}, rsp_fifo_wr};
            sdr_wr_inflight    <= sdr_wr_inflight + {3'd0, bridge_wr_issue} - {3'd0, bridge_wr_done};
            rsp_can_accept_reg <= (rsp_reserved <= RSP_ACCEPT_LIMIT);
            sdr_idle_sdr_reg   <= cmd_r_empty &&
                                  (bridge_rd_inflight == {(RSP_DEPTH_LOG2+1){1'b0}}) &&
                                  (sdr_wr_inflight == 4'd0) && !rsp_fifo_wr;

            if (cpu_req_fire && !cpu_req_write) begin
                rd_owner_is_ldr[rd_own_wptr] <= loader_active;
                rd_own_wptr                  <= rd_own_wptr + 3'd1;
            end
            if (cpu_rsp_valid) begin
                rd_own_rptr <= rd_own_rptr + 3'd1;
            end

            if (cpu_req_fire && cpu_req_write) begin
                wr_owner_is_ldr[wr_own_wptr] <= loader_active;
                wr_own_wptr                  <= wr_own_wptr + 3'd1;
            end
            if (cpu_wr_done) begin
                wr_own_rptr <= wr_own_rptr + 3'd1;
            end
        end
    end

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg sdr_idle_s1_reg, sdr_idle_s2_reg;
    always @(posedge clk3x) begin
        if (rst_psx) begin
            sdr_idle_s1_reg <= 1'b0;
            sdr_idle_s2_reg <= 1'b0;
        end else begin
            sdr_idle_s1_reg <= sdr_idle_sdr_reg;
            sdr_idle_s2_reg <= sdr_idle_s1_reg;
        end
    end

    wire b_req_valid = !loader_active && !cmd_r_empty && (b_cmd_write || rsp_can_accept_reg);
    assign cmd_pop   = b_req_valid && cpu_req_ready;

    assign cpu_req_valid = loader_active ? loader_req_valid : b_req_valid;
    assign cpu_req_write = loader_active ? loader_req_write : b_cmd_write;
    assign cpu_req_last  = loader_active ? loader_req_last  : b_cmd_last;
    assign cpu_req_addr  = loader_active ? loader_req_addr  : b_cmd_addr;
    assign cpu_req_wdata = loader_active ? loader_req_wdata : b_cmd_wdata;
    assign cpu_req_be    = loader_active ? loader_req_be    : b_cmd_be;

    assign loader_req_ready = loader_active ? cpu_req_ready : 1'b0;
    assign loader_rsp_valid = cpu_rsp_valid && rsp_is_ldr;
    assign loader_rsp_data  = cpu_rsp_data;
    assign loader_wr_done   = cpu_wr_done && wr_is_ldr;

    // -------------------------------------------------------------------------
    // 3. Synchronous Read Expectation FIFO (meta_fifo, clk3x) & DMA Word FIFO
    // -------------------------------------------------------------------------
    localparam [1:0] KIND_CPU32  = 2'd0;
    localparam [1:0] KIND_ICACHE = 2'd1;
    localparam [1:0] KIND_DMA    = 2'd2;

    // Meta entry (16 bits):
    //   [15:14] kind
    //   [13]    need_low  (extract rsp[31:0])
    //   [12]    need_high (extract rsp[63:32])
    //   [11]    is_final_beat (final 64-bit beat of this read tx)
    //   [10]    ic_is_first_beat (word w0 comes from this beat)
    //   [9:8]   start_idx (cache word index 0..3 for beat's first word)
    //   [7:0]   ic_addr   (cache_addr = ram_Adr[11:4])
    localparam integer META_DEPTH = 16;
    reg [15:0] meta_mem [0:META_DEPTH-1];
    reg [3:0]  meta_wptr, meta_rptr;
    reg [4:0]  meta_cnt;

    wire meta_almost_full = (meta_cnt >= 5'(META_DEPTH - 3));
    wire meta_empty       = (meta_cnt == 5'd0);
    wire [15:0] meta_head = meta_mem[meta_rptr];

    reg        meta_push;
    reg [15:0] meta_wdata;
    wire       meta_pop;

    always @(posedge clk3x) begin
        if (rst_psx) begin
            meta_wptr <= 4'd0;
            meta_rptr <= 4'd0;
            meta_cnt  <= 5'd0;
        end else begin
            if (meta_push) begin
                meta_mem[meta_wptr] <= meta_wdata;
                meta_wptr <= meta_wptr + 4'd1;
            end
            if (meta_pop) begin
                meta_rptr <= meta_rptr + 4'd1;
            end
            meta_cnt <= meta_cnt + {4'd0, meta_push} - {4'd0, meta_pop};
        end
    end

    // DMA read output word FIFO: {last_word_of_burst, word[31:0]}
    localparam integer DMA_FIFO_DEPTH = 16;
    reg [32:0] dma_fifo_mem [0:DMA_FIFO_DEPTH-1];
    reg [3:0]  dma_fifo_wptr, dma_fifo_rptr;
    reg [4:0]  dma_fifo_cnt;

    wire        dma_fifo_full  = (dma_fifo_cnt == 5'(DMA_FIFO_DEPTH));
    wire        dma_fifo_empty = (dma_fifo_cnt == 5'd0);
    wire [32:0] dma_fifo_head  = dma_fifo_mem[dma_fifo_rptr];

    reg         dma_fifo_push;
    reg [32:0]  dma_fifo_wdata;
    wire        dma_fifo_pop;
    wire        dma_fifo_will_full = dma_fifo_full ||
                                     ((dma_fifo_cnt == 5'(DMA_FIFO_DEPTH - 1)) && dma_fifo_push && !dma_fifo_pop);

    always @(posedge clk3x) begin
        if (rst_psx) begin
            dma_fifo_wptr <= 4'd0;
            dma_fifo_rptr <= 4'd0;
            dma_fifo_cnt  <= 5'd0;
        end else begin
            if (dma_fifo_push) begin
                dma_fifo_mem[dma_fifo_wptr] <= dma_fifo_wdata;
                dma_fifo_wptr <= dma_fifo_wptr + 4'd1;
            end
            if (dma_fifo_pop) begin
                dma_fifo_rptr <= dma_fifo_rptr + 4'd1;
            end
            dma_fifo_cnt <= dma_fifo_cnt + {4'd0, dma_fifo_push} - {4'd0, dma_fifo_pop};
        end
    end

    // -------------------------------------------------------------------------
    // 4. Issue FSM (clk3x): samples clk1x ram_ena, drains ram_dmafifo, enqueues cmd_fifo
    // -------------------------------------------------------------------------
    localparam [2:0] ISS_IDLE      = 3'd0;
    localparam [2:0] ISS_ICACHE_B1 = 3'd1;
    localparam [2:0] ISS_DMA_B1    = 3'd2;
    localparam [2:0] ISS_DMA_B2    = 3'd3;

    reg [2:0]  iss_state;
    reg        pend_valid;
    reg        pend_rnw;
    reg        pend_dma;
    reg        pend_cache;
    reg [1:0]  pend_cnt;
    reg [24:0] pend_adr;
    reg [3:0]  pend_be;
    reg [31:0] pend_wdata;

    // Active multi-beat request latched when leaving ISS_IDLE
    reg [23:3] act_qaddr;
    reg [2:0]  act_dma_rem;   // words left after beat 0 (0..3)
    reg [7:0]  act_ic_addr;
    reg [1:0]  act_ic_w0;

    // 1-cycle cooldown after reading FWFT b1_queue ram_dmafifo
    reg        dmafifo_cooldown;
    reg        dmafifo_pop_pulse;
    assign     ram_dmafifo_read = dmafifo_pop_pulse;

    // DMA write combining: one 32-bit word is held until its 64-bit partner arrives, so ascending and
    // descending DMA streams need one SDRAM burst per two words. The held word is always written before
    // any later read is issued (strict RaW) and is flushed alone when no partner shows up in time.
    reg        dma_hold_valid;
    reg [20:2] dma_hold_adr;
    reg [31:0] dma_hold_data;
    reg [2:0]  dma_hold_timer;
    wire       dma_head_valid = !ram_dmafifo_empty && !dmafifo_cooldown;
    wire       dma_head_pairs = dma_hold_valid && (ram_dmafifo_adr[20:3] == dma_hold_adr[20:3]) &&
                                (ram_dmafifo_adr[2] != dma_hold_adr[2]);
    wire       dma_hold_flush = dma_hold_valid && ram_dmafifo_empty && !dmafifo_cooldown &&
                                (pend_valid || (dma_hold_timer == 3'd0));

    // Cross-FSM handshakes to clk1x pulse generator
    reg        wr_done_pend;
    reg [3:0]  dma_ack_pend_cnt;
    reg        inc_dma_ack_pend;
    reg [4:0]  dma_emit_tokens;
    reg [4:0]  dma_burst_ready_cnt;
    reg [2:0]  dma_inflight_bursts;

    // Derived issue helpers (module scope for clean Verilator/XSim checks)
    wire [2:0] pend_dma_nw       = {1'b0, pend_cnt} + 3'd1;
    wire       dma_b0_need_lo    = !pend_adr[2];
    wire       dma_b0_need_hi    = pend_adr[2] || (pend_dma_nw >= 3'd2);
    wire       dma_b0_more       = pend_adr[2] ? (pend_dma_nw > 3'd1) : (pend_dma_nw > 3'd2);
    wire [2:0] dma_b0_consumed   = pend_adr[2] ? 3'd1 : ((pend_dma_nw >= 3'd2) ? 3'd2 : 3'd1);
    wire       dma_b1_need_hi    = (act_dma_rem >= 3'd2);
    wire       dma_b1_more       = (act_dma_rem > 3'd2);
    wire       dma_rd_blocked    = pend_rnw && pend_dma && (dma_inflight_bursts >= 3'(DMA_MAX_INFLIGHT));
    wire       accept_new_pend   = (iss_state == ISS_IDLE) && ram_dmafifo_empty && !dmafifo_cooldown && !dma_hold_valid &&
                                   pend_valid && !cmd_w_almost_full && !meta_almost_full && !dma_rd_blocked;

    wire _unused_sig = &{1'b0, ram_Adr[24], ram_Adr[22:21], ram_Adr[1:0],
                         ram_dmafifo_adr[22:21], ram_dmafifo_adr[1:0],
                         pend_adr[24], pend_adr[22:21], pend_adr[1:0], act_ic_w0};

    always @* begin
        cmd_push          = 1'b0;
        cmd_wdata         = {CMD_WIDTH{1'b0}};
        meta_push         = 1'b0;
        meta_wdata        = 16'd0;
        dmafifo_pop_pulse = 1'b0;
        inc_dma_ack_pend  = 1'b0;

        if (!rst_psx) begin
            case (iss_state)
                ISS_IDLE: begin
                    if ((dma_head_valid || dma_hold_flush) && !cmd_w_almost_full) begin
                        dmafifo_pop_pulse = dma_head_valid;
                        cmd_push  = dma_hold_valid;
                        cmd_wdata = {
                            1'b1, 1'b1,
                            {3'b000, dma_hold_adr[20:3]},
                            (dma_hold_adr[2] ? dma_hold_data : ram_dmafifo_data),
                            (dma_hold_adr[2] ? ram_dmafifo_data : dma_hold_data),
                            {{4{dma_hold_adr[2]  || (dma_head_valid && dma_head_pairs)}},
                             {4{!dma_hold_adr[2] || (dma_head_valid && dma_head_pairs)}}}
                        };
                    end else if (accept_new_pend) begin
                        if (!pend_rnw) begin
                            // CPU 32-bit write
                            cmd_push  = 1'b1;
                            cmd_wdata = {
                                1'b1, 1'b1,
                                map_psx_word_addr(pend_adr[23], pend_adr[20:3]),
                                {pend_wdata, pend_wdata},
                                (pend_adr[2] ? {pend_be, 4'h0} : {4'h0, pend_be})
                            };
                        end else if (pend_cache && pend_adr[23]) begin
                            // Cached BIOS instruction fetch (1 single 32-bit word into I-Cache)
                            cmd_push  = 1'b1;
                            cmd_wdata = {1'b0, 1'b1, map_psx_word_addr(1'b1, pend_adr[20:3]), 64'd0, 8'hFF};
                            meta_push  = 1'b1;
                            meta_wdata = {
                                KIND_ICACHE,
                                !pend_adr[2],
                                pend_adr[2],
                                1'b1,
                                1'b1,
                                pend_adr[3:2],
                                pend_adr[11:4]
                            };
                        end else if (pend_cache) begin
                            // CPU RAM I-Cache fill beat 0: w0=0/1 -> 64b beat at addr[3]=0; w0=2/3 -> 64b beat at addr[3]=1
                            cmd_push  = 1'b1;
                            cmd_wdata = {
                                1'b0, (pend_adr[3] ? 1'b1 : 1'b0),
                                {pend_adr[23], 2'b00, pend_adr[20:4], (pend_adr[3] ? 1'b1 : 1'b0)},
                                64'd0, 8'hFF
                            };
                            meta_push  = 1'b1;
                            meta_wdata = {
                                KIND_ICACHE,
                                (pend_adr[2] == 1'b0), // need_low (w0==0 or w0==2)
                                1'b1,                  // need_high (w0 in 0..3 always ends on odd word)
                                (pend_adr[3] == 1'b1), // is_final_beat
                                1'b1,                  // ic_is_first_beat
                                pend_adr[3:2],         // start_idx = w0
                                pend_adr[11:4]         // cache_addr
                            };
                        end else if (pend_dma) begin
                            // DMA read beat 0: 1..4 32-bit words starting at pend_adr[2]
                            cmd_push  = 1'b1;
                            cmd_wdata = {
                                1'b0, !dma_b0_more,
                                map_psx_word_addr(pend_adr[23], pend_adr[20:3]),
                                64'd0, 8'hFF
                            };
                            meta_push  = 1'b1;
                            meta_wdata = {KIND_DMA, dma_b0_need_lo, dma_b0_need_hi, !dma_b0_more, 1'b0, 2'd0, 8'd0};
                            if (!dma_b0_more) begin
                                inc_dma_ack_pend = 1'b1;
                            end
                        end else begin
                            // Uncached CPU or BIOS 32-bit read
                            cmd_push  = 1'b1;
                            cmd_wdata = {1'b0, 1'b1, map_psx_word_addr(pend_adr[23], pend_adr[20:3]), 64'd0, 8'hFF};
                            meta_push  = 1'b1;
                            meta_wdata = {KIND_CPU32, !pend_adr[2], pend_adr[2], 1'b1, 1'b0, 2'd0, 8'd0};
                        end
                    end
                end

                ISS_ICACHE_B1: begin
                    cmd_push  = 1'b1;
                    cmd_wdata = {1'b0, 1'b1, act_qaddr, 64'd0, 8'hFF};
                    meta_push  = 1'b1;
                    meta_wdata = {KIND_ICACHE, 1'b1, 1'b1, 1'b1, 1'b0, 2'd2, act_ic_addr};
                end

                ISS_DMA_B1: begin
                    cmd_push  = 1'b1;
                    cmd_wdata = {1'b0, !dma_b1_more, act_qaddr, 64'd0, 8'hFF};
                    meta_push  = 1'b1;
                    meta_wdata = {KIND_DMA, 1'b1, dma_b1_need_hi, !dma_b1_more, 1'b0, 2'd0, 8'd0};
                    if (!dma_b1_more) begin
                        inc_dma_ack_pend = 1'b1;
                    end
                end

                ISS_DMA_B2: begin
                    cmd_push  = 1'b1;
                    cmd_wdata = {1'b0, 1'b1, act_qaddr, 64'd0, 8'hFF};
                    meta_push  = 1'b1;
                    meta_wdata = {KIND_DMA, 1'b1, 1'b0, 1'b1, 1'b0, 2'd0, 8'd0};
                    inc_dma_ack_pend = 1'b1;
                end

                default: begin
                end
            endcase
        end
    end

    always @(posedge clk3x) begin
        if (rst_psx) begin
            iss_state        <= ISS_IDLE;
            pend_valid       <= 1'b0;
            pend_rnw         <= 1'b0;
            pend_dma         <= 1'b0;
            pend_cache       <= 1'b0;
            pend_cnt         <= 2'd0;
            pend_adr         <= 25'd0;
            pend_be          <= 4'd0;
            pend_wdata       <= 32'd0;
            act_qaddr        <= 21'd0;
            act_dma_rem      <= 3'd0;
            act_ic_addr      <= 8'd0;
            act_ic_w0        <= 2'd0;
            dmafifo_cooldown <= 1'b0;
            dma_hold_valid   <= 1'b0;
            dma_hold_adr     <= 19'd0;
            dma_hold_data    <= 32'd0;
            dma_hold_timer   <= 3'd0;
        end else begin
            dmafifo_cooldown <= dmafifo_pop_pulse;

            if (dma_hold_timer != 3'd0) dma_hold_timer <= dma_hold_timer - 3'd1;
            if (dmafifo_pop_pulse && !dma_head_pairs) begin
                // Start a new pair; a previous unpaired word is pushed in this same cycle
                dma_hold_valid <= 1'b1;
                dma_hold_adr   <= ram_dmafifo_adr[20:2];
                dma_hold_data  <= ram_dmafifo_data;
                dma_hold_timer <= 3'd7;
            end else if (cmd_push && dma_hold_valid) begin
                dma_hold_valid <= 1'b0;
            end

            if (accept_new_pend) begin
                pend_valid <= 1'b0;
            end
            if (clk3x_index && ram_ena) begin
                pend_valid <= 1'b1;
                pend_rnw   <= ram_rnw;
                pend_dma   <= ram_dma;
                pend_cache <= ram_cache;
                pend_cnt   <= ram_cntDMA;
                pend_adr   <= ram_Adr;
                pend_be    <= ram_be;
                pend_wdata <= ram_dataWrite;
            end

            case (iss_state)
                ISS_IDLE: begin
                    if (accept_new_pend) begin
                        if (pend_rnw && pend_cache && !pend_adr[23] && (pend_adr[3] == 1'b0)) begin
                            act_qaddr   <= {pend_adr[23], 2'b00, pend_adr[20:4], 1'b1};
                            act_ic_addr <= pend_adr[11:4];
                            act_ic_w0   <= pend_adr[3:2];
                            iss_state   <= ISS_ICACHE_B1;
                        end else if (pend_rnw && pend_dma) begin
                            if (pend_dma_nw > dma_b0_consumed) begin
                                act_qaddr   <= map_psx_word_addr(pend_adr[23], pend_adr[20:3]) + 21'd1;
                                act_dma_rem <= pend_dma_nw - dma_b0_consumed;
                                iss_state   <= ISS_DMA_B1;
                            end
                        end
                    end
                end

                ISS_ICACHE_B1: begin
                    iss_state <= ISS_IDLE;
                end

                ISS_DMA_B1: begin
                    if (act_dma_rem > 3'd2) begin
                        act_qaddr   <= act_qaddr + 21'd1;
                        act_dma_rem <= act_dma_rem - 3'd2;
                        iss_state   <= ISS_DMA_B2;
                    end else begin
                        iss_state <= ISS_IDLE;
                    end
                end

                ISS_DMA_B2: begin
                    iss_state <= ISS_IDLE;
                end

                default: iss_state <= ISS_IDLE;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 5. Response Unpack FSM (clk3x): pops rsp_fifo + meta_fifo, drives I-cache & DMA FIFO
    // -------------------------------------------------------------------------
    localparam [1:0] RSP_IDLE    = 2'd0;
    localparam [1:0] RSP_IC_HI   = 2'd1;
    localparam [1:0] RSP_DMA_HI  = 2'd2;

    reg [1:0]  rsp_state;
    reg [31:0] rsp_hi_hold;
    reg [1:0]  rsp_hi_idx;
    reg [7:0]  rsp_ic_addr_hold;
    reg        rsp_hi_final;

    reg [31:0] ic_word0_hold;
    reg [31:0] cpu32_data_hold;
    reg        cpu32_done_pend;
    wire       cpu32_done_taken;
    wire       wr_done_taken;

    wire [1:0] h_kind      = meta_head[15:14];
    wire       h_need_lo   = meta_head[13];
    wire       h_need_hi   = meta_head[12];
    wire       h_final     = meta_head[11];
    wire       h_ic_first  = meta_head[10];
    wire [1:0] h_start_idx = meta_head[9:8];
    wire [7:0] h_ic_addr   = meta_head[7:0];

    wire can_pop_rsp = (rsp_state == RSP_IDLE) && !rsp_r_empty && !meta_empty &&
                       ((h_kind != KIND_DMA) || !dma_fifo_will_full);

    assign rsp_pop  = can_pop_rsp;
    assign meta_pop = can_pop_rsp;

    always @(posedge clk3x) begin
        if (rst_psx) begin
            rsp_state        <= RSP_IDLE;
            rsp_hi_hold      <= 32'd0;
            rsp_hi_idx       <= 2'd0;
            rsp_ic_addr_hold <= 8'd0;
            rsp_hi_final     <= 1'b0;
            ic_word0_hold    <= 32'd0;
            cpu32_data_hold  <= 32'd0;
            cpu32_done_pend  <= 1'b0;
            wr_done_pend     <= 1'b0;
            cache_wr         <= 4'd0;
            cache_data       <= 32'd0;
            cache_addr       <= 8'd0;
            dma_fifo_push    <= 1'b0;
            dma_fifo_wdata   <= 33'd0;
        end else begin
            cache_wr      <= 4'd0;
            dma_fifo_push <= 1'b0;

            if (wr_done_taken) begin
                wr_done_pend <= 1'b0;
            end
            if (accept_new_pend && !pend_rnw) begin
                wr_done_pend <= 1'b1;
            end

            if (cpu32_done_taken) begin
                cpu32_done_pend <= 1'b0;
            end

            case (rsp_state)
                RSP_IDLE: begin
                    if (can_pop_rsp) begin
                        if (h_kind == KIND_CPU32) begin
                            cpu32_data_hold <= h_need_hi ? rsp_r_data[63:32] : rsp_r_data[31:0];
                            cpu32_done_pend <= 1'b1;
                        end else if (h_kind == KIND_ICACHE) begin
                            cache_addr <= h_ic_addr;
                            if (h_need_lo) begin
                                cache_wr   <= (4'b0001 << h_start_idx);
                                cache_data <= rsp_r_data[31:0];
                                if (h_ic_first) ic_word0_hold <= rsp_r_data[31:0];
                                if (h_need_hi) begin
                                    rsp_hi_hold      <= rsp_r_data[63:32];
                                    rsp_hi_idx       <= h_start_idx + 2'd1;
                                    rsp_ic_addr_hold <= h_ic_addr;
                                    rsp_hi_final     <= h_final;
                                    rsp_state        <= RSP_IC_HI;
                                end else if (h_final) begin
                                    cpu32_data_hold <= h_ic_first ? rsp_r_data[31:0] : ic_word0_hold;
                                    cpu32_done_pend <= 1'b1;
                                end
                            end else begin
                                // h_need_lo==0 means w0==1 or w0==3 -> single word from high half
                                cache_wr   <= (4'b0001 << h_start_idx);
                                cache_data <= rsp_r_data[63:32];
                                if (h_ic_first) ic_word0_hold <= rsp_r_data[63:32];
                                if (h_final) begin
                                    cpu32_data_hold <= h_ic_first ? rsp_r_data[63:32] : ic_word0_hold;
                                    cpu32_done_pend <= 1'b1;
                                end
                            end
                        end else begin
                            // KIND_DMA
                            if (h_need_lo) begin
                                dma_fifo_push <= 1'b1;
                                if (h_need_hi) begin
                                    dma_fifo_wdata <= {1'b0, rsp_r_data[31:0]};
                                    rsp_hi_hold    <= rsp_r_data[63:32];
                                    rsp_hi_final   <= h_final;
                                    rsp_state      <= RSP_DMA_HI;
                                end else begin
                                    dma_fifo_wdata <= {h_final, rsp_r_data[31:0]};
                                end
                            end else begin
                                dma_fifo_push  <= 1'b1;
                                dma_fifo_wdata <= {h_final, rsp_r_data[63:32]};
                            end
                        end
                    end
                end

                RSP_IC_HI: begin
                    cache_addr <= rsp_ic_addr_hold;
                    cache_wr   <= (4'b0001 << rsp_hi_idx);
                    cache_data <= rsp_hi_hold;
                    if (rsp_hi_final) begin
                        cpu32_data_hold <= ic_word0_hold;
                        cpu32_done_pend <= 1'b1;
                    end
                    rsp_state <= RSP_IDLE;
                end

                RSP_DMA_HI: begin
                    if (!dma_fifo_will_full) begin
                        dma_fifo_push  <= 1'b1;
                        dma_fifo_wdata <= {rsp_hi_final, rsp_hi_hold};
                        rsp_state      <= RSP_IDLE;
                    end
                end

                default: rsp_state <= RSP_IDLE;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 6. PSX 1x Output Emitter (driven in clk3x on clk3x_index edges)
    // -------------------------------------------------------------------------
    // Ensures every clk1x output pulse holds steady across one full clk1x period,
    // dma_reqprocessed leads dma_wr by at least one clk1x cycle, and each 1..4-word
    // DMA burst emits atomically on consecutive clk1x cycles with zero mid-burst gaps.
    wire emit_wr_done        = clk3x_index && wr_done_pend && !cpu32_done_pend;
    wire emit_cpu_done       = clk3x_index && cpu32_done_pend;
    wire emit_dma_ack        = clk3x_index && (dma_ack_pend_cnt != 4'd0);
    wire emit_dma_word       = clk3x_index && !dma_fifo_empty &&
                               (dma_emit_tokens != 5'd0) && (dma_burst_ready_cnt != 5'd0);
    wire dma_burst_push_done = dma_fifo_push && dma_fifo_wdata[32];
    wire dma_burst_emit_done = emit_dma_word && dma_fifo_head[32];

    assign wr_done_taken    = emit_wr_done;
    assign cpu32_done_taken = emit_cpu_done;
    assign dma_fifo_pop     = emit_dma_word;

    always @(posedge clk3x) begin
        if (rst_psx) begin
            dma_ack_pend_cnt    <= 4'd0;
            dma_emit_tokens     <= 5'd0;
            dma_burst_ready_cnt <= 5'd0;
            dma_inflight_bursts <= 3'd0;
            ram_done            <= 1'b0;
            ram_dataRead32      <= 32'd0;
            dma_reqprocessed    <= 1'b0;
            dma_wr              <= 1'b0;
            dma_data            <= 32'd0;
        end else begin
            dma_ack_pend_cnt    <= dma_ack_pend_cnt    + {3'd0, inc_dma_ack_pend} - {3'd0, emit_dma_ack};
            // Token granted once dma_reqprocessed was pulsed -> consumed on last word of burst
            dma_emit_tokens     <= dma_emit_tokens     + {4'd0, emit_dma_ack}
                                                       - {4'd0, dma_burst_emit_done};
            dma_burst_ready_cnt <= dma_burst_ready_cnt + {4'd0, dma_burst_push_done}
                                                       - {4'd0, dma_burst_emit_done};
            dma_inflight_bursts <= dma_inflight_bursts + {2'd0, (accept_new_pend && pend_rnw && pend_dma)}
                                                       - {2'd0, dma_burst_emit_done};

            if (clk3x_index) begin
                ram_done <= emit_wr_done || emit_cpu_done;
                if (emit_cpu_done) begin
                    ram_dataRead32 <= cpu32_data_hold;
                end

                dma_reqprocessed <= emit_dma_ack;
                dma_wr           <= emit_dma_word;
                if (emit_dma_word) begin
                    dma_data <= dma_fifo_head[31:0];
                end
            end
        end
    end

    reg [1:0] idle_quiet_cnt;
    always @(posedge clk3x) begin
        if (rst_psx) begin
            idle_quiet_cnt <= 2'd0;
        end else if (cmd_push || !cmd_w_empty) begin
            idle_quiet_cnt <= 2'd0;
        end else if (idle_quiet_cnt != 2'd3) begin
            idle_quiet_cnt <= idle_quiet_cnt + 2'd1;
        end
    end

    assign bridge_idle = (iss_state == ISS_IDLE) && !pend_valid && cmd_w_empty && (idle_quiet_cnt == 2'd3) &&
                         meta_empty && (rsp_state == RSP_IDLE) && rsp_r_empty && !dma_fifo_push &&
                         dma_fifo_empty && !wr_done_pend && !cpu32_done_pend &&
                         (dma_ack_pend_cnt == 4'd0) && (dma_emit_tokens == 5'd0) &&
                         (dma_burst_ready_cnt == 5'd0) && (dma_inflight_bursts == 3'd0) &&
                         !dma_wr && !ram_done && ram_dmafifo_empty && !dma_hold_valid && sdr_idle_s2_reg;
endmodule
