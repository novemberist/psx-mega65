# Phase E Full-Chip Explicit CDC & Bus-Skew Constraints (mega65_r6).
# No global set_clock_groups -asynchronous or blanket false paths.
if {![info exists reports_dir]} {
    error "reports_dir must be set before sourcing crossings.tcl"
}
file mkdir $reports_dir
set fd [open [file join $reports_dir receivers.tsv] w]
puts $fd "group\tregisters\tsources\tclock"

# 1. Async clear/preset ONLY on b1_clocks recovery chains (ascal reset_na already in common.xdc)
set chains [get_cells -quiet -hier -filter {NAME =~ CORE/u_psx_m2m/*u_clocks/* && ASYNC_REG == TRUE}]
set aclr [get_pins -quiet -of_objects $chains -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
if {[llength $aclr] == 0} {error "Clock/reset release chains missing in CORE/u_psx_m2m/u_clocks"}
set_false_path -to $aclr
puts $fd "u_clocks_aclr\t[llength $aclr]\t[llength $chains]\tasync_clr"

# 2. PSX Core internal video/savestate CDCs (inside CORE/u_psx_m2m/u_psx/.../igpu_videoout_async)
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
    set dest [get_cells -quiet -hier -filter "NAME =~ CORE/u_psx_m2m/u_psx/*/igpu_videoout_async/${name}_reg* && ASYNC_REG == TRUE"]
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
        set dest [get_cells -quiet -hier -filter "NAME =~ CORE/u_psx_m2m/u_psx/*/igpu_videoout_async/${name}_reg*"]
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

set bundle [get_cells -quiet -hier -filter {NAME =~ CORE/u_psx_m2m/u_psx/*/igpu_videoout_async/b1_line_capture_reg*}]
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

set ss_in_cap [get_cells -quiet -hier -filter {NAME =~ CORE/u_psx_m2m/u_psx/*/igpu_videoout_async/c_ss_in_cap_reg*}]
if {![llength $ss_in_cap]} {error "Missing savestate input capture bank c_ss_in_cap"}
set ss_in_pins [get_pins -of_objects $ss_in_cap -filter {REF_PIN_NAME == D}]
set ss_in_senders [filter [all_fanin -flat -startpoints_only -only_cells -to $ss_in_pins] {REF_NAME =~ FD*}]
if {![llength $ss_in_senders]} {error "Missing savestate input senders"}
puts $fd "c_ss_in_cap\t[llength $ss_in_cap]\t[llength $ss_in_senders]\tpsx1"
set_max_delay -datapath_only -from [get_clocks psx1] -to $ss_in_cap 8.000
set_bus_skew -from $ss_in_senders -to $ss_in_cap 2.500

set ss_out_all [get_cells -quiet -hier -filter {NAME =~ CORE/u_psx_m2m/u_psx/*/igpu/SS_DataRead_Timing_reg*}]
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

# 3. Helper to constrain explicit CDC synchronizer cells & payload banks
proc constrain_sync_group {label dst_pat maxd skew} {
    global fd
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD* && ASYNC_REG == TRUE"]
    if {![llength $dst]} {error "Missing CDC destination cells for $label ($dst_pat)"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {![llength $src]} {error "Missing CDC senders for $label ($dst_pat)"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    set_max_delay -datapath_only -from $src -to $dst $maxd
    if {$skew > 0.0 && [llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst $skew
    }
}

proc constrain_ram_crossing {label dst_pat src_clk_name maxd} {
    global fd
    set dst [get_cells -quiet -hier -filter "NAME =~ $dst_pat && REF_NAME =~ FD*"]
    set pins [get_pins -quiet -of_objects $dst -filter {REF_PIN_NAME == D}]
    set mem [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ RAM*}]
    if {![llength $mem] || ![llength $dst]} {error "Missing LUTRAM/BRAM payload crossing for $label"}
    puts $fd "$label\t[llength $dst]\t[llength $mem]\t$src_clk_name"
    set_max_delay -datapath_only -from $mem -to $dst $maxd
}

# Explicit async reset CLR exclusion for i_ascal (replacing M2M/common.xdc -through reset_na which dissolves post-synth)
set ascal_clr [get_pins -quiet {i_framework/i_av_pipeline/i_digital_pipeline/i_ascal/*_reset_na*_reg/CLR}]
if {[llength $ascal_clr]} {
    set_false_path -to $ascal_clr
}

# 4. Reset synchronizers inside e1_psx_m2m_core & digital_pipeline (psx1 <-> u44/psx2/psx3/pixel/audio, video_rst -> hr_clk, domain rst -> qnice)
foreach {label cell_name excl_pat} {
    rst_2x_sync  {CORE/u_psx_m2m/rst2x_sync_reg_reg[0]}                    {}
    rst_3x_sync  {CORE/u_psx_m2m/rst3x_sync_reg_reg[0]}                    {}
    rst_vid_sync {CORE/u_psx_m2m/rst_vid_sync_reg_reg[0]}                  {}
    sdr_rst_1x   {CORE/u_psx_m2m/sdr_rst_1x_s1_reg*}                       {}
    sdr_rst_2x   {CORE/u_psx_m2m/sdr_rst_2x_s1_reg*}                       {}
    sdr_rst_3x   {CORE/u_psx_m2m/sdr_rst_3x_s1_reg*}                       {}
    aud_rst_1x   {CORE/u_psx_m2m/u_audio/aud_rst_1x_s1_reg*}               {}
    core_rst_vid {CORE/u_psx_m2m/core_rst_vid_s1_reg*}                     {}
    q2_sdr_rst   {CORE/u_psx_m2m/u_qnice_bridge/sdr_rst_q_s1_reg*}         {}
    q2_c2x_rst   {CORE/u_psx_m2m/u_qnice_bridge/c2x_rst_q_s1_reg*}         {}
    vid_rst_hr   {i_framework/i_av_pipeline/i_digital_pipeline/vid_rst_hr_s1_reg*} {}
    phy_rst_pipe {CORE/u_psx_m2m/u_sdram_phy/gen_r6_phy.rst_pipe_reg[0]}   {*reset_m2m_n_o_reg*}
} {
    set dst [get_cells -quiet $cell_name]
    if {![llength $dst]} {error "Missing CDC destination cells for $label ($cell_name)"}
    set pins [get_pins -of_objects $dst -filter {REF_PIN_NAME == D}]
    set src [filter [all_fanin -flat -startpoints_only -only_cells -to $pins] {REF_NAME =~ FD*}]
    if {$excl_pat ne ""} {
        set src [filter $src "NAME !~ $excl_pat"]
    }
    puts $fd "$label\t[llength $dst]\t[llength $src]\tcdc"
    if {[llength $src]} {
        set_max_delay -datapath_only -from $src -to $dst 6.000
    }
}

# 5. E1 VRAM Bridge CDCs (psx2 <-> u44_logic)
constrain_sync_group vram_cmd_w_gray {CORE/u_psx_m2m/u_vram_bridge/u_cmd_fifo/w_gray_r1_reg*} 6.000 2.500
constrain_sync_group vram_cmd_r_gray {CORE/u_psx_m2m/u_vram_bridge/u_cmd_fifo/r_gray_w1_reg*} 6.000 2.500
constrain_sync_group vram_rsp_w_gray {CORE/u_psx_m2m/u_vram_bridge/u_rsp_fifo/w_gray_r1_reg*} 6.000 2.500
constrain_sync_group vram_rsp_r_gray {CORE/u_psx_m2m/u_vram_bridge/u_rsp_fifo/r_gray_w1_reg*} 6.000 2.500
constrain_sync_group vram_sdr_idle   {CORE/u_psx_m2m/u_vram_bridge/sdr_idle_s1_reg*}          6.000 0.000
constrain_ram_crossing vram_rsp_mem  {CORE/u_psx_m2m/u_vram_bridge/vram_dout_reg*}             u44_logic 8.000
constrain_ram_crossing vram_cmd_mem  {CORE/u_psx_m2m/u_vram_bridge/u_cmd_fifo/*out_data_reg*} psx2      8.000

# 6. C2 CPU/DMA Bridge CDCs (psx3 <-> u44_logic)
constrain_sync_group cpu_cmd_w_gray  {CORE/u_psx_m2m/u_cpu_bridge/u_cmd_fifo/w_gray_r1_reg*} 6.000 2.500
constrain_sync_group cpu_cmd_r_gray  {CORE/u_psx_m2m/u_cpu_bridge/u_cmd_fifo/r_gray_w1_reg*} 6.000 2.500
constrain_sync_group cpu_rsp_w_gray  {CORE/u_psx_m2m/u_cpu_bridge/u_rsp_fifo/w_gray_r1_reg*} 6.000 2.500
constrain_sync_group cpu_rsp_r_gray  {CORE/u_psx_m2m/u_cpu_bridge/u_rsp_fifo/r_gray_w1_reg*} 6.000 2.500
constrain_sync_group cpu_sdr_idle    {CORE/u_psx_m2m/u_cpu_bridge/sdr_idle_s1_reg*}          6.000 0.000
constrain_ram_crossing cpu_cmd_mem   {CORE/u_psx_m2m/u_cpu_bridge/u_cmd_fifo/*out_data_reg*} psx3      8.000
constrain_ram_crossing cpu_rsp_mem   {CORE/u_psx_m2m/u_cpu_bridge/u_rsp_fifo/*out_data_reg*} u44_logic 8.000

# 7. D1 Audio Path CDCs (psx1 <-> audio_clk)
constrain_sync_group aud_w_gray      {CORE/u_psx_m2m/u_audio/u_aud_fifo/w_gray_r1_reg*} 6.000 2.500
constrain_sync_group aud_r_gray      {CORE/u_psx_m2m/u_audio/u_aud_fifo/r_gray_w1_reg*} 6.000 2.500
constrain_sync_group aud_push_s1     {CORE/u_psx_m2m/u_audio/push_s1_reg*}              6.000 0.000
constrain_sync_group aud_ovr_s1      {CORE/u_psx_m2m/u_audio/overrun_s1_reg*}           6.000 0.000
constrain_sync_group aud_pause_s1    {CORE/u_psx_m2m/u_audio/paused_s1_reg*}            6.000 0.000
constrain_sync_group aud_rst1x_s1    {CORE/u_psx_m2m/u_audio/rst1x_aud_s1_reg*}         6.000 0.000
constrain_ram_crossing aud_fifo_mem  {CORE/u_psx_m2m/u_audio/u_aud_fifo/*out_data_reg*} psx1->audio_clk 8.000

# 8. D2 CD Ring CDCs (qnice_clk <-> psx1)
foreach {label dst_pat} {
    cd_commit_req_s1 {CORE/u_psx_m2m/u_cd_ring/commit_req_s1_reg*}
    cd_toc_req_s1    {CORE/u_psx_m2m/u_cd_ring/toc_req_s1_reg*}
    cd_commit_ack_s1 {CORE/u_psx_m2m/u_cd_ring/commit_ack_s1_reg*}
    cd_toc_ack_s1    {CORE/u_psx_m2m/u_cd_ring/toc_ack_s1_reg*}
    cd_miss_s1       {CORE/u_psx_m2m/u_cd_ring/miss_s1_reg*}
    cd_consume_s1    {CORE/u_psx_m2m/u_cd_ring/consume_s1_reg*}
    cd_replay_s1     {CORE/u_psx_m2m/u_cd_ring/replay_s1_reg*}
    cd_fill_tog_s1   {CORE/u_psx_m2m/u_cd_ring/fill_tog_s1_reg*}
} {
    constrain_sync_group $label $dst_pat 6.000 0.000
}

foreach {label src_pats dst_pats dir} {
    cd_commit_pay {CORE/u_psx_m2m/u_cd_ring/commit_pay_host_reg*} {CORE/u_psx_m2m/u_cd_ring/commit_pay_1x_reg*} qnice->psx1
    cd_fill_slot  {CORE/u_psx_m2m/u_cd_ring/fill_slot_host_reg*}  {CORE/u_psx_m2m/u_cd_ring/fill_slot_1x_reg*}  qnice->psx1
    cd_toc_pay    {CORE/u_psx_m2m/u_cd_ring/toc_pay_host_reg*}    {CORE/u_psx_m2m/u_cd_ring/trackinfo_addr_reg* CORE/u_psx_m2m/u_cd_ring/trackinfo_data_reg*} qnice->psx1
    cd_miss_lba   {CORE/u_psx_m2m/u_cd_ring/miss_lba_1x_reg*}     {CORE/u_psx_m2m/u_cd_ring/host_miss_lba_reg*} psx1->qnice
    cd_last_info  {CORE/u_psx_m2m/u_cd_ring/last_lba_1x_reg* CORE/u_psx_m2m/u_cd_ring/last_slot_1x_reg*} {CORE/u_psx_m2m/u_cd_ring/host_last_lba_reg* CORE/u_psx_m2m/u_cd_ring/host_last_slot_reg*} psx1->qnice
} {
    set src {}
    foreach p $src_pats {foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend src $c}}
    set dst {}
    foreach p $dst_pats {foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend dst $c}}
    if {![llength $src] || ![llength $dst]} {error "Missing D2 CD ring payload for $label"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\t$dir"
    set_max_delay -datapath_only -from $src -to $dst 8.000
    set_bus_skew -from $src -to $dst 2.500
}

# 9. E2 QNICE Bridge CDCs (qnice_clk <-> psx1, psx2, psx3, u44_logic, clk_aud, pixel)
foreach {label dst_pat} {
    q_1x_ctrl    {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_ctrl_s1_reg*}
    q_1x_rstp    {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_rstp_s1_reg*}
    q_1x_mcfg    {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_mcfg_s1_reg*}
    q_1x_km      {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_km_s1_reg*}
    q_1x_sack    {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_stat_ack_s1_reg*}
    q_1x_mcdirty {CORE/u_psx_m2m/u_qnice_bridge/q2_1x_mc_dirty_s1_reg*}
    q_1x_stat    {CORE/u_psx_m2m/u_qnice_bridge/c1x2q_stat_s1_reg*}
    q_3x_idle    {CORE/u_psx_m2m/u_qnice_bridge/c3x2q_idle_s1_reg*}
    q_sdr_act    {CORE/u_psx_m2m/u_qnice_bridge/q2_sdr_act_s1_reg*}
    q_sdr_req    {CORE/u_psx_m2m/u_qnice_bridge/q2_sdr_req_s1_reg*}
    q_sdr_ack    {CORE/u_psx_m2m/u_qnice_bridge/sdr2q_ack_s1_reg*}
    q_sdr_perr   {CORE/u_psx_m2m/u_qnice_bridge/sdr2q_perr_s1_reg*}
    q_sdr_sack   {CORE/u_psx_m2m/u_qnice_bridge/q2_sdr_stat_ack_s1_reg*}
    q_sdr_stat   {CORE/u_psx_m2m/u_qnice_bridge/sdr2q_stat_s1_reg*}
    q_2x_ctrl    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_ctrl_s1_reg*}
    q_2x_load    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_load_s1_reg*}
    q_2x_save    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_save_s1_reg*}
    q_2x_comm    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_comm_s1_reg*}
    q_2x_abrt    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_abrt_s1_reg*}
    q_2x_xfer    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_xfer_s1_reg*}
    q_2x_dir     {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_dir_s1_reg*}
    q_2x_ddone   {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_ddone_s1_reg*}
    q_2x_xack    {CORE/u_psx_m2m/u_qnice_bridge/c2x2q_xfer_s1_reg*}
    q_2x_xerr    {CORE/u_psx_m2m/u_qnice_bridge/c2x2q_xerr_s1_reg*}
    q_2x_sack    {CORE/u_psx_m2m/u_qnice_bridge/q2_2x_stat_ack_s1_reg*}
    q_2x_stat    {CORE/u_psx_m2m/u_qnice_bridge/c2x2q_stat_s1_reg*}
    q_aud_sack   {CORE/u_psx_m2m/u_qnice_bridge/q2_aud_stat_ack_s1_reg*}
    q_aud_stat   {CORE/u_psx_m2m/u_qnice_bridge/aud2q_stat_s1_reg*}
    q_vid_sack   {CORE/u_psx_m2m/u_qnice_bridge/q2_vid_stat_ack_s1_reg*}
    q_vid_stat   {CORE/u_psx_m2m/u_qnice_bridge/vid2q_stat_s1_reg*}
} {
    constrain_sync_group $label $dst_pat 6.000 0.000
}

foreach {label src_pats dst_pats dir} {
    q_pay_ctrl1x  {CORE/u_psx_m2m/u_qnice_bridge/reg_ctrl_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/ctrl_pay_1x_reg*} qnice->psx1
    q_pay_mcfg1x  {CORE/u_psx_m2m/u_qnice_bridge/reg_mouse_cfg_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/mcfg_pay_1x_reg*} qnice->psx1
    q_pay_km1x    {CORE/u_psx_m2m/u_qnice_bridge/km_pay_q_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/km_pay_1x_reg*}   qnice->psx1
    q_pay_ctrl2x  {CORE/u_psx_m2m/u_qnice_bridge/reg_ctrl_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/ctrl_pay_2x_reg*} qnice->psx2
    q_pay_mc_dlba {CORE/u_psx_m2m/u_qnice_bridge/mc_direct_lba_q_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/mc_direct_lba_2x_reg*} qnice->psx2
    q_pay_mc_dcpy {CORE/u_psx_m2m/u_qnice_bridge/mc_direct_copy_q_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/mc1_direct_copy_o_reg*} qnice->psx2
    q_pay_ldr_req {CORE/u_psx_m2m/u_qnice_bridge/ldr_pending_write_q_reg* CORE/u_psx_m2m/u_qnice_bridge/ldr_pay_*_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/loader_req_write_o_reg* CORE/u_psx_m2m/u_qnice_bridge/loader_req_addr_o_reg* CORE/u_psx_m2m/u_qnice_bridge/loader_req_wdata_o_reg*} qnice->u44
    q_pay_ldr_rsp {CORE/u_psx_m2m/u_qnice_bridge/sdr_pay_rdata_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/ldr_rdata_q_reg*} u44->qnice
    q_pay_sdr_st  {CORE/u_psx_m2m/u_qnice_bridge/sdr_stat_pay_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/ctrl_initialized_q_reg* CORE/u_psx_m2m/u_qnice_bridge/refresh_late_q_reg* CORE/u_psx_m2m/u_qnice_bridge/max_refresh_gap_q_reg*} u44->qnice
    q_pay_1x_st   {CORE/u_psx_m2m/u_qnice_bridge/stat1x_pay_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/b1_locked_q_reg* CORE/u_psx_m2m/u_qnice_bridge/is_paused_q_reg* CORE/u_psx_m2m/u_qnice_bridge/reset_from_cd_q_reg* CORE/u_psx_m2m/u_qnice_bridge/cd_region_out_q_reg* CORE/u_psx_m2m/u_qnice_bridge/scan_any_q_reg* CORE/u_psx_m2m/u_qnice_bridge/scan_code_q_reg* CORE/u_psx_m2m/u_qnice_bridge/dbg_pot_xy_q_reg* CORE/u_psx_m2m/u_qnice_bridge/dbg_mouse_stat_q_reg*} psx1->qnice
    q_pay_2x_st   {CORE/u_psx_m2m/u_qnice_bridge/stat2x_pay_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/vram_drained_q_reg* CORE/u_psx_m2m/u_qnice_bridge/mc1_*_q_reg*} psx2->qnice
    q_pay_aud_st  {CORE/u_psx_m2m/u_qnice_bridge/aud_stat_pay_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/aud_*_q_reg*} aud->qnice
    q_pay_vid_st  {CORE/u_psx_m2m/u_qnice_bridge/vid_stat_pay_reg*}
                  {CORE/u_psx_m2m/u_qnice_bridge/tap_*_q_reg*} pixel->qnice
} {
    set src {}
    foreach p $src_pats {foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend src $c}}
    set dst {}
    foreach p $dst_pats {foreach c [get_cells -quiet -hier -filter "NAME =~ $p && REF_NAME =~ FD*"] {lappend dst $c}}
    if {![llength $src] || ![llength $dst]} {error "Missing E2 QNICE payload for $label (src=[llength $src] dst=[llength $dst])"}
    puts $fd "$label\t[llength $dst]\t[llength $src]\t$dir"
    set_max_delay -datapath_only -from $src -to $dst 8.000
    if {[llength $src] > 1 && [llength $dst] > 1} {
        set_bus_skew -from $src -to $dst 2.500
    }
}

constrain_ram_crossing q_mc_to_core {CORE/u_psx_m2m/u_qnice_bridge/mc_rd_word_2x_reg*} qnice->psx2 8.000
constrain_ram_crossing q_mc_to_host {CORE/u_psx_m2m/u_qnice_bridge/mc_host_rd_q_reg*}  psx2->qnice 8.000

# 10. Keep M2M HyperRAM RX FIFO near ILOGIC_X0Y206..Y218 so hr_rwds 2.000 ns path closes deterministically
set hr_fifo [get_cells -quiet i_framework/i_hyperram/hyperram_rx_inst/hyperram_fifo_inst]
if {[llength $hr_fifo]} {
    create_pblock pblock_hyperram_rx_fifo
    resize_pblock pblock_hyperram_rx_fifo -add {SLICE_X0Y200:SLICE_X15Y225}
    add_cells_to_pblock pblock_hyperram_rx_fifo $hr_fifo
}

close $fd
puts "CROSSINGS_PHASE_E_APPLIED"
