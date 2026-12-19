# Re-open routed Phase B2 checkpoint without adding exceptions.
# Verify zero internal reg->reg violations and summarize domain/boundary paths.
set_param general.maxThreads 2
if {$argc < 1} {
    error "Usage: review.tcl <ooc_dir>"
}
lassign $argv stage

open_checkpoint [file join $stage routed.dcp]
set out_file [file join $stage reports route endpoints.tsv]
set fd [open $out_file w]
set properties {SLACK REQUIREMENT DATAPATH_DELAY STARTPOINT_CLOCK ENDPOINT_CLOCK STARTPOINT_PIN ENDPOINT_PIN}
puts $fd "group\tmode\t[join $properties \t]"

proc paths {group mode limit allow_empty args} {
    global properties fd
    set results [get_timing_paths -quiet -delay_type $mode -nworst 1 -max_paths $limit {*}$args]
    if {$group eq "reg_violation"} {
        if {[llength $results] == $limit} {error "Path count limit reached on $group"}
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
foreach mode {max min} {
    paths reg_violation $mode 10000 1 -from $registers -to $registers -slack_lesser_than 0
    paths registers $mode 1 0 -from $registers -to $registers

    foreach c {reference psx1 psx2 pixel sdr} {
        set cregs [all_registers -clock [get_clocks $c]]
        if {[llength $cregs]} {
            paths reg_$c $mode 1 1 -from $cregs -to $cregs
        }
    }

    set psx2_regs [all_registers -clock [get_clocks psx2]]
    set sdr_regs  [all_registers -clock [get_clocks sdr]]
    paths reg_psx2_sdr $mode 1 1 -from $psx2_regs -to $sdr_regs
    paths reg_sdr_psx2 $mode 1 1 -from $sdr_regs  -to $psx2_regs

    paths launch_bus    $mode 1 0 -from [get_ports {bus_addr* bus_read bus_write bus_data_write* video_enable}]
    paths launch_cpu    $mode 1 0 -from [get_ports {cpu_req_valid cpu_req_write cpu_req_last cpu_req_addr* cpu_req_wdata* cpu_req_be*}]
    paths launch_sdr    $mode 1 0 -from [get_ports {rst_sdr sdr_dq_in*}]
    paths capture_bus   $mode 1 0 -to [get_ports {bus_data_read* bus_stall irq* idle reset_out}]
    paths capture_vram  $mode 1 0 -to [get_ports {errors* bridge_drained}]
    paths capture_cpu   $mode 1 0 -to [get_ports {cpu_req_ready cpu_rsp_valid cpu_rsp_data* cpu_wr_done}]
    paths capture_sdr   $mode 1 0 -to [get_ports {ctrl_initialized refresh_late max_refresh_gap* sdr_a* sdr_ba* sdr_cke sdr_cs_n sdr_command* sdr_dqm* sdr_dq_out* sdr_dq_oe*}]
    paths capture_video $mode 1 0 -to [get_ports {video_r* video_g* video_b* video_ce video_h* video_v* video_pal video_interlace}]
}

close $fd
puts "PASS,endpoints,$stage"
