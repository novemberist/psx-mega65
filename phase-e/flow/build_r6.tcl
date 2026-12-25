# Phase E Full-Chip Vivado 2026.2 Build for mega65_r6 (xc7a200tfbg484-2).
# Produces routed checkpoint & full post-route reports; stops cleanly before any bitstream
# or hardware programming stage.
set_param general.maxThreads 1
set_param synth.maxThreads 1

if {$argc < 3} {
    error "Usage: build_r6.tcl <stage_root> <repo_root> <reports_dir>"
}
lassign $argv stage_root repo_root reports_dir

set part xc7a200tfbg484-2
set m2m_stage [file join $stage_root m2m-stage]
set psx_ooc   [file join $stage_root ooc d_psx_core_ooc.dcp]
set out_vdo   [file join $stage_root vivado]
set synth_cwd [file join $m2m_stage CORE CORE-R6.runs synth_1]

file mkdir $out_vdo
file mkdir $reports_dir
file mkdir $synth_cwd
file delete -force [file join $reports_dir done.txt] [file join $reports_dir endpoints.tsv]

set version_file [open [file join $reports_dir version.txt] w]
puts $version_file [version]
close $version_file

source [file join $repo_root phase-b1 flow metrics.tcl]

# Stage audio filter hex alongside Vivado synth working directory
file copy -force [file join $repo_root phase-d rtl audio_coeff_112.hex] [file join $synth_cwd audio_coeff_112.hex]
cd $synth_cwd

create_project -in_memory -part $part
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY XPM_FIFO} [current_project]

# Data / ROM init files + staged M2M/CORE VHDL+Verilog+XDC sources
add_files [file join $repo_root phase-d rtl audio_coeff_112.hex]
add_files [file join $m2m_stage CORE m2m-rom m2m-rom.rom]
add_files [file join $m2m_stage M2M font Anikki-16x16-m2m.rom]

source [file join $stage_root m2m_sources.tcl]

# Pre-synthesized full PSX core OOC checkpoint + Phase A/B1/B2/B3/C/D/E RTL
read_checkpoint $psx_ooc
read_verilog -sv [file join $stage_root psx-stage inputs rtl clocks.sv]
read_verilog -sv [file join $repo_root phase-a rtl u44_controller.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_async_fifo.sv]
read_verilog -sv [file join $repo_root phase-b2 rtl b2_arbiter.sv]
read_verilog -sv [file join $repo_root phase-b3 rtl b3_video_tap.sv]
read_verilog -sv [file join $repo_root phase-c rtl c_spu_local.sv]
read_verilog -sv [file join $repo_root phase-c rtl c2_cpu_bridge.sv]
read_verilog -sv [file join $repo_root phase-d rtl d1_audio_fir.sv]
read_verilog -sv [file join $repo_root phase-d rtl d1_audio_path.sv]
read_verilog -sv [file join $repo_root phase-d rtl d2_cd_ring.sv]
read_verilog -sv [file join $repo_root phase-d rtl d3_memcard_store.sv]
read_verilog -sv [file join $repo_root phase-e rtl e1_vram_bridge.sv]
read_verilog -sv [file join $repo_root phase-e rtl e1_mouse_decoder.sv]
read_verilog -sv [file join $repo_root phase-e rtl e1_pad_mapper.sv]
read_verilog -sv [file join $repo_root phase-e rtl e1_sdram_phy.sv]
read_verilog -sv [file join $repo_root phase-e rtl e2_qnice_bridge.sv]
read_verilog -sv [file join $repo_root phase-e rtl e1_psx_m2m_core.sv]

read_xdc [file join $repo_root phase-e flow e_r6.xdc]

synth_design -top mega65_r6 -part $part
if {[llength [info commands auto_detect_xpm]]} {
    auto_detect_xpm
}

set unresolved [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $unresolved]} {
    error "Unbound instances in mega65_r6: $unresolved"
}

write_checkpoint -force [file join $out_vdo mega65_r6_post_synth.dcp]

source [file join $repo_root phase-e flow crossings.tcl]
write_checkpoint -force [file join $out_vdo mega65_r6_constrained.dcp]
source [file join $repo_root phase-e flow cdc_gate.tcl]
check_core_cdc

opt_design -directive Explore
report_clock_interaction -file [file join $reports_dir pre_place_ci.rpt]
place_design -directive ExtraPostPlacementOpt
phys_opt_design -directive AggressiveFanoutOpt
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
if {[get_property SLACK [get_timing_paths -delay_type max -nworst 1]] < 0.0} {
    phys_opt_design -directive AggressiveExplore
    route_design -tns_cleanup
}
write_checkpoint -force [file join $out_vdo mega65_r6_routed.dcp]

