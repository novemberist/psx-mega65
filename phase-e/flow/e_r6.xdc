# Phase E Full-Chip MEGA65 R6 (xc7a200tfbg484-2) Timing & U44 SDRAM Constraints.
# Supplements M2M/MEGA65-R6.xdc (pin locations) and M2M/common.xdc (clk, qnice_clk,
# hr_*, audio_clk, hdmi_clk, tmds_clk, sdcard_clk, ascal/HyperRAM constraints).

# PSX subsystem clocks (b1_clocks: 3 MMCMs inside gen_clocks.u_clocks)
create_generated_clock -name bridge80 [get_pins CORE/u_psx_m2m/gen_clocks.u_clocks/stage_a/CLKOUT0]
create_generated_clock -name psx1     [get_pins CORE/u_psx_m2m/gen_clocks.u_clocks/stage_b/CLKOUT0]
create_generated_clock -name psx2     [get_pins CORE/u_psx_m2m/gen_clocks.u_clocks/stage_b/CLKOUT1]
create_generated_clock -name psx3     [get_pins CORE/u_psx_m2m/gen_clocks.u_clocks/stage_b/CLKOUT2]
create_generated_clock -name pixel    [get_pins CORE/u_psx_m2m/gen_clocks.u_clocks/stage_v/CLKOUT0]

# Expose Phase A R6 110 MHz U44 SDRAM MMCM + forwarded ODDR clock
create_generated_clock -name u44_logic   [get_pins CORE/u_psx_m2m/u_sdram_phy/gen_r6_phy.u_mmcm/CLKOUT0]
create_generated_clock -name u44_forward [get_pins CORE/u_psx_m2m/u_sdram_phy/gen_r6_phy.u_mmcm/CLKOUT1]
create_generated_clock -name u44_ck -source [get_pins CORE/u_psx_m2m/u_sdram_phy/gen_r6_phy.u_ck/C] -divide_by 1 [get_ports sdram_clk_o]

# R6 ISSI IS42S16320F-6BL (110 MHz, CL3, BL4) board timing budget (matching phase-a/board/u44.xdc)
set u44_tx [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_cke_o sdram_cs_n_o sdram_ras_n_o sdram_cas_n_o sdram_we_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]
set u44_dq [get_ports {sdram_dq_io[*]}]

set_output_delay -clock u44_ck -max  1.80 $u44_tx
set_output_delay -clock u44_ck -min -1.10 $u44_tx
set_input_delay  -clock u44_ck -max  6.40 $u44_dq
set_input_delay  -clock u44_ck -min  2.50 $u44_dq

set_multicycle_path 2 -setup -end -from [get_clocks u44_ck] -to [get_clocks u44_logic]

# H3: MEGA65 R6 SD-SPI I/O timing (25 MHz sdcard_clk = 40 ns) and async card-detect inputs
set sd_out [get_ports {sd_clk_o sd_mosi_o sd_reset_o sd2_clk_o sd2_mosi_o sd2_reset_o}]
set sd_in  [get_ports {sd_miso_i sd2_miso_i}]
set_output_delay -clock sdcard_clk -max  8.0 $sd_out
set_output_delay -clock sdcard_clk -min -2.0 $sd_out
set_input_delay  -clock sdcard_clk -max 12.0 $sd_in
set_input_delay  -clock sdcard_clk -min  0.0 $sd_in
set_false_path -from [get_ports {sd_cd_i sd2_cd_i}]

# Async MEGA65 R6 DB9 +5V watchdog power-cycle output (EN_5V_JOY_N)
set_false_path -to [get_ports {joystick_5v_disable_o}]

