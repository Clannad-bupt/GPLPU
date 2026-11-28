# insert_ila.tcl — 在副本工程上下文内给量产综合结果插 ILA，输出 top_ila.dcp
#
# 工程模式（默认）：open_project 副本工程 → open_run synth_1（IP 黑盒由工程解析，
#                   HBM 在 link 后自动插入 dbg_hub）→ 插 ILA → source 原工程
#                   connect_debug_hub.tcl（逐字节复用）→ 写 top_ila.dcp
# 演练模式（U280_REHEARSE=1）：退回 standalone open_checkpoint pre_ctrlfix DCP，
#                   跳过 dbg_hub hook（该 DCP 无约束/无 dbg_hub），时钟取根网 bmc_aclk。
#
# 用法:
#   vivado -mode batch -source insert_ila.tcl -tclargs [probe_spec.tcl]
# 前置: copyproj 阶段已把工程拷到 $dbg::proj_dir
# 失败行为: 任何探针解析不到默认直接 error（U280_ALLOW_MISSING=1 可放宽为跳过）

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
source $script_dir/resolve_probes.tcl

set spec_file [file join $script_dir probe_spec.tcl]
if {[llength $argv] >= 1} { set spec_file [lindex $argv 0] }
source $spec_file
if {![info exists ::probe_spec] || [llength $::probe_spec] == 0} {
    error "probe_spec.tcl did not define a non-empty ::probe_spec list"
}

set rehearse [expr {[info exists ::env(U280_REHEARSE)] && $::env(U280_REHEARSE)}]

if {$rehearse} {
    file mkdir $dbg::orig_dcp_dir
    if {![file exists $dbg::orig_dcp]} {
        error "Local DCP copy missing: $dbg::orig_dcp"
    }
    puts "DBG_INSERT_BEGIN(rehearsal) dcp=$dbg::orig_dcp depth=$dbg::ila_depth"
    open_checkpoint $dbg::orig_dcp
} else {
    if {![file exists $dbg::proj_xpr]} {
        error "Project copy missing: $dbg::proj_xpr (run copyproj stage first)"
    }
    puts "DBG_INSERT_BEGIN(project) xpr=$dbg::proj_xpr depth=$dbg::ila_depth"
    open_project $dbg::proj_xpr
    set synth_run [get_runs -quiet synth_1]
    if {[llength $synth_run] != 1} {
        error "Expected exactly one synth_1 run, got [llength $synth_run]"
    }
    # 不重综合：直接打开已完成的综合结果（IP 黑盒在工程上下文中解析）
    open_run $synth_run
}
dbg::check_opened_design top

# ---- 解析全部探针（必须在插 ILA 之前：先把 39 个点全验活）----
set ::dbg_resolved [dict create]
lassign [rp::resolve_all $::probe_spec] ok_list missing_list
if {[llength $missing_list] > 0} {
    if {[info exists ::env(U280_ALLOW_MISSING)] && $::env(U280_ALLOW_MISSING)} {
        puts "DBG_PROBE_WARN missing probes skipped: $missing_list"
    } else {
        error " unresolved probes: $missing_list (核对 probe_spec.tcl 的层级/叶名；或先在 resolve-only 模式下调通)"
    }
}

# ---- ILA 采样时钟 = AIACC 100 MHz ----
if {$rehearse} {
    # 演练 DCP 无约束；综合融掉了 hbm_axi_path 边界 aclk pin（diag9），
    # 根级时钟网 bmc_aclk 即 clk_out1 的网（diag9 验证）。
    set clk_net [dbg::require_one [get_nets -quiet bmc_aclk] \
        "rehearsal clock net bmc_aclk"]
    puts "DBG_CLK_REHEARSE net=$clk_net"
} else {
    # 工程模式：clk_wiz_1 已解析，BUFG 输出 pin 与 clock 对象都存在（与生产 hook 同源）
    set clk_net [dbg::get_aiacc_clock_net]
}

# ---- 创建 ILA ----
create_debug_core u_ila_0 ila
set_property C_DATA_DEPTH $dbg::ila_depth [get_debug_cores u_ila_0]
set_property C_TRIGIN_EN false       [get_debug_cores u_ila_0]
set_property C_TRIGOUT_EN false      [get_debug_cores u_ila_0]
set_property C_ADV_TRIGGER false     [get_debug_cores u_ila_0]
set_property C_EN_STRG_QUAL true     [get_debug_cores u_ila_0]
set_property C_INPUT_PIPE_STAGES 0   [get_debug_cores u_ila_0]
set_property ALL_PROBE_SAME_MU true  [get_debug_cores u_ila_0]
# 注意: 开 C_EN_STRG_QUAL 后 ILA IP 要求 ALL_PROBE_SAME_MU_CNT ∈ [2,16]，
# 写 1 会在 opt_design 的 "Generate And Synthesize Debug Cores" 报 IP_Flow 19-3458
set_property ALL_PROBE_SAME_MU_CNT 2 [get_debug_cores u_ila_0]
connect_debug_port u_ila_0/clk [get_nets $clk_net]

# ---- 连接探针（保持 probe_spec.tcl 中的顺序 -> probe0..N）----
file mkdir $dbg::ila_dcp_dir
set probe_index 0
set report_fh [open [file join $dbg::ila_dcp_dir probe_map.txt]_tmp w]
foreach entry $::probe_spec {
    set name [dict get $entry name]
    if {![dict exists $::dbg_resolved $name]} { continue }   ;# 允许 missing 时跳过
    set nets [dict get $::dbg_resolved $name]
    set port_name probe$probe_index
    if {$probe_index > 0} {
        # create_debug_core 只自带 probe0，其余要逐个创建
        create_debug_port u_ila_0 probe
    }
    set_property port_width [llength $nets] [get_debug_ports u_ila_0/$port_name]
    connect_debug_port u_ila_0/$port_name [get_nets $nets]
    puts $report_fh "# $port_name  <=  $name  (width=[llength $nets])"
    foreach n $nets { puts $report_fh "    $n" }
    incr probe_index
}
close $report_fh
puts "DBG_ILA_PROBES_OK count=$probe_index"

# ---- dbg_hub 时钟：工程模式下复用原工程 hook（create_debug_core 后 dbg_hub 已存在；
#      hook 自带 dbg_hub/clk 连接 + 10.0ns 周期校验，与量产构建逐字节相同）----
if {$rehearse} {
    puts "DBG_HUB_SKIP rehearsal (pre_ctrlfix DCP has no constraints/dbg_hub)"
} else {
    source $dbg::work_root/scripts/connect_debug_hub.tcl
}

# ---- 保存 ----
file copy -force [file join $dbg::ila_dcp_dir probe_map.txt]_tmp \
    [file join $dbg::ila_dcp_dir probe_map.txt]
file delete -force [file join $dbg::ila_dcp_dir probe_map.txt]_tmp
write_checkpoint -force $dbg::ila_dcp
puts "DBG_INSERT_OK dcp=$dbg::ila_dcp probes=$probe_index depth=$dbg::ila_depth"
exit 0
