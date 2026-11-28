set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_file $work_root/build/synth_8smc/aiacc_u280.xpr
set report_dir $work_root/reports/synth_8smc
set expected_part xcu280-fsvh2892-2L-e
set expected_ctrl_base 0x80000000
set expected_xdma_channels 4
set expected_axil_bytes 65536
set expected_ram64m8 5860

proc read_text_file {path} {
    if {![file exists $path]} {
        error "Missing required file: $path"
    }
    set handle [open $path r]
    set text [read $handle]
    close $handle
    return $text
}

proc require_text_fragment {text fragment description} {
    if {[string first $fragment $text] < 0} {
        error "Missing $description: expected fragment '$fragment'"
    }
}

proc write_text_file {path contents} {
    set handle [open $path w]
    puts -nonewline $handle $contents
    close $handle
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
    set rows 0
    set worst ""
    set violations {}
    foreach line [split $report_text "\n"] {
        if {![regexp {^[[:space:]]*(Slow|Fast)[[:space:]]+([-+0-9.eE]+)[[:space:]]+([-+0-9.eE]+)[[:space:]]+([-+0-9.eE]+)[[:space:]]*$} \
                $line -> corner requirement actual slack_text]} {
            continue
        }
        if {![string is double -strict $slack_text]} {
            continue
        }
        set slack [expr {double($slack_text)}]
        incr rows
        if {$worst eq "" || $slack < $worst} {
            set worst $slack
        }
        if {$slack < 0.0} {
            lappend violations "corner=$corner slack=$slack"
        }
    }
    if {$rows == 0} {
        error "No parseable set_bus_skew result rows were found"
    }
    set explicit [regexp -all -nocase {Slack[[:space:]]+\(VIOLATED\)} $report_text]
    return [dict create rows $rows worst $worst violations $violations explicit $explicit]
}

proc assert_source_and_generated_configuration {} {
    global work_root expected_ctrl_base expected_xdma_channels expected_axil_bytes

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
    puts "CODEX_SYNTH_XDMA_GATE_OK h2c=$expected_xdma_channels c2h=$expected_xdma_channels user_bar_bytes=$expected_axil_bytes axil_base=[format 0x%08x $expected_ctrl_base]"
    puts "CODEX_SYNTH_SMI_MAP_GATE_OK cfg=0x000 int=0x004 smc_id=0x008 iq_en=0x010-0x01c start=0x020 done=0x024 rtl_version=0x080"
}

proc assert_synth_hbm_topology {} {
    set hbm_pin [get_pins -quiet u_hbm_0/inst/HBM_REF_CLK_0]
    if {[llength $hbm_pin] != 1} {
        error "Expected one synthesized HBM reference-clock pin, got [llength $hbm_pin]"
    }
    set segments [get_nets -quiet -segments -of_objects $hbm_pin]
    set global_drivers {}
    foreach pin [get_pins -quiet -leaf -of_objects $segments -filter {DIRECTION == OUT}] {
        set cells [get_cells -quiet -of_objects $pin]
        if {[llength $cells] == 1 && [regexp {^BUFG(CE(_DIV)?|CTRL)?$} [get_property REF_NAME [lindex $cells 0]]]} {
            lappend global_drivers $pin
        }
    }
    if {[llength $global_drivers] != 1} {
        error "Expected exactly one external global-buffer HBM ref-clock driver, got [llength $global_drivers]"
    }
    set internal {}
    foreach cell [get_cells -hierarchical -quiet -filter {REF_NAME =~ BUFG*}] {
        if {[string match "*u_hbm_0/*HBM_REF_CLK*" [get_property NAME $cell]]} {
            lappend internal [get_property NAME $cell]
        }
    }
    if {[llength $internal] != 0} {
        error "Internal HBM reference-clock BUFG remains: $internal"
    }
    puts "CODEX_SYNTH_HBM_TOPOLOGY_OK external_global_driver=[lindex $global_drivers 0] internal_ref_bufs=0"
}

