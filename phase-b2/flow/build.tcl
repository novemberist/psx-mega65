# Phase B2 Out-of-Context Vivado build for b2_subsystem (100/110 MHz SDR SDRAM).
set_param general.maxThreads 2
set_param synth.maxThreads 1

if {$argc < 5} {
    error "Usage: build.tcl <stage_dir> <repo_root> <out_dir> <mhz> <bank_mode>"
}
lassign $argv stage_dir repo_root out_dir mhz bank_mode

set part xc7a200tfbg484-2
set reports_dir [file join $out_dir reports]
file mkdir $out_dir
file mkdir $reports_dir

set version_file [open [file join $reports_dir version.txt] w]
puts $version_file [version]
close $version_file

source [file join $repo_root phase-b1 flow metrics.tcl]

create_project -in_memory -part $part

# Staged Phase B1 GPU sources (read-only inputs).
set stage_in [file join $stage_dir inputs]
read_vhdl -library mem [file join $stage_in rtl memories.vhd]
read_vhdl -vhdl2008 -library mem [file join $stage_in rtl fifos.vhd]

set psx_lst [open [file join $stage_in psx.lst] r]
while {[gets $psx_lst item] >= 0} {
    set item [string trim $item]
    if {$item eq ""} continue
    read_vhdl -vhdl2008 [file join $stage_in $item]
}
close $psx_lst

read_verilog -sv [file join $stage_in rtl clocks.sv]
read_vhdl -vhdl2008 [file join $stage_in rtl graphics.vhd]

# Phase A SDRAM controller + Phase B2 bridge, arbiter, and OOC subsystem.
read_verilog -sv [file join $repo_root phase-a rtl u44_controller.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_async_fifo.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_vram_bridge.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_arbiter.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_subsystem.sv]

read_xdc [file join $repo_root phase-b2 flow b2.xdc]

set sdr_period [format "%.3f" [expr {1000.0 / double($mhz)}]]
set sdr_xdc [file join $out_dir sdr.xdc]
set xf [open $sdr_xdc w]
puts $xf "create_clock -name sdr -period $sdr_period \[get_ports clk_sdr\]"
puts $xf "set_input_jitter sdr 0.100"
close $xf
read_xdc $sdr_xdc

synth_design -top b2_subsystem -part $part -mode out_of_context \
    -generic PAL=0 -generic MHZ=$mhz -generic BANK_MODE=$bank_mode

set unresolved [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $unresolved]} {
    error "Unbound instances: $unresolved"
}

write_checkpoint -force [file join $out_dir post_synth.dcp]
write_verilog -force -mode funcsim [file join $out_dir b2_subsystem_funcsim.v]

source [file join $repo_root phase-b2 flow crossings.tcl]
write_checkpoint -force [file join $out_dir constrained.dcp]
report_metrics [file join $reports_dir synth]

opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force [file join $out_dir routed.dcp]
report_metrics [file join $reports_dir route]
report_physical [file join $reports_dir route]

set finish [open [file join $reports_dir done.txt] w]
puts $finish "b2_subsystem mhz=$mhz bank_mode=$bank_mode part=$part"
close $finish
