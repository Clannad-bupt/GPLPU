# Read-only release gate for the NUM_SMC=8 XDMA 4H2C/4C2H, 64 KiB User BAR
# rebuild implemented by the managed Performance_ExplorePostRoutePhysOpt
# impl_1 run.  The canonical routed DCP and bitstream are independently hashed
# while open_run restores the complete clock/constraint context for live gates.

set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_file [file join $work_root build synth_8smc aiacc_u280.xpr]
set report_dir [file join $work_root reports impl_8smc]
set synth_dcp [file join $work_root build synth_8smc aiacc_u280.runs synth_1 top.dcp]
set routed_dcp [file join $report_dir top_routed.dcp]
set bitstream [file join $work_root artifacts aiacc_u280_8smc_100mhz.bit]
set summary_file [file join $report_dir implementation_summary.txt]
set canonical_impl_script [file join $work_root scripts implement_project.tcl]
set generated_xdma_xci [file join $work_root build synth_8smc aiacc_u280.srcs \
    sources_1 bd design_1 ip design_1_xdma_0_0 design_1_xdma_0_0.xci]
set generated_design_bd [file join $work_root build synth_8smc aiacc_u280.srcs \
    sources_1 bd design_1 design_1.bd]
set xdma_late_xdc [file join $work_root build synth_8smc aiacc_u280.gen \
    sources_1 bd design_1 ip design_1_xdma_0_0 ip_0 synth \
    design_1_xdma_0_0_pcie4c_ip_late.xdc]

proc release_require_file {path description} {
    if {![file exists $path] || [file size $path] <= 0} {
        error "Missing or empty $description: $path"
    }
    return $path
}

proc release_read_text {path description} {
    release_require_file $path $description
    set handle [open $path r]
    set text [read $handle]
    close $handle
    return $text
}

proc release_read_kv {path description} {
    set records [dict create]
    foreach raw_line [split [release_read_text $path $description] "\n"] {
        set line [string trimright $raw_line "\r"]
        if {$line eq ""} {
            continue
        }
        if {![regexp {^([^=]+)=(.*)$} $line -> key value]} {
            error "$description contains a non KEY=VALUE line: '$line'"
        }
        set key [string trim $key]
        if {[dict exists $records $key]} {
            error "$description contains duplicate key '$key'"
        }
        dict set records $key $value
    }
    return $records
}

proc release_summary_value {records key} {
    if {![dict exists $records $key]} {
        error "Implementation summary is missing key '$key'"
    }
    return [dict get $records $key]
}

proc release_assert_equal {description actual expected} {
    if {$actual ne $expected} {
        error "$description mismatch: expected '$expected', got '$actual'"
    }
}

proc release_assert_double_equal {description actual expected {tolerance 0.000001}} {
    if {![string is double -strict $actual] ||
        ![string is double -strict $expected]} {
        error "$description must be numeric: actual='$actual' expected='$expected'"
    }
    if {abs(double($actual) - double($expected)) > double($tolerance)} {
        error "$description mismatch: expected '$expected', got '$actual'"
    }
}

proc release_sha256 {path} {
    release_require_file $path "SHA256 input"
    set rc [catch {exec sha256sum -- $path} output]
    if {$rc || ![regexp {^([0-9a-fA-F]{64})[[:space:]]} $output -> digest]} {
        error "sha256sum failed for $path: $output"
    }
    return [string tolower $digest]
}

proc release_route_metrics {report_text} {
    if {[string first "Route Status" $report_text] < 0} {
        error "Route-status text lacks a Route Status section"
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
        error "No parseable unrouted/error-net rows were found"
    }
    return [dict create rows $rows violations $violations]
}

proc release_design_metric {metric run_object} {
    set property_name STATS.$metric
    foreach object [list $run_object [current_design]] {
        if {[lsearch -exact [list_property $object] $property_name] < 0} {
            continue
        }
        set value [get_property $property_name $object]
        if {[string is double -strict $value]} {
            return [expr {double($value)}]
        }
    }
    error "Timing metric $property_name is missing or non-numeric"
}

