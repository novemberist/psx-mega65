# The M2M framework has known critical CDC entries; the PSX core has none and must stay that way.
# Works on the synthesized design too, so build_r6.tcl can stop before place & route.
proc check_core_cdc {} {
    set cdc_txt [report_cdc -details -return_string]
    if {![regexp {CDC-3\s+Info} $cdc_txt]} {error "Failed to parse the CDC report"}
    set cdc_bad {}
    foreach line [split $cdc_txt "\n"] {
        if {[regexp {\sCritical\s} $line] && [string match "*CORE/*" $line]} {lappend cdc_bad $line}
    }
    if {[llength $cdc_bad]} {
        error "[llength $cdc_bad] critical CDC paths in CORE:\n[join $cdc_bad "\n"]"
    }
    puts "CORE_CDC_CLEAN"
}
