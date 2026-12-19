# Out-of-Context pre-synthesis for d_psx_core (full Phase D PSX_MiSTer core) to bound peak Vivado RAM.
set_param general.maxThreads 1
set_param synth.maxThreads 1

if {$argc < 3} {
    error "Usage: synth_psx.tcl <stage_dir> <repo_root> <out_dir>"
}
lassign $argv stage_dir repo_root out_dir

set part xc7a200tfbg484-2
file mkdir $out_dir

create_project -in_memory -part $part

set stage_in [file join $stage_dir inputs]
read_vhdl -library mem [file join $stage_in rtl memories.vhd]
read_vhdl -vhdl2008 -library mem [file join $stage_in rtl fifos.vhd]
read_vhdl -vhdl2008 -library mem [file join $stage_in rtl SyncFifoFallThroughMLAB.vhd]

set psx_lst [open [file join $stage_in psx.lst] r]
while {[gets $psx_lst item] >= 0} {
    set item [string trim $item]
    if {$item eq ""} continue
    read_vhdl -vhdl2008 [file join $stage_in $item]
}
close $psx_lst

read_vhdl -vhdl2008 [file join $repo_root phase-d rtl d_psx_core.vhd]

# Temporary OOC clocks for timing-driven synthesis only (reset before writing DCP).
set x [open [file join $out_dir psx_core_tmp.xdc] w]
puts $x {create_clock -name clk1x  -period 29.526 [get_ports clk1x]}
puts $x {create_clock -name clk2x  -period 14.763 [get_ports clk2x]}
puts $x {create_clock -name clk3x  -period  9.842 [get_ports clk3x]}
puts $x {create_clock -name clkvid -period 18.624 [get_ports clkvid]}
close $x
read_xdc [file join $out_dir psx_core_tmp.xdc]

synth_design -top d_psx_core -part $part -mode out_of_context -generic IS_SIMU=0

set unresolved [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $unresolved]} {
    error "Unbound instances in d_psx_core: $unresolved"
}

reset_timing
write_checkpoint -force [file join $out_dir d_psx_core_ooc.dcp]
puts "SYNTH_D_PSX_CORE_DONE"
