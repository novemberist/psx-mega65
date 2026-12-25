// Local 128 KiB BRAM (32 x RAMB36E1 = 16,384 x 64-bit QWORDs) and persistence/CRC-32 guard
// for Memory Card 1 in clk2x (67.7376 MHz). Keeps dirty flag and last committed copy/CRC intact
// until an explicit 128 KiB export commit succeeds.
module d3_memcard_store (
    input  wire        clk2x,
    input  wire        rst_2x,

    // Core DDRAM window 0x0100000..0x011FFFF (memcard + joypad_mem in clk2x)
    input  wire        mc_we,
    input  wire        mc_rd,
    input  wire [16:3] mc_addr,      // QWORD index 0..16383
    input  wire [7:0]  mc_burstcnt,  // 1..128 QWORDs
    input  wire [63:0] mc_din,
    input  wire [7:0]  mc_be,
    output wire        mc_busy,
    output reg  [63:0] mc_dout,
    output reg         mc_dout_ready,

    // Host persistence guard & dual-copy commit/abort tracking
    input  wire        memcard_changed,
    input  wire        saving_memcard,
    input  wire        host_load_req,
    input  wire        host_save_req,
    input  wire        host_save_commit,
    input  wire        host_save_abort,
    input  wire        export_word_valid,
    input  wire [15:0] export_word_data,
    input  wire        host_direct_we   = 1'b0,
    input  wire [13:0] host_direct_addr = 14'd0,
    input  wire [63:0] host_direct_din  = 64'd0,
    input  wire        host_direct_done = 1'b0,
    input  wire        host_direct_copy = 1'b0,

    output reg         core_memcard_load,
    output reg         core_memcard_save,
    output reg         dirty_latched,
    output reg         active_copy,
    output reg  [31:0] generation,
    output reg  [31:0] committed_crc,
    output wire [31:0] export_crc,
    output reg  [16:0] export_word_cnt,
    output reg         save_in_progress
);
    // 16,384 x 64-bit = 128 KiB BRAM (infers 32 x RAMB36E1 on 7-series)
    (* ram_style = "block" *) reg [63:0] mem [0:16383];

    reg [63:0] bram_q;
    reg [13:0] rd_addr;
    reg [7:0]  rd_rem;
    reg        state_read;
    reg        pipe_valid;

    assign mc_busy = state_read || host_direct_we;

    wire [13:0] mem_rw_addr = state_read ? rd_addr : (host_direct_we ? host_direct_addr : mc_addr[16:3]);
    wire        mem_we_en   = !state_read && (host_direct_we || mc_we);
    wire [63:0] mem_din_mux = host_direct_we ? host_direct_din : mc_din;
    wire [7:0]  mem_be_mux  = host_direct_we ? 8'hFF : mc_be;

    always @(posedge clk2x) begin
        if (mem_we_en) begin
            if (mem_be_mux[0]) mem[mem_rw_addr][ 7: 0] <= mem_din_mux[ 7: 0];
            if (mem_be_mux[1]) mem[mem_rw_addr][15: 8] <= mem_din_mux[15: 8];
            if (mem_be_mux[2]) mem[mem_rw_addr][23:16] <= mem_din_mux[23:16];
            if (mem_be_mux[3]) mem[mem_rw_addr][31:24] <= mem_din_mux[31:24];
            if (mem_be_mux[4]) mem[mem_rw_addr][39:32] <= mem_din_mux[39:32];
            if (mem_be_mux[5]) mem[mem_rw_addr][47:40] <= mem_din_mux[47:40];
            if (mem_be_mux[6]) mem[mem_rw_addr][55:48] <= mem_din_mux[55:48];
            if (mem_be_mux[7]) mem[mem_rw_addr][63:56] <= mem_din_mux[63:56];
        end
        bram_q <= mem[mem_rw_addr];
    end

    always @(posedge clk2x) begin
        mc_dout_ready <= 1'b0;
        if (rst_2x) begin
            state_read <= 1'b0;
            rd_addr    <= 14'd0;
            rd_rem     <= 8'd0;
            pipe_valid <= 1'b0;
            mc_dout    <= 64'd0;
        end else begin
            if (pipe_valid) begin
                mc_dout       <= bram_q;
                mc_dout_ready <= 1'b1;
                pipe_valid    <= 1'b0;
            end

            if (!state_read) begin
                if (mc_rd && (mc_burstcnt != 8'd0)) begin
                    pipe_valid <= 1'b1;
                    if (mc_burstcnt > 8'd1) begin
                        state_read <= 1'b1;
                        rd_addr    <= mc_addr[16:3] + 14'd1;
                        rd_rem     <= mc_burstcnt - 8'd1;
                    end
                end
            end else begin
                pipe_valid <= 1'b1;
                if (rd_rem == 8'd1) begin
                    state_read <= 1'b0;
                end else begin
                    rd_addr <= rd_addr + 14'd1;
                    rd_rem  <= rd_rem - 8'd1;
                end
            end
        end
    end

    // IEEE CRC-32 byte step (LSB-first, polynomial 0xEDB88320)
    function automatic [31:0] crc32_byte(input [31:0] crc, input [7:0] data_b);
        reg [31:0] c;
        integer k;
        begin
            c = crc ^ {24'd0, data_b};
            for (k = 0; k < 8; k = k + 1) begin
                if (c[0]) c = (c >> 1) ^ 32'hEDB88320;
                else      c = (c >> 1);
            end
            crc32_byte = c;
        end
    endfunction

    function automatic [31:0] crc32_halfword(input [31:0] crc, input [15:0] hw);
        reg [31:0] c1;
        begin
            c1 = crc32_byte(crc, hw[7:0]);
            crc32_halfword = crc32_byte(c1, hw[15:8]);
        end
    endfunction

    reg [31:0] running_crc;
    reg        load_in_progress;
    assign export_crc = ~running_crc;

    wire [31:0] next_crc = (export_word_valid && (export_word_cnt < 17'd65536))
                         ? crc32_halfword(running_crc, export_word_data)
                         : running_crc;
    wire [16:0] next_word_cnt = (export_word_valid && (export_word_cnt < 17'd65536))
                              ? (export_word_cnt + 17'd1)
                              : export_word_cnt;
    wire load_done_pulse = load_in_progress && !host_direct_we && mem_we_en && (mem_rw_addr == 14'h3FFF);

    initial dirty_latched = 1'b0;

    always @(posedge clk2x) begin
        core_memcard_load <= 1'b0;
        core_memcard_save <= 1'b0;
        if (rst_2x) begin
            // dirty_latched is deliberately kept: the BRAM survives a warm reset, so the firmware can
            // still persist blocks the game wrote shortly before the reset button was pressed.
            if (memcard_changed) dirty_latched <= 1'b1;
            active_copy      <= 1'b0;
            generation       <= 32'd0;
            committed_crc    <= 32'd0;
            running_crc      <= 32'hFFFFFFFF;
            export_word_cnt  <= 17'd0;
            save_in_progress <= 1'b0;
            load_in_progress <= 1'b0;
        end else begin
            if (host_load_req && !save_in_progress && !saving_memcard) begin
                core_memcard_load <= 1'b1;
                load_in_progress  <= 1'b1;
            end else if (host_direct_done && !save_in_progress && !saving_memcard) begin
                load_in_progress <= 1'b0;
                active_copy      <= host_direct_copy;
                if (!memcard_changed) begin
                    dirty_latched <= 1'b0;
                end
            end else if (load_done_pulse) begin
                load_in_progress <= 1'b0;
                if (!memcard_changed) begin
                    dirty_latched <= 1'b0;
                end
            end

            if (memcard_changed) begin
                dirty_latched <= 1'b1;
            end

            if (host_save_req && dirty_latched && !load_in_progress && !save_in_progress && !saving_memcard) begin
                core_memcard_save <= 1'b1;
                save_in_progress  <= 1'b1;
                running_crc       <= 32'hFFFFFFFF;
                export_word_cnt   <= 17'd0;
            end else if (save_in_progress) begin
                running_crc     <= next_crc;
                export_word_cnt <= next_word_cnt;

                if (host_save_abort) begin
                    // Keep dirty_latched, active_copy, generation, and committed_crc untouched
                    save_in_progress <= 1'b0;
                    export_word_cnt  <= 17'd0;
                end else if (host_save_commit && (next_word_cnt == 17'd65536)) begin
                    active_copy      <= ~active_copy;
                    generation       <= generation + 32'd1;
                    committed_crc    <= ~next_crc;
                    save_in_progress <= 1'b0;
                    if (!memcard_changed) begin
                        dirty_latched <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
