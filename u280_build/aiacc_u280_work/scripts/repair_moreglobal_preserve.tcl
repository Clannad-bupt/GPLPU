# Placement/route recovery for the failed 8-SMC implementation.
#
# Source state:
#   PRESERVE: a checksummed, partially routed top_routed.dcp
#   FULL:     a checksummed, legal pre-route top_physopt.dcp
#   PLACE:    a checksummed, legal optimized top_opt.dcp
#
# Recovery sequence:
#   PLACE only: place_design -> optional pre-route phys_opt_design
#   route_design ?-preserve?
#   -> post-route phys_opt_design -directive Explore
#   -> route/timing/DRC/CDC/bus-skew/HBM gates
#   -> write_checkpoint and write_bitstream into an isolated report directory

set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set canonical_impl_script [file join $work_root scripts implement_project.tcl]

if {![info exists ::env(CODEX_ROUTE_REPAIR_SOURCE_DCP)] ||
    $::env(CODEX_ROUTE_REPAIR_SOURCE_DCP) eq ""} {
    error "CODEX_ROUTE_REPAIR_SOURCE_DCP is required"
}
if {![info exists ::env(CODEX_ROUTE_REPAIR_SOURCE_SHA256)] ||
    ![regexp {^[0-9a-fA-F]{64}$} $::env(CODEX_ROUTE_REPAIR_SOURCE_SHA256)]} {
    error "CODEX_ROUTE_REPAIR_SOURCE_SHA256 must be a 64-digit digest"
}

set source_dcp [file normalize $::env(CODEX_ROUTE_REPAIR_SOURCE_DCP)]
set expected_source_sha [string tolower $::env(CODEX_ROUTE_REPAIR_SOURCE_SHA256)]
set repair_mode PRESERVE
if {[info exists ::env(CODEX_ROUTE_REPAIR_MODE)] &&
    $::env(CODEX_ROUTE_REPAIR_MODE) ne ""} {
    set repair_mode $::env(CODEX_ROUTE_REPAIR_MODE)
}
if {[lsearch -exact {PRESERVE FULL PLACE} $repair_mode] < 0} {
    error "CODEX_ROUTE_REPAIR_MODE must be PRESERVE, FULL, or PLACE, got '$repair_mode'"
}
set default_output_name [expr {$repair_mode eq "PRESERVE" ?
    "impl_8smc_moreglobal_preserve" : ($repair_mode eq "FULL" ?
    "impl_8smc_moreglobal_full" : "impl_8smc_ssi_spreadlogic_high")}]

set place_directive SSI_SpreadLogic_high
if {[info exists ::env(CODEX_PLACE_DIRECTIVE)] &&
    $::env(CODEX_PLACE_DIRECTIVE) ne ""} {
    set place_directive $::env(CODEX_PLACE_DIRECTIVE)
}
set pre_route_phys_opt_directive Explore
if {[info exists ::env(CODEX_PRE_ROUTE_PHYS_OPT_DIRECTIVE)] &&
    $::env(CODEX_PRE_ROUTE_PHYS_OPT_DIRECTIVE) ne ""} {
    set pre_route_phys_opt_directive $::env(CODEX_PRE_ROUTE_PHYS_OPT_DIRECTIVE)
}
set route_directive MoreGlobalIterations
if {[info exists ::env(CODEX_ROUTE_DIRECTIVE)] &&
    $::env(CODEX_ROUTE_DIRECTIVE) ne ""} {
    set route_directive $::env(CODEX_ROUTE_DIRECTIVE)
}
set force_max_fanout_limit 0
if {[info exists ::env(CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT)] &&
    $::env(CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT) ne ""} {
    set force_max_fanout_limit $::env(CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT)
}
if {![string is integer -strict $force_max_fanout_limit] ||
    $force_max_fanout_limit < 0} {
    error "CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT must be a nonnegative integer"
}
set output_dir [file join $work_root reports $default_output_name]
if {[info exists ::env(CODEX_ROUTE_REPAIR_OUTPUT_DIR)] &&
    $::env(CODEX_ROUTE_REPAIR_OUTPUT_DIR) ne ""} {
    set output_dir [file normalize $::env(CODEX_ROUTE_REPAIR_OUTPUT_DIR)]
}
set artifact_dir [file join $work_root artifacts]
set staged_bit [file join $output_dir aiacc_u280_8smc_100mhz.bit]
set routed_dcp [file join $output_dir top_routed_repaired.dcp]
set postroute_dcp [file join $output_dir top_postroute_physopt.dcp]
set summary_file [file join $output_dir repair_summary.txt]
set cdc_report [file join $output_dir cdc_routed.rpt]
set bus_skew_report [file join $output_dir bus_skew_routed.rpt]

