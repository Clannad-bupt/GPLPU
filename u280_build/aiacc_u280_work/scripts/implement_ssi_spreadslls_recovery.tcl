# SSI placement recovery for the canonical impl_1 run.
#
# This recovery is intentionally limited to the reviewed sequence:
#   top_opt.dcp
#   -> place_design -directive SSI_SpreadSLLs
#   -> phys_opt_design -directive Explore
#   -> route_design -directive AlternateCLBRouting
#   -> post-route phys_opt_design -directive Explore
#   -> write_bitstream and the canonical implementation gates.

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

set recovery_place_directive SSI_SpreadSLLs
set recovery_pre_route_phys_opt_directive Explore
set recovery_route_directive AlternateCLBRouting
set recovery_post_route_phys_opt_directive Explore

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
    puts "CODEX_SSI_RECOVERY_PROPERTY_CLEARED property=$property_name value='$actual'"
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

proc recovery_sha256 {path} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Cannot hash missing or empty file: $path"
    }
    set rc [catch {exec sha256sum -- $path} output]
    if {$rc || ![regexp {^([0-9a-fA-F]{64})[[:space:]]} $output -> digest]} {
        error "sha256sum failed or returned an invalid digest for $path: $output"
    }
    return [string tolower $digest]
}

proc recovery_assert_generated_run_script {
        impl_run place_directive pre_route_phys_opt_directive
        route_directive post_route_phys_opt_directive} {
    global report_dir

    # Generate but do not execute the canonical run script.  This proves that
    # every property override reached the real impl_1 launch and that the old
    # Explore strategy's -tns_cleanup option did not survive.
    launch_runs $impl_run -to_step write_bitstream -scripts_only
    set impl_directory [get_property DIRECTORY $impl_run]
    set generated_tcl [file join $impl_directory top.tcl]
    set generated_text [recovery_read_text $generated_tcl \
        "generated impl_1 Tcl script"]
    file mkdir $report_dir
    file copy -force $generated_tcl \
        [file join $report_dir recovery_generated_top.tcl]

    set commands {}
    set command_lines {}
    foreach line [split $generated_text "\n"] {
        set trimmed [string trim $line]
        if {[regexp {^(opt_design|power_opt_design|place_design|phys_opt_design|route_design|write_bitstream)([[:space:]]|$)} \
                $trimmed -> command_name]} {
            lappend commands $command_name
            lappend command_lines $trimmed
        }
    }
    set expected_commands [list \
        place_design \
        phys_opt_design \
        route_design \
        phys_opt_design \
        write_bitstream]
    if {$commands ne $expected_commands} {
        error "Generated implementation command sequence mismatch: expected='$expected_commands' actual='$commands' lines='[join $command_lines {; }]'"
    }

    set place_pattern [format \
        {^[[:space:]]*place_design[[:space:]]+-directive[[:space:]]+%s[[:space:]]*$} \
        $place_directive]
    if {![regexp -line $place_pattern $generated_text]} {
        error "Generated impl_1 Tcl does not use place directive $place_directive: $generated_tcl"
    }

    set phys_pattern [format \
        {^[[:space:]]*phys_opt_design[[:space:]]+-directive[[:space:]]+%s[[:space:]]*$} \
        $pre_route_phys_opt_directive]
    set phys_count [regexp -all -line $phys_pattern $generated_text]
    if {$phys_count != 2 ||
        $pre_route_phys_opt_directive ne $post_route_phys_opt_directive} {
        error "Expected two Explore phys_opt_design commands, got $phys_count in $generated_tcl"
    }

    set route_pattern [format \
        {^[[:space:]]*route_design[[:space:]]+-directive[[:space:]]+%s[[:space:]]*$} \
        $route_directive]
    if {![regexp -line $route_pattern $generated_text]} {
        error "Generated impl_1 Tcl does not use route directive $route_directive: $generated_tcl"
    }
    if {[regexp -- {(^|[[:space:]])-tns_cleanup([[:space:]]|$)} \
            $generated_text]} {
        error "Generated SSI recovery route contains forbidden -tns_cleanup: $generated_tcl"
    }

    puts "CODEX_SSI_RECOVERY_SCRIPT_OK place=$place_directive pre_route_phys_opt=$pre_route_phys_opt_directive route=$route_directive post_route_phys_opt=$post_route_phys_opt_directive tns_cleanup=absent generated=$generated_tcl"
}

