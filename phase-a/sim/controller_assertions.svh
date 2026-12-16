// Verification logic only. Attached inside an ephemeral copy of u44_controller.
// A synchronous reset starts the checks. The external request and payload
// are unconstrained, including while ready is low. A reset cancels old work.
localparam integer F_REF = MHZ * 1000 / 128;
localparam integer F_RC = (MHZ*60+999)/1000;
localparam integer F_RP = (MHZ*18+999)/1000;
localparam integer F_RAS = (MHZ*42+999)/1000;
localparam integer F_WR = (MHZ*12+999)/1000;
reg f_started = 0;
reg f_live;
reg [11:0] f_age;
reg [9:0] f_read, f_write, f_act, f_pre, f_ref, f_mode;
reg [3:0] f_open;
reg [12:0] f_row [0:3];
reg [25:3] f_addr;
reg [2:0] f_command;
reg [12:0] f_a;
reg [1:0] f_ba;
reg f_reset;
reg [255:0] f_data;
reg [31:0] f_mask;
reg [79:0] f_input;

always @(posedge clk) begin
    f_data <= {f_data[191:0], wdata};
    f_mask <= {f_mask[23:0], enables};
    f_input <= {dq_in, f_input[79:16]};
    f_addr <= addr;
    f_command <= cmd;
    f_a <= next_a;
    f_ba <= next_ba;
    f_reset <= rst;
    if (rst) begin
        f_started <= 1;
        f_live <= 0;
        f_age <= 0;
        f_read <= 0;
        f_write <= 0;
        f_act <= 0;
        f_pre <= 0;
        f_ref <= 0;
        f_mode <= 0;
        f_open <= 0;
    end else begin
        if (cmd == 3'b001) begin
            f_live <= 1;
            f_age <= 0;
        end else if (f_live) f_age <= f_age + 1;
        f_read <= {f_read[8:0], cmd == 3'b101};
        f_write <= {f_write[8:0], cmd == 3'b100};
        f_act <= {f_act[8:0], cmd == 3'b011};
        f_pre <= {f_pre[8:0], cmd == 3'b010};
        f_ref <= {f_ref[8:0], cmd == 3'b001};
        f_mode <= {f_mode[8:0], cmd == 3'b000};
        if (cmd == 3'b011) begin
            f_open[next_ba] <= 1;
            f_row[next_ba] <= next_a;
        end else if (cmd == 3'b010) begin
            if (next_a[10]) f_open <= 0;
            else f_open[next_ba] <= 0;
        end
    end
end

integer f_i;
`ifdef FORMAL
always @* if (f_started) begin
`else
// Sample stable values before the rising edge updates pending commands.
always @(posedge clk) if (f_started) begin
`endif
    // State and countdown invariants make the proof independent of the
    // 120 us wait and the long refresh period. f_age includes the first
    // two initialization refreshes and the time before mode set.
    assert(state <= 6);
    assert(command_gap < F_RC && pre_gap < 7 && write_gap < 9);
    assert(!refresh_late && max_refresh_gap <= F_REF);
    assert(initialized == (state == 5 || state == 6));
    assert(f_live == (state == 3 || state == 4 || state == 5 || state == 6));
    assert(f_open == opened);
    if (state != 5) assert(f_open == 0);
    for (f_i=0; f_i<4; f_i=f_i+1)
        if (f_open[f_i]) assert(row[f_i] == f_row[f_i]);
    if (f_live) assert(f_age < F_REF);
    if (initialized || state == 4) assert(f_age == refresh_age);
    else assert(refresh_age == 0);
    if (!initialized) begin
        if (f_live) assert(f_age + command_gap == F_RC-1);
    end else if (state == 5) begin
        assert(refresh_age + command_gap + pre_gap + F_RP + F_RC + 1 <= F_REF);
    end else begin
        assert(refresh_age + command_gap + F_RC + 1 <= F_REF);
    end

    // Minimum separations at the command registers. The controller applies
    // these guards to every bank, even when the device permits overlap.
    assert(command == f_command);
    assert(a == f_a && ba == f_ba);
    assert(cke == !f_reset && cs_n == f_reset);
    assert(cmd != 3'b110);
    if (cmd != 3'b111) begin
        assert(!rst);
        assert(!(|f_read[2:0]) && !(|f_write[2:0]));
        assert(!(|f_pre[F_RP-2:0]) && !(|f_act[F_RP-2:0]));
        assert(!(|f_ref[F_RC-2:0]) && !f_mode[0]);
    end
    if (cmd == 3'b010) begin
        assert(!(|f_act[F_RAS-2:0]));
        assert(!(|f_read[5:0]));
        assert(!(|f_write[3+F_WR-2:0]));
    end
    if (cmd == 3'b001 || cmd == 3'b000) assert(f_open == 0);
    if (cmd == 3'b000) assert(next_a == 13'h032 && state == 4);
    if (cmd == 3'b010 && !next_a[10]) assert(f_open[next_ba]);
    if (cmd == 3'b011) begin
        assert(!f_open[next_ba]);
        assert(next_ba == addr[25:24] && next_a == addr[23:11]);
    end
    if (cmd == 3'b100) assert(!(|f_read[7:0]));
    assert(ready == (cmd == 3'b101 || cmd == 3'b100));
    if (ready) begin
        assert(valid && initialized && (write == (cmd == 3'b100)));
        assert(f_open[next_ba] && f_row[next_ba] == addr[23:11]);
        assert(next_ba == addr[25:24] && next_a == {3'b0, addr[10:3], 2'b0});
    end
    if (command == 3'b101 || command == 3'b100)
        assert(cke && !cs_n && ba == f_addr[25:24] && a == {3'b0, f_addr[10:3], 2'b0});
    if (command == 3'b011)
        assert(cke && !cs_n && ba == f_addr[25:24] && a == f_addr[23:11]);

    // Exact read and write completions, no collisions and no more than
    // three unfinished words. A short read and write cannot swap order.
    assert(read_done == f_read[8]);
    assert(done == (f_read[8] || f_write[3]));
    assert(!(f_read[8] && f_write[3]));
    assert($countones({f_read[8:0],f_write[3:0]}) <= 3);
    if (read_done) assert(rdata == f_input[63:0]);
    assert(dq_oe == {16{|f_write[3:0]}});
    if (|f_read[4:1]) assert(dqm == 2'b00);
    for (f_i=0; f_i<4; f_i=f_i+1)
        if (f_write[f_i]) begin
            assert(dq_out == f_data[80*f_i+:16]);
            assert(dqm == ~f_mask[10*f_i+:2]);
        end
end
