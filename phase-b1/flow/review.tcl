# Re-open the routed checkpoint without introducing any new exceptions.
# Count the worst violation per endpoint, then isolate the interfaces.
set_param general.maxThreads 2
lassign $argv stage target
open_checkpoint [file join $stage routed.dcp]
set fd [open endpoints.tsv w]
set properties {SLACK REQUIREMENT DATAPATH_DELAY STARTPOINT_CLOCK ENDPOINT_CLOCK STARTPOINT_PIN ENDPOINT_PIN}
puts $fd "group\tmode\t[join $properties \t]"

proc paths {group mode limit args} {
    global properties fd
    set results [get_timing_paths -quiet -delay_type $mode -nworst 1 -max_paths $limit {*}$args]
    if {$group eq "violation"} {
        if {[llength $results] == $limit} {error "Path count limit reached"}
    } elseif {![llength $results]} {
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
    paths violation $mode 100000 -slack_lesser_than 0
    paths registers $mode 1 -from $registers -to $registers
    if {$target eq "fixture"} {
        foreach interface {launch_bus launch_vram capture_bus capture_vram capture_video} {
            set endpoints [get_cells -quiet -hier -filter "NAME =~ ${interface}_reg* && REF_NAME =~ FD*"]
            if {![llength $endpoints]} {error "Missing $interface registers"}
            if {[string match launch_* $interface]} {
                # Isolate the path into the GPU, excluding the feedback shift register.
                set logic [filter $registers {NAME =~ subsystem/*}]
                paths $interface $mode 1 -from $endpoints -to $logic
            } else {
                paths $interface $mode 1 -to $endpoints
            }
        }
    } else {
        paths launch_bus $mode 1 -from [get_ports {bus_addr* bus_read bus_write bus_data_write* video_enable}]
        paths launch_vram $mode 1 -from [get_ports {vram_busy vram_dout_ready vram_dout[*]}]
        paths capture_bus $mode 1 -to [get_ports {bus_data_read* bus_stall irq* idle reset_out}]
        paths capture_vram $mode 1 -to [get_ports {vram_be* vram_addr* vram_din* vram_burstcnt* vram_we vram_rd errors*}]
        paths capture_video $mode 1 -to [get_ports {video_r* video_g* video_b* video_ce video_h* video_v* video_pal video_interlace}]
    }
}
set bundle [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/b1_line_capture_reg*}]
if {[llength $bundle]} {
    paths payload max 20 -from [get_clocks pixel] -to $bundle
    set tag [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/videoout_request_s1_reg* && ASYNC_REG == TRUE}]
    paths line_tag max 1 -from [get_clocks pixel] -to $tag
}
set settings [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/b1_taken_a_reg*}]
if {[llength $settings]} {
    set tag [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/videoout_settings_s2_reg* && ASYNC_REG == TRUE}]
    paths settings_tag max 1 -from [get_clocks psx1] -to $tag
    foreach name {a b} {
        set inputs [get_cells -quiet -hier -filter "NAME =~ */igpu_videoout_async/b1_cfg_${name}_reg*"]
        set outputs [get_cells -quiet -hier -filter "NAME =~ */igpu_videoout_async/b1_taken_${name}_reg*"]
        paths settings_$name max 256 -from [get_clocks psx1] -to $outputs
        foreach mode {max min} {
            paths publish_$name $mode 1 -from [get_clocks psx1] -to $inputs
        }
    }
}
close $fd
puts "PASS,endpoints"
