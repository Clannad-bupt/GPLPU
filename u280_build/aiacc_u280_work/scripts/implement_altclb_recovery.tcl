# Route-failure-only recovery for the canonical impl_1 run.
#
# This script is installed beside implement_project.tcl.  The latter must have
# the library-mode guard from implement_project_library_mode.patch; otherwise
# this script refuses to source it.

set recovery_script_dir [file dirname [file normalize [info script]]]
set canonical_impl_script [file join $recovery_script_dir implement_project.tcl]

if {![file exists $canonical_impl_script] ||
    [file size $canonical_impl_script] <= 0} {
    error "Missing or empty canonical implementation script: $canonical_impl_script"
}

set canonical_handle [open $canonical_impl_script r]
set canonical_text [read $canonical_handle]
close $canonical_handle
set library_guard_marker {if {![info exists ::codex_impl_library_only]}}
if {[string first $library_guard_marker $canonical_text] < 0} {
    error "Canonical implementation script has no library-mode guard; refusing unsafe source: $canonical_impl_script"
}
unset canonical_text

set ::codex_impl_library_only 1
set source_rc [catch {source $canonical_impl_script} source_result source_options]
unset ::codex_impl_library_only
if {$source_rc} {
    error "Failed to load canonical implementation helpers: $source_result"
}

set recovery_route_directive AlternateCLBRouting
set recovery_post_route_directive Explore
if {[info exists ::env(CODEX_POST_ROUTE_DIRECTIVE)]} {
    set recovery_post_route_directive $::env(CODEX_POST_ROUTE_DIRECTIVE)
}
if {[lsearch -exact {Explore ExploreWithHoldFix} \
        $recovery_post_route_directive] < 0} {
    error "CODEX_POST_ROUTE_DIRECTIVE must be Explore or ExploreWithHoldFix, got '$recovery_post_route_directive'"
}

proc recovery_require_env {name} {
    if {![info exists ::env($name)] || $::env($name) eq ""} {
        error "Required recovery environment variable is missing: $name"
    }
    return $::env($name)
}

proc recovery_has_property {object property_name} {
    return [expr {[lsearch -exact [list_property $object] $property_name] >= 0}]
}

proc recovery_values_equal {actual expected} {
    if {[string is boolean -strict $actual] &&
        [string is boolean -strict $expected]} {
        return [expr {($actual ? 1 : 0) == ($expected ? 1 : 0)}]
    }
    return [expr {$actual eq "$expected"}]
}

proc recovery_set_required_property {object property_name value} {
    if {![recovery_has_property $object $property_name]} {
        error "Required run property is unavailable: $property_name"
    }
    set_property $property_name $value $object
    set actual [get_property $property_name $object]
    if {![recovery_values_equal $actual $value]} {
        error "Run property did not take effect: $property_name expected='$value' actual='$actual'"
    }
}

proc recovery_clear_optional_property {object property_name {clear_value {}}} {
    if {![recovery_has_property $object $property_name]} {
        return 0
    }
    set_property $property_name $clear_value $object
    set actual [string trim [get_property $property_name $object]]
    if {![recovery_values_equal $actual $clear_value]} {
        error "Optional route property could not be cleared: $property_name='$actual'"
    }
    puts "CODEX_IMPL_RECOVERY_PROPERTY_CLEARED property=$property_name value='$actual'"
    return 1
}

proc recovery_read_text {path description} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Missing or empty $description: $path"
    }
    set handle [open $path r]
    set contents [read $handle]
    close $handle
    return $contents
}

