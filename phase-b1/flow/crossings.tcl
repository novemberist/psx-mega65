# Apply to the synthesized GPU only. No global clock groups or multicycles.
proc clock_pin {suffix} {
    set pin [get_pins -quiet -hier -filter "NAME =~ */$suffix"]
    if {[llength $pin] != 1} {error "Expected one MMCM pin: $suffix, saw $pin"}
    return $pin
}
foreach {pin name} {
    stage_a/CLKOUT0 bridge80 stage_b/CLKOUT0 psx1 stage_b/CLKOUT1 psx2
    stage_b/CLKOUT2 psx3 stage_v/CLKOUT0 pixel
} {
    create_generated_clock -name $name [clock_pin $pin]
}

# Explicit assumptions for the external launch and capture logic of the OOC block.
# Verify against the parent design at integration. No package-pin or PCB timing.
if {$target eq "fixture"} {
    foreach {clock pin} {psx1 check_cpu psx2 check_gpu pixel check_video psx3 check_fast} {
        set_output_delay -min -0.100 -clock [get_clocks $clock] [get_ports $pin]
        set_output_delay -max  2.000 -clock [get_clocks $clock] [get_ports $pin]
    }
} else {
    foreach {name ins outs} {
        psx1 {video_enable bus_addr* bus_read bus_write bus_data_write*}
             {bus_data_read* bus_stall irq_vblank irq_gpu idle reset_out}
        psx2 {vram_busy vram_dout_ready vram_dout[*]}
             {vram_burstcnt* vram_be* vram_addr* vram_din* vram_we vram_rd errors*}
        pixel {} {video_ce video_hsync video_vsync video_hblank video_vblank video_interlace video_pal video_r* video_g* video_b*}
    } {
        set clk [get_clocks $name]
        if {[llength $ins]} {
            set_input_delay -min 0.300 -clock $clk [get_ports $ins]
            set_input_delay -max 2.000 -clock $clk [get_ports $ins]
        }
        set_output_delay -min -0.100 -clock $clk [get_ports $outs]
        set_output_delay -max  2.000 -clock $clk [get_ports $outs]
    }
}

# Async clear is used only on the recovery chains. The local release path
# and all logic after the synchronizers remain timed normally.
set chains [get_cells -quiet -hier -filter {NAME =~ *clocks/* && ASYNC_REG == TRUE}]
set aclr [get_pins -of_objects $chains -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
if {[llength $aclr] == 0} {error "Clock release chains missing"}
set_false_path -to $aclr

# Bound the data path into the first sampling stage only. ASYNC_REG protects
# the first two registers from SRL extraction. Skew alone is not a handshake.
set fd [open reports/receivers.tsv w]
puts $fd "group\tregisters\tsources\tclock"
foreach {name clock mandatory} {
    videoout_settings_s2 psx1 1
    videoout_request_s1 pixel 1
    videoout_reports_s1 pixel 1
    reset_s2 psx1 1
    softReset_s2 psx1 0
    allowunpause_s1 pixel 0
} {
    set dest [get_cells -quiet -hier -filter "NAME =~ */igpu_videoout_async/${name}_reg* && ASYNC_REG == TRUE"]
    if {![llength $dest]} {
        if {$mandatory} {error "No synchronizer for $name"}
        continue
    }
    set pins [get_pins -of_objects $dest -filter {REF_PIN_NAME == D}]
    set senders [all_fanin -flat -startpoints_only -only_cells -to $pins]
    set cells [filter $senders {REF_NAME =~ FD*}]
    if {$name eq "videoout_request_s1"} {set request_width [llength $dest]}
    if {$name eq "videoout_settings_s2"} {set settings_width [llength $dest]}
    puts $fd "$name\t[llength $dest]\t[llength $cells]\t$clock"
    if {![llength $cells]} {error "Empty sender set for $name"}
    set limit [expr {$name eq "videoout_settings_s2" && [llength $dest] == 1 ? 4.000 : 8.000}]
    set_max_delay -datapath_only -from [get_clocks $clock] -to $dest $limit
    if {[llength $cells]>1 && [llength $dest]>1} {
        set_bus_skew -from $cells -to $dest 2.500
    }
}
# Source registers update half a source cycle after their bank tag.
# The two independent data banks stay stable through the enabled read.
if {$settings_width == 1} {
    foreach name {b1_taken_a b1_taken_b} {
        set dest [get_cells -quiet -hier -filter "NAME =~ */igpu_videoout_async/${name}_reg*"]
        if {![llength $dest]} {error "Missing GP1 capture bank $name"}
        set pins [get_pins -of_objects $dest -filter {REF_PIN_NAME == D}]
        set cells [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
        if {![llength $cells]} {error "Missing GP1 senders for $name"}
        puts $fd "$name\t[llength $dest]\t[llength $cells]\tpsx1"
        set_max_delay -datapath_only -from [get_clocks psx1] -to $dest 8.000
    }
} elseif {$settings_width != 80} {
    error "Unexpected GP1 synchronizer width"
}
# With the line toggle, only one bit enters the synchronizer. The
# source holds the payload through both destination clock periods.
# Constrain its data paths separately; the local CE and the toggle
# detector remain fully timed in the psx2 domain.
set bundle [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/b1_line_capture_reg*}]
if {$request_width == 1} {
    if {[llength $bundle] != 20} {error "Incomplete line capture: $bundle"}
    set pins [get_pins -of_objects $bundle -filter {REF_PIN_NAME == D}]
    set cells [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {![llength $cells]} {error "Missing registered line payload"}
    puts $fd "b1_line_capture\t[llength $bundle]\t[llength $cells]\tpixel"
    set_max_delay -datapath_only -from [get_clocks pixel] -to $bundle 8.000
    set_bus_skew -from $cells -to $bundle 2.500
} elseif {$request_width != 39 || [llength $bundle]} {
    error "Unexpected line request synchronizer"
}
close $fd
