# Re-open routed Phase D checkpoint without adding exceptions.
# Verify zero internal reg->reg violations and summarize domain/boundary paths.
set_param general.maxThreads 1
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

    foreach c {reference psx1 psx2 psx3 pixel sdr hr_clk hdmi_clk aud_clk dma_clk} {
        set cregs [all_registers -clock [get_clocks $c]]
        if {[llength $cregs]} {
            paths reg_$c $mode 1 1 -from $cregs -to $cregs
        }
    }

    foreach {c1 c2} {
        psx1 psx2 psx2 psx1
        psx1 psx3 psx3 psx1
        psx2 psx3 psx3 psx2
        psx2 sdr sdr psx2
        psx3 sdr sdr psx3
        pixel hr_clk hr_clk pixel
        pixel hdmi_clk hdmi_clk pixel
        hr_clk hdmi_clk hdmi_clk hr_clk
        psx1 aud_clk aud_clk psx1
        psx1 dma_clk dma_clk psx1
    } {
        set r1 [all_registers -clock [get_clocks $c1]]
        set r2 [all_registers -clock [get_clocks $c2]]
        paths reg_${c1}_${c2} $mode 1 1 -from $r1 -to $r2
    }

    paths launch_psx    $mode 1 0 -from [get_ports {biosregion* is_pal has_cd lid_open cd_region_in* pad1_enable pad_menu_lock pad1_buttons*}]
    paths launch_mc1    $mode 1 0 -from [get_ports {mc1_mounted mc1_available mc1_host_* mc1_export_word_* mc1_ack mc1_write mc1_addr* mc1_data_in*}]
    paths launch_loader $mode 1 0 -from [get_ports {loader_active loader_req_valid loader_req_write loader_req_last loader_req_addr* loader_req_wdata* loader_req_be*}]
    paths launch_sdr    $mode 1 0 -from [get_ports {rst_sdr sdr_dq_in*}]
    paths launch_hr     $mode 1 0 -from [get_ports {hr_rst hr_readdata* hr_readdatavalid hr_waitrequest}]
    paths launch_hdmi   $mode 1 0 -from [get_ports {hdmi_rst scaler_mode* scaler_fmt*}]
    paths launch_aud    $mode 1 0 -from [get_ports {rst_aud}]
    paths launch_dma    $mode 1 0 -from [get_ports {dma_rst cd_dma_wr_* cd_host_commit_* cd_host_toc_*}]

    paths capture_psx   $mode 1 0 -to [get_ports {is_paused reset_from_cd cd_region_out* bridge_idle vram_drained sound_out_left* sound_out_right* reset_out}]
    paths capture_mc1   $mode 1 0 -to [get_ports {mc1_rd mc1_wr mc1_lba* mc1_data_out* mc1_dirty mc1_active_copy mc1_generation* mc1_committed_crc* mc1_export_crc* mc1_export_word_cnt* mc1_saving}]
    paths capture_load  $mode 1 0 -to [get_ports {loader_req_ready loader_rsp_valid loader_rsp_data* loader_wr_done}]
    paths capture_sdr   $mode 1 0 -to [get_ports {ctrl_initialized refresh_late max_refresh_gap* sdr_a* sdr_ba* sdr_cke sdr_cs_n sdr_command* sdr_dqm* sdr_dq_out* sdr_dq_oe*}]
    paths capture_video $mode 1 0 -to [get_ports {video_r* video_g* video_b* video_ce video_h* video_v* video_pal video_interlace tap_* i_hdmax* i_vdmax*}]
    paths capture_hr    $mode 1 0 -to [get_ports {hr_write hr_read hr_address* hr_writedata* hr_byteenable* hr_burstcount*}]
    paths capture_hdmi  $mode 1 0 -to [get_ports {hdmi_r[*] hdmi_g* hdmi_b* hdmi_hs hdmi_vs hdmi_de hdmi_vbl tmds_ch*}]
    paths capture_aud   $mode 1 0 -to [get_ports {aud_left* aud_right* aud_valid aud_underrun_cnt* aud_overrun_cnt* aud_fifo_level* aud_active}]
    paths capture_dma   $mode 1 0 -to [get_ports {cd_host_commit_busy cd_host_toc_busy cd_host_miss_valid cd_host_miss_lba* cd_host_consume_pulse cd_host_last_lba* cd_host_last_slot* cd_host_replay_busy}]
}

close $fd
puts "PASS,endpoints,$stage"