proc recovery_assert_generated_run_script {impl_run route_directive post_route_directive} {
    global report_dir

    # Generate, but do not execute, the canonical run script.  This is the
    # fail-closed check that the Explore strategy's old -tns_cleanup option did
    # not survive the property override.
    launch_runs $impl_run -to_step write_bitstream -scripts_only
    set impl_directory [get_property DIRECTORY $impl_run]
    set generated_tcl [file join $impl_directory top.tcl]
    set generated_text [recovery_read_text $generated_tcl \
        "generated impl_1 Tcl script"]
    file mkdir $report_dir
    file copy -force $generated_tcl \
        [file join $report_dir recovery_generated_top.tcl]

    set route_count [regexp -all -line \
        {^[[:space:]]*route_design([[:space:]]|$)} $generated_text]
    if {$route_count != 1} {
        error "Expected exactly one generated route_design command, got $route_count in $generated_tcl"
    }
    set route_pattern [format \
        {^[[:space:]]*route_design[[:space:]]+-directive[[:space:]]+%s([[:space:]]|$)} \
        $route_directive]
    if {![regexp -line $route_pattern $generated_text]} {
        error "Generated impl_1 Tcl does not use route directive $route_directive: $generated_tcl"
    }
    if {[regexp -- {(^|[[:space:]])-tns_cleanup([[:space:]]|$)} \
            $generated_text]} {
        error "Generated recovery route still contains forbidden -tns_cleanup: $generated_tcl"
    }

    set post_route_pattern [format \
        {^[[:space:]]*phys_opt_design[[:space:]]+-directive[[:space:]]+%s([[:space:]]|$)} \
        $post_route_directive]
    if {![regexp -line $post_route_pattern $generated_text]} {
        error "Generated impl_1 Tcl does not use post-route phys-opt directive $post_route_directive: $generated_tcl"
    }
    if {![regexp -line \
            {^[[:space:]]*write_bitstream([[:space:]]|$)} $generated_text]} {
        error "Generated impl_1 Tcl does not contain write_bitstream: $generated_tcl"
    }

    puts "CODEX_IMPL_RECOVERY_SCRIPT_OK route=$route_directive post_route=$post_route_directive tns_cleanup=absent generated=$generated_tcl"
}

