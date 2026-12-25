`timescale 1ns/1ps

module d2_cd_top_tb;
    localparam integer SECTORS = 64;
    localparam integer LBA_BASE = 150;

    // Clocks: dma_clk = 100.000 MHz, clk1x = 33.8688 MHz
    reg dma_clk = 1'b0;
    reg clk1x   = 1'b0;
    always #5.000  dma_clk = ~dma_clk;
    always #14.763 clk1x   = ~clk1x;

    reg dma_rst = 1'b1;
    reg rst_1x  = 1'b1;
    reg cd_rst  = 1'b1;
    reg ss_rst  = 1'b1;
    reg has_disc = 1'b0;

    // Host/DMA -> d2_cd_ring signals (dma_clk)
    reg         dma_wr_en = 1'b0;
    reg  [4:0]  dma_wr_slot = 5'd0;
    reg  [10:0] dma_wr_idx = 11'd0;
    reg  [15:0] dma_wr_data = 16'd0;
    reg         host_commit_req = 1'b0;
    reg  [4:0]  host_commit_slot = 5'd0;
    reg  [23:0] host_commit_lba = 24'd0;
    reg  [3:0]  host_commit_gen = 4'd1;
    reg         host_commit_invalidate = 1'b0;
    wire        host_commit_busy;
    reg         host_toc_req = 1'b0;
    reg  [8:0]  host_toc_addr = 9'd0;
    reg  [31:0] host_toc_data = 32'd0;
    wire        host_toc_busy;
    wire        host_miss_valid;
    wire [23:0] host_miss_lba;
    wire        host_consume_pulse;
    wire [23:0] host_last_lba;
    wire [4:0]  host_last_slot;
    wire        host_replay_busy;

    // Core <-> cd_top wires (clk1x)
    wire        cd_hps_req;
    wire [31:0] cd_hps_lba;
    wire        cd_hps_ack;
    wire        cd_hps_write;
    wire [15:0] cd_hps_data;
    wire        trackinfo_write;
    wire [8:0]  trackinfo_addr;
    wire [31:0] trackinfo_data;

    reg  [3:0]  bus_addr = 4'd0;
    reg  [7:0]  bus_dataWrite = 8'd0;
    reg         bus_read = 1'b0;
    reg         bus_write = 1'b0;
    wire [7:0]  bus_dataRead;
    wire [7:0]  dma_readdata;
    wire [1:0]  disc_region;
    wire signed [15:0] cd_left;
    wire signed [15:0] cd_right;
    wire        cd_error;
    wire        cd_slow;

    // SPU 44.1 kHz tick every 768 clk1x cycles
    reg [9:0] tick_cnt = 10'd0;
    reg       spu_tick = 1'b0;
    always @(posedge clk1x) begin
        spu_tick <= 1'b0;
        if (tick_cnt == 10'd767) begin
            tick_cnt <= 10'd0;
            spu_tick <= 1'b1;
        end else begin
            tick_cnt <= tick_cnt + 10'd1;
        end
    end

    d2_cd_ring u_ring (
        .dma_clk               (dma_clk),
        .dma_rst               (dma_rst),
        .dma_wr_en             (dma_wr_en),
        .dma_wr_slot           (dma_wr_slot),
        .dma_wr_idx            (dma_wr_idx),
        .dma_wr_data           (dma_wr_data),
        .host_commit_req       (host_commit_req),
        .host_commit_slot      (host_commit_slot),
        .host_commit_lba       (host_commit_lba),
        .host_commit_gen       (host_commit_gen),
        .host_commit_invalidate(host_commit_invalidate),
        .host_commit_busy      (host_commit_busy),
        .host_toc_req          (host_toc_req),
        .host_toc_addr         (host_toc_addr),
        .host_toc_data         (host_toc_data),
        .host_toc_busy         (host_toc_busy),
        .host_miss_valid       (host_miss_valid),
        .host_miss_lba         (host_miss_lba),
        .host_consume_pulse    (host_consume_pulse),
        .host_last_lba         (host_last_lba),
        .host_last_slot        (host_last_slot),
        .host_replay_busy      (host_replay_busy),
        .clk1x                 (clk1x),
        .rst_1x                (rst_1x),
        .cd_hps_req            (cd_hps_req),
        .cd_hps_lba            (cd_hps_lba),
        .cd_hps_ack            (cd_hps_ack),
        .cd_hps_write          (cd_hps_write),
        .cd_hps_data           (cd_hps_data),
        .trackinfo_write       (trackinfo_write),
        .trackinfo_addr        (trackinfo_addr),
        .trackinfo_data        (trackinfo_data)
    );

    cd_top u_cd (
        .clk1x           (clk1x),
        .ce              (has_disc),
        .reset           (cd_rst),
        .INSTANTSEEK     (1'b1),
        .FORCECDSPEED    (3'b000),
        .LIMITREADSPEED  (1'b0),
        .hasCD           (has_disc),
        .LIDopen         (~has_disc),
        .fastCD          (1'b0),
        .testSeek        (1'b0),
        .pauseOnCDSlow   (1'b1),
        .region          (2'b11),
        .region_out      (disc_region),
        .spu_tick        (spu_tick),
        .cd_left         (cd_left),
        .cd_right        (cd_right),
        .mdec_idle       (1'b1),
        .bus_addr        (bus_addr),
        .bus_dataWrite   (bus_dataWrite),
        .bus_read        (bus_read),
        .bus_write       (bus_write),
        .bus_dataRead    (bus_dataRead),
        .dma_read        (1'b0),
        .dma_readdata    (dma_readdata),
        .cd_hps_req      (cd_hps_req),
        .cd_hps_lba      (cd_hps_lba),
        .cd_hps_lba_sim  (),
        .cd_hps_ack      (cd_hps_ack),
        .cd_hps_write    (cd_hps_write),
        .cd_hps_data     (cd_hps_data),
        .trackinfo_data  (trackinfo_data),
        .trackinfo_addr  (trackinfo_addr),
        .trackinfo_write (trackinfo_write),
        .resetFromCD     (),
        .SS_reset        (ss_rst),
        .SS_DataWrite    (32'd0),
        .SS_Adr          (14'd0),
        .SS_wren         (1'b0),
        .SS_rden         (1'b0),
        .SS_DataRead     (),
        .SS_idle         (),
        .error           (cd_error),
        .cdSlow          (cd_slow)
    );

    reg [31:0] toc_rom [0:399];
    reg [15:0] cd_words [0:SECTORS*1176-1];
    reg [7:0]  cd_payload [0:SECTORS*2048-1];

    initial begin
        $readmemh("toc.hex", toc_rom);
        $readmemh("cd_words.hex", cd_words);
        $readmemh("cd_payload.hex", cd_payload);
    end

    integer err_cnt = 0;
    integer slow_cnt = 0;
    always @(posedge clk1x) begin
        if (!cd_rst && has_disc) begin
            if (cd_error) err_cnt = err_cnt + 1;
            if (cd_slow)  slow_cnt = slow_cnt + 1;
        end
    end

    // Host/DMA ring manager (single-driver dma_clk process)
    reg [23:0] host_next_lba = 24'd150;
    reg [4:0]  host_next_slot = 5'd0;
    reg        host_loop_en = 1'b0;
    reg [31:0] host_pushed_cnt = 32'd0;
    reg [31:0] host_consumed_cnt = 32'd0;
    reg [31:0] host_window_floor = 32'd0;

    always @(posedge dma_clk) begin
        if (dma_rst) begin
            host_consumed_cnt <= 32'd0;
        end else if (host_consume_pulse) begin
            host_consumed_cnt <= host_consumed_cnt + 32'd1;
        end
    end

    // Silent audio sector for the Play <track> test
    task automatic dma_write_silence(input [4:0] slot, input [23:0] lba);
        integer w;
    begin
        for (w = 0; w < 1176; w = w + 1) begin
            @(posedge dma_clk);
            dma_wr_en   <= 1'b1;
            dma_wr_slot <= slot;
            dma_wr_idx  <= w[10:0];
            dma_wr_data <= 16'd0;
        end
        @(posedge dma_clk);
        dma_wr_en <= 1'b0;
        while (host_commit_busy) @(posedge dma_clk);
        host_commit_req        <= 1'b1;
        host_commit_slot       <= slot;
        host_commit_lba        <= lba;
        host_commit_gen        <= 4'd1;
        host_commit_invalidate <= 1'b0;
        @(posedge dma_clk);
        host_commit_req <= 1'b0;
        while (host_commit_busy) @(posedge dma_clk);
    end
    endtask

    task automatic dma_write_sector(input [4:0] slot, input [23:0] lba, input [3:0] gen);
        integer w;
        integer idx_off;
    begin
        if (lba < LBA_BASE || lba >= (LBA_BASE + SECTORS)) begin
            $display("ERROR: Host requested out-of-range LBA %0d", lba);
            $finish;
        end
        idx_off = (lba - LBA_BASE) * 1176;
        for (w = 0; w < 1176; w = w + 1) begin
            @(posedge dma_clk);
            dma_wr_en   <= 1'b1;
            dma_wr_slot <= slot;
            dma_wr_idx  <= w[10:0];
            dma_wr_data <= cd_words[idx_off + w];
        end
        @(posedge dma_clk);
        dma_wr_en <= 1'b0;
        while (host_commit_busy) @(posedge dma_clk);
        host_commit_req        <= 1'b1;
        host_commit_slot       <= slot;
        host_commit_lba        <= lba;
        host_commit_gen        <= gen;
        host_commit_invalidate <= 1'b0;
        @(posedge dma_clk);
        host_commit_req <= 1'b0;
        while (host_commit_busy) @(posedge dma_clk);
    end
    endtask

    // Core-side PSX CD register tasks
    task automatic wait_1x(input integer n);
        integer k;
    begin
        for (k = 0; k < n; k = k + 1) @(posedge clk1x);
    end
    endtask

    task automatic cd_store(input [3:0] addr, input [7:0] data);
    begin
        @(posedge clk1x);
        bus_addr      <= addr;
        bus_dataWrite <= data;
        bus_write     <= 1'b1;
        @(posedge clk1x);
        bus_write     <= 1'b0;
        wait_1x(3);
    end
    endtask

    task automatic cd_load(input [3:0] addr, output [7:0] data);
    begin
        @(posedge clk1x);
        bus_addr <= addr;
        bus_read <= 1'b1;
        @(posedge clk1x);
        bus_read <= 1'b0;
        wait_1x(2);
        data = bus_dataRead;
    end
    endtask

    task automatic cd_wait_irq(input [4:0] exp_irq);
        reg [7:0] flg;
        reg [7:0] flg2;
        reg [7:0] resp;
    begin
        cd_store(4'd0, 8'd1);
        flg = 8'd0;
        while ((flg & 8'h1F) == 8'd0) begin
            wait_1x(128);
            cd_load(4'd3, flg);
        end
        if ((flg & 8'h1F) !== {3'd0, exp_irq}) begin
            cd_load(4'd1, resp);
            cd_load(4'd1, flg2);
            $display("ERROR: unexpected CD IRQ=%0d expected=%0d stat=%02x reason=%02x",
                     flg & 8'h1F, exp_irq, resp, flg2);
            $finish;
        end
        cd_load(4'd1, resp);
        if (resp[0]) begin
            $display("ERROR: CD error stat=0x%02x", resp);
            $finish;
        end
        cd_store(4'd3, 8'h1F);
        cd_store(4'd0, 8'd0);
        wait_1x(16);
    end
    endtask

    task automatic cd_cmd(input [7:0] code);
    begin
        cd_store(4'd1, code);
        cd_wait_irq(5'd3);
    end
    endtask

    task automatic verify_sector(input integer lba);
        integer b;
        reg [7:0] val;
        reg [7:0] exp;
        integer pbase;
    begin
        cd_wait_irq(5'd1);
        cd_store(4'd3, 8'h80);
        wait_1x(4096);
        pbase = (lba - LBA_BASE) * 2048;
        for (b = 0; b < 2048; b = b + 1) begin
            cd_load(4'd2, val);
            exp = cd_payload[pbase + b];
            if (val !== exp) begin
                $display("ERROR: payload mismatch lba=%0d byte=%0d got=0x%02x exp=0x%02x", lba, b, val, exp);
                $finish;
            end
        end
        cd_store(4'd3, 8'h00);
    end
    endtask

    // Extra audio tracks for the Play <track> test: {word address, data}. Word 3 goes in last, as the firmware does.
    localparam integer IDX_WORDS = 10;
    localparam [23:0] T2_INDEX01 = 24'd1023; // 23-frame pregap
    localparam [23:0] T3_START   = 24'd2000; // no INDEX 01 word: falls back to start + 150
    wire [40:0] idx_toc [0:IDX_WORDS-1];
    assign idx_toc[0] = {9'd0,  32'h0000_0303};
    assign idx_toc[1] = {9'd1,  32'd3000};
    assign idx_toc[2] = {9'd8,  32'd1000};
    assign idx_toc[3] = {9'd9,  32'd1999};
    assign idx_toc[4] = {9'd10, 32'h0001_0013};
    assign idx_toc[5] = {9'd12, {8'd0, T3_START}};
    assign idx_toc[6] = {9'd13, 32'd2999};
    assign idx_toc[7] = {9'd14, 32'h0001_0028};
    assign idx_toc[8] = {9'd11, {8'd0, T2_INDEX01}};
    assign idx_toc[9] = {9'd15, 32'd0};
    reg silence_done = 1'b0;

    // First sector requested after a Play command. The drive fetches it when the seek starts, which can be
    // before the command is acknowledged, so it has to be recorded in parallel.
    reg        play_arm = 1'b0;
    reg        play_seen = 1'b0;
    reg        cd_hps_req_d = 1'b0;
    reg [31:0] play_first_lba = 32'd0;
    always @(posedge clk1x) begin
        cd_hps_req_d <= cd_hps_req;
        if (!play_arm) begin
            play_seen <= 1'b0;
        end else if (cd_hps_req && !cd_hps_req_d) begin
            $display("[D2_CD] request LBA %0d", cd_hps_lba);
            if (!play_seen) play_first_lba <= cd_hps_lba;
            play_seen <= 1'b1;
        end
    end

    task automatic check_play_track(input [7:0] track_bcd, input [23:0] exp_lba);
    begin
        cd_cmd(8'h09);
        cd_wait_irq(5'd2);
        cd_store(4'd2, track_bcd);
        play_arm = 1'b1;
        cd_cmd(8'h03);
        while (!play_seen) @(posedge clk1x);
        if (play_first_lba !== {8'd0, exp_lba}) begin
            $display("ERROR: Play track %02x starts at LBA %0d, expected %0d", track_bcd, play_first_lba, exp_lba);
            $finish;
        end
        $display("[D2_CD] Play track %02x requests LBA %0d first", track_bcd, play_first_lba);
    end
    endtask

    integer hi;
    integer ci;
    integer total_sectors = 0;
    reg host_done = 1'b0;
    wire [31:0] host_in_flight = (host_pushed_cnt > host_consumed_cnt + host_window_floor)
                                 ? (host_pushed_cnt - host_consumed_cnt - host_window_floor)
                                 : 32'd0;

    // Host thread on dma_clk (sole driver of TOC/wr/commit)
    initial begin
        wait_1x(16);
        @(posedge dma_clk);
        dma_rst <= 1'b0;
        @(posedge dma_clk);

        for (hi = 0; hi < 400; hi = hi + 1) begin
            @(posedge dma_clk);
            while (host_toc_busy) @(posedge dma_clk);
            host_toc_addr <= hi[8:0];
            host_toc_data <= toc_rom[hi];
            host_toc_req  <= 1'b1;
            @(posedge dma_clk);
            host_toc_req  <= 1'b0;
            while (host_toc_busy) @(posedge dma_clk);
        end
        // Part of the initial load: any later TOC write counts as a disc change
        for (hi = 0; hi < IDX_WORDS; hi = hi + 1) begin
            @(posedge dma_clk);
            while (host_toc_busy) @(posedge dma_clk);
            {host_toc_addr, host_toc_data} <= idx_toc[hi];
            host_toc_req  <= 1'b1;
            @(posedge dma_clk);
            host_toc_req  <= 1'b0;
            while (host_toc_busy) @(posedge dma_clk);
        end
        $display("[D2_CD] TOC loaded (400 words)");

        @(posedge dma_clk);
        while (host_commit_busy) @(posedge dma_clk);
        host_commit_req        <= 1'b1;
        host_commit_slot       <= 5'd0;
        host_commit_lba        <= 24'd0;
        host_commit_gen        <= 4'd1;
        host_commit_invalidate <= 1'b1;
        @(posedge dma_clk);
        host_commit_req <= 1'b0;
        while (host_commit_busy) @(posedge dma_clk);

        for (hi = 0; hi < 8; hi = hi + 1) begin
            dma_write_sector(hi[4:0], 24'(LBA_BASE + hi), 4'd1);
            host_pushed_cnt = host_pushed_cnt + 32'd1;
        end
        host_next_lba   <= 24'(LBA_BASE + 8);
        host_next_slot  <= 5'd8;
        host_loop_en    <= 1'b1;

        while (!host_done) begin
            @(posedge dma_clk);
            if (host_miss_valid) begin
                $display("[D2_CD] Miss on LBA=%0d, refilling...", host_miss_lba);
                repeat (10000) @(posedge dma_clk);
                while (host_replay_busy) @(posedge dma_clk);
                dma_write_sector(5'd0, host_miss_lba, 4'd1);
                host_pushed_cnt   = host_pushed_cnt + 32'd1;
                host_window_floor = (host_pushed_cnt > host_consumed_cnt + 32'd1)
                                    ? (host_pushed_cnt - host_consumed_cnt - 32'd1)
                                    : 32'd0;
                host_next_lba     <= host_miss_lba + 24'd1;
                host_next_slot    <= 5'd1;
            end else if ((host_in_flight < 32'd16) && (host_next_lba < (LBA_BASE + SECTORS)) && !host_replay_busy) begin
                dma_write_sector(host_next_slot, host_next_lba, 4'd1);
                host_pushed_cnt = host_pushed_cnt + 32'd1;
                host_next_lba   <= host_next_lba + 24'd1;
                host_next_slot  <= host_next_slot + 5'd1;
            end
        end

        for (hi = 0; hi < 24; hi = hi + 1) dma_write_silence(hi[4:0], T2_INDEX01 + hi[23:0]);
        silence_done = 1'b1;
    end

    initial begin
        wait_1x(16);
        rst_1x <= 1'b0;
        cd_rst <= 1'b0;
        ss_rst <= 1'b0;
        wait (host_loop_en == 1'b1);
        wait_1x(16);
        if (disc_region !== 2'b11) begin
            $display("ERROR: bad disc_region=%b expected 11 (EU)", disc_region);
            $finish;
        end

        // Insert disc and reset CD controller with valid TOC (keep u_ring rst_1x deasserted!)
        has_disc <= 1'b1;
        ss_rst   <= 1'b1;
        cd_rst   <= 1'b1;
        wait_1x(8);
        ss_rst   <= 1'b0;
        wait_1x(8);
        cd_rst   <= 1'b0;
        wait_1x(128);

        cd_store(4'd0, 8'd1);
        cd_store(4'd2, 8'h1F);
        cd_store(4'd0, 8'd0);

        // Double speed, 2048-byte sector mode
        cd_store(4'd2, 8'h80);
        cd_cmd(8'h0E);

        // Read frames 150..151 (hit in preloaded ring)
        cd_store(4'd2, 8'h00);
        cd_store(4'd2, 8'h02);
        cd_store(4'd2, 8'h00);
        cd_cmd(8'h02); // Setloc 00:02:00
        cd_cmd(8'h06); // ReadN
        verify_sector(150);
        total_sectors = total_sectors + 1;
        verify_sector(151);
        total_sectors = total_sectors + 1;
        $display("[D2_CD] 150..151 OK");

        // Pause & seek to ISO-9660 frame 166 (00:02:16 = BCD 00,02,16) and stream 18 consecutive 2x sectors
        cd_cmd(8'h09); // Pause ack
        cd_wait_irq(5'd2); // Pause complete
        cd_store(4'd2, 8'h00);
        cd_store(4'd2, 8'h02);
        cd_store(4'd2, 8'h16);
        cd_cmd(8'h02); // Setloc 00:02:16 (frame 166)
        cd_cmd(8'h06); // ReadN
        for (ci = 166; ci < 184; ci = ci + 1) begin
            verify_sector(ci);
            total_sectors = total_sectors + 1;
        end
        $display("[D2_CD] 166..183 OK");

        // Seek beyond preloaded lookahead to frame 200 (00:02:50 = 150 + 50): triggers miss + host refill!
        cd_cmd(8'h09);
        cd_wait_irq(5'd2);
        cd_store(4'd2, 8'h00);
        cd_store(4'd2, 8'h02);
        cd_store(4'd2, 8'h50);
        cd_cmd(8'h02); // Setloc 00:02:50 (frame 200)
        cd_cmd(8'h06); // ReadN
        verify_sector(200);
        total_sectors = total_sectors + 1;
        $display("[D2_CD] 200 miss+refill OK");

        host_done = 1'b1;

        if (err_cnt !== 0 || slow_cnt !== 0) begin
            $display("ERROR: cd_error=%0d cd_slow=%0d", err_cnt, slow_cnt);
            $finish;
        end

        wait (silence_done);
        wait_1x(64);
        check_play_track(8'h02, T2_INDEX01);
        // Pause is refused with INT5 while the drive still seeks: let a few sectors play first
        while (!(cd_hps_req && (cd_hps_lba >= {8'd0, T2_INDEX01 + 24'd4}))) @(posedge clk1x);
        play_arm = 1'b0;
        check_play_track(8'h03, T3_START + 24'd150);
        $display("[D2_CD] Play track starts at INDEX 01 (track 2: %0d, fallback track 3: %0d)",
                 T2_INDEX01, T3_START + 24'd150);

        $display("PASS_D2_CD_TOP,toc=400,region=EU,sectors=%0d,bytes=%0d,errors=%0d,slow=%0d",
                 total_sectors, total_sectors * 2048, err_cnt, slow_cnt);
        $finish;
    end

    initial begin
        repeat (10) #300000000; // 3 s safety timeout (a single delay literal is limited to 31 bits)
        $display("ERROR: D2 cd_top timeout");
        $finish;
    end
endmodule