proc release_emit {handle key value} {
    if {![regexp {^[A-Z][A-Z0-9_]*$} $key]} {
        error "Invalid metadata key '$key'"
    }
    if {[regexp {[\r\n]} $value]} {
        error "Metadata value for $key contains a newline"
    }
    puts $handle "$key=$value"
}

proc collect_xdma4x4_release_metadata {output_file} {
    global work_root project_file report_dir synth_dcp routed_dcp bitstream summary_file
    global canonical_impl_script generated_xdma_xci generated_design_bd xdma_late_xdc

    if {$output_file eq "" || [file pathtype $output_file] ne "absolute"} {
        error "One absolute metadata output path is required"
    }
    release_require_file $project_file "synthesized project"
    release_require_file $canonical_impl_script "implementation helper"
    release_require_file $synth_dcp "canonical synthesized checkpoint"
    release_require_file $routed_dcp "canonical routed checkpoint"
    release_require_file $bitstream "canonical bitstream"
    release_require_file $generated_xdma_xci "generated XDMA XCI"
    release_require_file $generated_design_bd "generated block design"
    set summary [release_read_kv $summary_file "implementation summary"]
    set expected_synth_sha e23ba3e2a59428b0feb8760c17ee4b2130816967c2282da2a2e0f2bdb2df09f3
    set expected_dcp_sha b04859034e510d76bd3aee9d4580a77637622150ff58c5d62fb8c391dd0d977f
    set expected_bit_sha 4a724596fb03487f8fbcbf3dfaf28d0d5e2e06e6fdd9720289d284e55fbfabfd
    set expected_xci_sha 4e2ec4401a8b2d345f45b1b9d2e8f4279242967d132e27b8be8f21eb5159e0ee
    set expected_bd_sha 8515bf03fa7c36dd7afca39276e24f67565d35fa09abb19cd2ea77ea09ac1e9b
    release_assert_equal "Synthesized DCP SHA256" [release_sha256 $synth_dcp] \
        $expected_synth_sha
    set bit_sha [release_sha256 $bitstream]
    set dcp_sha [release_sha256 $routed_dcp]
    release_assert_equal "Routed DCP SHA256" $dcp_sha $expected_dcp_sha
    release_assert_equal "Bitstream SHA256" $bit_sha $expected_bit_sha
    release_assert_equal "Generated XDMA XCI SHA256" \
        [release_sha256 $generated_xdma_xci] $expected_xci_sha
    release_assert_equal "Generated block design SHA256" \
        [release_sha256 $generated_design_bd] $expected_bd_sha
    set xdma_xdc_text [release_read_text $xdma_late_xdc \
        "generated XDMA late timing constraints"]
    set expected_xdma_xdc_sha \
        338cf2509573df4954bba88162391fa81a946d5f7ea7b2b40721096595970098
    release_assert_equal "Generated XDMA late XDC SHA256" \
        [release_sha256 $xdma_late_xdc] $expected_xdma_xdc_sha
    if {![regexp {set_clock_groups[[:space:]]+-asynchronous.*get_ports[[:space:]]+sys_clk.*bufg_gt_intclk/O} \
            $xdma_xdc_text]} {
        error "Generated XDMA late XDC lacks the reviewed asynchronous clock-group constraint"
    }

    foreach {key expected} [list \
        NUM_SMC 8 \
        FREQUENCY_MHZ 100 \
        IEEE_754 1 \
        HBM_ENABLED_PORTS 8 \
        HBM_PORT_BYTES 268435456 \
        HBM_TOTAL_BYTES 2147483648 \
        HBM_USER_DIS_REF_CLK_BUFG true \
        HBM_INTERNAL_REF_BUFG_COUNT 0 \
        FP_LATENCY_PROFILE 2/2/1/2/2/2 \
        RUN_STATUS {write_bitstream Complete!} \
        FATAL_DRC_COUNT 0 \
        CDC_CRITICAL_COUNT 0 \
        BITSTREAM $bitstream \
        ROUTED_DCP $routed_dcp] {
        release_assert_equal "Implementation summary $key" \
            [release_summary_value $summary $key] $expected
    }
    release_assert_equal "Implementation summary BITSTREAM_BYTES" \
        [release_summary_value $summary BITSTREAM_BYTES] [file size $bitstream]

    set ::codex_impl_library_only 1
    set source_rc [catch {
        uplevel #0 [list source $canonical_impl_script]
    } source_result]
    unset ::codex_impl_library_only
    if {$source_rc} {
        error "Failed to load implementation helpers: $source_result"
    }

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    open_project $project_file
    release_assert_equal "Vivado version" [version -short] 2023.2
    release_assert_equal "Project part" [get_property PART [current_project]] \
        xcu280-fsvh2892-2L-e
    release_assert_equal "Project board" [get_property BOARD_PART [current_project]] \
        xilinx.com:au280:part0:1.1
    set sources [require_single_object [get_filesets -quiet sources_1] \
        "sources_1 fileset"]
    assert_project_configuration $sources
    set xdma_ip [require_single_object [get_ips -quiet design_1_xdma_0_0] \
        "design_1_xdma_0_0 IP"]
    foreach {property expected} [list \
        CONFIG.xdma_rnum_chnl 4 \
        CONFIG.xdma_wnum_chnl 4 \
        CONFIG.axilite_master_en true \
        CONFIG.axilite_master_size 64 \
        CONFIG.axilite_master_scale Kilobytes \
        CONFIG.pciebar2axibar_axil_master 0x80000000] {
        release_assert_equal "design_1_xdma_0_0 $property" \
            [get_property $property $xdma_ip] $expected
    }
    set hbm_ip [require_single_object [get_ips -quiet hbm_0] "hbm_0 IP"]
    set hbm_clock_ip [require_single_object [get_ips -quiet clk_wiz_hbm] \
        "clk_wiz_hbm IP"]
    set hbm_clock_mhz [get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $hbm_clock_ip]
    set enabled_hbm_ports {}
    for {set index 0} {$index < 32} {incr index} {
        set port [format "%02d" $index]
        if {[string is true -strict [string tolower \
                [get_property CONFIG.USER_SAXI_$port $hbm_ip]]]} {
            lappend enabled_hbm_ports $port
        }
    }
    release_assert_equal "Enabled HBM ports" [join $enabled_hbm_ports ,] \
        00,01,02,03,04,05,06,07

    set fp_latency_map [dict create \
        floating_point_Add_FP16_L3_FPADD 2 \
        floating_point_Add_FP32_L3_FPADD 2 \
        floating_point_Add_FP32_L1_FP5TO1 1 \
        floating_point_Mul_FP16_L4_FPMUL 2 \
        floating_point_Mul_FP32_L4_FPMUL 2 \
        floating_point_Mul_FP32_L3_FP16MUL 2]
    set fp_latency_records {}
    set fp_detail_records {}
    dict for {ip_name expected_latency} $fp_latency_map {
        set ip [require_single_object [get_ips -quiet $ip_name] "$ip_name IP"]
        set actual_latency [get_property CONFIG.C_Latency $ip]
        release_assert_equal "$ip_name latency" $actual_latency $expected_latency
        release_assert_equal "$ip_name OOC clock" \
            [get_property CONFIG.ACLK_INTF.FREQ_HZ $ip] 100000000
        lappend fp_latency_records "$ip_name:$actual_latency"
        lappend fp_detail_records [join [list \
            $ip_name \
            "latency=$actual_latency" \
            "operation=[get_property CONFIG.Operation_Type $ip]" \
            "a_precision=[get_property CONFIG.A_Precision_Type $ip]" \
            "result_precision=[get_property CONFIG.Result_Precision_Type $ip]" \
            "optimization=[get_property CONFIG.C_Optimization $ip]" \
            "mult_usage=[get_property CONFIG.C_Mult_Usage $ip]"] ,]
    }
    # The final implementation was produced by the managed impl_1 run.  Audit
    # that run directly so Vivado restores the complete run constraint and
    # clock-object context; the canonical exported DCP is still independently
    # hashed above and included in the release.
    set impl_run [require_single_object [get_runs -quiet impl_1] "impl_1 run"]
    release_assert_equal "impl_1 progress" [get_property PROGRESS $impl_run] 100%
    release_assert_equal "impl_1 status" [get_property STATUS $impl_run] \
        {write_bitstream Complete!}
    release_assert_equal "impl_1 strategy" [get_property STRATEGY $impl_run] \
        Performance_ExplorePostRoutePhysOpt
    if {[lsearch -exact [list_property $impl_run] NEEDS_REFRESH] >= 0 &&
        [string is true -strict [string tolower \
            [get_property NEEDS_REFRESH $impl_run]]]} {
        error "impl_1 is marked NEEDS_REFRESH"
    }
    open_run $impl_run
    release_assert_equal "Implemented part" [get_property PART [current_design]] \
        xcu280-fsvh2892-2L-e

    report_timing_summary -delay_type min_max -max_paths 10 \
        -report_unconstrained -check_timing_verbose -quiet -return_string
    set aiacc_clock [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0]
    if {[llength $aiacc_clock] != 1} {
        error "Expected one AIACC clock, got [llength $aiacc_clock]"
    }
    set clock_period [get_property PERIOD [lindex $aiacc_clock 0]]
    release_assert_double_equal "AIACC clock period" $clock_period 10.0 0.001
    set hbm_topology [assert_hbm_ref_clock_topology RELEASE_XDMA4X4_BAR64K]

    set wns [release_design_metric WNS $impl_run]
    set tns [release_design_metric TNS $impl_run]
    set whs [release_design_metric WHS $impl_run]
    set ths [release_design_metric THS $impl_run]
    foreach {metric value} [list WNS $wns TNS $tns WHS $whs THS $ths] {
        if {$value < 0.0} {
            error "Timing gate failed: $metric=$value"
        }
        release_assert_double_equal "Summary/live $metric" \
            [release_summary_value $summary $metric] $value
    }

    report_drc -quiet -return_string
    set drc_error 0
    set drc_critical 0
    set drc_warning 0
    foreach violation [get_drc_violations -quiet] {
        switch -- [string toupper [get_property SEVERITY $violation]] {
            ERROR {incr drc_error}
            "CRITICAL WARNING" {incr drc_critical}
            WARNING {incr drc_warning}
        }
    }
    if {$drc_error != 0 || $drc_critical != 0} {
        error "Fatal DRC gate failed: errors=$drc_error critical=$drc_critical"
    }

    set live_cdc [cdc_severity_counts [report_cdc -details -return_string]]
    set archived_cdc [cdc_severity_counts [release_read_text \
        [file join $report_dir cdc_routed.rpt] "archived CDC report"]]
    foreach severity {Critical Warning Info} {
        set live_count [dict get $live_cdc $severity]
        release_assert_equal "Archived/live CDC $severity" \
            [dict get $archived_cdc $severity] $live_count
        release_assert_equal "Summary/live CDC $severity" \
            [release_summary_value $summary CDC_[string toupper $severity]_COUNT] \
            $live_count
    }
    set cdc_critical [dict get $live_cdc Critical]
    if {$cdc_critical != 0} {
        error "CDC gate failed: critical=$cdc_critical"
    }

    set live_bus [bus_skew_metrics [report_bus_skew -delay_type min_max \
        -sort_by_slack -return_string]]
    set archived_bus [bus_skew_metrics [release_read_text \
        [file join $report_dir bus_skew_routed.rpt] "archived bus-skew report"]]
    foreach {description metrics} [list live $live_bus archived $archived_bus] {
        if {[llength [dict get $metrics violations]] != 0 ||
            [dict get $metrics explicit_violations] != 0} {
            error "$description bus-skew gate failed"
        }
    }
    set bus_rows [dict get $live_bus summary_rows]
    set bus_worst [dict get $live_bus worst_slack]
    release_assert_equal "Archived/live bus-skew rows" \
        [dict get $archived_bus summary_rows] $bus_rows
    release_assert_double_equal "Archived/live bus-skew worst slack" \
        [dict get $archived_bus worst_slack] $bus_worst
    release_assert_equal "Summary/live bus-skew rows" \
        [release_summary_value $summary BUS_SKEW_SUMMARY_ROWS] $bus_rows
    release_assert_double_equal "Summary/live bus-skew worst slack" \
        [release_summary_value $summary BUS_SKEW_WORST_SLACK] $bus_worst

    set live_methodology [report_methodology -quiet -return_string]
    set archived_methodology [release_read_text \
        [file join $report_dir methodology_routed.rpt] "archived methodology report"]
    set live_methodology_target [regexp -all -nocase -- \
        {u_lsu_complete_92} $live_methodology]
    set archived_methodology_target [regexp -all -nocase -- \
        {u_lsu_complete_92} $archived_methodology]
    if {$live_methodology_target != 0 || $archived_methodology_target != 0} {
        error "Methodology gate failed: live=$live_methodology_target archived=$archived_methodology_target"
    }
    foreach {description report_text} [list \
            live $live_methodology archived $archived_methodology] {
        set critical_rows [regexp -all -line -- \
            {^\|[^\n]*\|[[:space:]]*Critical Warning[[:space:]]*\|} \
            $report_text]
        if {$critical_rows != 1} {
            error "$description methodology has $critical_rows Critical Warning summary rows; expected exactly one reviewed XDMA TIMING-54 row"
        }
        if {![regexp -line -- \
                {^\|[[:space:]]*TIMING-54[[:space:]]*\|[[:space:]]*Critical Warning[[:space:]]*\|.*\|[[:space:]]*1[[:space:]]*\|[[:space:]]*$} \
                $report_text]} {
            error "$description methodology lacks the exact reviewed TIMING-54 summary row"
        }
        if {![regexp {TIMING-54#1 Critical Warning} $report_text] ||
            ![regexp {Scoped false path, clock group or max delay datapath only constraint between clocks} \
                $report_text]} {
            error "$description methodology TIMING-54 detail does not match the reviewed rule"
        }
    }

    set live_route [release_route_metrics \
        [report_route_status -quiet -return_string]]
    set archived_route [release_route_metrics [release_read_text \
        [file join $report_dir route_status.rpt] "archived route-status report"]]
    foreach {description metrics} [list live $live_route archived $archived_route] {
        if {[llength [dict get $metrics violations]] != 0} {
            error "$description route gate failed: [join [dict get $metrics violations] {, }]"
        }
    }

    file mkdir [file dirname $output_file]
    set output [open $output_file w]
    fconfigure $output -translation lf
    release_emit $output RELEASE_GATE PASS
    release_emit $output IMPLEMENTATION_MODE XDMA4X4_BAR64K_PERFORMANCE_EXPLORE
    release_emit $output VIVADO_VERSION [version -short]
    release_emit $output PROJECT_FILE $project_file
    release_emit $output PART xcu280-fsvh2892-2L-e
    release_emit $output BOARD_PART xilinx.com:au280:part0:1.1
    release_emit $output TOP top
    release_emit $output NUM_SMC 8
    release_emit $output IEEE_754 1
    release_emit $output FREQUENCY_MHZ 100
    release_emit $output XDMA_H2C_CHANNELS 4
    release_emit $output XDMA_C2H_CHANNELS 4
    release_emit $output XDMA_USER_BAR_BYTES 65536
    release_emit $output AXIL_SMI_BASE 0x80000000
    release_emit $output SMI_REG_CFG 0x000
    release_emit $output SMI_REG_INT 0x004
    release_emit $output SMI_REG_SMC_ID 0x008
    release_emit $output SMI_REG_IQ_ENABLE_RANGE 0x010-0x01c
    release_emit $output SMI_REG_START 0x020
    release_emit $output SMI_REG_DONE 0x024
    release_emit $output SMI_REG_RTL_VERSION 0x080
    release_emit $output CLOCK_NAME [get_property NAME [lindex $aiacc_clock 0]]
    release_emit $output CLOCK_PERIOD_NS $clock_period
    release_emit $output HBM_REF_CLK_BUFG INTERNAL_DISABLED_EXTERNAL_PRESENT
    release_emit $output HBM_REF_CLOCK_PIN [dict get $hbm_topology pin]
    release_emit $output HBM_REF_CLOCK_DRIVER [dict get $hbm_topology driver]
    release_emit $output HBM_REF_CLOCK_MHZ $hbm_clock_mhz
    release_emit $output HBM_AXI_PORT_COUNT [llength $enabled_hbm_ports]
    release_emit $output HBM_AXI_PORTS [join $enabled_hbm_ports ,]
    release_emit $output HBM_CAPACITY_BYTES 2147483648
    release_emit $output FP_LATENCIES [join $fp_latency_records {;}]
    release_emit $output FP_CONFIGURATION [join $fp_detail_records {;}]
    release_emit $output IMPL_STATUS [release_summary_value $summary RUN_STATUS]
    release_emit $output WNS $wns
    release_emit $output TNS $tns
    release_emit $output WHS $whs
    release_emit $output THS $ths
    release_emit $output DRC_ERROR_COUNT $drc_error
    release_emit $output DRC_CRITICAL_WARNING_COUNT $drc_critical
    release_emit $output DRC_WARNING_COUNT $drc_warning
    release_emit $output CDC_CRITICAL_COUNT $cdc_critical
    release_emit $output CDC_WARNING_COUNT [dict get $live_cdc Warning]
    release_emit $output CDC_INFO_COUNT [dict get $live_cdc Info]
    release_emit $output BUS_SKEW_SUMMARY_ROWS $bus_rows
    release_emit $output BUS_SKEW_WORST_SLACK $bus_worst
    release_emit $output METHODOLOGY_LSU_COMPLETE_92_COUNT 0
    release_emit $output METHODOLOGY_CRITICAL_WARNING_COUNT 1
    release_emit $output METHODOLOGY_TIMING_54_COUNT 1
    release_emit $output METHODOLOGY_TIMING_54_DISPOSITION \
        REVIEWED_XILINX_XDMA_GENERATED_ASYNC_CLOCK_GROUP
    release_emit $output METHODOLOGY_TIMING_54_SOURCE $xdma_late_xdc
    release_emit $output METHODOLOGY_TIMING_54_SOURCE_SHA256 \
        $expected_xdma_xdc_sha
    release_emit $output ROUTE_UNROUTED_OR_ERROR_COUNT 0
    release_emit $output BITSTREAM_BYTES [file size $bitstream]
    release_emit $output BITSTREAM_SHA256 $bit_sha
    release_emit $output ROUTED_DCP_BYTES [file size $routed_dcp]
    release_emit $output ROUTED_DCP_SHA256 $dcp_sha
    release_emit $output SYNTHESIZED_DCP_SHA256 $expected_synth_sha
    release_emit $output GENERATED_XDMA_XCI_SHA256 $expected_xci_sha
    release_emit $output GENERATED_DESIGN_BD_SHA256 $expected_bd_sha
    close $output

    puts "CODEX_XDMA4X4_RELEASE_METADATA_OK output=$output_file"
    close_project
}

if {[llength $argv] != 1} {
    puts stderr "CODEX_XDMA4X4_RELEASE_METADATA_FAILED ERROR=expected one absolute output path"
    exit 2
}

if {[catch {collect_xdma4x4_release_metadata [lindex $argv 0]} result options]} {
    puts stderr "CODEX_XDMA4X4_RELEASE_METADATA_FAILED ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_design}
    catch {close_project}
    exit 1
}

exit 0