# Full post-route physical, timing, I/O, and CDC reports
report_metrics [file join $reports_dir route]
report_physical [file join $reports_dir route]
report_utilization -hierarchical -file [file join $reports_dir utilization_hier.rpt]
report_route_status -file [file join $reports_dir route_status.rpt]
report_exceptions -ignored -file [file join $reports_dir exceptions.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose -file [file join $reports_dir timing.rpt]
report_timing_summary -delay_type min -report_unconstrained -max_paths 20 -file [file join $reports_dir timing_min.rpt]
report_bus_skew -file [file join $reports_dir bus-skew.rpt]
report_cdc -details -file [file join $reports_dir cdc.rpt]
report_clocks -file [file join $reports_dir clocks.rpt]
report_clock_interaction -file [file join $reports_dir clock-interaction.rpt]
report_drc -file [file join $reports_dir drc.rpt]
report_io -file [file join $reports_dir io.rpt]
check_timing -verbose -file [file join $reports_dir check-timing.rpt]

# Verify U44 DQ ILOGIC / OLOGIC IOB packing & input/output timing coverage
set io_file [open [file join $reports_dir dq-registers.tsv] w]
puts $io_file "register\tcell\tsite\tbel"
set io_valid 1
foreach {kind expected} {sample ILOGIC* dq_out OLOGIC* tristate OLOGIC*} {
    set ff [get_cells -quiet -hierarchical -filter "NAME =~ CORE/u_psx_m2m/u_sdram_phy/u_controller/${kind}_reg* && IS_SEQUENTIAL"]
    if {[llength $ff] != 16} {set io_valid 0}
    foreach c $ff {
        set site [get_property LOC $c]
        puts $io_file "$kind\t$c\t$site\t[get_property BEL $c]"
        if {![string match $expected $site]} {set io_valid 0}
    }
}
close $io_file
if {!$io_valid} {
    error "U44 DQ IOB packing failed! Inspect $reports_dir/dq-registers.tsv"
}

set dq [get_ports {sdram_dq_io[*]}]
set tx [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_we_n_o sdram_cas_n_o sdram_ras_n_o sdram_cke_o sdram_cs_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]
if {[llength $dq] != 16 || [llength $tx] != 38} {
    error "Incomplete U44 pin coverage (dq=[llength $dq] tx=[llength $tx])"
}
foreach side {min max} {
    report_timing -from $dq -delay_type $side -max_paths 32 -file [file join $reports_dir u44-input-$side.rpt]
    report_timing -to $tx -delay_type $side -max_paths 80 -file [file join $reports_dir u44-output-$side.rpt]
    foreach port $dq {
        if {![llength [get_timing_paths -from $port -delay_type $side]]} {
            error "Missing U44 input $side timing: $port"
        }
    }
    foreach port $tx {
        if {![llength [get_timing_paths -to $port -delay_type $side]]} {
            error "Missing U44 output $side timing: $port"
        }
    }
}

foreach dt {max min} {
    set wpath [lindex [get_timing_paths -quiet -delay_type $dt -nworst 1 -max_paths 1] 0]
    if {$wpath eq ""} {
        error "Missing post-route $dt timing path"
    }
    set ws [get_property -quiet SLACK $wpath]
    if {$ws < 0.0} {
        error "Post-route $dt timing failed: SLACK=$ws"
    }
}

set tf_fd [open [file join $reports_dir timing.rpt] r]
set tf_txt [read $tf_fd]
close $tf_fd
if {![regexp {(?m)^\s*([-\d.]+)\s+[-\d.]+\s+(\d+)\s+\d+\s+([-\d.]+)\s+[-\d.]+\s+(\d+)\s+\d+\s+([-\d.]+)\s+[-\d.]+\s+(\d+)\s+\d+\s*$} $tf_txt -> wns_val tns_fail whs_val ths_fail wpws_val tpws_fail]} {
    error "Failed to parse Design Timing Summary in $reports_dir/timing.rpt"
}
if {$wns_val < 0.0 || $whs_val < 0.0 || $wpws_val < 0.0 || $tns_fail != 0 || $ths_fail != 0 || $tpws_fail != 0} {
    error "Post-route timing summary failed: WNS=$wns_val ($tns_fail) WHS=$whs_val ($ths_fail) WPWS=$wpws_val ($tpws_fail)"
}

# run_r6_build.sh turns this into done.txt once review.tcl has passed
set done_file [open [file join $out_vdo build_ok.txt] w]
puts $done_file "mega65_r6 mhz=110 bank_mode=3 part=$part io_valid=$io_valid"
close $done_file
puts "BUILD_R6_PHASE_E_DONE"
