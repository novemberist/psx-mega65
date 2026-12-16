# R6 ISSI IS42S16320F-6BL, CL3, BL4. The original R6 XDC owns all pin locations.
# Timing assumptions pending PCB trace data: +/-0.30 ns output skew, 0..1.0 ns
# round trip board delay on reads. The FPGA clock output delay is propagated.
create_generated_clock -name u44_logic [get_pins i_probe/u_mmcm/CLKOUT0]
create_generated_clock -name u44_forward [get_pins i_probe/u_mmcm/CLKOUT1]
create_generated_clock -name u44_ck -source [get_pins i_probe/u_ck/C] -divide_by 1 [get_ports sdram_clk_o]

set u44_tx [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_cke_o sdram_cs_n_o sdram_ras_n_o sdram_cas_n_o sdram_we_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]
set u44_dq [get_ports {sdram_dq_io[*]}]
# Apply IOB on the individual registers in RTL. A bidirectional port has
# separate data, input and three-state flip-flops.
set_output_delay -clock u44_ck -max  1.80 $u44_tx
set_output_delay -clock u44_ck -min -1.10 $u44_tx
set_input_delay  -clock u44_ck -max  6.40 $u44_dq
set_input_delay  -clock u44_ck -min  2.50 $u44_dq

# D0 starts at CK(n+2), valid by CK(n+3), captured at logic(n+4).
# Shift both setup and hold by one cycle. At 180 degrees these relationships
# are 1.5T and 0.5T. Check both edges with the post-route min/max reports.
set_multicycle_path 2 -setup -end -from $u44_dq -to [get_clocks u44_logic]

# Asynchronous console. Only the first receiver stage touches the external input.
set_false_path -from [get_ports uart_rxd_i] -to [get_cells {i_probe/link/rx_pipe_reg[0]}]
set_false_path -to [get_ports uart_txd_o]
# Sample the external reset separately. Only loss of MMCM lock asserts
# the four reset flops asynchronously. All RAM enables see a synchronous reset.
set_false_path -from [get_ports reset_button_i] -to [get_cells {i_probe/button_pipe_reg[0]}]
set_false_path -to [get_pins {i_probe/sync_reset_reg[*]/PRE}]
# One slow toggle crosses from the 50 MHz PLL to the synchronized meter input.
set_max_delay 6.0 -datapath_only -from [get_clocks qnice_clk] -to [get_pins {i_probe/u_meter/tick_pipe_reg[0]/D}]
