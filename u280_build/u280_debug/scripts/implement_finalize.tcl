# implement_finalize.tcl — 复位树豁免后的最终化流程
# 前提：top_routed2_recover.dcp 已完整布线，全部违例为 rst_sync2 Recovery
# （用户已批准豁免，见 reset_recovery_waiver.xdc）。
# 流程：打开 routed2 dcp -> 读入豁免约束 -> 重算时序门禁 -> DRC -> 报告 ->
#       终版 checkpoint + bitstream + debug probes -> DBG_IMPL_OK
set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

file mkdir $dbg::impl_dir
set bit_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.bit]
set ltx_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.ltx]
set routed_dcp [file join $dbg::impl_dir top_routed_ila.dcp]
set src_dcp    [file join $dbg::impl_dir top_routed2_recover.dcp]
set waiver_xdc [file join $script_dir reset_recovery_waiver.xdc]

puts "DBG_FINALIZE_BEGIN src_dcp=$src_dcp waiver=$waiver_xdc"
open_checkpoint $src_dcp
dbg::check_opened_design top

# dbg_hub 时钟健全性复检（ILA 探针时钟连接）
set dbg_hub [get_debug_cores -quiet dbg_hub]
if {[llength $dbg_hub] != 1} { error "dbg_hub missing in routed checkpoint" }
set hub_clk_net [get_nets -quiet -of_objects [get_pins -quiet dbg_hub/clk]]
if {[llength $hub_clk_net] == 0} { error "dbg_hub clk unconnected in routed checkpoint" }
puts "DBG_HUB_CLK_OK net=[lindex $hub_clk_net 0]"

# 豁免锚点必须存在，否则约束为静默空操作（禁止放行）
set waiver_pin [get_pins -quiet rst_sync2_reg/C]
if {[llength $waiver_pin] == 0} { error "waiver anchor rst_sync2_reg/C not found in netlist" }

proc timing_slack {type} {
    set paths [get_timing_paths -quiet -max_paths 1 -nworst 1 -delay_type $type]
    if {[llength $paths] == 0} { return 99.0 }
    return [get_property SLACK [lindex $paths 0]]
}

puts "DBG_TIMING_PREWAIVER setup_ws=[timing_slack max] hold_ws=[timing_slack min]"
read_xdc $waiver_xdc
set wns [timing_slack max]
set whs [timing_slack min]
puts "DBG_TIMING_WAIVED setup_ws=$wns hold_ws=$whs"

if {$wns < 0.0} {
    report_timing -delay_type max -max_paths 30 -nworst 3 -sort_by slack \
        -file [file join $dbg::impl_dir worst_setup_final.rpt]
    error "setup timing still failing after waiver: WNS=$wns (see worst_setup_final.rpt)"
}
if {$whs < 0.0} {
    report_timing -delay_type min -max_paths 30 -nworst 3 -sort_by slack \
        -file [file join $dbg::impl_dir worst_hold_final.rpt]
    error "hold timing failing after waiver: WHS=$whs (see worst_hold_final.rpt)"
}

# DRC：ERROR / CRITICAL WARNING 视为致命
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
puts "DBG_IMPL_OK bit=$bit_file ltx=$ltx_file routed_dcp=$routed_dcp setup_ws=$wns hold_ws=$whs"
