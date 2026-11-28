set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set part_name xcu280-fsvh2892-2L-e
set board_name xilinx.com:au280:part0:1.1

set num_smc 1
if {[info exists ::env(NUM_SMC)]} {
    set num_smc $::env(NUM_SMC)
}
if {![string is integer -strict $num_smc] || $num_smc ni {1 8}} {
    error "NUM_SMC must be exactly 1 or 8, got '$num_smc'"
}
set jobs 8
if {[info exists ::env(VIVADO_JOBS)]} {
    set jobs $::env(VIVADO_JOBS)
}
if {![string is integer -strict $jobs] || $jobs < 1} {
    error "VIVADO_JOBS must be a positive integer, got '$jobs'"
}

# The PCIe register path is only 32 bits wide.  Keep the three independently
# maintained control-address declarations aligned so the User BAR can reach
# the SMI register bank.  A previous 0x2_0000_0000 BMC declaration synthesized
# and routed cleanly but was unreachable at runtime and returned 0xffffffff.
proc read_text_file {path} {
    set handle [open $path r]
    set text [read $handle]
    close $handle
    return $text
}

set expected_ctrl_base 200000000
set bmc_config_path $work_root/src/data_engine/noc/rtl/include/atcbmc300_config.vh
set smi_top_path $work_root/src/SMI/smi_top.v
set smi_ctrl_regs_path $work_root/src/SMI/smi_ctrl_regs.v
set bd_tcl_path $work_root/fpga/bd/design_1.tcl

