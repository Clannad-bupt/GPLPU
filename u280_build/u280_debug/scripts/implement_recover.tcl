# implement_recover.tcl — ROUTED 门禁失败后的恢复实现
# 与 implement_debug.tcl 同配方，但：
#   1. 首轮 route 后不设门禁，先保存 routed DCP + 完整时序报告（取证）
#   2. 打印违例最严重的 top 路径及时钟域，供诊断
#   3. 继续跑 post-route phys_opt + 第二次 route，仅在 ROUTED_FINAL 设门禁
#   4. 全程落盘中间产物，便于失败后续接
set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

file mkdir $dbg::impl_dir
set bit_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.bit]
set ltx_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.ltx]
set routed_dcp [file join $dbg::impl_dir top_routed_ila.dcp]

puts "DBG_RECOVER_BEGIN ila_dcp=$dbg::ila_dcp"
open_project $dbg::proj_xpr
if {[catch {open_checkpoint $dbg::ila_dcp} open_err]} {
    puts "DBG_IMPL_NOTE project+open_checkpoint rejected ($open_err), fallback standalone"
    close_project
    open_checkpoint $dbg::ila_dcp
}
dbg::check_opened_design top

set dbg_hub [get_debug_cores -quiet dbg_hub]
if {[llength $dbg_hub] != 1} { error "dbg_hub missing in ILA checkpoint" }
set hub_clk_net [get_nets -quiet -of_objects [get_pins -quiet dbg_hub/clk]]
if {[llength $hub_clk_net] == 0} { error "dbg_hub clk unconnected in ILA checkpoint" }
puts "DBG_HUB_CLK_OK net=[lindex $hub_clk_net 0]"

proc timing_slack {type} {
    set paths [get_timing_paths -quiet -max_paths 1 -nworst 1 -delay_type $type]
    if {[llength $paths] == 0} { return 99.0 }
    return [get_property SLACK [lindex $paths 0]]
}

set_param general.maxThreads $dbg::jobs

opt_design      -directive Explore
place_design    -directive Explore
puts "DBG_TIMING_PLACED setup_ws=[timing_slack max] hold_ws=[timing_slack min]"
phys_opt_design -directive Explore
route_design    -directive Explore
set wns1 [timing_slack max]
set whs1 [timing_slack min]
puts "DBG_TIMING_ROUTED1 setup_ws=$wns1 hold_ws=$whs1"

# 首轮布线无条件存档 + 取证
write_checkpoint -force [file join $dbg::impl_dir top_routed1_recover.dcp]
report_timing_summary -delay_type min_max -max_paths 200 -report_unconstrained \
    -check_timing_verbose -file [file join $dbg::impl_dir timing_routed1_recover.rpt]
report_timing -delay_type max -max_paths 30 -nworst 3 -sort_by slack \
    -file [file join $dbg::impl_dir worst_setup_routed1.rpt]
# 违例按时钟域聚合，便于快速定位
foreach clk [get_clocks] {
    set n [llength [get_timing_paths -quiet -max_paths 300 -nworst 300 \
        -delay_type max -slack_lesser_than 0.0 -to [get_clocks $clk]]]
    puts "DBG_FAILCOUNT to=[get_property NAME $clk] paths_lt0=$n"
}

# post-route phys_opt + 第二轮布线
phys_opt_design -directive Explore
route_design    -directive Explore
set wns2 [timing_slack max]
set whs2 [timing_slack min]
puts "DBG_TIMING_ROUTED2 setup_ws=$wns2 hold_ws=$whs2"

write_checkpoint -force [file join $dbg::impl_dir top_routed2_recover.dcp]
report_timing_summary -delay_type min_max -max_paths 200 -report_unconstrained \
    -check_timing_verbose -file [file join $dbg::impl_dir timing_routed2_recover.rpt]

if {$wns2 < 0.0} {
    report_timing -delay_type max -max_paths 30 -nworst 3 -sort_by slack \
        -file [file join $dbg::impl_dir worst_setup_routed2.rpt]
    error "setup timing still failing after recovery route: WNS=$wns2 (artifacts saved)"
}

# DRC + 最终产物
report_drc -file [file join $dbg::impl_dir drc_routed.rpt]
set fatal {}
foreach v [get_drc_violations -quiet] {
    set sev [string toupper [get_property SEVERITY $v]]
    if {$sev eq "ERROR" || $sev eq "CRITICAL WARNING"} {
        lappend fatal [format "%s(%s)" $v $sev]
    }
}
if {[llength $fatal] > 0} { error "fatal DRC: [join $fatal {, }]" }
puts "DBG_DRC_OK fatal=0"

report_timing_summary -delay_type min_max -max_paths 100 -report_unconstrained \
    -check_timing_verbose -file [file join $dbg::impl_dir timing_summary_routed.rpt]
report_utilization -hierarchical \
    -file [file join $dbg::impl_dir utilization_hierarchical_routed.rpt]
report_route_status -file [file join $dbg::impl_dir route_status.rpt]
write_checkpoint -force $routed_dcp
write_bitstream  -force $bit_file
write_debug_probes -force $ltx_file
puts "DBG_IMPL_OK bit=$bit_file ltx=$ltx_file routed_dcp=$routed_dcp setup_ws=$wns2 hold_ws=$whs2"
