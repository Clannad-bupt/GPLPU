# Read-only release gate for the final U280 implementation.
#
# Usage:
#   vivado -mode batch -notrace \
#     -source scripts/collect_release_metadata.tcl \
#     -tclargs /absolute/path/to/release_metadata.env
#
# The output file contains only KEY=VALUE records.  The script does not save
# the project or modify the implementation run.

set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_file $work_root/build/synth_8smc/aiacc_u280.xpr
set expected_vivado 2023.2
set expected_part xcu280-fsvh2892-2L-e
set expected_board xilinx.com:au280:part0:1.1
set expected_top top
set expected_num_smc 8
set expected_ieee_754 1
set expected_period_ns 10.000
set expected_frequency_mhz 100
set expected_fp_clock_hz 100000000

set fp_latency_map [dict create \
    floating_point_Add_FP16_L3_FPADD 2 \
    floating_point_Add_FP32_L3_FPADD 2 \
    floating_point_Add_FP32_L1_FP5TO1 1 \
    floating_point_Mul_FP16_L4_FPMUL 2 \
    floating_point_Mul_FP32_L4_FPMUL 2 \
    floating_point_Mul_FP32_L3_FP16MUL 2 \
]

proc require_single {objects description} {
    if {[llength $objects] != 1} {
        error "Expected exactly one $description, got [llength $objects]"
    }
    return [lindex $objects 0]
}

proc assert_equal {description actual expected} {
    if {$actual ne $expected} {
        error "$description mismatch: expected '$expected', got '$actual'"
    }
}

proc assert_true_value {description value} {
    if {![string is true -strict [string tolower $value]]} {
        error "$description must be true, got '$value'"
    }
}

proc checked_value {value description} {
    if {[regexp {[\r\n]} $value]} {
        error "$description contains a newline and cannot be emitted as KEY=VALUE"
    }
    return $value
}