proc recovery_main {} {
    global work_root project_file report_dir artifact_dir
    global expected_part expected_num_smc expected_frequency_mhz jobs
    global expected_ieee_754 expected_hbm_enabled_ports expected_fp_latency_map
    global recovery_route_directive recovery_post_route_directive

    set armed [recovery_require_env CODEX_IMPL_RECOVERY_ARMED]
    if {$armed ne "ALTCLB_FROM_CANONICAL_PHYSOPT"} {
        error "Unexpected recovery arm token: '$armed'"
    }
    set failure_archive [file normalize \
        [recovery_require_env CODEX_FAILURE_ARCHIVE]]
    set source_dcp_sha256 [string tolower \
        [recovery_require_env CODEX_SOURCE_DCP_SHA256]]
    if {![regexp {^[0-9a-f]{64}$} $source_dcp_sha256]} {
        error "Invalid CODEX_SOURCE_DCP_SHA256: '$source_dcp_sha256'"
    }
    set recovery_job_name [recovery_require_env CODEX_RECOVERY_JOB_NAME]
    if {$recovery_job_name ne "impl_8smc_altclb"} {
        error "Unexpected recovery job name: '$recovery_job_name'"
    }
    set original_route_failure_class \
        [recovery_require_env CODEX_ROUTE_FAILURE_CLASS]
    if {[lsearch -exact {
            route_design_error_marker
            route_design_tcl_success_but_illegal
            illegal_route_log_without_end_marker
        } $original_route_failure_class] < 0} {
        error "Unexpected original route-failure class: '$original_route_failure_class'"
    }

    set archive_root [file normalize \
        [file join $work_root reports impl_recovery_archive]]
    if {![string match "${archive_root}/*" $failure_archive]} {
        error "Failure archive is outside the recovery archive root: $failure_archive"
    }
    if {![file exists [file join $failure_archive SHA256SUMS]] ||
        ![file exists [file join $failure_archive RECOVERY_ARMED.env]] ||
        ![file exists [file join $failure_archive ROUTE_FAILURE_EVIDENCE.txt]]} {
        error "Failure archive is incomplete or unverified: $failure_archive"
    }

    set artifact_bit [file join $artifact_dir aiacc_u280_8smc_100mhz.bit]
    set routed_dcp [file join $report_dir top_routed.dcp]
    set summary_file [file join $report_dir implementation_summary.txt]
    set cdc_report [file join $report_dir cdc_routed.rpt]
    set bus_skew_report [file join $report_dir bus_skew_routed.rpt]
    set expected_impl_directory [file normalize \
        [file join $work_root build synth_8smc aiacc_u280.runs impl_1]]
    set source_dcp [file join $expected_impl_directory top_physopt.dcp]
    set physopt_marker [file join $expected_impl_directory \
        .phys_opt_design.end.rst]

    puts "CODEX_IMPL_RECOVERY_BEGIN mode=ALTCLB_FROM_CANONICAL_PHYSOPT original_route_failure=$original_route_failure_class route=$recovery_route_directive post_route=$recovery_post_route_directive NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz"

    if {![file exists $project_file] || [file size $project_file] <= 0} {
        error "Missing or empty synthesized project: $project_file"
    }
    if {![file exists $source_dcp] || [file size $source_dcp] <= 1048576} {
        error "Missing, empty, or implausibly small canonical phys-opt checkpoint: $source_dcp"
    }
    if {![file exists $physopt_marker]} {
        error "Canonical phys_opt_design completion marker is missing: $physopt_marker"
    }
    if {[file exists $report_dir]} {
        error "Canonical report directory must be archived before recovery: $report_dir"
    }
    if {[file exists $artifact_bit]} {
        error "Canonical artifact must be archived before recovery: $artifact_bit"
    }

    file mkdir $report_dir
    file mkdir $artifact_dir

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    set_param general.maxThreads $jobs
    open_project $project_file

    if {[get_property PART [current_project]] ne $expected_part} {
        error "Project part mismatch: expected $expected_part, got [get_property PART [current_project]]"
    }

    set sources [require_single_object [get_filesets -quiet sources_1] \
        "sources_1 fileset"]
    set generic_value [get_property GENERIC $sources]
    if {![regexp {(^|[[:space:]])NUM_SMC=8($|[[:space:]])} \
            $generic_value]} {
        error "Project is not configured for NUM_SMC=8: GENERIC='$generic_value'"
    }
    assert_project_configuration $sources

    set synth_run [require_single_object [get_runs -quiet synth_1] \
        "synth_1 run"]
    require_completed_run $synth_run synth_design
    if {[run_needs_refresh $synth_run]} {
        error "synth_1 is marked NEEDS_REFRESH; recovery cannot reuse impl_1"
    }

    open_run $synth_run
    assert_hbm_ref_clock_topology SYNTHESIZED
    close_design

    set impl_run [require_single_object [get_runs -quiet impl_1] \
        "impl_1 run"]
    set impl_directory [file normalize [get_property DIRECTORY $impl_run]]
    if {$impl_directory ne $expected_impl_directory} {
        error "Recovery would target the wrong run directory: expected=$expected_impl_directory actual=$impl_directory"
    }
    set old_impl_status [get_property STATUS $impl_run]
    if {[string match "write_bitstream Complete!*" $old_impl_status]} {
        error "impl_1 already completed write_bitstream; route-failure recovery is not applicable: '$old_impl_status'"
    }

    set source_dcp_bytes_before [file size $source_dcp]
    set source_dcp_mtime_before [file mtime $source_dcp]

    # The only reset permitted here starts at route_design.  Vivado preserves
    # top_physopt.dcp and discards route_design and downstream products.
    reset_run $impl_run -from_step route_design

    if {![file exists $source_dcp] ||
        [file size $source_dcp] != $source_dcp_bytes_before ||
        [file mtime $source_dcp] != $source_dcp_mtime_before} {
        error "reset_run changed or removed the canonical phys-opt checkpoint: $source_dcp"
    }

    recovery_set_required_property $impl_run \
        STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE $recovery_route_directive
    recovery_clear_optional_property $impl_run \
        {STEPS.ROUTE_DESIGN.ARGS.MORE OPTIONS}
    recovery_clear_optional_property $impl_run \
        STEPS.ROUTE_DESIGN.ARGS.TNS_CLEANUP false
    recovery_set_required_property $impl_run \
        STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true
    recovery_set_required_property $impl_run \
        STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE \
        $recovery_post_route_directive

    set debug_hook_property STEPS.OPT_DESIGN.TCL.PRE
    if {![recovery_has_property $impl_run $debug_hook_property]} {
        error "impl_1 lost its debug-hub hook property"
    }
    set debug_hook [get_property $debug_hook_property $impl_run]
    if {$debug_hook eq "" || ![file exists $debug_hook] ||
        [file size $debug_hook] <= 0} {
        error "impl_1 debug-hub hook is missing or empty: '$debug_hook'"
    }

    puts "CODEX_IMPL_RECOVERY_CONFIG old_status='$old_impl_status' strategy=[get_property STRATEGY $impl_run] route=[get_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE $impl_run] post_route=[get_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE $impl_run] debug_hook=$debug_hook source_dcp=$source_dcp source_bytes=$source_dcp_bytes_before"

    recovery_assert_generated_run_script $impl_run \
        $recovery_route_directive $recovery_post_route_directive

    launch_runs $impl_run -to_step write_bitstream -jobs $jobs
    wait_on_run $impl_run
    require_completed_run $impl_run write_bitstream

    open_run $impl_run
    set aiacc_clock [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0]
    if {[llength $aiacc_clock] != 1} {
        error "Expected exactly one AIACC 100 MHz clock, got [llength $aiacc_clock]"
    }
    set aiacc_period [get_property PERIOD [lindex $aiacc_clock 0]]
    if {[expr {abs(double($aiacc_period) - 10.0)}] > 0.001} {
        error "AIACC clock period mismatch: expected 10.000 ns, got $aiacc_period ns"
    }
    puts "CODEX_IMPL_CLOCK_OK name=[get_property NAME [lindex $aiacc_clock 0]] period=$aiacc_period"

    set hbm_topology [assert_hbm_ref_clock_topology ROUTED]

    report_timing_summary -delay_type min_max -max_paths 100 \
        -report_unconstrained -check_timing_verbose \
        -file [file join $report_dir timing_summary_routed.rpt]
    report_utilization -hierarchical \
        -file [file join $report_dir utilization_hierarchical_routed.rpt]
    report_drc -file [file join $report_dir drc_routed.rpt]
    report_design_analysis -congestion \
        -file [file join $report_dir congestion_routed.rpt]
    report_power -file [file join $report_dir power_routed.rpt]
    report_clock_interaction \
        -file [file join $report_dir clock_interaction_routed.rpt]
    report_clock_utilization \
        -file [file join $report_dir clock_utilization_routed.rpt]

    set cdc_report_text [report_cdc -details -return_string]
    write_text_file $cdc_report $cdc_report_text
    set cdc_counts [cdc_severity_counts $cdc_report_text]
    set cdc_critical_count [dict get $cdc_counts Critical]
    set cdc_warning_count [dict get $cdc_counts Warning]
    set cdc_info_count [dict get $cdc_counts Info]
    if {$cdc_critical_count > 0} {
        error "Routed CDC gate failed: critical_endpoints=$cdc_critical_count report=$cdc_report"
    }
    puts "CODEX_IMPL_CDC_GATE_OK critical=$cdc_critical_count warning=$cdc_warning_count info=$cdc_info_count report=$cdc_report"

    set bus_skew_report_text [report_bus_skew -delay_type min_max \
        -sort_by_slack -return_string]
    write_text_file $bus_skew_report $bus_skew_report_text
    set bus_skew [bus_skew_metrics $bus_skew_report_text]
    set bus_skew_rows [dict get $bus_skew summary_rows]
    set bus_skew_worst_slack [dict get $bus_skew worst_slack]
    set bus_skew_violations [dict get $bus_skew violations]
    set bus_skew_explicit_violations \
        [dict get $bus_skew explicit_violations]
    if {[llength $bus_skew_violations] > 0 ||
        $bus_skew_explicit_violations > 0} {
        error "Routed bus-skew gate failed: negative_rows=[llength $bus_skew_violations] explicit_violations=$bus_skew_explicit_violations examples=[join [lrange $bus_skew_violations 0 9] {; }] report=$bus_skew_report"
    }
    puts "CODEX_IMPL_BUS_SKEW_GATE_OK rows=$bus_skew_rows worst_slack=$bus_skew_worst_slack report=$bus_skew_report"

    report_methodology \
        -file [file join $report_dir methodology_routed.rpt]
    report_route_status -file [file join $report_dir route_status.rpt]
    write_checkpoint -force $routed_dcp

    set wns [timing_metric WNS $impl_run]
    set tns [timing_metric TNS $impl_run]
    set whs [timing_metric WHS $impl_run]
    set ths [timing_metric THS $impl_run]
    foreach {name value} [list WNS $wns TNS $tns WHS $whs THS $ths] {
        if {$value < 0.0} {
            error "Timing closure failed: $name=$value (all WNS/TNS/WHS/THS must be non-negative)"
        }
    }

    set fatal_drc [fatal_drc_violations]
    if {[llength $fatal_drc] > 0} {
        error "Fatal DRC violations remain: [join $fatal_drc {, }]"
    }

    set top_name [get_property TOP $sources]
    set run_bit [file join $impl_directory ${top_name}.bit]
    if {![file exists $run_bit] || [file size $run_bit] <= 0} {
        set bit_candidates [glob -nocomplain -directory $impl_directory *.bit]
        if {[llength $bit_candidates] != 1} {
            error "Expected one non-empty implementation bitstream in $impl_directory, got [llength $bit_candidates]"
        }
        set run_bit [lindex $bit_candidates 0]
    }
    if {[file size $run_bit] <= 0} {
        error "Implementation bitstream is empty: $run_bit"
    }

    file copy -force $run_bit $artifact_bit
    if {![file exists $artifact_bit] || [file size $artifact_bit] <= 0} {
        error "Artifact bitstream copy is missing or empty: $artifact_bit"
    }
    if {![file exists $routed_dcp] || [file size $routed_dcp] <= 0} {
        error "Routed checkpoint is missing or empty: $routed_dcp"
    }

    set bit_bytes [file size $artifact_bit]
    set summary [open $summary_file w]
    puts $summary "NUM_SMC=$expected_num_smc"
    puts $summary "FREQUENCY_MHZ=$expected_frequency_mhz"
    puts $summary "IEEE_754=$expected_ieee_754"
    puts $summary "IEEE_754_SOURCE=[file normalize [file join $work_root fpga top.v]]"
    puts $summary "HBM_ENABLED_PORTS=$expected_hbm_enabled_ports"
    puts $summary "HBM_PORT_BYTES=268435456"
    puts $summary "HBM_TOTAL_BYTES=2147483648"
    puts $summary "HBM_USER_DIS_REF_CLK_BUFG=true"
    puts $summary "HBM_REF_CLOCK_PIN=[dict get $hbm_topology pin]"
    puts $summary "HBM_REF_CLOCK_DRIVER=[dict get $hbm_topology driver]"
    puts $summary "HBM_REF_CLOCK_DRIVER_REF=[dict get $hbm_topology driver_ref]"
    puts $summary "HBM_REF_CLOCK_NAME=[dict get $hbm_topology clock]"
    puts $summary "HBM_REF_CLOCK_PERIOD_NS=[dict get $hbm_topology period]"
    puts $summary "HBM_INTERNAL_REF_BUFG_COUNT=0"
    puts $summary "FP_LATENCY_PROFILE=2/2/1/2/2/2"
    dict for {ip_name latency} $expected_fp_latency_map {
        puts $summary "FP_LATENCY_${ip_name}=$latency"
    }
    puts $summary "RUN_STATUS=[get_property STATUS $impl_run]"
    puts $summary "WNS=$wns"
    puts $summary "TNS=$tns"
    puts $summary "WHS=$whs"
    puts $summary "THS=$ths"
    puts $summary "FATAL_DRC_COUNT=0"
    puts $summary "CDC_CRITICAL_COUNT=$cdc_critical_count"
    puts $summary "CDC_WARNING_COUNT=$cdc_warning_count"
    puts $summary "CDC_INFO_COUNT=$cdc_info_count"
    puts $summary "BUS_SKEW_SUMMARY_ROWS=$bus_skew_rows"
    puts $summary "BUS_SKEW_WORST_SLACK=$bus_skew_worst_slack"
    puts $summary "ROUTED_CDC_REPORT=$cdc_report"
    puts $summary "ROUTED_BUS_SKEW_REPORT=$bus_skew_report"
    puts $summary "BITSTREAM=$artifact_bit"
    puts $summary "BITSTREAM_BYTES=$bit_bytes"
    puts $summary "ROUTED_DCP=$routed_dcp"
    puts $summary "RECOVERY_MODE=ALTCLB_FROM_CANONICAL_PHYSOPT"
    puts $summary "RECOVERY_JOB_NAME=$recovery_job_name"
    puts $summary "RECOVERY_ORIGINAL_ROUTE_FAILURE_CLASS=$original_route_failure_class"
    puts $summary "RECOVERY_ROUTE_DIRECTIVE=$recovery_route_directive"
    puts $summary "RECOVERY_POST_ROUTE_PHYS_OPT_DIRECTIVE=$recovery_post_route_directive"
    puts $summary "RECOVERY_SOURCE_RUN_STATUS=$old_impl_status"
    puts $summary "RECOVERY_SOURCE_DCP=$source_dcp"
    puts $summary "RECOVERY_SOURCE_DCP_BYTES=$source_dcp_bytes_before"
    puts $summary "RECOVERY_SOURCE_DCP_SHA256=$source_dcp_sha256"
    puts $summary "RECOVERY_FAILURE_ARCHIVE=$failure_archive"
    close $summary

    puts "CODEX_IMPL_OK NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz WNS=$wns TNS=$tns WHS=$whs THS=$ths DRC_FATAL=0 CDC_CRITICAL=$cdc_critical_count BUS_SKEW_WORST_SLACK=$bus_skew_worst_slack BIT_BYTES=$bit_bytes BIT=$artifact_bit RECOVERY=ALTCLB_FROM_CANONICAL_PHYSOPT"
    puts "CODEX_IMPL_RECOVERY_OK route=$recovery_route_directive post_route=$recovery_post_route_directive status='[get_property STATUS $impl_run]' source_dcp_sha256=$source_dcp_sha256 archive=$failure_archive"
    close_project
}

if {[catch {recovery_main} result options]} {
    puts stderr "CODEX_IMPL_RECOVERY_FAILED NUM_SMC=8 ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_project}
    exit 1
}

exit 0
