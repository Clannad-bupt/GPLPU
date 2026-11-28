set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_file $work_root/build/synth_8smc/aiacc_u280.xpr
set report_dir $work_root/reports/impl_8smc
set artifact_dir $work_root/artifacts
set expected_part xcu280-fsvh2892-2L-e
set expected_num_smc 8
set expected_frequency_mhz 100
set expected_ieee_754 1
set expected_hbm_enabled_ports 8
set expected_xdma_channels 4
set expected_axil_bytes 65536
set expected_ctrl_base 0x80000000
set expected_fp_latency_map [dict create \
    floating_point_Add_FP16_L3_FPADD 2 \
    floating_point_Add_FP32_L3_FPADD 2 \
    floating_point_Add_FP32_L1_FP5TO1 1 \
    floating_point_Mul_FP16_L4_FPMUL 2 \
    floating_point_Mul_FP32_L4_FPMUL 2 \
    floating_point_Mul_FP32_L3_FP16MUL 2 \
]

set jobs 8
if {[info exists ::env(VIVADO_JOBS)]} {
    set jobs $::env(VIVADO_JOBS)
}
if {![string is integer -strict $jobs] || $jobs < 1} {
    error "VIVADO_JOBS must be a positive integer, got '$jobs'"
}

proc require_single_object {objects description} {
    if {[llength $objects] != 1} {
        error "Expected exactly one $description, got [llength $objects]"
    }
    return [lindex $objects 0]
}

proc require_completed_run {run_object expected_stage} {
    set run_name [get_property NAME $run_object]
    set progress [get_property PROGRESS $run_object]
    set status [get_property STATUS $run_object]
    if {$progress ne "100%"} {
        error "Run $run_name is incomplete: progress=$progress status='$status'"
    }
    if {![string match "${expected_stage} Complete!*" $status]} {
        error "Run $run_name did not complete $expected_stage: status='$status'"
    }
    set upper_status [string toupper $status]
    if {[string first "ERROR" $upper_status] >= 0 ||
        [string first "CANCEL" $upper_status] >= 0 ||
        [string first "FAIL" $upper_status] >= 0} {
        error "Run $run_name has a failure status: '$status'"
    }
}

proc run_needs_refresh {run_object} {
    if {[lsearch -exact [list_property $run_object] NEEDS_REFRESH] < 0} {
        return 0
    }
    set value [get_property NEEDS_REFRESH $run_object]
    return [expr {$value eq "1" || [string equal -nocase $value "true"]}]
}

