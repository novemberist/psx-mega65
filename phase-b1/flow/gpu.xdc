# R6 source. Clock names and port delays are assigned on the netlist
# after the three MMCMs have generated their output clocks.
create_clock -name reference -period 10.000 [get_ports clk100]
set_input_jitter reference 0.100
