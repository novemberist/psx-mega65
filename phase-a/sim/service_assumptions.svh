// Verification probes, read only. f_legal is proved separately for the step
// after any synchronous reset and for every transition from a legal state.
localparam integer F_RC = (60*MHZ + 999)/1000;
(* keep *) wire f_legal = state <= 6 && command_gap < F_RC && pre_gap < 7 &&
    write_gap < 9 && (state == 5 || opened == 0) &&
    (!initialized || command_gap <= 3 ||
        (opened == 0 && refresh_age + command_gap == F_RC-1));

// f_addr starts unconstrained. Its first comparison is satisfiable for
// every address. Subsequent comparisons hold that same address constant.
reg [25:3] f_addr;
always @(posedge clk) f_addr <= addr;
(* keep *) wire f_same = addr == f_addr;
(* keep *) wire f_entry = f_legal && initialized;
(* keep *) wire f_ready = ready;
(* keep *) wire [2:0] f_cmd = cmd;
