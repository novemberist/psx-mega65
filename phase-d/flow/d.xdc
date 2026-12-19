# Phase D OOC base clock constraints for d_subsystem (xc7a200tfbg484-2).
create_clock -name reference -period 10.000 [get_ports clk100]
set_input_jitter reference 0.100

create_clock -name sdr -period 9.091 [get_ports clk_sdr]
set_input_jitter sdr 0.100

create_clock -name hr_clk -period 10.000 [get_ports hr_clk]
set_input_jitter hr_clk 0.100

create_clock -name hdmi_clk -period 13.468 [get_ports hdmi_clk]
set_input_jitter hdmi_clk 0.100

create_clock -name aud_clk -period 81.380 [get_ports clk_aud]
set_input_jitter aud_clk 0.100

create_clock -name dma_clk -period 10.000 [get_ports dma_clk]
set_input_jitter dma_clk 0.100