proc emit {handle key value} {
    if {![regexp {^[A-Z][A-Z0-9_]*$} $key]} {
        error "Invalid metadata key '$key'"
    }
    puts $handle "$key=[checked_value $value $key]"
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

proc implementation_complete {run_object} {
    set progress [get_property PROGRESS $run_object]
    set status [get_property STATUS $run_object]
    if {$progress ne "100%" || ![string match "write_bitstream Complete!*" $status]} {
        error "Implementation is incomplete: progress=$progress status='$status'"
    }
    if {[regexp -nocase {error|fail|cancel} $status]} {
        error "Implementation has a failure status: '$status'"
    }
}

proc assert_hbm_external_bufg {hbm_cell} {
    set hbm_name [get_property NAME $hbm_cell]
    set internal_ref_bufgs [get_cells -hier -quiet -filter \
        "NAME =~ ${hbm_name}/*HBM_REF_CLK_BUFG* && REF_NAME =~ BUFG*"]
    if {[llength $internal_ref_bufgs] != 0} {
        error "Internal HBM REF clock BUFG remains in implemented design: [join [lsort [get_property NAME $internal_ref_bufgs]] ,]"
    }

    set ref_pins [get_pins -quiet -of_objects $hbm_cell \
        -filter {REF_PIN_NAME == HBM_REF_CLK_0}]
    if {[llength $ref_pins] == 0} {
        set ref_pins [get_pins -hier -quiet */HBM_REF_CLK_0]
    }
    set ref_pin [require_single $ref_pins "implemented HBM_REF_CLK_0 pin"]

    set fanin_cells [all_fanin -flat -only_cells -to $ref_pin]
    set bufg_cells [filter $fanin_cells {REF_NAME =~ BUFG*}]
    if {[llength $bufg_cells] == 0} {
        error "HBM_REF_CLK_0 is not driven through an implemented external BUFG"
    }

    return [join [lsort [get_property NAME $bufg_cells]] ,]
}

proc collect_release_metadata {output_file} {
    global work_root project_file expected_vivado expected_part expected_board
    global expected_top expected_num_smc expected_ieee_754 expected_period_ns
    global expected_frequency_mhz expected_fp_clock_hz fp_latency_map

    if {$output_file eq ""} {
        error "An absolute metadata output path is required"
    }
    if {[file pathtype $output_file] ne "absolute"} {
        error "Metadata output path must be absolute: $output_file"
    }
    if {![file exists $project_file] || [file size $project_file] <= 0} {
        error "Missing or empty final project: $project_file"
    }

    set actual_vivado [version -short]
    assert_equal "Vivado version" $actual_vivado $expected_vivado

    set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
    open_project $project_file

    assert_equal "Project part" [get_property PART [current_project]] $expected_part
    assert_equal "Project board" [get_property BOARD_PART [current_project]] $expected_board

    set sources [require_single [get_filesets -quiet sources_1] "sources_1 fileset"]
    assert_equal "Top module" [get_property TOP $sources] $expected_top
    set generic_value [get_property GENERIC $sources]
    if {![regexp {(^|[[:space:]{}])NUM_SMC=8($|[[:space:]{}])} $generic_value]} {
        error "Project is not configured for NUM_SMC=8: GENERIC='$generic_value'"
    }
    if {[regexp {(^|[[:space:]{}])NUM_SMC=([^8[:space:]{}][^[:space:]{}]*)} $generic_value]} {
        error "Project contains a conflicting NUM_SMC generic: '$generic_value'"
    }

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
    if {![regexp {[.]IEEE_754[[:space:]]*[(][[:space:]]*1'b1[[:space:]]*[)]} \
        $top_source_text]} {
        error "Top-level RTL does not provide source evidence for .IEEE_754(1'b1)"
    }

    set impl_run [require_single [get_runs -quiet impl_1] "impl_1 run"]
    implementation_complete $impl_run
    if {[lsearch -exact [list_property $impl_run] NEEDS_REFRESH] >= 0 &&
        [string is true -strict [string tolower [get_property NEEDS_REFRESH $impl_run]]]} {
        error "impl_1 is marked NEEDS_REFRESH"
    }

    open_run $impl_run
    assert_equal "Implemented design" [get_property NAME [current_design]] $expected_top

    set aiacc_clock [require_single \
        [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0] \
        "AIACC system clock"]
    set clock_period [get_property PERIOD $aiacc_clock]
    if {![string is double -strict $clock_period] ||
        abs(double($clock_period) - double($expected_period_ns)) > 0.001} {
        error "AIACC clock period mismatch: expected $expected_period_ns ns, got '$clock_period'"
    }

    set hbm_ip [require_single [get_ips -quiet hbm_0] "hbm_0 IP"]
    assert_true_value "hbm_0 CONFIG.USER_DIS_REF_CLK_BUFG" \
        [get_property CONFIG.USER_DIS_REF_CLK_BUFG $hbm_ip]
    set hbm_clock_ip [require_single [get_ips -quiet clk_wiz_hbm] "clk_wiz_hbm IP"]
    set hbm_clock_mhz [get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $hbm_clock_ip]
    if {![string is double -strict $hbm_clock_mhz] ||
        abs(double($hbm_clock_mhz) - double($expected_frequency_mhz)) > 0.001} {
        error "clk_wiz_hbm output frequency mismatch: expected $expected_frequency_mhz MHz, got '$hbm_clock_mhz'"
    }

    set enabled_hbm_ports {}
    for {set index 0} {$index < 32} {incr index} {
        set port [format "%02d" $index]
        set property_name CONFIG.USER_SAXI_$port
        set enabled [string is true -strict \
            [string tolower [get_property $property_name $hbm_ip]]]
        if {$enabled} {
            lappend enabled_hbm_ports $port
        }
        set expected_enabled [expr {$index < 8}]
        if {$enabled != $expected_enabled} {
            error "HBM port profile mismatch: $property_name=$enabled expected=$expected_enabled"
        }
    }
    assert_equal "Enabled HBM AXI ports" [join $enabled_hbm_ports ,] \
        "00,01,02,03,04,05,06,07"

    set hbm_cells [get_cells -hier -quiet -filter {NAME =~ *u_hbm_0}]
    set hbm_cell [require_single $hbm_cells "implemented u_hbm_0 cell"]
    set hbm_bufgs [assert_hbm_external_bufg $hbm_cell]

    set fp_latency_records {}
    set fp_detail_records {}
    dict for {ip_name expected_latency} $fp_latency_map {
        set ip [require_single [get_ips -quiet $ip_name] "$ip_name IP"]
        set actual_latency [get_property CONFIG.C_Latency $ip]
        assert_equal "$ip_name latency" $actual_latency $expected_latency
        assert_equal "$ip_name OOC clock" \
            [get_property CONFIG.ACLK_INTF.FREQ_HZ $ip] "$expected_fp_clock_hz"
        lappend fp_latency_records "$ip_name:$actual_latency"
        lappend fp_detail_records [join [list \
            $ip_name \
            "latency=$actual_latency" \
            "operation=[get_property CONFIG.Operation_Type $ip]" \
            "a_precision=[get_property CONFIG.A_Precision_Type $ip]" \
            "result_precision=[get_property CONFIG.Result_Precision_Type $ip]" \
            "optimization=[get_property CONFIG.C_Optimization $ip]" \
            "mult_usage=[get_property CONFIG.C_Mult_Usage $ip]" \
        ] ,]
    }

    set wns [timing_metric WNS $impl_run]
    set tns [timing_metric TNS $impl_run]
    set whs [timing_metric WHS $impl_run]
    set ths [timing_metric THS $impl_run]
    foreach {metric value} [list WNS $wns TNS $tns WHS $whs THS $ths] {
        if {$value < 0.0} {
            error "Timing closure failed: $metric=$value"
        }
    }

    # Populate the in-memory DRC violation collection without writing a report.
    report_drc -quiet -return_string
    set drc_error 0
    set drc_critical 0
    set drc_warning 0
    foreach violation [get_drc_violations -quiet] {
        set severity [string toupper [get_property SEVERITY $violation]]
        switch -- $severity {
            ERROR {incr drc_error}
            "CRITICAL WARNING" {incr drc_critical}
            WARNING {incr drc_warning}
        }
    }
    if {$drc_error != 0 || $drc_critical != 0} {
        error "Fatal DRC violations remain: errors=$drc_error critical_warnings=$drc_critical"
    }

    file mkdir [file dirname $output_file]
    set output [open $output_file w]
    fconfigure $output -translation lf
    emit $output RELEASE_GATE PASS
    emit $output VIVADO_VERSION $actual_vivado
    emit $output PROJECT_FILE $project_file
    emit $output PART $expected_part
    emit $output BOARD_PART $expected_board
    emit $output TOP $expected_top
    emit $output NUM_SMC $expected_num_smc
    emit $output IEEE_754 $expected_ieee_754
    emit $output IEEE_754_SOURCE $top_source_path
    emit $output FREQUENCY_MHZ $expected_frequency_mhz
    emit $output CLOCK_NAME [get_property NAME $aiacc_clock]
    emit $output CLOCK_PERIOD_NS $clock_period
    emit $output HBM_REF_CLK_BUFG INTERNAL_DISABLED_EXTERNAL_PRESENT
    emit $output HBM_EXTERNAL_BUFG_CELLS $hbm_bufgs
    emit $output HBM_REF_CLOCK_MHZ $hbm_clock_mhz
    emit $output HBM_AXI_PORT_COUNT [llength $enabled_hbm_ports]
    emit $output HBM_AXI_PORTS [join $enabled_hbm_ports ,]
    emit $output HBM_CAPACITY_BYTES 2147483648
    emit $output FP_LATENCIES [join $fp_latency_records {;}]
    emit $output FP_CONFIGURATION [join $fp_detail_records {;}]
    emit $output IMPL_STATUS [get_property STATUS $impl_run]
    emit $output WNS $wns
    emit $output TNS $tns
    emit $output WHS $whs
    emit $output THS $ths
    emit $output DRC_ERROR_COUNT $drc_error
    emit $output DRC_CRITICAL_WARNING_COUNT $drc_critical
    emit $output DRC_WARNING_COUNT $drc_warning
    close $output

    puts "CODEX_RELEASE_METADATA_OK output=$output_file"
    close_project
}

if {[llength $argv] != 1} {
    puts stderr "CODEX_RELEASE_METADATA_FAILED ERROR=expected exactly one absolute output path"
    exit 2
}

if {[catch {collect_release_metadata [lindex $argv 0]} result options]} {
    puts stderr "CODEX_RELEASE_METADATA_FAILED ERROR=$result"
    if {[dict exists $options -errorinfo]} {
        puts stderr [dict get $options -errorinfo]
    }
    catch {close_project}
    exit 1
}

exit 0
