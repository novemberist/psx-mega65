# Phase D OOC timing and CDC constraints for d_subsystem.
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
    psx1 {biosregion* is_pal has_cd lid_open cd_region_in* pad1_enable pad_menu_lock pad1_buttons*}
         {is_paused reset_from_cd cd_region_out* sound_out_left* sound_out_right* reset_out}
    psx2 {mc1_mounted mc1_available mc1_host_* mc1_export_word_* mc1_ack mc1_write mc1_addr* mc1_data_in*}
         {vram_drained mc1_rd mc1_wr mc1_lba* mc1_data_out* mc1_dirty mc1_active_copy mc1_generation* mc1_committed_crc* mc1_export_crc* mc1_export_word_cnt* mc1_saving}
    psx3 {}
         {bridge_idle}
    pixel {scaler_mode* scaler_fmt*}
          {video_ce video_hsync video_vsync video_hblank video_vblank video_interlace video_pal video_r* video_g* video_b* tap_* i_hdmax* i_vdmax*}
    sdr {rst_sdr loader_active loader_req_valid loader_req_write loader_req_last loader_req_addr* loader_req_wdata* loader_req_be* sdr_dq_in*}
        {loader_req_ready loader_rsp_valid loader_rsp_data* loader_wr_done ctrl_initialized refresh_late max_refresh_gap* sdr_a* sdr_ba* sdr_cke sdr_cs_n sdr_command* sdr_dqm* sdr_dq_out* sdr_dq_oe*}
    hr_clk {hr_rst hr_readdata* hr_readdatavalid hr_waitrequest}
           {hr_write hr_read hr_address* hr_writedata* hr_byteenable* hr_burstcount*}
    hdmi_clk {hdmi_rst}
             {hdmi_r[*] hdmi_g* hdmi_b* hdmi_hs hdmi_vs hdmi_de hdmi_vbl tmds_ch*}
    aud_clk {rst_aud}
            {aud_left* aud_right* aud_valid aud_underrun_cnt* aud_overrun_cnt* aud_fifo_level* aud_active}
    dma_clk {dma_rst cd_dma_wr_* cd_host_commit_* cd_host_toc_*}
            {cd_host_commit_busy cd_host_toc_busy cd_host_miss_valid cd_host_miss_lba* cd_host_consume_pulse cd_host_last_lba* cd_host_last_slot* cd_host_replay_busy}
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
set chains [get_cells -quiet -hier -filter {NAME =~ *u_clocks/* && ASYNC_REG == TRUE}]
set aclr [get_pins -quiet -of_objects $chains -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set ascal_rst_cells [get_cells -quiet -hier -filter {NAME =~ u_scaler/i_ascal/*_reset_na_reg*}]
set ascal_aclr [get_pins -quiet -of_objects $ascal_rst_cells -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set all_aclr [concat $aclr $ascal_aclr]
if {[llength $all_aclr] == 0} {error "Clock/reset release chains missing"}
set_false_path -to $all_aclr

file mkdir $reports_dir
set fd [open [file join $reports_dir receivers.tsv] w]
puts $fd "group\tregisters\tsources\tclock"

# B1 GPU internal video CDC constraints (inside u_psx/.../igpu_videoout_async).
set request_width 0
set settings_width 0
foreach {name clock mandatory} {
    videoout_settings_s2 psx1 1
    videoout_request_s1 pixel 1
    videoout_reports_s1 pixel 1
    reset_s2 psx1 1
    softReset_s2 psx1 0
    ce_s2 psx1 0
    savestate_pause_s2 psx1 0
    system_paused_s2 psx1 0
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

# Savestate timing CDCs inside u_psx/.../igpu (active only during reset/pause).
set ss_in_cap [get_cells -quiet -hier -filter {NAME =~ */igpu_videoout_async/c_ss_in_cap_reg*}]
if {![llength $ss_in_cap]} {error "Missing savestate input capture bank c_ss_in_cap"}
set ss_in_pins [get_pins -of_objects $ss_in_cap -filter {REF_PIN_NAME == D}]
set ss_in_senders [filter [all_fanin -flat -startpoints_only -only_cells -to $ss_in_pins] {REF_NAME =~ FD*}]
if {![llength $ss_in_senders]} {error "Missing savestate input senders"}
puts $fd "c_ss_in_cap\t[llength $ss_in_cap]\t[llength $ss_in_senders]\tpsx1"
set_max_delay -datapath_only -from [get_clocks psx1] -to $ss_in_cap 8.000
set_bus_skew -from $ss_in_senders -to $ss_in_cap 2.500

