`timescale 1ns/1ps

module d3_memcard_tb;
    reg clk2x = 1'b0;
    always #7.3815 clk2x = ~clk2x;

    reg clk1x = 1'b0;
    always @(posedge clk2x) clk1x <= ~clk1x;

    reg rst_2x = 1'b1;
    reg core_rst = 1'b1;

    // Pause control: memcard.vhd pause=1 -> paused -> system_paused after small delay
    wire mc_pause;
    reg  system_paused = 1'b0;
    reg [2:0] pause_dly = 3'd0;
    always @(posedge clk2x) begin
        if (core_rst) begin
            pause_dly     <= 3'd0;
            system_paused <= 1'b0;
        end else begin
            pause_dly <= {pause_dly[1:0], mc_pause};
            system_paused <= pause_dly[2];
        end
    end

    // Host persistence guard signals
    reg         mounted = 1'b1;
    reg         available = 1'b0;
    reg         host_load_req = 1'b0;
    reg         host_save_req = 1'b0;
    reg         host_save_commit = 1'b0;
    reg         host_save_abort = 1'b0;
    reg         export_word_valid = 1'b0;
    reg  [15:0] export_word_data = 16'd0;

    wire        core_memcard_load;
    wire        core_memcard_save;
    wire        dirty_latched;
    wire        active_copy;
    wire [31:0] generation;
    wire [31:0] committed_crc;
    wire [31:0] export_crc;
    wire [16:0] export_word_cnt;
    wire        save_in_progress;

    // memcard <-> store signals
    wire        mc_changePending;
    wire        mc_saving;
    wire        host_req;
    wire [7:0]  host_len;
    wire [19:0] host_addr;
    wire [63:0] host_din;
    wire [7:0]  host_be;
    wire        host_we;
    wire        host_rd;

    wire        pad_req;
    wire [7:0]  pad_len;
    wire [19:0] pad_addr;
    wire [63:0] pad_din;
    wire [7:0]  pad_be;
    wire        pad_we;
    wire        pad_rd;

    // Simple 1-client arbiter mirroring psx_top REQUEST/WAITDONE state machine in clk2x
    reg         arb_active = 1'b0;
    reg         arb_waitdone = 1'b0;
    reg         arb_owner_host = 1'b0;
    reg         host_ack = 1'b0;
    reg         pad_ack = 1'b0;
    wire        mc_busy;
    wire [63:0] mc_dout;
    wire        mc_dout_ready;

    wire        mux_we  = arb_active ? (arb_owner_host ? host_we  : pad_we)  : 1'b0;
    wire        mux_rd  = arb_active ? (arb_owner_host ? host_rd  : pad_rd)  : 1'b0;
    wire [16:3] mux_adr = arb_owner_host ? host_addr[16:3] : pad_addr[16:3];
    wire [7:0]  mux_len = arb_owner_host ? host_len : pad_len;
    wire [63:0] mux_din = arb_owner_host ? host_din : pad_din;
    wire [7:0]  mux_be  = arb_owner_host ? host_be  : pad_be;

    reg         store_we_pulse = 1'b0;
    reg         store_rd_pulse = 1'b0;

    always @(posedge clk2x) begin
        store_we_pulse <= 1'b0;
        store_rd_pulse <= 1'b0;
        host_ack       <= 1'b0;
        pad_ack        <= 1'b0;
        if (core_rst) begin
            arb_active     <= 1'b0;
            arb_waitdone   <= 1'b0;
            arb_owner_host <= 1'b0;
        end else if (!arb_active) begin
            if (host_req && system_paused) begin
                arb_active     <= 1'b1;
                arb_waitdone   <= 1'b0;
                arb_owner_host <= 1'b1;
            end else if (pad_req && !system_paused) begin
                arb_active     <= 1'b1;
                arb_waitdone   <= 1'b0;
                arb_owner_host <= 1'b0;
            end
        end else if (!arb_waitdone) begin
            if (!mc_busy) begin
                store_we_pulse <= arb_owner_host ? host_we : pad_we;
                store_rd_pulse <= arb_owner_host ? host_rd : pad_rd;
                host_ack       <= arb_owner_host;
                pad_ack        <= !arb_owner_host;
                arb_waitdone   <= 1'b1;
            end
        end else begin
            if ((arb_owner_host && !host_req) || (!arb_owner_host && !pad_req)) begin
                arb_active   <= 1'b0;
                arb_waitdone <= 1'b0;
            end
        end
    end

    // Host sector buffer B interface on memcard.vhd
    wire        mc_rd;
    wire        mc_wr;
    wire [6:0]  mc_lba;
    reg         mc_file_ack = 1'b0;
    reg         mc_file_write = 1'b0;
    reg  [8:0]  mc_file_addr = 9'd0;
    reg  [15:0] mc_file_dataIn = 16'd0;
    wire [15:0] mc_file_dataOut;

    // joypad_mem SPI signals in clk1x
    reg        spi_selected = 1'b0;
    reg        spi_action = 1'b0;
    reg  [7:0] spi_tx = 8'd0;
    wire       spi_active;
    wire       spi_valid;
    wire [7:0] spi_rx;
    wire       spi_ack;

    d3_memcard_store u_store (
        .clk2x            (clk2x),
        .rst_2x           (rst_2x),
        .mc_we            (store_we_pulse),
        .mc_rd            (store_rd_pulse),
        .mc_addr          (mux_adr),
        .mc_burstcnt      (mux_len),
        .mc_din           (mux_din),
        .mc_be            (mux_be),
        .mc_busy          (mc_busy),
        .mc_dout          (mc_dout),
        .mc_dout_ready    (mc_dout_ready),
        .memcard_changed  (mc_changePending),
        .saving_memcard   (mc_saving),
        .host_load_req    (host_load_req),
        .host_save_req    (host_save_req),
        .host_save_commit (host_save_commit),
        .host_save_abort  (host_save_abort),
        .export_word_valid(export_word_valid),
        .export_word_data (export_word_data),
        .core_memcard_load(core_memcard_load),
        .core_memcard_save(core_memcard_save),
        .dirty_latched    (dirty_latched),
        .active_copy      (active_copy),
        .generation       (generation),
        .committed_crc    (committed_crc),
        .export_crc       (export_crc),
        .export_word_cnt  (export_word_cnt),
        .save_in_progress (save_in_progress)
    );

    memcard u_memcard (
        .clk2x         (clk2x),
        .ce            (!system_paused || mc_pause),
        .reset         (core_rst),
        .save          (core_memcard_save),
        .load          (core_memcard_load),
        .pause         (mc_pause),
        .system_paused (system_paused),
        .mounted       (mounted),
        .anyChange     (pad_we && pad_ack),
        .changePending (mc_changePending),
        .saving_memcard(mc_saving),
        .mem_request   (host_req),
        .mem_BURSTCNT  (host_len),
        .mem_ADDR      (host_addr),
        .mem_DIN       (host_din),
        .mem_BE        (host_be),
        .mem_WE        (host_we),
        .mem_RD        (host_rd),
        .mem_ack       (host_ack),
        .mem_DOUT      (mc_dout),
        .mem_DOUT_READY(mc_dout_ready),
        .memcard_rd    (mc_rd),
        .memcard_wr    (mc_wr),
        .memcard_lba   (mc_lba),
        .memcard_ack   (mc_file_ack),
        .memcard_write (mc_file_write),
        .memcard_addr  (mc_file_addr),
        .memcard_dataIn(mc_file_dataIn),
        .memcard_dataOut(mc_file_dataOut)
    );

    joypad_mem u_pad_mem (
        .clk1x            (clk1x),
        .clk2x            (clk2x),
        .clk2xIndex       (clk1x),
        .ce               (!system_paused),
        .reset            (core_rst),
        .memcard_available(available),
        .mem_request      (pad_req),
        .mem_BURSTCNT     (pad_len),
        .mem_ADDR         (pad_addr),
        .mem_DIN          (pad_din),
        .mem_BE           (pad_be),
        .mem_WE           (pad_we),
        .mem_RD           (pad_rd),
        .mem_ack          (pad_ack),
        .mem_DOUT         (mc_dout),
        .mem_DOUT_READY   (mc_dout_ready),
        .selected         (spi_selected),
        .actionNext       (spi_action),
        .transmitting     (1'b1),
        .transmitValue    (spi_tx),
        .isActive         (spi_active),
        .slotIdle         (1'b1),
        .receiveValid     (spi_valid),
        .receiveBuffer    (spi_rx),
        .ack              (spi_ack)
    );

    // Dual-copy persistent flash images in TB (copy 0 and copy 1)
    reg [7:0] flash_copy0 [0:131071];
    reg [7:0] flash_copy1 [0:131071];
    reg [7:0] stage_buf   [0:131071];

    function automatic [7:0] pattern(input integer i, input reg edited);
        integer v;
    begin
        v = (37 * i + (i / 83) + (i / 257) + 19) & 255;
        if (edited && ((i / 128) == 0 || (i / 128) == 1023)) begin
            v = v ^ ((i * 3 + 47) & 255);
        end
        pattern = v[7:0];
    end
    endfunction

    function automatic [31:0] tb_crc32_byte(input [31:0] crc, input [7:0] b);
        reg [31:0] c;
        integer k;
    begin
        c = crc ^ {24'd0, b};
        for (k = 0; k < 8; k = k + 1) begin
            if (c[0]) c = (c >> 1) ^ 32'hEDB88320;
            else      c = (c >> 1);
        end
        tb_crc32_byte = c;
    end
    endfunction

    task automatic spi_exchange(input [7:0] send_b, input [7:0] exp_rx, input exp_ack);
        integer g;
    begin
        @(negedge clk1x);
        spi_tx     <= send_b;
        spi_action <= 1'b1;
        @(negedge clk1x);
        spi_action <= 1'b0;
        if (spi_valid !== 1'b1 || spi_rx !== exp_rx || spi_ack !== exp_ack) begin
            $display("ERROR: SPI tx=0x%02x got rx=0x%02x/ack=%b exp rx=0x%02x/ack=%b",
                     send_b, spi_rx, spi_ack, exp_rx, exp_ack);
            $finish;
        end
        for (g = 0; g < 48; g = g + 1) @(negedge clk1x);
    end
    endtask

    task automatic access_sector(input integer sec, input reg writing, input reg edited, input [7:0] flags);
        reg [7:0] hi, lo, xsum, last_b, b;
        integer j;
    begin
        hi = sec[15:8];
        lo = sec[7:0];
        xsum = hi ^ lo;
        @(negedge clk1x);
        spi_selected <= 1'b1;
        spi_exchange(8'h81, 8'hFF, 1'b1);
        if (writing) spi_exchange(8'h57, flags, 1'b1);
        else         spi_exchange(8'h52, flags, 1'b1);
        spi_exchange(8'h00, 8'h5A, 1'b1);
        spi_exchange(8'h00, 8'h5D, 1'b1);
        spi_exchange(hi,    8'h00, 1'b1);
        spi_exchange(lo,    hi,    1'b1);
        if (!writing) begin
            spi_exchange(8'h00, 8'h5C, 1'b1);
            spi_exchange(8'h00, 8'h5D, 1'b1);
            spi_exchange(8'h00, hi,    1'b1);
            spi_exchange(8'h00, lo,    1'b1);
        end
        last_b = lo;
        for (j = 0; j < 128; j = j + 1) begin
            b = pattern(sec * 128 + j, edited);
            xsum = xsum ^ b;
            if (writing) spi_exchange(b, last_b, 1'b1);
            else         spi_exchange(8'h00, b, 1'b1);
            last_b = b;
        end
        if (writing) begin
            spi_exchange(xsum, xsum, 1'b1);
            spi_exchange(8'h00, 8'h5C, 1'b1);
            spi_exchange(8'h00, 8'h5D, 1'b1);
            spi_exchange(8'h00, 8'h47, 1'b0);
        end else begin
            spi_exchange(8'h00, xsum, 1'b1);
            spi_exchange(8'h00, 8'h47, 1'b1);
        end
        @(negedge clk1x);
        spi_selected <= 1'b0;
        #250;
    end
    endtask

    reg        host_abort_after_40 = 1'b0;
    reg [31:0] host_expected_crc = 32'hFFFFFFFF;
    integer    host_loads = 0;
    integer    host_saves = 0;

    // Host block handler responding to memcard_rd / memcard_wr in clk2x
    always begin
        integer blk, j, base_b;
        reg is_read;
        reg [15:0] w16;
        @(posedge clk2x);
        if (mc_rd || mc_wr) begin
            is_read = mc_rd;
            blk = mc_lba;
            @(negedge clk2x);
            mc_file_ack <= 1'b1;
            for (j = 0; j < 512; j = j + 1) begin
                base_b = blk * 1024 + j * 2;
                mc_file_addr <= j[8:0];
                if (is_read) begin
                    if (!active_copy) begin
                        mc_file_dataIn <= {flash_copy0[base_b + 1], flash_copy0[base_b]};
                    end else begin
                        mc_file_dataIn <= {flash_copy1[base_b + 1], flash_copy1[base_b]};
                    end
                    mc_file_write <= 1'b1;
                    @(negedge clk2x);
                end else begin
                    @(negedge clk2x);
                    w16 = mc_file_dataOut;
                    stage_buf[base_b]     = w16[7:0];
                    stage_buf[base_b + 1] = w16[15:8];
                    @(posedge clk2x);
                    export_word_valid <= 1'b1;
                    export_word_data  <= w16;
                    @(posedge clk2x);
                    export_word_valid <= 1'b0;
                    @(negedge clk2x);
                end
            end
            mc_file_write <= 1'b0;
            mc_file_ack   <= 1'b0;
            if (is_read) begin
                host_loads = host_loads + 1;
            end else begin
                host_saves = host_saves + 1;
                if (host_abort_after_40 && blk == 40) begin
                    @(posedge clk2x);
                    host_save_abort <= 1'b1;
                    @(posedge clk2x);
                    host_save_abort <= 1'b0;
                    host_abort_after_40 = 1'b0;
                end
            end
        end
    end

    integer k;
    reg [31:0] crc_calc;
    reg [31:0] saved_crc_gen1;

    initial begin
        for (k = 0; k < 131072; k = k + 1) begin
            flash_copy0[k] = pattern(k, 1'b0);
            flash_copy1[k] = 8'hFF;
            stage_buf[k]   = 8'h00;
        end

        repeat (20) @(posedge clk2x);
        rst_2x   <= 1'b0;
        core_rst <= 1'b0;
        repeat (10) @(posedge clk2x);

        // Test 1: Load copy 0 (128 x 1 KiB blocks = 16,384 QWORDs)
        @(posedge clk2x);
        host_load_req <= 1'b1;
        @(posedge clk2x);
        host_load_req <= 1'b0;
        wait (mc_pause == 1'b1);
        wait (mc_pause == 1'b0);
        repeat (8) @(posedge clk2x);
        if (host_loads !== 128 || dirty_latched !== 1'b0) begin
            $display("ERROR: mount load failed loads=%0d dirty=%b", host_loads, dirty_latched);
            $finish;
        end
        $display("[D3_MC] Test 1 Load copy0 OK (128 blocks)");

        // Test 2: Console SPI read/write sectors 0 and 1023
        available <= 1'b1;
        access_sector(0,    1'b0, 1'b0, 8'h08);
        access_sector(1023, 1'b0, 1'b0, 8'h08);
        access_sector(0,    1'b1, 1'b1, 8'h08);
        access_sector(1023, 1'b1, 1'b1, 8'h00);
        access_sector(0,    1'b0, 1'b1, 8'h00);
        access_sector(1023, 1'b0, 1'b1, 8'h00);
        repeat (16) @(posedge clk2x);
        if (dirty_latched !== 1'b1) begin
            $display("ERROR: dirty_latched should be 1 after console write");
            $finish;
        end
        $display("[D3_MC] Test 2 Console SPI read/write OK (dirty=1)");

        // Test 3: Aborted save must keep dirty_latched=1, active_copy=0, generation=0
        host_abort_after_40 = 1'b1;
        @(posedge clk2x);
        host_save_req <= 1'b1;
        @(posedge clk2x);
        host_save_req <= 1'b0;
        wait (mc_pause == 1'b1);
        wait (mc_pause == 1'b0 && save_in_progress == 1'b0);
        repeat (16) @(posedge clk2x);
        if (dirty_latched !== 1'b1 || active_copy !== 1'b0 || generation !== 32'd0) begin
            $display("ERROR: aborted save corrupted state dirty=%b copy=%b gen=%0d",
                     dirty_latched, active_copy, generation);
            $finish;
        end
        $display("[D3_MC] Test 3 Aborted save guarded OK (dirty=1, copy=0, gen=0)");

        // Test 4: Retry full save + verify CRC-32 + commit to copy 1
        host_saves = 0;
        @(posedge clk2x);
        host_save_req <= 1'b1;
        @(posedge clk2x);
        host_save_req <= 1'b0;
        wait (mc_pause == 1'b1);
        wait (mc_pause == 1'b0);
        repeat (8) @(posedge clk2x);
        if (host_saves !== 128 || export_word_cnt !== 17'd65536) begin
            $display("ERROR: full retry save incomplete saves=%0d words=%0d", host_saves, export_word_cnt);
            $finish;
        end

        crc_calc = 32'hFFFFFFFF;
        for (k = 0; k < 131072; k = k + 1) begin
            if (stage_buf[k] !== pattern(k, 1'b1)) begin
                $display("ERROR: exported byte %0d mismatch got=0x%02x exp=0x%02x",
                         k, stage_buf[k], pattern(k, 1'b1));
                $finish;
            end
            flash_copy1[k] = stage_buf[k];
            crc_calc = tb_crc32_byte(crc_calc, stage_buf[k]);
        end
        crc_calc = ~crc_calc;
        if (crc_calc !== export_crc) begin
            $display("ERROR: CRC mismatch tb=0x%08x rtl=0x%08x", crc_calc, export_crc);
            $finish;
        end
        saved_crc_gen1 = export_crc;

        @(posedge clk2x);
        host_save_commit <= 1'b1;
        @(posedge clk2x);
        host_save_commit <= 1'b0;
        repeat (4) @(posedge clk2x);
        if (dirty_latched !== 1'b0 || active_copy !== 1'b1 || generation !== 32'd1 || committed_crc !== saved_crc_gen1) begin
            $display("ERROR: commit failed dirty=%b copy=%b gen=%0d crc=0x%08x",
                     dirty_latched, active_copy, generation, committed_crc);
            $finish;
        end
        $display("[D3_MC] Test 4 Retry commit OK (copy=1, gen=1, crc=0x%08x)", committed_crc);

        // Test 5: Core cold reset (preserve guard active_copy=1, gen=1) + reload copy 1 + SPI verify
        core_rst  <= 1'b1;
        available <= 1'b0;
        host_loads = 0;
        repeat (16) @(posedge clk2x);
        core_rst <= 1'b0;
        repeat (8) @(posedge clk2x);

        @(posedge clk2x);
        host_load_req <= 1'b1;
        @(posedge clk2x);
        host_load_req <= 1'b0;
        wait (mc_pause == 1'b1);
        wait (mc_pause == 1'b0);
        repeat (8) @(posedge clk2x);
        if (host_loads !== 128) begin
            $display("ERROR: reload copy1 failed loads=%0d", host_loads);
            $finish;
        end
        available <= 1'b1;
        access_sector(0,    1'b0, 1'b1, 8'h08);
        access_sector(1023, 1'b0, 1'b1, 8'h08);
        $display("[D3_MC] Test 5 Cold-reset reload & SPI verify OK");

        $display("PASS_D3_MEMCARD,loads=%0d,saves=%0d,copy=%0d,gen=%0d,crc=%08x,dirty=%0d",
                 host_loads, host_saves, active_copy, generation, committed_crc, dirty_latched);
        $finish;
    end

    initial begin
        #50000000; // 50 ms safety timeout
        $display("ERROR: D3 memcard timeout");
        $finish;
    end
endmodule
