# implement_opt2.tcl — 豁免 rst_sync2 Recovery 后对残余真实 setup 违例做物理优化
# 输入：top_routed2_recover.dcp（已完整布线，WNS=-0.584 全为复位树 Recovery）
# 流程：应用豁免 -> 循环 { post-route phys_opt(AggressiveExplore) + route(AggressiveExplore) }
#       最多 3 轮，WNS>=0 提前退出 -> DRC -> 报告 -> 终版 dcp + bitstream + ltx
set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

file mkdir $dbg::impl_dir
set bit_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.bit]
set ltx_file   [file join $dbg::impl_dir aiacc_u280_8smc_100mhz_debug.ltx]
set routed_dcp [file join $dbg::impl_dir top_routed_ila.dcp]
set src_dcp    [file join $dbg::impl_dir top_routed2_recover.dcp]
set waiver_xdc [file join $script_dir reset_recovery_waiver.xdc]

puts "DBG_OPT2_BEGIN src_dcp=$src_dcp"
open_checkpoint $src_dcp
dbg::check_opened_design top

set dbg_hub [get_debug_cores -quiet dbg_hub]
if {[llength $dbg_hub] != 1} { error "dbg_hub missing in routed checkpoint" }
if {[llength [get_pins -quiet rst_sync2_reg/C]] == 0} { error "waiver anchor rst_sync2_reg/C not found" }
read_xdc $waiver_xdc

proc timing_slack {type} {
    set paths [get_timing_paths -quiet -max_paths 1 -nworst 1 -delay_type $type]
    if {[llength $paths] == 0} { return 99.0 }
    return [get_property SLACK [lindex $paths 0]]
}

set_param general.maxThreads $dbg::jobs
puts "DBG_TIMING_OPT0 setup_ws=[timing_slack max] hold_ws=[timing_slack min]"

set wns [timing_slack max]
for {set i 1} {$i <= 3} {incr i} {
    if {$wns >= 0.0} break
    phys_opt_design -directive AggressiveExplore
    route_design     -directive AggressiveExplore
    set wns [timing_slack max]
    set whs [timing_slack min]
    puts "DBG_TIMING_OPT$i setup_ws=$wns hold_ws=$whs"
    write_checkpoint -force [file join $dbg::impl_dir top_opt2_iter$i.dcp]
}
set whs [timing_slack min]

if {$wns < 0.0} {
    report_timing -delay_type max -max_paths 30 -nworst 3 -sort_by slack \
        -file [file join $dbg::impl_dir worst_setup_opt2.rpt]
    error "setup timing still failing after opt2 loop: WNS=$wns (see worst_setup_opt2.rpt)"
}
if {$whs < 0.0} {
    report_timing -delay_type min -max_paths 30 -nworst 3 -sort_by slack \
        -file [file join $dbg::impl_dir worst_hold_opt2.rpt]
    error "hold timing failing after opt2 loop: WHS=$whs (see worst_hold_opt2.rpt)"
}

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