proc recovery_main {} {
    global work_root project_file report_dir artifact_dir
    global expected_part expected_num_smc expected_frequency_mhz jobs
    global expected_ieee_754 expected_hbm_enabled_ports expected_fp_latency_map
    global recovery_place_directive recovery_pre_route_phys_opt_directive
    global recovery_route_directive recovery_post_route_phys_opt_directive

    set armed [recovery_require_env CODEX_IMPL_RECOVERY_ARMED]
    if {$armed ne "SSI_SPREADSLLS_FROM_CANONICAL_OPT"} {
        error "Unexpected recovery arm token: '$armed'"
    }
    set failure_archive [file normalize \
        [recovery_require_env CODEX_FAILURE_ARCHIVE]]
    set previous_recovery_archive [file normalize \
        [recovery_require_env CODEX_PREVIOUS_RECOVERY_ARCHIVE]]
    set source_dcp_sha256 [string tolower \
        [recovery_require_env CODEX_SOURCE_DCP_SHA256]]
    if {![regexp {^[0-9a-f]{64}$} $source_dcp_sha256]} {
        error "Invalid CODEX_SOURCE_DCP_SHA256: '$source_dcp_sha256'"
    }
    set recovery_job_name [recovery_require_env CODEX_RECOVERY_JOB_NAME]
    if {$recovery_job_name ne "impl_8smc_ssi_spreadslls"} {
        error "Unexpected recovery job name: '$recovery_job_name'"
    }
    set previous_route_failure_class \
        [recovery_require_env CODEX_ROUTE_FAILURE_CLASS]
    if {[lsearch -exact {
            route_design_error_marker
            route_design_tcl_success_but_illegal
            illegal_route_log_without_end_marker
        } $previous_route_failure_class] < 0} {
        error "Unexpected previous route-failure class: '$previous_route_failure_class'"
    }

    set archive_root [file normalize \
        [file join $work_root reports impl_recovery_archive]]
    foreach archive [list $failure_archive $previous_recovery_archive] {
        if {![string match "${archive_root}/*" $archive]} {
            error "Recovery archive is outside the allowed archive root: $archive"
        }
    }
    foreach required {
        SHA256SUMS
        RECOVERY_ARMED.env
        ROUTE_FAILURE_EVIDENCE.txt
        PREVIOUS_RECOVERY_REFERENCE.txt
    } {
        if {![file exists [file join $failure_archive $required]]} {
            error "SSI failure archive is incomplete: missing $required in $failure_archive"
        }
    }
    foreach required [list \
            [file join $previous_recovery_archive SHA256SUMS] \
            [file join $previous_recovery_archive recovery_attempt_failed \
                RECOVERY_ATTEMPT_SHA256SUMS]] {
        if {![file exists $required] || [file size $required] <= 0} {
            error "Predecessor AlternateCLBRouting archive is incomplete: $required"
        }
    }

    set artifact_bit [file join $artifact_dir aiacc_u280_8smc_100mhz.bit]
    set routed_dcp [file join $report_dir top_routed.dcp]
    set summary_file [file join $report_dir implementation_summary.txt]
    set cdc_report [file join $report_dir cdc_routed.rpt]
    set bus_skew_report [file join $report_dir bus_skew_routed.rpt]
    set expected_impl_directory [file normalize \
        [file join $work_root build synth_8smc aiacc_u280.runs impl_1]]
    set source_dcp [file join $expected_impl_directory top_opt.dcp]
    set opt_marker [file join $expected_impl_directory .opt_design.end.rst]

    puts "CODEX_SSI_RECOVERY_BEGIN mode=SSI_SPREADSLLS_FROM_CANONICAL_OPT previous_route_failure=$previous_route_failure_class place=$recovery_place_directive pre_route_phys_opt=$recovery_pre_route_phys_opt_directive route=$recovery_route_directive post_route_phys_opt=$recovery_post_route_phys_opt_directive NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz"

    if {![file exists $project_file] || [file size $project_file] <= 0} {
        error "Missing or empty synthesized project: $project_file"
    }
    if {![file exists $source_dcp] || [file size $source_dcp] <= 1048576} {
        error "Missing, empty, or implausibly small canonical optimized checkpoint: $source_dcp"
    }
    if {![file exists $opt_marker]} {
        error "Canonical opt_design completion marker is missing: $opt_marker"
    }
    if {[file exists $report_dir]} {
        error "Canonical report directory must be archived before SSI recovery: $report_dir"
    }
    if {[file exists $artifact_bit]} {
        error "Canonical artifact must be archived before SSI recovery: $artifact_bit"
    }

    set source_dcp_bytes_before [file size $source_dcp]
    set source_dcp_mtime_before [file mtime $source_dcp]
    set source_dcp_actual_sha [recovery_sha256 $source_dcp]
    if {$source_dcp_actual_sha ne $source_dcp_sha256} {
        error "Canonical top_opt.dcp hash mismatch before project open: expected=$source_dcp_sha256 actual=$source_dcp_actual_sha"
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
        error "synth_1 is marked NEEDS_REFRESH; SSI recovery cannot reuse impl_1"
    }

    open_run $synth_run
    assert_hbm_ref_clock_topology SYNTHESIZED
    close_design

    set impl_run [require_single_object [get_runs -quiet impl_1] \
        "impl_1 run"]
    set impl_directory [file normalize [get_property DIRECTORY $impl_run]]
    if {$impl_directory ne $expected_impl_directory} {
        error "SSI recovery would target the wrong run directory: expected=$expected_impl_directory actual=$impl_directory"
    }
    set old_impl_status [get_property STATUS $impl_run]
    if {[string match "write_bitstream Complete!*" $old_impl_status]} {
        error "impl_1 already completed write_bitstream; SSI recovery is not applicable: '$old_impl_status'"
    }

    # Open the exact hashed top_opt.dcp only for state validation.  The actual
    # recovery still launches the canonical project run after reset_run.
    open_checkpoint $source_dcp
    if {[get_property PART [current_design]] ne $expected_part} {
        error "top_opt.dcp part mismatch: expected=$expected_part actual=[get_property PART [current_design]]"
    }
    set source_design_name [get_property NAME [current_design]]
    set source_cell_count [llength [get_cells -quiet -hierarchical]]
    set source_net_count [llength [get_nets -quiet -hierarchical]]
    if {$source_cell_count <= 0 || $source_net_count <= 0} {
        error "top_opt.dcp has an empty design: cells=$source_cell_count nets=$source_net_count"
    }
    set source_aiacc_clock [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0]
    if {[llength $source_aiacc_clock] != 1} {
        error "top_opt.dcp does not contain exactly one AIACC clock: count=[llength $source_aiacc_clock]"
    }
    set source_aiacc_period [get_property PERIOD [lindex $source_aiacc_clock 0]]
    if {![string is double -strict $source_aiacc_period] ||
        [expr {abs(double($source_aiacc_period) - 10.0)}] > 0.001} {
        error "top_opt.dcp AIACC period mismatch: expected 10.000 ns, got '$source_aiacc_period'"
    }
    assert_hbm_ref_clock_topology OPTIMIZED_CHECKPOINT
    puts "CODEX_SSI_SOURCE_DCP_OK path=$source_dcp sha256=$source_dcp_actual_sha bytes=$source_dcp_bytes_before design=$source_design_name cells=$source_cell_count nets=$source_net_count period=$source_aiacc_period"
    close_design

    # This is the only permitted reset.  It preserves top_opt.dcp and discards
    # placement, pre-route phys-opt, routing, and all downstream products.
    reset_run $impl_run -from_step place_design

    if {![file exists $source_dcp] ||
        [file size $source_dcp] != $source_dcp_bytes_before ||
        [file mtime $source_dcp] != $source_dcp_mtime_before ||
        [recovery_sha256 $source_dcp] ne $source_dcp_sha256} {
        error "reset_run changed or removed the canonical optimized checkpoint: $source_dcp"
    }
    if {![file exists $opt_marker]} {
        error "reset_run removed the canonical opt_design completion marker: $opt_marker"
    }

    recovery_set_required_property $impl_run \
        STEPS.PLACE_DESIGN.ARGS.DIRECTIVE $recovery_place_directive
    recovery_clear_optional_property $impl_run \
        {STEPS.PLACE_DESIGN.ARGS.MORE OPTIONS}
    recovery_set_required_property $impl_run \
        STEPS.PHYS_OPT_DESIGN.IS_ENABLED true
    recovery_set_required_property $impl_run \
        STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE \
        $recovery_pre_route_phys_opt_directive
    recovery_clear_optional_property $impl_run \
        {STEPS.PHYS_OPT_DESIGN.ARGS.MORE OPTIONS}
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
        $recovery_post_route_phys_opt_directive
    recovery_clear_optional_property $impl_run \
        {STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.MORE OPTIONS}

    set debug_hook_property STEPS.OPT_DESIGN.TCL.PRE
    if {![recovery_has_property $impl_run $debug_hook_property]} {
        error "impl_1 lost its debug-hub hook property"
    }
    set debug_hook [get_property $debug_hook_property $impl_run]
    if {$debug_hook eq "" || ![file exists $debug_hook] ||
        [file size $debug_hook] <= 0} {
        error "impl_1 debug-hub hook is missing or empty: '$debug_hook'"
    }

    puts "CODEX_SSI_RECOVERY_CONFIG old_status='$old_impl_status' strategy=[get_property STRATEGY $impl_run] place=[get_property STEPS.PLACE_DESIGN.ARGS.DIRECTIVE $impl_run] pre_route_phys_opt=[get_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE $impl_run] route=[get_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE $impl_run] post_route_phys_opt=[get_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE $impl_run] debug_hook=$debug_hook source_dcp=$source_dcp source_bytes=$source_dcp_bytes_before"

    recovery_assert_generated_run_script $impl_run \
        $recovery_place_directive $recovery_pre_route_phys_opt_directive \
        $recovery_route_directive $recovery_post_route_phys_opt_directive

    launch_runs $impl_run -to_step write_bitstream -jobs $jobs
    wait_on_run $impl_run
    require_completed_run $impl_run write_bitstream

    if {![file exists $source_dcp] ||
        [file size $source_dcp] != $source_dcp_bytes_before ||
        [file mtime $source_dcp] != $source_dcp_mtime_before ||
        [recovery_sha256 $source_dcp] ne $source_dcp_sha256} {
        error "Canonical top_opt.dcp bytes, mtime, or hash changed during SSI recovery: $source_dcp"
    }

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
    puts $summary "RECOVERY_MODE=SSI_SPREADSLLS_FROM_CANONICAL_OPT"
    puts $summary "RECOVERY_JOB_NAME=$recovery_job_name"
    puts $summary "RECOVERY_PREVIOUS_ROUTE_FAILURE_CLASS=$previous_route_failure_class"
    puts $summary "RECOVERY_PLACE_DIRECTIVE=$recovery_place_directive"
    puts $summary "RECOVERY_PRE_ROUTE_PHYS_OPT_DIRECTIVE=$recovery_pre_route_phys_opt_directive"
    puts $summary "RECOVERY_ROUTE_DIRECTIVE=$recovery_route_directive"
    puts $summary "RECOVERY_POST_ROUTE_PHYS_OPT_DIRECTIVE=$recovery_post_route_phys_opt_directive"
    puts $summary "RECOVERY_SOURCE_RUN_STATUS=$old_impl_status"
    puts $summary "RECOVERY_SOURCE_DCP=$source_dcp"
    puts $summary "RECOVERY_SOURCE_DCP_BYTES=$source_dcp_bytes_before"
    puts $summary "RECOVERY_SOURCE_DCP_SHA256=$source_dcp_sha256"
    puts $summary "RECOVERY_SOURCE_DCP_DESIGN=$source_design_name"
    puts $summary "RECOVERY_SOURCE_DCP_CELL_COUNT=$source_cell_count"
    puts $summary "RECOVERY_SOURCE_DCP_NET_COUNT=$source_net_count"
    puts $summary "RECOVERY_FAILURE_ARCHIVE=$failure_archive"
    puts $summary "RECOVERY_PREVIOUS_ARCHIVE=$previous_recovery_archive"
    close $summary

    puts "CODEX_IMPL_OK NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz WNS=$wns TNS=$tns WHS=$whs THS=$ths DRC_FATAL=0 CDC_CRITICAL=$cdc_critical_count BUS_SKEW_WORST_SLACK=$bus_skew_worst_slack BIT_BYTES=$bit_bytes BIT=$artifact_bit RECOVERY=SSI_SPREADSLLS_FROM_CANONICAL_OPT"
    puts "CODEX_SSI_RECOVERY_OK place=$recovery_place_directive pre_route_phys_opt=$recovery_pre_route_phys_opt_directive route=$recovery_route_directive post_route_phys_opt=$recovery_post_route_phys_opt_directive status='[get_property STATUS $impl_run]' source_dcp_sha256=$source_dcp_sha256 archive=$failure_archive"
    close_project
}

if {[catch {recovery_main} result options]} {
    puts stderr "CODEX_SSI_RECOVERY_FAILED NUM_SMC=8 ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_project}
    exit 1
}

exit 0
