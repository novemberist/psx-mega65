# Re-open routed Phase E full-chip checkpoint without adding exceptions.
# Verifies zero CORE internal violations, U44 I/O slacks, and writes endpoints.tsv.
set_param general.maxThreads 1
if {$argc < 2} {
    error "Usage: review.tcl <routed_dcp> <reports_dir>"
}
lassign $argv routed_dcp reports_dir

open_checkpoint $routed_dcp
set out_file [file join $reports_dir endpoints.tsv]
set fd [open $out_file w]
set properties {SLACK REQUIREMENT DATAPATH_DELAY STARTPOINT_CLOCK ENDPOINT_CLOCK STARTPOINT_PIN ENDPOINT_PIN}
puts $fd "group\tmode\t[join $properties \t]"

proc paths {group mode limit allow_empty args} {
    global properties fd
    set results [get_timing_paths -quiet -delay_type $mode -nworst 1 -max_paths $limit {*}$args]
    if {$group eq "reg_violation" || $group eq "u44_io_violation"} {
        if {[llength $results] > 0} {
            set worst [get_property -quiet SLACK [lindex $results 0]]
            error "Timing violation ($mode) on $group ([llength $results] paths, worst SLACK=$worst)"
        }
    } elseif {!$allow_empty && ![llength $results]} {
        error "No $mode path for $group"
    }
    foreach path $results {
        set row [list $group $mode]
        foreach k $properties {lappend row [get_property -quiet $k $path]}
        puts $fd [join $row \t]
    }
    puts "Checked $group $mode [llength $results]"
    flush $fd
}

set registers [all_registers]
set u44_dq [get_ports {sdram_dq_io[*]}]
set u44_tx [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_cke_o sdram_cs_n_o sdram_ras_n_o sdram_cas_n_o sdram_we_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]

foreach mode {max min} {
    paths reg_violation $mode 10000 1 -from $registers -to $registers -slack_lesser_than 0
    paths u44_io_violation $mode 1000 1 -from $u44_dq -slack_lesser_than 0
    paths u44_io_violation $mode 1000 1 -to $u44_tx -slack_lesser_than 0
    paths registers $mode 1 0 -from $registers -to $registers

    foreach c {clk qnice_clk hr_clk audio_clk hdmi_clk bridge80 psx1 psx2 psx3 pixel u44_logic u44_forward} {
        set clks [get_clocks -quiet $c]
        if {![llength $clks]} {error "Missing clock $c: its paths would go unchecked"}
        set cregs [all_registers -clock $clks]
        if {[llength $cregs]} {
            paths reg_$c $mode 1 1 -from $cregs -to $cregs
        }
    }

    paths u44_in  $mode 1 0 -from $u44_dq
    paths u44_out $mode 1 0 -to $u44_tx
}

close $fd

# Sign-off gates beyond setup/hold
proc report_text {args} {return [{*}$args -return_string]}

set route_txt [report_text report_route_status]
if {![regexp {# of nets with routing errors[ .]*:\s*0\s*:} $route_txt]} {
    error "Route status is not clean:\n$route_txt"
}

set drc_txt [report_text report_drc]
if {![regexp {Checks found:\s*\d+} $drc_txt]} {error "Failed to parse the DRC report"}
if {[regexp -line {^\|\s*\S+\s*\|\s*(Error|Critical Warning)\s*\|.*$} $drc_txt hit]} {
    error "DRC violation: $hit"
}

set skew_txt [report_text report_bus_skew]
set skew_met [regexp -all {Slack \(MET\)} $skew_txt]
if {[regexp {Slack \(VIOLATED\)} $skew_txt]} {error "Bus skew constraint violated"}
if {!$skew_met} {error "No bus skew constraint was checked"}

source [file join [file dirname [file normalize [info script]]] cdc_gate.tcl]
check_core_cdc

puts "SIGNOFF bus_skew_met=$skew_met drc=clean route=clean core_cdc_critical=0"
puts "PASS,review_phase_e,$routed_dcp"