set ss_out_all [get_cells -quiet -hier -filter {NAME =~ */igpu/SS_DataRead_Timing_reg*}]
set ss_out_dest {}
set ss_out_src {}
foreach c $ss_out_all {
    set dpin [get_pins -quiet -of_objects $c -filter {REF_PIN_NAME == D}]
    set pfan [filter [all_fanin -flat -startpoints_only -only_cells -to $dpin] {NAME =~ */igpu_videoout_async/* && REF_NAME =~ FD*}]
    if {[llength $pfan]} {
        lappend ss_out_dest $c
        foreach s $pfan {lappend ss_out_src $s}
    }
}
if {[llength $ss_out_dest]} {
    set ss_out_src [get_cells -quiet [lsort -unique $ss_out_src]]
    set ss_out_dest [get_cells -quiet $ss_out_dest]
    puts $fd "ss_timing_read\t[llength $ss_out_dest]\t[llength $ss_out_src]\tpixel"
    set_max_delay -datapath_only -from [get_clocks pixel] -to $ss_out_dest 8.000
    set_bus_skew -from $ss_out_src -to $ss_out_dest 2.500
}

# B2 VRAM Bridge CDC constraints (clk2x/psx2 <-> clk_sdr/sdr).
foreach {label dst_pat maxd skew} {
    vram_cmd_w_gray {u_bridge/u_cmd_fifo/w_gray_r1_reg*} 6.000 2.500
    vram_cmd_r_gray {u_bridge/u_cmd_fifo/r_gray_w1_reg*} 6.000 2.500
    vram_rsp_w_gray {u_bridge/u_rsp_fifo/w_gray_r1_reg*} 6.000 2.500
    vram_rsp_r_gray {u_bridge/u_rsp_fifo/r_gray_w1_reg*} 6.000 2.500
    vram_sdr_idle   {u_bridge/sdr_idle_s1_reg*}          6.000 0.000
} {
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {error "Missing VRAM bridge CDC destination cells for $label"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {[llength $src] != [llength $dst]} {error "Width mismatch on VRAM bridge CDC $label"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst $maxd
    if {$skew > 0.0 && [llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst $skew
    }
}

set vram_rsp_dst [get_cells -quiet -hier -filter {NAME =~ u_bridge/vram_dout_reg* && REF_NAME =~ FD*}]
set vram_rsp_pins [get_pins -quiet -of_objects $vram_rsp_dst -filter {REF_PIN_NAME == D}]
set vram_rsp_mem [filter [all_fanin -flat -startpoints_only -only_cells -to $vram_rsp_pins] {REF_NAME =~ RAM*}]
if {![llength $vram_rsp_mem] || ![llength $vram_rsp_dst]} {error "Missing u_bridge u_rsp_fifo payload crossing"}
puts $fd "vram_rsp_mem\t[llength $vram_rsp_dst]\t[llength $vram_rsp_mem]\tsdr"
set_max_delay -datapath_only -from $vram_rsp_mem -to $vram_rsp_dst 8.000

set vram_cmd_dst [get_cells -quiet -hier -filter {NAME =~ u_bridge/u_cmd_fifo/*out_data_reg* && REF_NAME =~ FD*}]
set vram_cmd_pins [get_pins -quiet -of_objects $vram_cmd_dst -filter {REF_PIN_NAME == D}]
set vram_cmd_mem [filter [all_fanin -flat -startpoints_only -only_cells -to $vram_cmd_pins] {REF_NAME =~ RAM*}]
if {![llength $vram_cmd_mem] || ![llength $vram_cmd_dst]} {error "Missing u_bridge u_cmd_fifo payload crossing"}
puts $fd "vram_cmd_mem\t[llength $vram_cmd_dst]\t[llength $vram_cmd_mem]\tpsx2"
set_max_delay -datapath_only -from $vram_cmd_mem -to $vram_cmd_dst 8.000

# C2 CPU/DMA Bridge CDC constraints (clk3x/psx3 <-> clk_sdr/sdr).
foreach {label dst_pat maxd skew} {
    cpu_cmd_w_gray {u_cpu_bridge/u_cmd_fifo/w_gray_r1_reg*} 6.000 2.500
    cpu_cmd_r_gray {u_cpu_bridge/u_cmd_fifo/r_gray_w1_reg*} 6.000 2.500
    cpu_rsp_w_gray {u_cpu_bridge/u_rsp_fifo/w_gray_r1_reg*} 6.000 2.500
    cpu_rsp_r_gray {u_cpu_bridge/u_rsp_fifo/r_gray_w1_reg*} 6.000 2.500
} {
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {error "Missing CPU bridge CDC destination cells for $label"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {[llength $src] != [llength $dst]} {error "Width mismatch on CPU bridge CDC $label"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst $maxd
    if {$skew > 0.0 && [llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst $skew
    }
}

set cpu_cmd_dst [get_cells -quiet -hier -filter {NAME =~ u_cpu_bridge/u_cmd_fifo/*out_data_reg* && REF_NAME =~ FD*}]
set cpu_cmd_pins [get_pins -quiet -of_objects $cpu_cmd_dst -filter {REF_PIN_NAME == D}]
set cpu_cmd_mem [filter [all_fanin -flat -startpoints_only -only_cells -to $cpu_cmd_pins] {REF_NAME =~ RAM*}]
if {![llength $cpu_cmd_mem] || ![llength $cpu_cmd_dst]} {error "Missing u_cpu_bridge u_cmd_fifo payload crossing"}
puts $fd "cpu_cmd_mem\t[llength $cpu_cmd_dst]\t[llength $cpu_cmd_mem]\tpsx3"
set_max_delay -datapath_only -from $cpu_cmd_mem -to $cpu_cmd_dst 8.000

set cpu_rsp_dst [get_cells -quiet -hier -filter {NAME =~ u_cpu_bridge/u_rsp_fifo/*out_data_reg* && REF_NAME =~ FD*}]
set cpu_rsp_pins [get_pins -quiet -of_objects $cpu_rsp_dst -filter {REF_PIN_NAME == D}]
set cpu_rsp_mem [filter [all_fanin -flat -startpoints_only -only_cells -to $cpu_rsp_pins] {REF_NAME =~ RAM*}]
if {![llength $cpu_rsp_mem] || ![llength $cpu_rsp_dst]} {error "Missing u_cpu_bridge u_rsp_fifo payload crossing"}
puts $fd "cpu_rsp_mem\t[llength $cpu_rsp_dst]\t[llength $cpu_rsp_mem]\tsdr"
set_max_delay -datapath_only -from $cpu_rsp_mem -to $cpu_rsp_dst 8.000

# B3 tap reset synchronizer (clk1x/psx1 -> clkvid/pixel).
set rst_vid_dst [get_cells -quiet -hier -filter {NAME =~ *rst_vid_sync_reg[0]* && REF_NAME =~ FD*}]
if {![llength $rst_vid_dst]} {error "Missing rst_vid_sync_reg[0]"}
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

# D1 Audio Path CDC constraints (clk1x/psx1 <-> clk_aud/aud_clk).
foreach {label dst_pat maxd skew} {
    aud_w_gray   {u_audio/u_aud_fifo/w_gray_r1_reg*} 6.000 2.500
    aud_r_gray   {u_audio/u_aud_fifo/r_gray_w1_reg*} 6.000 2.500
    aud_push_s1  {u_audio/push_s1_reg*}              6.000 0.000
    aud_ovr_s1   {u_audio/overrun_s1_reg*}           6.000 0.000
    aud_pause_s1 {u_audio/paused_s1_reg*}            6.000 0.000
} {
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {error "Missing D1 audio CDC destination cells for $label"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {[llength $src] != [llength $dst]} {error "Width mismatch on D1 audio CDC $label (src=[llength $src] dst=[llength $dst])"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst $maxd
    if {$skew > 0.0 && [llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst $skew
    }
}

set aud_mem_dst [get_cells -quiet -hier -filter {NAME =~ u_audio/u_aud_fifo/*out_data_reg* && REF_NAME =~ FD*}]
set aud_mem_pins [get_pins -quiet -of_objects $aud_mem_dst -filter {REF_PIN_NAME == D}]
set aud_mem_src [filter [all_fanin -flat -startpoints_only -only_cells -to $aud_mem_pins] {REF_NAME =~ RAM*}]
if {![llength $aud_mem_src] || ![llength $aud_mem_dst]} {error "Missing u_audio u_aud_fifo payload crossing"}
puts $fd "aud_fifo_mem\t[llength $aud_mem_dst]\t[llength $aud_mem_src]\tpsx1->aud_clk"
set_max_delay -datapath_only -from $aud_mem_src -to $aud_mem_dst 8.000

# D2 CD Ring CDC constraints (dma_clk <-> clk1x/psx1).
foreach {label dst_pat} {
    cd_commit_req_s1 {u_cd_ring/commit_req_s1_reg*}
    cd_toc_req_s1    {u_cd_ring/toc_req_s1_reg*}
    cd_commit_ack_s1 {u_cd_ring/commit_ack_s1_reg*}
    cd_toc_ack_s1    {u_cd_ring/toc_ack_s1_reg*}
    cd_miss_s1       {u_cd_ring/miss_s1_reg*}
    cd_consume_s1    {u_cd_ring/consume_s1_reg*}
    cd_replay_s1     {u_cd_ring/replay_s1_reg*}
} {
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {error "Missing D2 CD ring synchronizer for $label"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {[llength $src] != [llength $dst]} {error "Width mismatch on D2 CD ring CDC $label"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst 6.000
}

foreach {label src_pats dst_pats dir} {
    cd_commit_pay {u_cd_ring/commit_pay_host_reg*} {u_cd_ring/commit_pay_1x_reg*} dma_clk->psx1
    cd_toc_pay    {u_cd_ring/toc_pay_host_reg*} {u_cd_ring/trackinfo_addr_reg* u_cd_ring/trackinfo_data_reg*} dma_clk->psx1
    cd_miss_lba   {u_cd_ring/miss_lba_1x_reg*} {u_cd_ring/host_miss_lba_reg*} psx1->dma_clk
    cd_last_info  {u_cd_ring/last_lba_1x_reg* u_cd_ring/last_slot_1x_reg*} {u_cd_ring/host_last_lba_reg* u_cd_ring/host_last_slot_reg*} psx1->dma_clk
} {
    set src {}
    foreach p $src_pats {
        foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend src $c}
    }
    set dst {}
    foreach p $dst_pats {
        foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend dst $c}
    }
    if {![llength $src] || ![llength $dst]} {
        error "Missing D2 CD ring payload bank for $label (src=[llength $src] dst=[llength $dst])"
    }
    puts $fd "$label\t[llength $dst]\t[llength $src]\t$dir"
    set_max_delay -datapath_only -from $src -to $dst 8.000
    set_bus_skew -from $src -to $dst 2.500
}

close $fd
