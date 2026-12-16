# Preserve both the native Vivado reports and machine-readable critical paths.
proc report_metrics {where} {
    file mkdir $where
    report_utilization -file $where/utilization.rpt
    report_utilization -hierarchical -hierarchical_depth 6 -file $where/hierarchy.rpt
    report_clocks -file $where/clocks.rpt
    report_timing_summary -delay_type min_max -report_unconstrained \
        -check_timing_verbose -max_paths 5 -file $where/timing.rpt
    report_clock_interaction -file $where/interaction.rpt
    report_drc -file $where/drc.rpt
    set fd [open $where/paths.tsv w]
    set properties {SLACK REQUIREMENT DATAPATH_DELAY LOGIC_LEVELS STARTPOINT_CLOCK ENDPOINT_CLOCK STARTPOINT_PIN ENDPOINT_PIN}
    puts $fd "analysis\t[join $properties \t]"
    foreach mode {max min} {
        foreach pair [get_clocks] {
            set paths [get_timing_paths -quiet -group $pair -max_paths 3 -delay_type $mode]
            foreach p $paths {
                set row [list $mode]
                foreach prop $properties {
                    lappend row [get_property -quiet $prop $p]
                }
                puts $fd [join $row \t]
            }
        }
    }
    close $fd
    set fd [open $where/memory.tsv w]
    puts $fd "primitive\twrite_a\twrite_b\tname"
    foreach cell [get_cells -hier -filter {REF_NAME =~ RAMB*}] {
        puts $fd "[get_property REF_NAME $cell]\t[get_property WRITE_MODE_A $cell]\t[get_property WRITE_MODE_B $cell]\t$cell"
    }
    close $fd
}

proc report_physical {where} {
    report_route_status -file $where/route.rpt
    report_methodology -file $where/methodology.rpt
    report_clock_utilization -file $where/clock-utilization.rpt
    report_exceptions -file $where/exceptions.rpt
    report_exceptions -ignored -file $where/ignored.rpt
    report_cdc -details -file $where/cdc.rpt
    report_bus_skew -file $where/skew.rpt
    check_timing -verbose -file $where/check.rpt
    report_timing -max_paths 15 -nworst 1 -delay_type max -file $where/setup.rpt
    report_timing -max_paths 15 -nworst 1 -delay_type min -file $where/hold.rpt
}