proc timing_metric {metric run_object} {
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

proc fatal_drc_violations {} {
    set fatal {}
    foreach violation [get_drc_violations -quiet] {
        set severity [string toupper [get_property SEVERITY $violation]]
        if {$severity eq "ERROR" || $severity eq "CRITICAL WARNING"} {
            lappend fatal [format "%s(%s)" $violation $severity]
        }
    }
    return $fatal
}

proc write_text_file {path contents} {
    set handle [open $path w]
    puts -nonewline $handle $contents
    close $handle
}

proc read_text_file {path} {
    if {![file exists $path]} {
        error "Missing required file: $path"
    }
    set handle [open $path r]
    set contents [read $handle]
    close $handle
    return $contents
}

proc require_text_fragment {text fragment description} {
    if {[string first $fragment $text] < 0} {
        error "Missing $description: expected fragment '$fragment'"
    }
}

proc assert_pcie_smi_configuration {} {
    global work_root expected_xdma_channels expected_axil_bytes expected_ctrl_base

    set xdma_xci [file join $work_root build synth_8smc aiacc_u280.srcs sources_1 bd design_1 ip design_1_xdma_0_0 design_1_xdma_0_0.xci]
    set bd_file [file join $work_root build synth_8smc aiacc_u280.srcs sources_1 bd design_1 design_1.bd]
    set xdma_text [read_text_file $xdma_xci]
    foreach {fragment description} [list \
        "\"axilite_master_en\": \[ \{ \"value\": \"true\"" "XDMA AXI-Lite master enable" \
        "\"axilite_master_size\": \[ \{ \"value\": \"64\"" "XDMA User BAR size" \
        "\"axilite_master_scale\": \[ \{ \"value\": \"Kilobytes\"" "XDMA User BAR scale" \
        "\"pciebar2axibar_axil_master\": \[ \{ \"value\": \"0x80000000\"" "XDMA AXI-Lite translation" \
        "\"xdma_rnum_chnl\": \[ \{ \"value\": \"4\"" "XDMA H2C channel count" \
        "\"xdma_wnum_chnl\": \[ \{ \"value\": \"4\"" "XDMA C2H channel count" \
    ] {
        require_text_fragment $xdma_text $fragment $description
    }
    set bd_text [read_text_file $bd_file]
    require_text_fragment $bd_text {"offset": "0x80000000"} "M_AXI_LITE segment offset"
    require_text_fragment $bd_text {"range": "64K"} "M_AXI_LITE segment range"

    set bmc_text [read_text_file [file join $work_root src data_engine noc rtl include atcbmc300_config.vh]]
    if {![regexp {(?m)^`define[ \t]+ATCBMC300_SLV1_BASE_ADDR[ \t]+`ATCBMC300_ADDR_WIDTH'h8000_0000[ \t]*$} $bmc_text]} {
        error "BMC SLV1 base is not exactly 0x80000000"
    }
    set smi_top_text [read_text_file [file join $work_root src SMI smi_top.v]]
    if {![regexp {SMI_AXI_ADDR_BASE[ \t]*=[ \t]*32'h8000_0000} $smi_top_text]} {
        error "SMI_AXI_ADDR_BASE is not exactly 0x80000000"
    }
    set smi_regs_text [read_text_file [file join $work_root src SMI smi_ctrl_regs.v]]
    foreach {reg_name expected_offset} [list \
        ADDR_CFG 000 ADDR_INT 004 ADDR_SMC_ID 008 \
        ADDR_IQ_EN_0 010 ADDR_IQ_EN_1 014 ADDR_IQ_EN_2 018 ADDR_IQ_EN_3 01c \
        ADDR_SMI_IQ_START 020 ADDR_SMI_IQ_DONE 024 ADDR_RTL_VERSION 080] {
        set pattern [format {localparam[ \t]+%s[ \t]*=[ \t]*12'h%s} $reg_name $expected_offset]
        if {![regexp -nocase $pattern $smi_regs_text]} {
            error "SMI register map mismatch: $reg_name expected 0x$expected_offset"
        }
    }
    puts "CODEX_IMPL_XDMA_GATE_OK h2c=$expected_xdma_channels c2h=$expected_xdma_channels user_bar_bytes=$expected_axil_bytes axil_base=[format 0x%08x $expected_ctrl_base]"
    puts "CODEX_IMPL_SMI_MAP_GATE_OK cfg=0x000 int=0x004 smc_id=0x008 iq_en=0x010-0x01c start=0x020 done=0x024 rtl_version=0x080"
}

proc is_global_clock_buffer_ref {ref_name} {
    return [regexp {^BUFG(CE(_DIV)?|CTRL)?$} $ref_name]
}

proc assert_hbm_ref_clock_topology {stage} {
    set hbm_ref_pin [require_single_object \
        [get_pins -quiet u_hbm_0/inst/HBM_REF_CLK_0] \
        "implemented HBM reference-clock input pin"]

    set hbm_ref_segments [get_nets -quiet -segments -of_objects $hbm_ref_pin]
    if {[llength $hbm_ref_segments] == 0} {
        error "HBM reference-clock input has no connected net: $hbm_ref_pin"
    }

    # The leaf driver of the HBM reference-clock net must be one external
    # global buffer.  Inspecting leaf pins across all hierarchical net
    # segments avoids depending on an intermediate hierarchical net name.
    set driver_pins [get_pins -quiet -leaf -of_objects $hbm_ref_segments \
        -filter {DIRECTION == OUT}]
    set global_driver_pins {}
    set driver_descriptions {}
    foreach driver_pin $driver_pins {
        set driver_cells [get_cells -quiet -of_objects $driver_pin]
        if {[llength $driver_cells] != 1} {
            lappend driver_descriptions "${driver_pin}(parent_count=[llength $driver_cells])"
            continue
        }
        set driver_cell [lindex $driver_cells 0]
        set driver_ref [get_property REF_NAME $driver_cell]
        lappend driver_descriptions \
            "${driver_pin}(cell=[get_property NAME $driver_cell],ref=$driver_ref)"
        if {[is_global_clock_buffer_ref $driver_ref]} {
            lappend global_driver_pins $driver_pin
        }
    }
    if {[llength $global_driver_pins] != 1} {
        error "Expected exactly one external global-buffer driver for the HBM reference clock, got [llength $global_driver_pins]; drivers=[join $driver_descriptions {, }]"
    }

    set external_driver_pin [lindex $global_driver_pins 0]
    set external_driver_cell [require_single_object \
        [get_cells -quiet -of_objects $external_driver_pin] \
        "external HBM reference-clock buffer cell"]
    set external_driver_name [get_property NAME $external_driver_cell]
    set external_driver_ref [get_property REF_NAME $external_driver_cell]
    if {[string match "*u_hbm_0/*" $external_driver_name]} {
        error "HBM reference-clock global buffer is internal to hbm_0: $external_driver_name"
    }

    # A second BUFG on the sink side of this net recreates the previously
    # observed BUFG-to-BUFG cascade even if the generated IP hierarchy changes.
    set cascaded_buffer_sinks {}
    foreach sink_pin [get_pins -quiet -leaf -of_objects $hbm_ref_segments \
            -filter {DIRECTION == IN}] {
        set sink_cells [get_cells -quiet -of_objects $sink_pin]
        if {[llength $sink_cells] != 1} {
            continue
        }
        set sink_cell [lindex $sink_cells 0]
        if {[is_global_clock_buffer_ref [get_property REF_NAME $sink_cell]]} {
            lappend cascaded_buffer_sinks [get_property NAME $sink_cell]
        }
    }
    if {[llength $cascaded_buffer_sinks] > 0} {
        error "HBM reference clock still drives a cascaded global buffer: [join $cascaded_buffer_sinks {, }]"
    }

    # Keep a name-based defensive check for the known HBM generated hierarchy.
    # It catches an internal reference-clock BUFG even if it is separated from
    # the top-level reference-clock net by additional generated logic.
    set internal_hbm_ref_buffers {}
    foreach cell [get_cells -hierarchical -quiet -filter {REF_NAME =~ BUFG*}] {
        set cell_name [get_property NAME $cell]
        if {[string match "*u_hbm_0/*HBM_REF_CLK*" $cell_name]} {
            lappend internal_hbm_ref_buffers $cell_name
        }
    }
    if {[llength $internal_hbm_ref_buffers] > 0} {
        error "Internal HBM reference-clock global buffer(s) remain: [join $internal_hbm_ref_buffers {, }]"
    }

    # Vivado 2023.2 does not attach the propagated clock object to the
    # innermost generated HBM_REF_CLK_0 hierarchy pin in a synthesized DCP.
    # Query the external BUFG output first; retain the fixed clock-wizard name
    # as a deterministic fallback and still require exactly one clock.
    set hbm_ref_clocks [get_clocks -quiet -of_objects $external_driver_pin]
    if {[llength $hbm_ref_clocks] != 1} {
        set hbm_ref_clocks [get_clocks -quiet clk_out1_clk_wiz_hbm]
    }
    set hbm_ref_clock [require_single_object $hbm_ref_clocks \
        "clock driven by the external HBM reference-clock buffer"]
    set hbm_ref_period [get_property PERIOD $hbm_ref_clock]
    if {![string is double -strict $hbm_ref_period] ||
        [expr {abs(double($hbm_ref_period) - 10.0)}] > 0.001} {
        error "HBM reference-clock period mismatch: expected 10.000 ns, got '$hbm_ref_period'"
    }

    puts "CODEX_IMPL_HBM_TOPOLOGY_OK stage=$stage pin=$hbm_ref_pin driver=$external_driver_name driver_ref=$external_driver_ref clock=[get_property NAME $hbm_ref_clock] period=$hbm_ref_period internal_ref_bufs=0 cascaded_buf_sinks=0"
    return [dict create \
        pin $hbm_ref_pin \
        driver $external_driver_name \
        driver_ref $external_driver_ref \
        clock [get_property NAME $hbm_ref_clock] \
        period $hbm_ref_period]
}

proc cdc_severity_counts {report_text} {
    if {[string first "CDC Report" $report_text] < 0} {
        error "report_cdc returned text without a CDC Report section"
    }

    set counts [dict create Critical 0 Warning 0 Info 0]
    foreach line [split $report_text "\n"] {
        if {[regexp {^[[:space:]]*CDC-[0-9]+[[:space:]]+(Critical|Warning|Info)[[:space:]]+([0-9]+)[[:space:]]} \
                $line -> severity count]} {
            dict incr counts $severity $count
        }
    }
    return $counts
}

proc bus_skew_metrics {report_text} {
    if {[string first "Bus Skew Report" $report_text] < 0} {
        error "report_bus_skew returned text without a Bus Skew Report section"
    }

    set summary_rows 0
    set worst_slack ""
    set violations {}
    foreach line [split $report_text "\n"] {
        # In the summary table, long From/To expressions wrap onto preceding
        # lines and the numeric continuation line has exactly:
        # Corner Requirement Actual Slack.  Detailed path lines do not match
        # this four-field shape, so negative relative delays are not mistaken
        # for bus-skew violations.
        if {![regexp {^[[:space:]]*(Slow|Fast)[[:space:]]+([-+0-9.eE]+)[[:space:]]+([-+0-9.eE]+)[[:space:]]+([-+0-9.eE]+)[[:space:]]*$} \
                $line -> corner requirement_text actual_text slack_text]} {
            continue
        }
        if {![string is double -strict $requirement_text] ||
            ![string is double -strict $actual_text] ||
            ![string is double -strict $slack_text]} {
            continue
        }

        set requirement [expr {double($requirement_text)}]
        set actual [expr {double($actual_text)}]
        set slack [expr {double($slack_text)}]
        incr summary_rows
        if {$worst_slack eq "" || $slack < $worst_slack} {
            set worst_slack $slack
        }
        if {$slack < 0.0} {
            lappend violations \
                "corner=$corner requirement=$requirement actual=$actual slack=$slack"
        }
    }

    if {$summary_rows == 0} {
        error "No parseable set_bus_skew result rows were found; expected routed XPM/AXI bus-skew constraints"
    }

    set explicit_violations [regexp -all -nocase \
        {Slack[[:space:]]+\(VIOLATED\)} $report_text]
    return [dict create \
        summary_rows $summary_rows \
        worst_slack $worst_slack \
        violations $violations \
        explicit_violations $explicit_violations]
}

proc assert_project_configuration {sources} {
    global work_root expected_ieee_754 expected_hbm_enabled_ports
    global expected_fp_latency_map

    assert_pcie_smi_configuration

    set hbm_ip [require_single_object [get_ips -quiet hbm_0] "hbm_0 IP"]
    set ref_clk_bufg [get_property CONFIG.USER_DIS_REF_CLK_BUFG $hbm_ip]
    if {![string equal -nocase $ref_clk_bufg "true"]} {
        error "hbm_0 must have CONFIG.USER_DIS_REF_CLK_BUFG=true, got '$ref_clk_bufg'"
    }
    for {set hbm_port 0} {$hbm_port < 32} {incr hbm_port} {
        set port_property [format "CONFIG.USER_SAXI_%02d" $hbm_port]
        set port_value [get_property $port_property $hbm_ip]
        set port_expected [expr {$hbm_port < $expected_hbm_enabled_ports ? "true" : "false"}]
        if {![string equal -nocase $port_value $port_expected]} {
            error "hbm_0 port profile mismatch: $port_property=$port_value expected=$port_expected"
        }
    }
    puts "CODEX_IMPL_HBM_PROFILE_OK ports=$expected_hbm_enabled_ports ref_clk_bufg=external"

    set top_source_path [file normalize [file join $work_root fpga top.v]]
    set top_source_in_project 0
    foreach source_file [get_files -quiet -of_objects $sources] {
        if {[file normalize [get_property NAME $source_file]] eq $top_source_path} {
            set top_source_in_project 1
            break
        }
    }
    if {!$top_source_in_project} {
        error "Expected top-level RTL source is not in sources_1: $top_source_path"
    }
    if {![file exists $top_source_path] || [file size $top_source_path] <= 0} {
        error "Missing or empty top-level RTL source: $top_source_path"
    }
    set top_source_handle [open $top_source_path r]
    set top_source_text [read $top_source_handle]
    close $top_source_handle
    set ieee_literal [format "%d'b%d" 1 $expected_ieee_754]
    if {![regexp {[.]IEEE_754[[:space:]]*[(][[:space:]]*1'b1[[:space:]]*[)]} $top_source_text]} {
        error "Top-level RTL does not provide source evidence for .IEEE_754(1'b1): $top_source_path"
    }
    puts "CODEX_IMPL_IEEE754_SOURCE_OK value=$expected_ieee_754 literal=$ieee_literal source=$top_source_path"

    dict for {ip_name expected_latency} $expected_fp_latency_map {
        set fp_ip [require_single_object [get_ips -quiet $ip_name] "$ip_name IP"]
        set actual_latency [get_property CONFIG.C_Latency $fp_ip]
        if {$actual_latency ne "$expected_latency"} {
            error "$ip_name latency mismatch: expected $expected_latency, got '$actual_latency'"
        }
    }
    puts "CODEX_IMPL_FP_LATENCY_OK profile=2/2/1/2/2/2"
}

proc implementation_main {} {
    global work_root project_file report_dir artifact_dir
    global expected_part expected_num_smc expected_frequency_mhz jobs
    global expected_ieee_754 expected_hbm_enabled_ports expected_fp_latency_map

    set artifact_bit [file join $artifact_dir \
        aiacc_u280_8smc_100mhz.bit]
    set routed_dcp [file join $report_dir top_routed.dcp]
    set summary_file [file join $report_dir implementation_summary.txt]
    set cdc_report [file join $report_dir cdc_routed.rpt]
    set bus_skew_report [file join $report_dir bus_skew_routed.rpt]
    set debug_hub_hook [file join $work_root scripts connect_debug_hub.tcl]

    puts "CODEX_IMPL_BEGIN NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz"

    if {![file exists $project_file] || [file size $project_file] <= 0} {
        error "Missing or empty synthesized project: $project_file"
    }

    file delete -force $report_dir
    file mkdir $report_dir
    file mkdir $artifact_dir
    file delete -force $artifact_bit

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    set_param general.maxThreads $jobs
    open_project $project_file

    if {[get_property PART [current_project]] ne $expected_part} {
        error "Project part mismatch: expected $expected_part, got [get_property PART [current_project]]"
    }

    set sources [require_single_object [get_filesets -quiet sources_1] "sources_1 fileset"]
    set generic_value [get_property GENERIC $sources]
    if {![regexp {(^|[[:space:]])NUM_SMC=8($|[[:space:]])} $generic_value]} {
        error "Project is not configured for NUM_SMC=8: GENERIC='$generic_value'"
    }
    assert_project_configuration $sources

    set synth_run [require_single_object [get_runs -quiet synth_1] "synth_1 run"]
    require_completed_run $synth_run synth_design
    if {[run_needs_refresh $synth_run]} {
        error "synth_1 is marked NEEDS_REFRESH; rerun NUM_SMC=8 synthesis first"
    }

    # Fail fast before a multi-hour implementation if the linked synthesized
    # netlist still contains the HBM reference-clock cascade.  The same check
    # is repeated on the routed design below because implementation can clone,
    # absorb, or otherwise transform clocking cells.
    open_run $synth_run
    assert_hbm_ref_clock_topology SYNTHESIZED
    close_design

    set impl_run [require_single_object [get_runs -quiet impl_1] "impl_1 run"]
    if {![file exists $debug_hub_hook] || [file size $debug_hub_hook] <= 0} {
        error "Missing or empty debug-hub pre-opt hook: $debug_hub_hook"
    }
    set old_impl_status [get_property STATUS $impl_run]
    if {![string match "*Not started*" $old_impl_status]} {
        reset_run $impl_run
    }
    set_property strategy Performance_ExplorePostRoutePhysOpt $impl_run
    set_property STEPS.OPT_DESIGN.TCL.PRE $debug_hub_hook $impl_run
    puts "CODEX_IMPL_STRATEGY strategy=[get_property STRATEGY $impl_run]"
    puts "CODEX_IMPL_DEBUG_HUB_HOOK hook=[get_property STEPS.OPT_DESIGN.TCL.PRE $impl_run]"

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
    # Vivado classifies unknown/unrecognized synchronization topologies as
    # Critical.  Warning includes review-required but commonly intentional
    # structures such as clock-enable CDC and missing ASYNC_REG attributes;
    # keep those visible in the report without rejecting normal async CDC.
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
    set bus_skew_explicit_violations [dict get $bus_skew explicit_violations]
    if {[llength $bus_skew_violations] > 0 || $bus_skew_explicit_violations > 0} {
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

    set impl_directory [get_property DIRECTORY $impl_run]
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
    close $summary

    puts "CODEX_IMPL_OK NUM_SMC=$expected_num_smc FREQ_MHZ=$expected_frequency_mhz WNS=$wns TNS=$tns WHS=$whs THS=$ths DRC_FATAL=0 CDC_CRITICAL=$cdc_critical_count BUS_SKEW_WORST_SLACK=$bus_skew_worst_slack BIT_BYTES=$bit_bytes BIT=$artifact_bit"
    close_project
}

if {![info exists ::codex_impl_library_only]} {
    if {[catch {implementation_main} result options]} {
        puts stderr "CODEX_IMPL_FAILED NUM_SMC=8 ERROR=$result"
        if {[dict exists $options -errorinfo]} {
            puts stderr [dict get $options -errorinfo]
        }
        catch {close_project}
        exit 1
    }

    exit 0
}
