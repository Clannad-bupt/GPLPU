# Canonicalize and independently re-audit a successful SSI SpreadLogic-high
# placement and MoreGlobalIterations route recovery.
#
# This script never changes the Vivado project or the recovery source files.
# It opens the recovered checkpoint read-only, regenerates the canonical
# implementation reports, re-runs every release gate, and stages a canonical
# report directory plus an exact copy of the recovered bitstream.

set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set canonical_impl_script [file join $work_root scripts implement_project.tcl]

foreach required_env {
    CODEX_FINAL_SOURCE_DCP
    CODEX_FINAL_SOURCE_DCP_SHA256
    CODEX_FINAL_SOURCE_BIT
    CODEX_FINAL_SOURCE_BIT_SHA256
    CODEX_FINAL_OUTPUT_DIR
    CODEX_FINAL_STAGED_BIT
    CODEX_FINAL_CANONICAL_REPORT_DIR
    CODEX_FINAL_CANONICAL_BIT
} {
    if {![info exists ::env($required_env)] || $::env($required_env) eq ""} {
        error "$required_env is required"
    }
}

set source_dcp [file normalize $::env(CODEX_FINAL_SOURCE_DCP)]
set expected_source_dcp_sha [string tolower $::env(CODEX_FINAL_SOURCE_DCP_SHA256)]
set source_bit [file normalize $::env(CODEX_FINAL_SOURCE_BIT)]
set expected_source_bit_sha [string tolower $::env(CODEX_FINAL_SOURCE_BIT_SHA256)]
set output_dir [file normalize $::env(CODEX_FINAL_OUTPUT_DIR)]
set staged_bit [file normalize $::env(CODEX_FINAL_STAGED_BIT)]
set canonical_report_dir [file normalize $::env(CODEX_FINAL_CANONICAL_REPORT_DIR)]
set canonical_bit [file normalize $::env(CODEX_FINAL_CANONICAL_BIT)]

foreach {name digest} [list \
        CODEX_FINAL_SOURCE_DCP_SHA256 $expected_source_dcp_sha \
        CODEX_FINAL_SOURCE_BIT_SHA256 $expected_source_bit_sha] {
    if {![regexp {^[0-9a-f]{64}$} $digest]} {
        error "$name must be a 64-digit lowercase SHA256 digest"
    }
}

proc final_sha256 {path} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Missing or empty file for SHA256: $path"
    }
    set rc [catch {exec sha256sum -- $path} output]
    if {$rc || ![regexp {^([0-9a-fA-F]{64})[[:space:]]} $output -> digest]} {
        error "sha256sum failed for $path: $output"
    }
    return [string tolower $digest]
}

proc final_read_text {path description} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Missing or empty $description: $path"
    }
    set handle [open $path r]
    set text [read $handle]
    close $handle
    return $text
}

proc final_route_metrics {report_text} {
    if {[string first "Route Status" $report_text] < 0} {
        error "Route-status report does not contain a Route Status section"
    }
    set rows 0
    set violations {}
    foreach line [split $report_text "\n"] {
        if {![regexp -nocase \
                {^[[:space:]]*([^:=]*(nets with routing errors|nets with some unrouted pins|nets with resource conflicts|unrouted nets|partially routed nets)[^:=]*)[:=][[:space:]]*([0-9]+)[[:space:]]*:?[[:space:]]*$} \
                $line -> label ignored count]} {
            continue
        }
        incr rows
        if {$count != 0} {
            lappend violations "[string trim $label]=$count"
        }
    }
    if {$rows == 0} {
        error "No parseable unrouted/error-net rows were found in route-status report"
    }
    return [dict create rows $rows violations $violations]
}

proc final_design_metric {metric} {
    set property_name STATS.$metric
    set design [current_design]
    if {[lsearch -exact [list_property $design] $property_name] < 0} {
        error "Timing metric $property_name is unavailable"
    }
    set value [get_property $property_name $design]
    if {![string is double -strict $value]} {
        error "Timing metric $property_name is non-numeric: '$value'"
    }
    return [expr {double($value)}]
}

proc final_write_summary {path records} {
    set handle [open $path w]
    fconfigure $handle -translation lf
    foreach {key value} $records {
        if {![regexp {^[A-Za-z][A-Za-z0-9_]*$} $key]} {
            close $handle
            error "Invalid summary key '$key'"
        }
        if {[regexp {[\r\n]} $value]} {
            close $handle
            error "Summary value for $key contains a newline"
        }
        puts $handle "$key=$value"
    }
    close $handle
}

