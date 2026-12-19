# Phase B3 OOC timing and CDC constraints for b3_subsystem.
# No global set_clock_groups -asynchronous or blanket data false paths.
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

# Explicit OOC I/O delay assumptions for synchronous boundary analysis.
foreach {name ins outs} {
    psx1 {video_enable bus_addr* bus_read bus_write bus_data_write*}
         {bus_data_read* bus_stall irq_vblank irq_gpu idle reset_out}
    psx2 {}
         {errors* bridge_drained}
    pixel {scaler_mode* scaler_fmt*}
          {video_ce video_hsync video_vsync video_hblank video_vblank video_interlace video_pal video_r* video_g* video_b* tap_* i_hdmax* i_vdmax*}
    sdr {rst_sdr cpu_req_valid cpu_req_write cpu_req_last cpu_req_addr* cpu_req_wdata* cpu_req_be* sdr_dq_in*}
        {cpu_req_ready cpu_rsp_valid cpu_rsp_data* cpu_wr_done ctrl_initialized refresh_late max_refresh_gap* sdr_a* sdr_ba* sdr_cke sdr_cs_n sdr_command* sdr_dqm* sdr_dq_out* sdr_dq_oe*}
    hr_clk {hr_rst hr_readdata* hr_readdatavalid hr_waitrequest}
           {hr_write hr_read hr_address* hr_writedata* hr_byteenable* hr_burstcount*}
    hdmi_clk {hdmi_rst}
             {hdmi_r* hdmi_g* hdmi_b* hdmi_hs hdmi_vs hdmi_de hdmi_vbl tmds_ch*}
} {
    set clk [get_clocks $name]
    if {[llength $ins]} {
        set_input_delay -min 0.300 -clock $clk [get_ports $ins]
        set_input_delay -max 2.000 -clock $clk [get_ports $ins]
    }
    if {[llength $outs]} {
        set_output_delay -min -0.100 -clock $clk [get_ports $outs]
        set_output_delay -max  2.000 -clock $clk [get_ports $outs]
    }
}