set jobs 16
if {[info exists ::env(VIVADO_JOBS)]} {
    set jobs $::env(VIVADO_JOBS)
}
if {![string is integer -strict $jobs] || $jobs < 1} {
    error "VIVADO_JOBS must be a positive integer, got '$jobs'"
}

proc repair_sha256 {path} {
    if {![file exists $path] || [file size $path] <= 1048576} {
        error "Missing or implausibly small checkpoint: $path"
    }
    set rc [catch {exec sha256sum -- $path} output]
    if {$rc || ![regexp {^([0-9a-fA-F]{64})[[:space:]]} $output -> digest]} {
        error "sha256sum failed for $path: $output"
    }
    return [string tolower $digest]
}

proc repair_read_text {path} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Missing or empty report: $path"
    }
    set handle [open $path r]
    set text [read $handle]
    close $handle
    return $text
}

proc repair_route_error_count {path} {
    set text [repair_read_text $path]
    if {![regexp {# of nets with routing errors[.]*[[:space:]]*:[[:space:]]*([0-9]+)} \
            $text -> count]} {
        error "Could not parse routing-error count from $path"
    }
    return $count
}

proc repair_design_metric {metric} {
    set property_name STATS.$metric
    set design [current_design]
    if {[lsearch -exact [list_property $design] $property_name] < 0} {
        error "Timing metric $property_name is unavailable on [get_property NAME $design]"
    }
    set value [get_property $property_name $design]
    if {![string is double -strict $value]} {
        error "Timing metric $property_name is non-numeric: '$value'"
    }
    return [expr {double($value)}]
}

proc repair_apply_smi_dispatch_force_max_fanout {limit report_path} {
    if {$limit <= 0} {
        return 0
    }
    set net_names {
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[93][6]_0[94]}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[93][6]_0[93]}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[14][6]_rep_n_0}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[93][6]_0[91]}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[14][6]_rep__0_n_0}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[14][5]_rep__0_n_0}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[93][6]_0[92]}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[14][2]_rep__0_n_0}
        {u_aiacc_top_f/u_smi_top/u_disp/q_addr_cnt_reg[14][1]_rep__0_n_0}
    }
    set handle [open $report_path w]
    puts $handle "NET\tLOAD_PINS\tBEFORE\tAFTER"
    set applied 0
    foreach net_name $net_names {
        # Net names contain square brackets.  Passing them as a get_nets name
        # pattern interprets those brackets as glob syntax, so use an exact
        # NAME property filter instead.
        set name_filter [format {NAME == "%s"} $net_name]
        set matches [get_nets -hierarchical -quiet -filter $name_filter]
        if {[llength $matches] != 1} {
            close $handle
            error "Expected exactly one force-fanout net '$net_name', got [llength $matches]"
        }
        set net [lindex $matches 0]
        if {[lsearch -exact [list_property $net] FORCE_MAX_FANOUT] < 0} {
            close $handle
            error "FORCE_MAX_FANOUT is unsupported on '$net_name'"
        }
        set load_count 0
        foreach pin [get_pins -quiet -of_objects $net] {
            if {[get_property DIRECTION $pin] eq "IN"} {
                incr load_count
            }
        }
        if {$load_count < 100} {
            close $handle
            error "Force-fanout net '$net_name' has unexpected load count $load_count"
        }
        set before [get_property FORCE_MAX_FANOUT $net]
        set_property FORCE_MAX_FANOUT $limit $net
        set after [get_property FORCE_MAX_FANOUT $net]
        if {$after ne "$limit"} {
            close $handle
            error "FORCE_MAX_FANOUT verification failed on '$net_name': '$after'"
        }
        puts $handle "$net_name\t$load_count\t$before\t$after"
        incr applied
    }
    close $handle
    if {$applied != 9} {
        error "Expected to apply FORCE_MAX_FANOUT to 9 nets, applied $applied"
    }
    return $applied
}

