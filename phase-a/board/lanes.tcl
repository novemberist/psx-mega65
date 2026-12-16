# Reopen the exact routed checkpoint. Never modify or implement the design.
set_param general.maxThreads 2
if {$argc != 1} {error "Expected an R6 probe staging directory"}
set stage [file normalize [lindex $argv 0]]
set design [file join $stage m2m CORE CORE-R6.runs impl_1 mega65_r6_routed.dcp]
open_checkpoint $design
if {[get_property PART [current_design]] ne "xc7a200tfbg484-2"} {error "Unexpected device"}
set dq [get_ports {sdram_dq_io[*]}]
if {[llength $dq] != 16} {error "Unexpected bus width"}
foreach kind {dq_out tristate} {
    set filter [format {NAME =~ i_probe/engine/controller/%s_reg* && IS_SEQUENTIAL} $kind]
    set regs [get_cells -quiet -hierarchical -filter $filter]
    if {[llength $regs] != 16} {error "Missing $kind registers"}
    foreach corner {min max} {
        report_timing -from $regs -to $dq -delay_type $corner -max_paths 32 -file $kind-$corner.rpt
    }
}
foreach corner {min max} {
    report_timing -from [get_clocks u44_logic] -to [get_clocks u44_logic] -delay_type $corner -max_paths 10 -file logic-$corner.rpt
}
report_timing_summary -delay_type min_max -file summary.rpt
set stream [open provenance.tsv w]
foreach name [list $design [file join $stage manifest.json] [file join $stage reports timing.tsv]] {
    puts $stream "[file tail $name]\t[lindex [exec sha256sum $name] 0]"
}
close $stream
close_design
exit
