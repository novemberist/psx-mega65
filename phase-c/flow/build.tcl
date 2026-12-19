# Phase C Out-of-Context Vivado build for full c_subsystem (xc7a200tfbg484-2).
# Links pre-synthesized c_psx_core_ooc.dcp into c_subsystem for bounded memory footprint.
set_param general.maxThreads 1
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

# Pre-synthesized full PSX core DCP + staged MMCM clock tree.
set stage_in [file join $stage_dir inputs]
read_checkpoint [file join $out_dir c_psx_core_ooc.dcp]
read_verilog -sv [file join $stage_in rtl clocks.sv]

# Phase A SDRAM controller + Phase B2 VRAM bridge & arbiter.
read_verilog -sv [file join $repo_root phase-a rtl u44_controller.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_async_fifo.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_vram_bridge.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_arbiter.sv]

# Pinned M2M scaler, Avalon width adapter, and HDMI TMDS encoder.
set m2m_vhdl [file join $repo_root build phase-a demo m2m M2M vhdl]
read_vhdl -vhdl2008 [file join $m2m_vhdl av_pipeline ascal.vhd]
read_vhdl -vhdl2008 [file join $m2m_vhdl memory avm_decrease.vhd]
read_vhdl -vhdl2008 [file join $m2m_vhdl controllers HDMI types_pkg.vhd]
read_vhdl -vhdl2008 [file join $m2m_vhdl controllers HDMI sync_reg.vhd]
read_vhdl -vhdl2008 [file join $m2m_vhdl controllers HDMI hdmi_tx_encoder.vhd]
read_vhdl -vhdl2008 [file join $m2m_vhdl controllers HDMI vga_to_hdmi.vhd]

# Phase B3 video tap, scaler wrapper, and HDMI encoder.
read_verilog -sv [file join $repo_root phase-b3 rtl b3_video_tap.sv]
read_vhdl -vhdl2008 [file join $repo_root phase-b3 rtl b3_scaler_wrapper.vhd]
read_vhdl -vhdl2008 [file join $repo_root phase-b3 rtl b3_hdmi_encoder.vhd]

# Phase C local SPU RAM, CPU/DMA bridge, and integrated OOC top.
read_verilog -sv [file join $repo_root phase-c rtl c_spu_local.sv]
read_verilog -sv [file join $repo_root phase-c rtl c2_cpu_bridge.sv]
read_verilog -sv [file join $repo_root phase-c rtl c_subsystem.sv]

read_xdc [file join $repo_root phase-c flow c.xdc]

synth_design -top c_subsystem -part $part -mode out_of_context \
    -generic PAL=0 -generic MHZ=$mhz -generic BANK_MODE=$bank_mode

set unresolved [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $unresolved]} {
    error "Unbound instances: $unresolved"
}

write_checkpoint -force [file join $out_dir post_synth.dcp]

source [file join $repo_root phase-c flow crossings.tcl]
write_checkpoint -force [file join $out_dir constrained.dcp]

opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force [file join $out_dir routed.dcp]
report_metrics [file join $reports_dir route]
report_physical [file join $reports_dir route]

set finish [open [file join $reports_dir done.txt] w]
puts $finish "c_subsystem mhz=$mhz bank_mode=$bank_mode part=$part"
close $finish
