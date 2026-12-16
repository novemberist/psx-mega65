# Isolated U44 pin timing. No write_bitstream, hardware or external connections.
set_param general.maxThreads 2
set_param synth.maxThreads 1
set f [open variants.txt r]
set variants [split [string trim [read $f]] "\n"]
close $f
foreach variant $variants {
    if {![regexp {^(standard|shared)[0-9]+$} $variant]} {error "Unexpected fixture"}
    puts "TRIAL $variant start"
    set dir [file join [pwd] $variant]
    if {[file exists $dir/timing.rpt]} {error "Use a new fixture directory"}
    create_project -in_memory -part xc7a200tfbg484-2
    read_verilog -sv [list $dir/fixture.sv $dir/u44_controller.sv]
    read_xdc $dir/pads.xdc
    synth_design -top io_trial -part xc7a200tfbg484-2 -flatten_hierarchy none
    opt_design
    place_design
    route_design
    report_clocks -file $dir/clocks.rpt
    report_timing_summary -delay_type min_max -file $dir/timing.rpt
    report_drc -file $dir/drc.rpt
    report_io -file $dir/io.rpt
    set dq [get_ports {sdram_dq_io[*]}]
    set tx [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_we_n_o sdram_cas_n_o sdram_ras_n_o sdram_cke_o sdram_cs_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]
    foreach side {min max} {
        report_timing -from $dq -delay_type $side -max_paths 32 -file $dir/input-$side.rpt
        report_timing -to $tx -delay_type $side -max_paths 80 -file $dir/output-$side.rpt
    }
    close_project
    puts "TRIAL $variant ready"
}
exit