proc finalize_main {} {
    global work_root canonical_impl_script source_dcp expected_source_dcp_sha
    global source_bit expected_source_bit_sha output_dir staged_bit
    global canonical_report_dir canonical_bit

    if {![file exists $canonical_impl_script] ||
        [file size $canonical_impl_script] <= 0} {
        error "Missing canonical implementation helper: $canonical_impl_script"
    }
    if {[file exists $output_dir]} {
        error "Finalization output already exists: $output_dir"
    }
    if {[file exists $staged_bit]} {
        error "Staged bitstream already exists: $staged_bit"
    }
    file mkdir $output_dir
    file mkdir [file dirname $staged_bit]

    set source_dcp_bytes [file size $source_dcp]
    set source_dcp_mtime [file mtime $source_dcp]
    set source_bit_bytes [file size $source_bit]
    set source_bit_mtime [file mtime $source_bit]
    set source_dcp_sha [final_sha256 $source_dcp]
    set source_bit_sha [final_sha256 $source_bit]
    if {$source_dcp_sha ne $expected_source_dcp_sha} {
        error "Recovered DCP hash mismatch: expected=$expected_source_dcp_sha actual=$source_dcp_sha"
    }
    if {$source_bit_sha ne $expected_source_bit_sha} {
        error "Recovered bitstream hash mismatch: expected=$expected_source_bit_sha actual=$source_bit_sha"
    }

    set ::codex_impl_library_only 1
    set source_rc [catch {
        uplevel #0 [list source $canonical_impl_script]
    } source_result]
    unset ::codex_impl_library_only
    if {$source_rc} {
        error "Failed to load implementation helpers: $source_result"
    }

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    set_param general.maxThreads 16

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
    if {![string is double -strict $aiacc_period] ||
        abs(double($aiacc_period) - 10.0) > 0.001} {
        error "AIACC clock period mismatch: $aiacc_period ns"
    }
    set hbm_topology [assert_hbm_ref_clock_topology RECOVERY_FINAL]

    set timing_report [file join $output_dir timing_summary_routed.rpt]
    set utilization_report [file join $output_dir utilization_hierarchical_routed.rpt]
    set drc_report [file join $output_dir drc_routed.rpt]
    set congestion_report [file join $output_dir congestion_routed.rpt]
    set power_report [file join $output_dir power_routed.rpt]
    set clock_interaction_report [file join $output_dir clock_interaction_routed.rpt]
    set clock_utilization_report [file join $output_dir clock_utilization_routed.rpt]
    set cdc_report [file join $output_dir cdc_routed.rpt]
    set bus_skew_report [file join $output_dir bus_skew_routed.rpt]
    set methodology_report [file join $output_dir methodology_routed.rpt]
    set route_report [file join $output_dir route_status.rpt]

    report_timing_summary -delay_type min_max -max_paths 100 \
        -report_unconstrained -check_timing_verbose -file $timing_report
    report_utilization -hierarchical -file $utilization_report
    report_drc -file $drc_report
    report_design_analysis -congestion -file $congestion_report
    report_power -file $power_report
    report_clock_interaction -file $clock_interaction_report
    report_clock_utilization -file $clock_utilization_report

    set cdc_text [report_cdc -details -return_string]
    write_text_file $cdc_report $cdc_text
    set cdc_counts [cdc_severity_counts $cdc_text]
    set cdc_critical [dict get $cdc_counts Critical]
    set cdc_warning [dict get $cdc_counts Warning]
    set cdc_info [dict get $cdc_counts Info]
    if {$cdc_critical != 0} {
        error "CDC gate failed: critical_endpoints=$cdc_critical"
    }

    set bus_text [report_bus_skew -delay_type min_max \
        -sort_by_slack -return_string]
    write_text_file $bus_skew_report $bus_text
    set bus_metrics [bus_skew_metrics $bus_text]
    set bus_rows [dict get $bus_metrics summary_rows]
    set bus_worst [dict get $bus_metrics worst_slack]
    if {[llength [dict get $bus_metrics violations]] != 0 ||
        [dict get $bus_metrics explicit_violations] != 0} {
        error "Bus-skew gate failed"
    }

    report_methodology -file $methodology_report
    set methodology_text [final_read_text $methodology_report \
        "methodology report"]
    set methodology_target_count [regexp -all -nocase -- \
        {u_lsu_complete_92} $methodology_text]
    if {$methodology_target_count != 0} {
        error "Methodology gate failed: u_lsu_complete_92 count=$methodology_target_count"
    }

    report_route_status -file $route_report
    set route_metrics [final_route_metrics \
        [final_read_text $route_report "route-status report"]]
    if {[llength [dict get $route_metrics violations]] != 0} {
        error "Route gate failed: [join [dict get $route_metrics violations] {, }]"
    }

    set wns [final_design_metric WNS]
    set tns [final_design_metric TNS]
    set whs [final_design_metric WHS]
    set ths [final_design_metric THS]
    foreach {name value} [list WNS $wns TNS $tns WHS $whs THS $ths] {
        if {$value < 0.0} {
            error "Timing gate failed: $name=$value"
        }
    }
    set fatal_drc [fatal_drc_violations]
    if {[llength $fatal_drc] != 0} {
        error "Fatal DRC violations remain: [join $fatal_drc {, }]"
    }

    set staged_dcp [file join $output_dir top_routed.dcp]
    file copy -force $source_dcp $staged_dcp
    file copy -force $source_bit $staged_bit
    set staged_dcp_sha [final_sha256 $staged_dcp]
    set staged_bit_sha [final_sha256 $staged_bit]
    if {$staged_dcp_sha ne $source_dcp_sha ||
        $staged_bit_sha ne $source_bit_sha} {
        error "Staged artifact hash mismatch"
    }

    set summary_file [file join $output_dir implementation_summary.txt]
    set summary_records [list \
        NUM_SMC 8 \
        FREQUENCY_MHZ 100 \
        IEEE_754 1 \
        IEEE_754_SOURCE [file normalize [file join $work_root fpga top.v]] \
        HBM_ENABLED_PORTS 8 \
        HBM_PORT_BYTES 268435456 \
        HBM_TOTAL_BYTES 2147483648 \
        HBM_USER_DIS_REF_CLK_BUFG true \
        HBM_REF_CLOCK_PIN [dict get $hbm_topology pin] \
        HBM_REF_CLOCK_DRIVER [dict get $hbm_topology driver] \
        HBM_REF_CLOCK_DRIVER_REF [dict get $hbm_topology driver_ref] \
        HBM_REF_CLOCK_NAME [dict get $hbm_topology clock] \
        HBM_REF_CLOCK_PERIOD_NS [dict get $hbm_topology period] \
        HBM_INTERNAL_REF_BUFG_COUNT 0 \
        FP_LATENCY_PROFILE 2/2/1/2/2/2 \
        FP_LATENCY_floating_point_Add_FP16_L3_FPADD 2 \
        FP_LATENCY_floating_point_Add_FP32_L3_FPADD 2 \
        FP_LATENCY_floating_point_Add_FP32_L1_FP5TO1 1 \
        FP_LATENCY_floating_point_Mul_FP16_L4_FPMUL 2 \
        FP_LATENCY_floating_point_Mul_FP32_L4_FPMUL 2 \
        FP_LATENCY_floating_point_Mul_FP32_L3_FP16MUL 2 \
        RUN_STATUS RECOVERY_SSI_SPREADLOGIC_HIGH_ROUTE_AND_BITSTREAM_COMPLETE \
        IMPLEMENTATION_JOB impl_8smc_ssi_spreadlogic_high \
        RECOVERY_MODE SSI_SPREADLOGIC_HIGH \
        PLACE_DIRECTIVE SSI_SpreadLogic_high \
        PRE_ROUTE_PHYS_OPT_DIRECTIVE Explore \
        ROUTE_DIRECTIVE MoreGlobalIterations \
        ROUTE_PRESERVE false \
        POST_ROUTE_PHYS_OPT_DIRECTIVE Explore \
        RECOVERY_SOURCE_DCP $source_dcp \
        RECOVERY_SOURCE_DCP_SHA256 $source_dcp_sha \
        RECOVERY_SOURCE_BITSTREAM $source_bit \
        RECOVERY_SOURCE_BITSTREAM_SHA256 $source_bit_sha \
        WNS $wns \
        TNS $tns \
        WHS $whs \
        THS $ths \
        FATAL_DRC_COUNT 0 \
        CDC_CRITICAL_COUNT $cdc_critical \
        CDC_WARNING_COUNT $cdc_warning \
        CDC_INFO_COUNT $cdc_info \
        BUS_SKEW_SUMMARY_ROWS $bus_rows \
        BUS_SKEW_WORST_SLACK $bus_worst \
        METHODOLOGY_LSU_COMPLETE_92_COUNT 0 \
        ROUTE_UNROUTED_OR_ERROR_COUNT 0 \
        ROUTED_CDC_REPORT [file join $canonical_report_dir cdc_routed.rpt] \
        ROUTED_BUS_SKEW_REPORT [file join $canonical_report_dir bus_skew_routed.rpt] \
        BITSTREAM $canonical_bit \
        BITSTREAM_BYTES [file size $staged_bit] \
        BITSTREAM_SHA256 $staged_bit_sha \
        ROUTED_DCP [file join $canonical_report_dir top_routed.dcp] \
        ROUTED_DCP_BYTES [file size $staged_dcp] \
        ROUTED_DCP_SHA256 $staged_dcp_sha]
    final_write_summary $summary_file $summary_records

    if {[file size $source_dcp] != $source_dcp_bytes ||
        [file mtime $source_dcp] != $source_dcp_mtime ||
        [final_sha256 $source_dcp] ne $source_dcp_sha ||
        [file size $source_bit] != $source_bit_bytes ||
        [file mtime $source_bit] != $source_bit_mtime ||
        [final_sha256 $source_bit] ne $source_bit_sha} {
        error "Recovery source artifacts changed during finalization"
    }

    puts "CODEX_IMPL_RECOVERY_PROMOTION_OK WNS=$wns TNS=$tns WHS=$whs THS=$ths DRC_FATAL=0 CDC_CRITICAL=0 BUS_SKEW_WORST_SLACK=$bus_worst BIT_SHA256=$staged_bit_sha DCP_SHA256=$staged_dcp_sha"
    close_design
}

if {[catch {finalize_main} result options]} {
    puts stderr "CODEX_IMPL_RECOVERY_PROMOTION_FAILED ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_design}
    catch {close_project}
    exit 1
}

exit 0
