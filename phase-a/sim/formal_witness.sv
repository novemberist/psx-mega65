// Exercise the same assertions with the real power-up delay and refresh period.
// Each group keeps a row open for six accepted operations, then changes row.
module formal_witness #(parameter integer MHZ=100);
    reg clk=0, rst=1;
    always #5 clk = ~clk;
    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
    end
    integer cycles=0, reads=0, writes=0, issued=0, replies=0;
    integer read_at=-1000, write_at=-1000, min_rw=1000, min_wr=1000;
    integer refs=0, acts=0, pres=0, mrs=0, max_pending=0;
    wire ready, done, read_done, initialized, refresh, activate, precharge, late;
    wire [10:0] gap;
    wire [2:0] command;
    wire write = issued % 6 == 1 || issued % 6 == 2;
    wire [31:0] epoch = issued / 6;
    wire [25:3] addr = {epoch[1:0], epoch[14:2], issued[7:0]};
    wire [63:0] wdata = {~issued,issued};
    wire [15:0] dq = cycles[15:0] ^ 16'h5a77;
    u44_controller #(.MHZ(MHZ)) dut(
        .clk(clk), .rst(rst), .valid(!rst), .ready(ready), .addr(addr), .write(write),
        .wdata(wdata), .enables(issued[7:0]), .dq_in(dq), .done(done), .read_done(read_done),
        .initialized(initialized), .refresh(refresh), .activate(activate), .precharge(precharge),
        .refresh_late(late), .max_refresh_gap(gap), .command(command));

    always @(posedge clk) if (!rst) begin
        cycles <= cycles + 1;
        if (command == 3'b000) mrs <= mrs + 1;
        if (refresh) refs <= refs + 1;
        if (activate) acts <= acts + 1;
        if (precharge) pres <= pres + 1;
        if (issued-replies > max_pending) max_pending <= issued-replies;
        if (done) replies <= replies + 1;
        if (ready) begin
            issued <= issued + 1;
            if (write) begin
                writes <= writes + 1;
                write_at <= cycles;
                if (cycles-read_at < min_rw) min_rw <= cycles-read_at;
            end else begin
                reads <= reads + 1;
                read_at <= cycles;
                if (cycles-write_at < min_wr) min_wr <= cycles-write_at;
            end
        end
        if (cycles == 120*MHZ + 4*(1000*MHZ/128)) begin
            $display("RESULT %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                     MHZ, cycles, mrs, refs, gap, reads, writes, replies, acts, pres,
                     min_rw, min_wr, max_pending);
            $finish;
        end
    end
endmodule
