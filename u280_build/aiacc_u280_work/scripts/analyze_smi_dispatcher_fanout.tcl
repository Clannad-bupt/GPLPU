set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set source_dcp [file join $work_root reports impl_recovery_archive \
    20260723T104401Z_impl_8smc_altclb_failure_for_ssi failure_evidence run top_opt.dcp]
set expected_sha 90ba47f2e4a707d5b044d51f16862eea19ac8da09207aa3d2b3f9f5b9d814c7a
set output_file [file join $work_root reports smi_dispatcher_fanout_analysis.tsv]

set sha_output [exec sha256sum -- $source_dcp]
if {![regexp {^([0-9a-f]{64})[[:space:]]} $sha_output -> actual_sha] ||
    $actual_sha ne $expected_sha} {
    error "source checkpoint SHA256 mismatch: $sha_output"
}

open_checkpoint $source_dcp
set dispatcher_nets [get_nets -hierarchical -quiet -filter \
    {NAME =~ *u_aiacc_top_f/u_smi_top/u_disp/*}]
if {[llength $dispatcher_nets] == 0} {
    error "no SMI dispatcher nets found"
}

set handle [open $output_file w]
puts $handle "NET\tTOTAL_PINS\tLOAD_PINS\tDRIVER_PINS\tFORCE_MAX_FANOUT_SUPPORTED\tCURRENT_FORCE_MAX_FANOUT"
set candidates {}
foreach net $dispatcher_nets {
    set pins [get_pins -quiet -of_objects $net]
    set load_count 0
    set driver_count 0
    foreach pin $pins {
        set direction [get_property DIRECTION $pin]
        if {$direction eq "IN"} {
            incr load_count
        } elseif {$direction eq "OUT"} {
            incr driver_count
        }
    }
    if {$load_count < 100} {
        continue
    }
    set properties [list_property $net]
    set supported [expr {[lsearch -exact $properties FORCE_MAX_FANOUT] >= 0 ? "true" : "false"}]
    set current "UNAVAILABLE"
    if {$supported eq "true"} {
        set current [get_property FORCE_MAX_FANOUT $net]
    }
    lappend candidates [list $load_count [get_property NAME $net] [llength $pins] \
        $driver_count $supported $current]
}

set sorted [lsort -integer -decreasing -index 0 $candidates]
foreach row $sorted {
    lassign $row load_count name total_pins driver_count supported current
    puts $handle "$name\t$total_pins\t$load_count\t$driver_count\t$supported\t$current"
}
close $handle

puts "CODEX_FANOUT_ANALYSIS_OK dispatcher_nets=[llength $dispatcher_nets] candidates_ge_100=[llength $sorted] output=$output_file"
if {[llength $sorted] > 0} {
    puts "CODEX_FANOUT_ANALYSIS_MAX_LOAD=[lindex [lindex $sorted 0] 0]"
}
close_design
exit 0
