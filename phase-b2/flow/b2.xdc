# Phase B2 OOC base clock constraint for PSX GPU reference oscillator.
# clk_sdr is generated in sdr.xdc per build frequency (100/110 MHz).
create_clock -name reference -period 10.000 [get_ports clk100]
set_input_jitter reference 0.100