# Async clear/preset is exempt ONLY on clock release recovery chains and ascal reset_na synchronizers.
set chains [get_cells -quiet -hier -filter {NAME =~ *clocks/* && ASYNC_REG == TRUE}]
set aclr [get_pins -quiet -of_objects $chains -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set ascal_rst_cells [get_cells -quiet -hier -filter {NAME =~ u_scaler/i_ascal/*_reset_na_reg*}]
set ascal_aclr [get_pins -quiet -of_objects $ascal_rst_cells -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set all_aclr [concat $aclr $ascal_aclr]
if {[llength $all_aclr] == 0} {error "Clock/reset release chains missing"}
set_false_path -to $all_aclr

file mkdir $reports_dir
set fd [open [file join $reports_dir receivers.tsv] w]
puts $fd "group\tregisters\tsources\tclock"

# B1 GPU internal video CDC constraints.
set request_width 0
set settings_width 0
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
    if {[llength $cells] > 1 && [llength $dest] > 1} {
        set_bus_skew -from $cells -to $dest 2.500
    }
}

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
    error "Unexpected GP1 synchronizer width: $settings_width"
}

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
    error "Unexpected line request synchronizer: $request_width"
}

# B2 Bridge CDC constraints (clk2x/psx2 <-> clk_sdr/sdr).
foreach {label dst_pat maxd skew} {
    cmd_w_gray {*/u_bridge/u_cmd_fifo/w_gray_r1_reg*} 6.000 2.500
    cmd_r_gray {*/u_bridge/u_cmd_fifo/r_gray_w1_reg*} 6.000 2.500
    rsp_w_gray {*/u_bridge/u_rsp_fifo/w_gray_r1_reg*} 6.000 2.500
    rsp_r_gray {*/u_bridge/u_rsp_fifo/r_gray_w1_reg*} 6.000 2.500
    sdr_idle   {*/u_bridge/sdr_idle_s1_reg*}          6.000 0.000
} {
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {
        error "Missing B2 CDC destination cells for $label"
    }
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {[llength $src] != [llength $dst]} {
        error "Width mismatch on B2 CDC $label (src=[llength $src], dst=[llength $dst])"
    }
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst $maxd
    if {$skew > 0.0 && [llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst $skew
    }
}

set rsp_mem [get_cells -quiet -hier -filter {NAME =~ */u_bridge/u_rsp_fifo/mem_reg* && IS_PRIMITIVE == TRUE}]
set rsp_dst [get_cells -quiet -hier -filter {NAME =~ */u_bridge/vram_dout_reg* && REF_NAME =~ FD*}]
if {![llength $rsp_mem] || ![llength $rsp_dst]} {
    error "Missing u_rsp_fifo payload crossing (mem=[llength $rsp_mem], dst=[llength $rsp_dst])"
}
puts $fd "rsp_mem\t[llength $rsp_dst]\t[llength $rsp_mem]\tsdr"
set_max_delay -datapath_only -from $rsp_mem -to $rsp_dst 8.000

set cmd_mem [get_cells -quiet -hier -filter {NAME =~ */u_bridge/u_cmd_fifo/mem_reg* && IS_PRIMITIVE == TRUE}]
set cmd_dst [get_cells -quiet -hier -filter {NAME =~ */u_bridge/u_cmd_fifo/*out_data_reg* && REF_NAME =~ FD*}]
if {![llength $cmd_mem] || ![llength $cmd_dst]} {
    error "Missing u_cmd_fifo payload crossing (mem=[llength $cmd_mem], dst=[llength $cmd_dst])"
}
puts $fd "cmd_mem\t[llength $cmd_dst]\t[llength $cmd_mem]\tpsx2"
set_max_delay -datapath_only -from $cmd_mem -to $cmd_dst 8.000

# B3 tap reset synchronizer (clk1x/psx1 -> clkvid/pixel).
set rst_vid_dst [get_cells -quiet -hier -filter {NAME =~ *rst_vid_sync_reg[0]* && REF_NAME =~ FD*}]
if {![llength $rst_vid_dst]} {
    error "Missing rst_vid_sync_reg[0]"
}
puts $fd "rst_vid_sync\t[llength $rst_vid_dst]\t1\tpsx1"
set_max_delay -datapath_only -from [get_clocks psx1] -to $rst_vid_dst 6.000

# B3 scaler (ascal) explicit datapath_only bounds across {pixel hr_clk hdmi_clk}.
foreach c {pixel hr_clk hdmi_clk} {
    set all_cregs [all_registers -clock [get_clocks $c]]
    set ascal_regs($c) [filter $all_cregs {NAME =~ u_scaler/i_ascal/*}]
}
foreach c_from {pixel hr_clk hdmi_clk} {
    foreach c_to {pixel hr_clk hdmi_clk} {
        if {$c_from eq $c_to} continue
        if {[llength $ascal_regs($c_from)] && [llength $ascal_regs($c_to)]} {
            set pchk [get_timing_paths -quiet -from $ascal_regs($c_from) -to $ascal_regs($c_to) -max_paths 1]
            if {[llength $pchk]} {
                puts $fd "ascal_${c_from}_to_${c_to}\t[llength $ascal_regs($c_to)]\t[llength $ascal_regs($c_from)]\t${c_from}->${c_to}"
                set_max_delay -datapath_only -from $ascal_regs($c_from) -to $ascal_regs($c_to) 8.000
            }
        }
    }
}

set cfg_regs [get_cells -quiet -hier -filter {NAME =~ *scaler_cfg_r_reg* && REF_NAME =~ FD*}]
if {[llength $cfg_regs]} {
    foreach c_to {hr_clk hdmi_clk} {
        set pchk [get_timing_paths -quiet -from $cfg_regs -to [get_clocks $c_to] -max_paths 1]
        if {[llength $pchk]} {
            puts $fd "scaler_cfg_to_${c_to}\t[llength $ascal_regs($c_to)]\t[llength $cfg_regs]\t${c_to}"
            set_max_delay -datapath_only -from $cfg_regs -to [get_clocks $c_to] 8.000
        }
    }
}

close $fd