proc finalize_synth_8smc {} {
    global project_file report_dir expected_part expected_ram64m8

    if {![file exists $project_file] || [file size $project_file] <= 0} {
        error "Missing or empty synthesized project: $project_file"
    }

    file mkdir $report_dir
    open_project $project_file

    assert_source_and_generated_configuration

    if {[get_property PART [current_project]] ne $expected_part} {
        error "Project part mismatch: expected $expected_part, got [get_property PART [current_project]]"
    }

    set sources [get_filesets -quiet sources_1]
    if {[llength $sources] != 1} {
        error "Expected exactly one sources_1 fileset, got [llength $sources]"
    }
    set generic_value [get_property GENERIC [lindex $sources 0]]
    if {![regexp {(^|[[:space:]])NUM_SMC=8($|[[:space:]])} $generic_value]} {
        error "Project is not configured for NUM_SMC=8: GENERIC='$generic_value'"
    }

    set synth_run [get_runs -quiet synth_1]
    if {[llength $synth_run] != 1} {
        error "Expected exactly one synth_1 run, got [llength $synth_run]"
    }
    set synth_run [lindex $synth_run 0]
    set progress [get_property PROGRESS $synth_run]
    set status [get_property STATUS $synth_run]
    if {$progress ne "100%" || ![string match "synth_design Complete!*" $status]} {
        error "synth_1 is incomplete: progress=$progress status='$status'"
    }

    open_run $synth_run
    assert_synth_hbm_topology

    set ram64m8_count [llength [get_cells -hierarchical -quiet -filter {REF_NAME == RAM64M8}]]
    if {$ram64m8_count != $expected_ram64m8} {
        error "RAM64M8 count mismatch: expected $expected_ram64m8, got $ram64m8_count"
    }
    puts "CODEX_SYNTH_RESOURCE_GATE_OK RAM64M8=$ram64m8_count"

    report_utilization -hierarchical \
        -file [file join $report_dir utilization_hierarchical.rpt]
    report_timing_summary -delay_type min_max -max_paths 100 \
        -report_unconstrained -check_timing_verbose \
        -file [file join $report_dir timing_summary_synth.rpt]
    report_clock_interaction \
        -file [file join $report_dir clock_interaction_synth.rpt]
    report_clock_utilization \
        -file [file join $report_dir clock_utilization_synth.rpt]
    set cdc_report [file join $report_dir cdc_synth.rpt]
    set cdc_text [report_cdc -details -return_string]
    write_text_file $cdc_report $cdc_text
    set cdc_counts [cdc_severity_counts $cdc_text]
    if {[dict get $cdc_counts Critical] != 0} {
        error "Synthesized CDC gate failed: critical=[dict get $cdc_counts Critical]"
    }
    puts "CODEX_SYNTH_CDC_GATE_OK critical=0 warning=[dict get $cdc_counts Warning] info=[dict get $cdc_counts Info]"
    report_drc -file [file join $report_dir drc_synth.rpt]
    set fatal_drc [fatal_drc_violations]
    if {[llength $fatal_drc] != 0} {
        error "Synthesized DRC gate failed: [join $fatal_drc {, }]"
    }
    puts "CODEX_SYNTH_DRC_GATE_OK fatal=0"

    set methodology_report [file join $report_dir methodology_synth.rpt]
    report_methodology -file $methodology_report
    set methodology_text [read_text_file $methodology_report]
    if {![regexp {\| TIMING-17[[:space:]]+\| Critical Warning[[:space:]]+\|[^\n]+\|[[:space:]]+403[[:space:]]+\|} $methodology_text] ||
        ![regexp {\| TIMING-54[[:space:]]+\| Critical Warning[[:space:]]+\|[^\n]+\|[[:space:]]+1[[:space:]]+\|} $methodology_text]} {
        error "Expected reviewed synthesized methodology profile TIMING-17=403 and TIMING-54=1"
    }
    set methodology_critical_rules [regexp -all -line {^\| [A-Z0-9-]+[[:space:]]+\| Critical Warning} $methodology_text]
    if {$methodology_critical_rules != 2} {
        error "Unexpected synthesized methodology Critical Warning rules: count=$methodology_critical_rules"
    }
    set timing17_details [regexp -all -line {^TIMING-17#[0-9]+ Critical Warning$} $methodology_text]
    set timing17_hbm_c [regexp -all {The clock pin u_hbm_0/[^\n]+/C is not reached by a timing clock} $methodology_text]
    set timing17_hbm_clk [regexp -all {The clock pin u_hbm_0/[^\n]+/CLK is not reached by a timing clock} $methodology_text]
    if {$timing17_details != 403 || $timing17_hbm_c != 387 || $timing17_hbm_clk != 16} {
        error "TIMING-17 provenance mismatch: details=$timing17_details hbm_C=$timing17_hbm_c hbm_CLK=$timing17_hbm_clk"
    }
    puts "CODEX_SYNTH_METHODOLOGY_GATE_OK reviewed_TIMING_17=403 source=HBM_XSDB hbm_C=387 hbm_CLK=16 reviewed_TIMING_54=1 source=XDMA"

    set bus_skew_report [file join $report_dir bus_skew_synth.rpt]
    set bus_skew_text [report_bus_skew -delay_type min_max -sort_by_slack -return_string]
    write_text_file $bus_skew_report $bus_skew_text
    set bus_skew [bus_skew_metrics $bus_skew_text]
    if {[llength [dict get $bus_skew violations]] != 0 || [dict get $bus_skew explicit] != 0} {
        error "Synthesized bus-skew gate failed: [dict get $bus_skew violations]"
    }
    puts "CODEX_SYNTH_BUS_SKEW_GATE_OK rows=[dict get $bus_skew rows] worst_slack=[dict get $bus_skew worst]"

    set setup_paths [get_timing_paths -quiet -delay_type max -max_paths 1]
    if {[llength $setup_paths] != 1} {
        error "Expected one worst setup timing path, got [llength $setup_paths]"
    }
    set wns [get_property SLACK [lindex $setup_paths 0]]
    if {![string is double -strict $wns] || $wns < 0.0} {
        error "Synthesized setup timing gate failed: WNS=$wns"
    }
    set failing_setup [get_timing_paths -quiet -delay_type max -slack_lesser_than 0 -max_paths 1]
    if {[llength $failing_setup] != 0} {
        error "Synthesized setup timing has a negative-slack path"
    }
    puts "CODEX_SYNTH_TIMING_GATE_OK WNS=$wns TNS=0"
    write_checkpoint -force [file join $report_dir top_synth.dcp]

    puts "CODEX_SYNTH_FINALIZE_OK NUM_SMC=8 XDMA_H2C=4 XDMA_C2H=4 USER_BAR_BYTES=65536 AXIL_BASE=0x80000000 RAM64M8=$ram64m8_count WNS=$wns DRC_FATAL=0 CDC_CRITICAL=0 BUS_SKEW_WORST=[dict get $bus_skew worst]"
    close_project
}

if {[catch {finalize_synth_8smc} result options]} {
    puts stderr "CODEX_SYNTH_FINALIZE_FAILED NUM_SMC=8 ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_project}
    exit 1
}

exit 0