set active_slv1_bases {}
foreach line [split [read_text_file $bmc_config_path] "\n"] {
    set trimmed [string trim $line]
    if {[string match {//*} $trimmed]} {
        continue
    }
    if {[regexp {^`define[ \t]+ATCBMC300_SLV1_BASE_ADDR[ \t]+`ATCBMC300_ADDR_WIDTH'h([0-9A-Fa-f_]+)[ \t]*$} $trimmed -> value]} {
        lappend active_slv1_bases [string tolower [string map {_ {}} $value]]
    }
}
if {[llength $active_slv1_bases] != 1 || [lindex $active_slv1_bases 0] ne $expected_ctrl_base} {
    error "BMC SLV1 base mismatch: active=$active_slv1_bases expected=$expected_ctrl_base"
}

set smi_text [read_text_file $smi_top_path]
if {![regexp {localparam[ \t]+\[33:0\][ \t]+SMI_AXI_ADDR_BASE[ \t]*=[ \t]*34'h([0-9A-Fa-f_]+)} $smi_text -> smi_base]} {
    error "Could not find SMI_AXI_ADDR_BASE in $smi_top_path"
}
set smi_base [string tolower [string map {_ {}} $smi_base]]
if {$smi_base ne $expected_ctrl_base} {
    error "SMI AXI base mismatch: actual=$smi_base expected=$expected_ctrl_base"
}

# AIACC ISA v0.4.19 section 5.4.2.1 register offsets, plus the read-only
# implementation version extension.  Keep this list explicit so a source edit
# cannot silently move a software-visible SMI register.
set smi_ctrl_text [read_text_file $smi_ctrl_regs_path]
foreach {reg_name expected_offset} [list \
    ADDR_CFG 000 \
    ADDR_INT 004 \
    ADDR_SMC_ID 008 \
    ADDR_IQ_EN_0 010 \
    ADDR_IQ_EN_1 014 \
    ADDR_IQ_EN_2 018 \
    ADDR_IQ_EN_3 01c \
    ADDR_SMI_IQ_START 020 \
    ADDR_SMI_IQ_DONE 024 \
    ADDR_RTL_VERSION 080 \
] {
    set pattern [format {localparam[ \t]+%s[ \t]*=[ \t]*12'h([0-9A-Fa-f_]+)} $reg_name]
    if {![regexp $pattern $smi_ctrl_text -> actual_offset]} {
        error "Could not find SMI register $reg_name in $smi_ctrl_regs_path"
    }
    set actual_offset [string tolower [string map {_ {}} $actual_offset]]
    if {$actual_offset ne $expected_offset} {
        error "SMI register map mismatch: $reg_name=$actual_offset expected=$expected_offset"
    }
}
puts "CODEX_SMI_REG_MAP_OK cfg=0x000 int=0x004 smc_id=0x008 iq_en=0x010-0x01c start=0x020 done=0x024 rtl_version=0x080"

set bd_text [read_text_file $bd_tcl_path]
if {![regexp {assign_bd_address[ \t]+-offset[ \t]+0x([0-9A-Fa-f_]+)[^\n]*xdma_0/M_AXI_LITE} $bd_text -> bd_base]} {
    error "Could not find XDMA M_AXI_LITE address assignment in $bd_tcl_path"
}
set bd_base [string tolower [string map {_ {}} $bd_base]]
if {$bd_base ne $expected_ctrl_base} {
    error "XDMA M_AXI_LITE base mismatch: actual=$bd_base expected=$expected_ctrl_base"
}
puts "CODEX_CONTROL_ADDRESS_MAP_OK bmc=0x$expected_ctrl_base smi=0x$smi_base xdma_axil=0x$bd_base"

set build_name synth_${num_smc}smc
set project_dir $work_root/build/$build_name
set report_dir $work_root/reports/$build_name
file delete -force $project_dir
file delete -force $report_dir
file mkdir $project_dir
file mkdir $report_dir

set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
set_param general.maxThreads $jobs
if {[llength [get_parts -quiet $part_name]] != 1} {
    error "Missing target part $part_name"
}
if {[llength [get_board_parts -quiet $board_name]] != 1} {
    error "Missing target board $board_name"
}

create_project aiacc_u280 $project_dir -part $part_name -force
# 2023.2 默认综合策略 AutoIncrementalCheckpoint=true, verify_sources.py 的
# preflight 会因此拒收 xpr;  fresh 构建必须显式关掉增量综合检查点。
set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs synth_1]
set_property BOARD_PART $board_name [current_project]
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]

set xci_files [glob -nocomplain $work_root/fpga/ip/*/*.xci]
if {[llength $xci_files] != 11} {
    error "Expected 11 external XCI files, got [llength $xci_files]"
}
foreach xci $xci_files {
    import_ip -files $xci
}
set external_ip_objects [get_ips]
if {[llength $external_ip_objects] != 11} {
    error "Expected 11 imported external IP objects, got [llength $external_ip_objects]"
}

source $work_root/scripts/config_fp_latency.tcl

set hbm_ip [get_ips hbm_0]
if {[llength $hbm_ip] != 1} {
    error "Expected exactly one hbm_0 IP, got [llength $hbm_ip]"
}
set_property CONFIG.USER_DIS_REF_CLK_BUFG true $hbm_ip
if {![string equal -nocase \
        [get_property CONFIG.USER_DIS_REF_CLK_BUFG $hbm_ip] "true"]} {
    error "hbm_0 must disable its internal REF clock BUFG when driven by clk_wiz_hbm"
}
# 8GB dual-stack profile: 2 stacks x 4GB, 33-bit global AXI address,
# SAXI_00..03 on stack0 + SAXI_16..19 on stack1, global switch on both stacks.
# Verified by scripts/hbm_2stack_probe.tcl (PROBE_OK, ports dumped).
# stack1 MMCM 参数须显式镜像 stack0 的 GUI 计算集 (两栈共享同一 100MHz 参考/450MHz
# AXI 时钟, stack0 该组值已被 0915 板测 <4G 全绿实证)。batch set_property
# USER_HBM_STACK 2 不触发 xgui 派生计算, stack1 曾因此停在出厂默认 FBDIV_1=5
# (VCO=100MHz*5=500MHz, 低于 PLL 2-4GHz 锁定下限) → stack1 PHY 死、SAXI_16..19
# 无响应、≥4G host DMA 全超时。详见《8G镜像host通路排查结论-构建侧.md》。
foreach {prop val} [list \
    USER_HBM_STACK        2 \
    USER_AXI_ADDR_SIZE    33 \
    USER_SAXI_04          false \
    USER_SAXI_05          false \
    USER_SAXI_06          false \
    USER_SAXI_07          false \
    USER_SAXI_16          true \
    USER_SAXI_17          true \
    USER_SAXI_18          true \
    USER_SAXI_19          true \
    USER_SWITCH_ENABLE_01 TRUE \
    USER_HBM_FBDIV_1               36 \
    USER_HBM_CP_1                  6 \
    USER_HBM_RES_1                 10 \
    USER_HBM_LOCK_REF_DLY_1        31 \
    USER_HBM_LOCK_FB_DLY_1         31 \
    USER_HBM_HEX_FBDIV_CLKOUTDIV_1 0x00000902 \
    USER_HBM_HEX_CP_RES_1          0x0000A600 \
    USER_HBM_HEX_LOCK_FB_REF_DLY_1 0x00001f1f \
] {
    set_property CONFIG.$prop $val $hbm_ip
    if {[get_property CONFIG.$prop $hbm_ip] ne $val} {
        error "hbm_0 CONFIG.$prop stuck at [get_property CONFIG.$prop $hbm_ip], expected $val"
    }
}
# 防脱钩: 两栈时钟参数必须逐项一致 (含本来就正确的 CLKOUTDIV/LOCK_CNT)。
# 若此处报错, 说明 stack0 的 GUI 派生参数被改过 (如换了参考时钟), 需重算并同步本表。
foreach {p1 p0} [list \
    USER_HBM_FBDIV_1               USER_HBM_FBDIV_0 \
    USER_HBM_CP_1                  USER_HBM_CP_0 \
    USER_HBM_RES_1                 USER_HBM_RES_0 \
    USER_HBM_LOCK_REF_DLY_1        USER_HBM_LOCK_REF_DLY_0 \
    USER_HBM_LOCK_FB_DLY_1         USER_HBM_LOCK_FB_DLY_0 \
    USER_HBM_CLKOUTDIV_1           USER_HBM_CLKOUTDIV_0 \
    USER_HBM_LOCK_CNT_1            USER_HBM_LOCK_CNT_0 \
    USER_HBM_HEX_FBDIV_CLKOUTDIV_1 USER_HBM_HEX_FBDIV_CLKOUTDIV_0 \
    USER_HBM_HEX_CP_RES_1          USER_HBM_HEX_CP_RES_0 \
    USER_HBM_HEX_LOCK_FB_REF_DLY_1 USER_HBM_HEX_LOCK_FB_REF_DLY_0 \
] {
    set v1 [get_property CONFIG.$p1 $hbm_ip]
    set v0 [get_property CONFIG.$p0 $hbm_ip]
    if {![string equal -nocase $v1 $v0]} {
        error "hbm_0 stack1 clock param $p1=$v1 diverges from stack0 $p0=$v0; re-mirror the GUI-derived set (see 8G镜像host通路排查结论-构建侧.md)"
    }
}
if {[get_property CONFIG.USER_MEMORY_DISPLAY $hbm_ip] ne "8192"} {
    error "hbm_0 must expose 8192 MB after dual-stack switch, got [get_property CONFIG.USER_MEMORY_DISPLAY $hbm_ip]"
}
set hbm_port_enabled [list 0 1 2 3 16 17 18 19]
for {set hbm_port 0} {$hbm_port < 32} {incr hbm_port} {
    set hbm_port_property [format "CONFIG.USER_SAXI_%02d" $hbm_port]
    set hbm_port_value [get_property $hbm_port_property $hbm_ip]
    set hbm_port_expected [expr {$hbm_port in $hbm_port_enabled ? "true" : "false"}]
    if {![string equal -nocase $hbm_port_value $hbm_port_expected]} {
        error "hbm_0 port profile mismatch: $hbm_port_property=$hbm_port_value expected=$hbm_port_expected"
    }
}
puts "CODEX_HBM_PROFILE_OK stacks=2 ports=8(saxi00-03,16-19) port_window_bytes=1073741824 total_bytes=8589934592 ref_clk_bufg=external"

set ooc_clock_hz 100000000
set dwc [get_ips axi_dwidth_converter_0]
set_property -dict [list \
    CONFIG.SI_CLK.FREQ_HZ $ooc_clock_hz \
    CONFIG.MI_CLK.FREQ_HZ $ooc_clock_hz \
    CONFIG.ADDR_WIDTH 33 \
] $dwc
if {[get_property CONFIG.SI_ID_WIDTH $dwc] ne "12"} {
    error "axi_dwidth_converter_0 SI_ID_WIDTH must be 12"
}
if {[get_property CONFIG.ADDR_WIDTH $dwc] ne "33"} {
    error "axi_dwidth_converter_0 ADDR_WIDTH must be 33 for 8GB HBM"
}
set protocol_ip [get_ips axi_protocol_converter_hbm]
# 顺序敏感: 先设 CLK.FREQ_HZ(仅 xci=32 导入态可写), 再设 ADDR_WIDTH=33。
# (xci 直接预置 33 的导入态下 CLK.FREQ_HZ 会被 IP 锁为只读 — 2026-09-15 实测)
set_property CONFIG.CLK.FREQ_HZ $ooc_clock_hz $protocol_ip
set_property CONFIG.ADDR_WIDTH 33 $protocol_ip
if {[get_property CONFIG.SI_PROTOCOL $protocol_ip] ne "AXI4" ||
    [get_property CONFIG.MI_PROTOCOL $protocol_ip] ne "AXI3" ||
    [get_property CONFIG.TRANSLATION_MODE $protocol_ip] ne "2"} {
    error "axi_protocol_converter_hbm configuration mismatch"
}
if {[get_property CONFIG.ADDR_WIDTH $protocol_ip] ne "33"} {
    error "axi_protocol_converter_hbm ADDR_WIDTH must be 33 for 8GB HBM"
}
foreach {obj prop} [list \
    $dwc CONFIG.SI_CLK.FREQ_HZ \
    $dwc CONFIG.MI_CLK.FREQ_HZ \
    $protocol_ip CONFIG.CLK.FREQ_HZ \
] {
    if {[get_property $prop $obj] ne "$ooc_clock_hz"} {
        error "Failed to set $prop on [get_property NAME $obj]"
    }
}

# Block Memory Generator emits a fixed 20 ns OOC constraint that cannot be
# changed through its public CONFIG properties.  Disable cache only for this
# IP, then rewrite its freshly generated OOC XDC to the system's 10 ns period.
set bank_ip [get_ips -quiet bank_sram_xilinx]
if {[llength $bank_ip] != 1} {
    error "Expected exactly one bank_sram_xilinx IP, got [llength $bank_ip]"
}
config_ip_cache -disable_for_ip $bank_ip
set bank_cache_disabled [config_ip_cache -is_ip_disabled $bank_ip]
if {![string is true -strict $bank_cache_disabled]} {
    error "Failed to disable the IP cache for bank_sram_xilinx"
}

source $work_root/fpga/bd/design_1.tcl
set bd_file [get_files design_1.bd]
validate_bd_design
save_bd_design
generate_target all $bd_file
set wrapper_files [make_wrapper -files $bd_file -top]
add_files -norecurse $wrapper_files

proc parse_filelist {filelist source_var include_var} {
    upvar 1 $source_var source_files
    upvar 1 $include_var include_dirs

    set normalized_filelist [file normalize $filelist]
    set base_dir [file dirname $normalized_filelist]
    set handle [open $normalized_filelist r]
    while {[gets $handle line] >= 0} {
        regsub {//.*$} $line {} line
        set line [string trim $line]
        if {$line eq ""} {
            continue
        }
        if {[string match "-F *" $line]} {
            set nested [string trim [string range $line 2 end]]
            parse_filelist [file join $base_dir $nested] source_files include_dirs
        } elseif {[string match "+incdir+*" $line]} {
            set include_path [string range $line 8 end]
            lappend include_dirs [file normalize [file join $base_dir $include_path]]
        } else {
            lappend source_files [file normalize [file join $base_dir $line]]
        }
    }
    close $handle
}

set source_files {}
set include_dirs {}
parse_filelist $work_root/src/full_system_all.f source_files include_dirs

proc unique_preserve_order {items} {
    set seen [dict create]
    set result {}
    foreach item $items {
        if {![dict exists $seen $item]} {
            dict set seen $item 1
            lappend result $item
        }
    }
    return $result
}

set source_files [unique_preserve_order $source_files]
set include_dirs [lsort -unique $include_dirs]

foreach source_file $source_files {
    if {![file exists $source_file]} {
        error "Missing RTL source $source_file"
    }
}

set_property include_dirs $include_dirs [get_filesets sources_1]
set fp_defines [list \
    USE_XILINX_FPADD \
    USE_XILINX_FPMUL \
    USE_XILINX_FP16MUL \
    USE_XILINX_FP5TO1 \
    USE_XILINX_FP8TO1 \
    USE_RTOVR_SPARSE_MASK \
    USE_XILINX_UR_BRAM \
]
set_property verilog_define $fp_defines [get_filesets sources_1]

read_verilog -sv $source_files
read_verilog -sv $work_root/fpga/hbm_axi_path.v
read_verilog -sv $work_root/fpga/top.v
add_files -fileset constrs_1 $work_root/fpga/xilinx_au280_board.xdc

set_property top top [get_filesets sources_1]
set_property generic [list NUM_SMC=$num_smc] [get_filesets sources_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

generate_target all $external_ip_objects

set bank_ooc_xdc [get_files -all -quiet -of_objects $bank_ip \
    -filter {NAME =~ *bank_sram_xilinx_ooc.xdc}]
if {[llength $bank_ooc_xdc] != 1} {
    error "Expected one generated bank_sram_xilinx OOC XDC, got [llength $bank_ooc_xdc]"
}
set bank_ooc_path [get_property NAME $bank_ooc_xdc]
set bank_ooc_handle [open $bank_ooc_path w]
puts $bank_ooc_handle {create_clock -name TS_CLKA -period 10.000 [get_ports clka]}
puts $bank_ooc_handle {create_clock -name TS_CLKB -period 10.000 [get_ports clkb]}
close $bank_ooc_handle
set_property PROCESSING_ORDER EARLY $bank_ooc_xdc

set bank_ooc_handle [open $bank_ooc_path r]
set bank_ooc_contents [read $bank_ooc_handle]
close $bank_ooc_handle
if {[regexp -all -- {-period[[:space:]]+10\.000} $bank_ooc_contents] != 2 ||
    [regexp -- {-period[[:space:]]+20(\.0+)?} $bank_ooc_contents]} {
    error "Failed to rewrite bank_sram_xilinx OOC clocks to 10 ns: $bank_ooc_path"
}
puts "CODEX_BANK_OOC_XDC_PATCHED path=$bank_ooc_path cache_disabled=$bank_cache_disabled"

report_ip_status

foreach external_ip $external_ip_objects {
    create_ip_run $external_ip
}
create_ip_run $bd_file
set ip_runs [get_runs -quiet *_synth_1]
if {[llength $ip_runs] > 0} {
    launch_runs $ip_runs -jobs $jobs
    foreach ip_run $ip_runs {
        wait_on_run $ip_run
        set ip_progress [get_property PROGRESS $ip_run]
        set ip_status [get_property STATUS $ip_run]
        set ip_status_lower [string tolower $ip_status]
        set ip_done [expr {
            [string match "*complete*" $ip_status_lower] ||
            [string match "*cached ip results*" $ip_status_lower]
        }]
        set ip_failed [regexp {error|fail|cancel} $ip_status_lower]
        if {$ip_progress ne "100%" || !$ip_done || $ip_failed} {
            error "IP synthesis failed: $ip_run progress=$ip_progress status=$ip_status"
        }
    }
}

proc assert_ooc_period {run_name port_name expected_period} {
    set run_obj [get_runs -quiet $run_name]
    if {[llength $run_obj] != 1} {
        error "Expected one OOC run named $run_name, got [llength $run_obj]"
    }
    open_run $run_obj
    set port_obj [get_ports -quiet $port_name]
    set clocks [get_clocks -quiet -of_objects $port_obj]
    if {[llength $clocks] == 0} {
        error "$run_name: no clock found on $port_name"
    }
    foreach clk $clocks {
        set period [get_property PERIOD $clk]
        if {[expr {abs(double($period) - double($expected_period))}] > 0.001} {
            error "$run_name/$port_name: period=$period, expected=$expected_period"
        }
    }
    puts "CODEX_OOC_CLOCK_OK run=$run_name port=$port_name period=$expected_period"
    close_design
}

foreach fp_ip_name [dict keys $fp_latency_map] {
    assert_ooc_period ${fp_ip_name}_synth_1 aclk 10.000
}
assert_ooc_period axi_dwidth_converter_0_synth_1 s_axi_aclk 10.000
assert_ooc_period axi_protocol_converter_hbm_synth_1 aclk 10.000
assert_ooc_period bank_sram_xilinx_synth_1 clka 10.000

launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
set synth_run [get_runs synth_1]
set synth_progress [get_property PROGRESS $synth_run]
set synth_status [get_property STATUS $synth_run]
set synth_status_lower [string tolower $synth_status]
set synth_done [expr {
    [string match "*complete*" $synth_status_lower] ||
    [string match "*cached ip results*" $synth_status_lower]
}]
set synth_failed [regexp {error|fail|cancel} $synth_status_lower]
if {$synth_progress ne "100%" || !$synth_done || $synth_failed} {
    error "Top synthesis failed: progress=$synth_progress status=$synth_status"
}

open_run synth_1
report_utilization -hierarchical -file $report_dir/utilization_hierarchical.rpt
report_timing_summary -report_unconstrained -check_timing_verbose \
    -file $report_dir/timing_summary_synth.rpt
report_clock_interaction -file $report_dir/clock_interaction_synth.rpt
report_clock_utilization -file $report_dir/clock_utilization_synth.rpt
report_cdc -file $report_dir/cdc_synth.rpt
report_drc -file $report_dir/drc_synth.rpt
report_methodology -file $report_dir/methodology_synth.rpt
write_checkpoint -force $report_dir/top_synth.dcp

puts "CODEX_SYNTH_OK NUM_SMC=$num_smc"
close_project
exit 0
