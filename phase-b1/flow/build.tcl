# OOC only. No package-pin assignments, board access or bitstream generation.
set_param general.maxThreads 2
set_param synth.maxThreads 1
lassign $argv target standard
set part xc7a200tfbg484-2
set out reports
file mkdir $out
set version_file [open $out/version.txt w]
puts $version_file [version]
close $version_file
source inputs/flow/metrics.tcl
create_project -in_memory -part $part
# VHDL-93 permits the shared-variable RAM inference template. All core
# sources use VHDL-2008, including their readable out ports.
read_vhdl -library mem inputs/rtl/memories.vhd
read_vhdl -vhdl2008 -library mem inputs/rtl/fifos.vhd
if {$target ni {gpu fixture}} {
    read_vhdl -vhdl2008 -library mem inputs/rtl/SyncFifoFallThroughMLAB.vhd
}
set files [open inputs/psx.lst r]
while {[gets $files item] >= 0} {
    read_vhdl -vhdl2008 inputs/$item
}
close $files

set options {}
switch -- $target {
    fixture - gpu {
        set top b1_gpu
        read_verilog -sv inputs/rtl/clocks.sv
        read_vhdl -vhdl2008 inputs/rtl/graphics.vhd
        if {$target eq "fixture"} {
            read_verilog -sv inputs/rtl/timing_fixture.sv
            set top b1_fixture
        }
        set options [list -generic PAL=[expr {$standard eq "pal"}]]
        read_xdc inputs/flow/gpu.xdc
    }
    profile - buffers {
        set top profile
        read_vhdl -vhdl2008 inputs/profile.vhd
        if {$target eq "buffers"} {
            set top with_buffers
            read_verilog inputs/local_buffers.v
            read_verilog inputs/with_buffers.v
        }
        # The reduced core is a synthesis estimate with open external interfaces.
        # Keep exact 1:2:3 period ratios at Vivado's 1 ps resolution.
        set x [open core.xdc w]
        foreach {name period} {clk1x 29.526 clk2x 14.763 clk3x 9.842 clkvid 18.624 dma_clk 10.000} {
            if {$name eq "dma_clk" && $target ne "buffers"} {continue}
            puts $x [format {create_clock -name %s -period %s [get_ports %s*]} $name $period $name]
        }
        close $x
        read_xdc core.xdc
    }
    memory {
        set top b1_storage
        read_verilog -sv inputs/sim/storage.sv
    }
    default { error "Invalid target" }
}
synth_design -top $top -part $part -mode out_of_context {*}$options
set unresolved [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $unresolved]} {error "Unbound instances: $unresolved"}
write_checkpoint post_synth.dcp
if {$target eq "memory"} {
    report_utilization -file $out/utilization.rpt
    write_verilog -mode funcsim netlist.v
} else {
    if {$target in {gpu fixture}} {
        source inputs/flow/crossings.tcl
        write_checkpoint constrained.dcp
    }
    report_metrics $out/synth
}
if {$target in {gpu fixture}} {
    opt_design
    place_design
    phys_opt_design
    route_design
    write_checkpoint routed.dcp
    report_metrics $out/route
    report_physical $out/route
}
set finish [open $out/done.txt w]
puts $finish "$target $standard $part"
close $finish