proc repair_main {} {
    global work_root canonical_impl_script source_dcp expected_source_sha
    global output_dir artifact_dir staged_bit routed_dcp postroute_dcp
    global summary_file cdc_report bus_skew_report jobs repair_mode
    global place_directive pre_route_phys_opt_directive route_directive
    global force_max_fanout_limit

    if {![file exists $canonical_impl_script] ||
        [file size $canonical_impl_script] <= 0} {
        error "Missing canonical implementation helper: $canonical_impl_script"
    }
    if {[file exists $output_dir]} {
        error "Isolated repair output already exists: $output_dir"
    }
    file mkdir $output_dir
    file mkdir $artifact_dir

    set source_bytes [file size $source_dcp]
    set source_mtime [file mtime $source_dcp]
    set source_sha [repair_sha256 $source_dcp]
    if {$source_sha ne $expected_source_sha} {
        error "Source checkpoint hash mismatch: expected=$expected_source_sha actual=$source_sha"
    }

    set ::codex_impl_library_only 1
    # Source at Tcl global scope.  The canonical helper procedures declare
    # their configuration variables with `global`; sourcing inside this proc
    # would otherwise create repair_main-local variables that those helpers
    # cannot see.
    set source_rc [catch {
        uplevel #0 [list source $canonical_impl_script]
    } source_result source_options]
    unset ::codex_impl_library_only
    if {$source_rc} {
        error "Failed to load canonical implementation helpers: $source_result"
    }

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    set_param general.maxThreads $jobs

    # Verify project-level generics, HBM profile and floating-point latency before
    # entering checkpoint mode.  The recovery itself never changes the project.
    open_project [file join $work_root build synth_8smc aiacc_u280.xpr]
    if {[get_property PART [current_project]] ne "xcu280-fsvh2892-2L-e"} {
        error "Unexpected project part: [get_property PART [current_project]]"
    }
    set sources [require_single_object [get_filesets -quiet sources_1] \
        "sources_1 fileset"]
    set generic_value [get_property GENERIC $sources]
    if {![regexp {(^|[[:space:]])NUM_SMC=8($|[[:space:]])} $generic_value]} {
        error "Project is not configured for NUM_SMC=8: GENERIC='$generic_value'"
    }
    assert_project_configuration $sources
    close_project

    open_checkpoint $source_dcp
    if {[get_property PART [current_design]] ne "xcu280-fsvh2892-2L-e"} {
        error "Unexpected checkpoint part: [get_property PART [current_design]]"
    }

    set aiacc_clock [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0]
    if {[llength $aiacc_clock] != 1} {
        error "Expected one AIACC clock, got [llength $aiacc_clock]"
    }
    set aiacc_period [get_property PERIOD [lindex $aiacc_clock 0]]
    if {[expr {abs(double($aiacc_period) - 10.0)}] > 0.001} {
        error "AIACC clock period mismatch: $aiacc_period ns"
    }

    set before_route_report [file join $output_dir route_status_before.rpt]
    report_route_status -file $before_route_report
    set before_errors [repair_route_error_count $before_route_report]
    # PRESERVE is meaningful only for an already-routed checkpoint with
    # routing errors.  FULL deliberately starts from a legal pre-route
    # checkpoint, for which report_route_status normally reports zero errors.
    if {$repair_mode eq "PRESERVE" && $before_errors <= 0} {
        error "Source checkpoint unexpectedly has no routing errors"
    }
    set preserve_flag [expr {$repair_mode eq "PRESERVE" ? "true" : "false"}]
    set force_fanout_applied 0
    puts "CODEX_ROUTE_REPAIR_BEGIN mode=$repair_mode source=$source_dcp sha256=$source_sha bytes=$source_bytes routing_errors=$before_errors place=$place_directive pre_route_phys_opt=$pre_route_phys_opt_directive route=$route_directive preserve=$preserve_flag force_max_fanout=$force_max_fanout_limit"

    if {$repair_mode eq "PRESERVE"} {
        # The failed routed checkpoint contains an internally conflicting
        # fixed route on GNDNet.  Explicitly rebuild physical constants while
        # keeping ordinary completed routes eligible for preservation.
        route_design -unroute -physical_nets
        puts "CODEX_ROUTE_REPAIR_PHYSICAL_NETS_UNROUTED preserve_ordinary_routes=true"
        route_design -physical_nets
        puts "CODEX_ROUTE_REPAIR_PHYSICAL_NETS_ROUTED preserve_ordinary_routes=true"
        route_design -directive $route_directive -preserve
    } elseif {$repair_mode eq "PLACE"} {
        if {$force_max_fanout_limit > 0} {
            set force_fanout_report [file join $output_dir \
                smi_dispatch_force_max_fanout_applied.tsv]
            set force_fanout_applied \
                [repair_apply_smi_dispatch_force_max_fanout \
                    $force_max_fanout_limit $force_fanout_report]
            puts "CODEX_SMI_DISPATCH_FORCE_MAX_FANOUT_OK limit=$force_max_fanout_limit nets=$force_fanout_applied report=$force_fanout_report"
        }
        puts "CODEX_ROUTE_REPAIR_REPLACE_BEGIN place=$place_directive pre_route_phys_opt=$pre_route_phys_opt_directive route=$route_directive force_max_fanout=$force_max_fanout_limit force_fanout_nets=$force_fanout_applied"
        place_design -directive $place_directive
        report_utilization -hierarchical \
            -file [file join $output_dir utilization_hierarchical_placed.rpt]
        report_design_analysis -congestion \
            -file [file join $output_dir congestion_placed.rpt]
        write_checkpoint -force [file join $output_dir top_placed.dcp]
        if {$pre_route_phys_opt_directive ne "NONE"} {
            phys_opt_design -directive $pre_route_phys_opt_directive
            report_timing_summary -delay_type min_max -max_paths 100 \
                -report_unconstrained -check_timing_verbose \
                -file [file join $output_dir timing_summary_physopt.rpt]
            write_checkpoint -force [file join $output_dir top_physopt.dcp]
        } else {
            puts "CODEX_ROUTE_REPAIR_PRE_ROUTE_PHYS_OPT_SKIPPED preserve_spread_placement=true"
        }
        puts "CODEX_ROUTE_REPAIR_REPLACE_ROUTING route=$route_directive"
        route_design -directive $route_directive
    } else {
        # FULL mode starts from the legal SSI pre-route phys-opt checkpoint.
        # It retains placement/optimization but gives the router freedom to
        # rebuild every route, including GND/VCC, with extra global iterations.
        puts "CODEX_ROUTE_REPAIR_FULL_REROUTE preserve_ordinary_routes=false"
        route_design -directive $route_directive
    }
    route_design -finalize

    set after_route_report [file join $output_dir route_status_after_route.rpt]
    report_route_status -file $after_route_report
    set after_route_errors [repair_route_error_count $after_route_report]
    write_checkpoint -force $routed_dcp
    if {$after_route_errors != 0} {
        error "Route recovery remains illegal: routing_errors=$after_route_errors"
    }
    puts "CODEX_ROUTE_REPAIR_LEGAL routing_errors=0 checkpoint=$routed_dcp"

    phys_opt_design -directive Explore
    route_design -finalize
    set final_route_report [file join $output_dir route_status.rpt]
    report_route_status -file $final_route_report
    set final_route_errors [repair_route_error_count $final_route_report]
    write_checkpoint -force $postroute_dcp
    if {$final_route_errors != 0} {
        error "Post-route physical optimization introduced routing errors: $final_route_errors"
    }

    set hbm_topology [assert_hbm_ref_clock_topology ROUTED_REPAIR]
    report_timing_summary -delay_type min_max -max_paths 100 \
        -report_unconstrained -check_timing_verbose \
        -file [file join $output_dir timing_summary_routed.rpt]
    report_utilization -hierarchical \
        -file [file join $output_dir utilization_hierarchical_routed.rpt]
    report_drc -file [file join $output_dir drc_routed.rpt]
    report_design_analysis -congestion \
        -file [file join $output_dir congestion_routed.rpt]
    report_methodology -file [file join $output_dir methodology_routed.rpt]
    report_clock_interaction \
        -file [file join $output_dir clock_interaction_routed.rpt]
    report_clock_utilization \
        -file [file join $output_dir clock_utilization_routed.rpt]

    set cdc_report_text [report_cdc -details -return_string]
    write_text_file $cdc_report $cdc_report_text
    set cdc_counts [cdc_severity_counts $cdc_report_text]
    set cdc_critical_count [dict get $cdc_counts Critical]
    set cdc_warning_count [dict get $cdc_counts Warning]
    set cdc_info_count [dict get $cdc_counts Info]
    if {$cdc_critical_count > 0} {
        error "CDC gate failed: critical_endpoints=$cdc_critical_count"
    }

    set bus_skew_report_text [report_bus_skew -delay_type min_max \
        -sort_by_slack -return_string]
    write_text_file $bus_skew_report $bus_skew_report_text
    set bus_skew [bus_skew_metrics $bus_skew_report_text]
    set bus_skew_rows [dict get $bus_skew summary_rows]
    set bus_skew_worst_slack [dict get $bus_skew worst_slack]
    set bus_skew_violations [dict get $bus_skew violations]
    set bus_skew_explicit_violations [dict get $bus_skew explicit_violations]
    if {[llength $bus_skew_violations] > 0 ||
        $bus_skew_explicit_violations > 0} {
        error "Bus-skew gate failed: negative_rows=[llength $bus_skew_violations] explicit_violations=$bus_skew_explicit_violations"
    }

    set wns [repair_design_metric WNS]
    set tns [repair_design_metric TNS]
    set whs [repair_design_metric WHS]
    set ths [repair_design_metric THS]
    foreach {name value} [list WNS $wns TNS $tns WHS $whs THS $ths] {
        if {$value < 0.0} {
            error "Timing closure failed after legal route: $name=$value"
        }
    }

    set fatal_drc [fatal_drc_violations]
    if {[llength $fatal_drc] > 0} {
        error "Fatal DRC violations remain: [join $fatal_drc {, }]"
    }

    write_bitstream -force $staged_bit
    if {![file exists $staged_bit] || [file size $staged_bit] <= 0} {
        error "Bitstream was not generated: $staged_bit"
    }

    if {[file size $source_dcp] != $source_bytes ||
        [file mtime $source_dcp] != $source_mtime ||
        [repair_sha256 $source_dcp] ne $source_sha} {
        error "Immutable source checkpoint changed during repair"
    }

    set summary [open $summary_file w]
    puts $summary "RECOVERY_MODE=$repair_mode"
    puts $summary "SOURCE_DCP=$source_dcp"
    puts $summary "SOURCE_DCP_SHA256=$source_sha"
    puts $summary "SOURCE_ROUTING_ERRORS=$before_errors"
    puts $summary "FINAL_ROUTING_ERRORS=$final_route_errors"
    puts $summary "PLACE_DIRECTIVE=$place_directive"
    puts $summary "PRE_ROUTE_PHYS_OPT_DIRECTIVE=$pre_route_phys_opt_directive"
    puts $summary "ROUTE_DIRECTIVE=$route_directive"
    puts $summary "ROUTE_PRESERVE=$preserve_flag"
    puts $summary "SMI_DISPATCH_FORCE_MAX_FANOUT=$force_max_fanout_limit"
    puts $summary "SMI_DISPATCH_FORCE_MAX_FANOUT_NETS=$force_fanout_applied"
    puts $summary "POST_ROUTE_PHYS_OPT_DIRECTIVE=Explore"
    puts $summary "NUM_SMC=8"
    puts $summary "FREQUENCY_MHZ=100"
    puts $summary "IEEE_754=1"
    puts $summary "HBM_ENABLED_PORTS=8"
    puts $summary "HBM_REF_CLOCK_PIN=[dict get $hbm_topology pin]"
    puts $summary "HBM_REF_CLOCK_DRIVER=[dict get $hbm_topology driver]"
    puts $summary "HBM_REF_CLOCK_NAME=[dict get $hbm_topology clock]"
    puts $summary "HBM_REF_CLOCK_PERIOD_NS=[dict get $hbm_topology period]"
    puts $summary "FP_LATENCY_PROFILE=2/2/1/2/2/2"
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
    puts $summary "ROUTED_DCP=$postroute_dcp"
    puts $summary "BITSTREAM=$staged_bit"
    puts $summary "BITSTREAM_BYTES=[file size $staged_bit]"
    close $summary

    puts "CODEX_ROUTE_REPAIR_OK routing_errors=0 WNS=$wns TNS=$tns WHS=$whs THS=$ths DRC_FATAL=0 CDC_CRITICAL=$cdc_critical_count BUS_SKEW_WORST_SLACK=$bus_skew_worst_slack BIT=$staged_bit"
    close_design
}

if {[catch {repair_main} result options]} {
    puts stderr "CODEX_ROUTE_REPAIR_FAILED ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    if {[llength [get_designs -quiet]] > 0} {
        catch {report_route_status -file [file join $output_dir route_status_failure.rpt]}
        catch {write_checkpoint -force [file join $output_dir repair_failure.dcp]}
        catch {close_design}
    }
    catch {close_project}
    exit 1
}

exit 0
