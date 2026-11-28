# resolve_only.tcl — 只打开综合 DCP 做探针解析演练，几分钟内验证 probe_spec 全中
# 用法: vivado -mode batch -source resolve_only.tcl -tclargs [probe_spec.tcl]
# 退出码: 0=全部命中, 2=有缺失(仍可看报告)

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
source $script_dir/resolve_probes.tcl

set spec_file [file join $script_dir probe_spec.tcl]
if {[llength $argv] >= 1} { set spec_file [lindex $argv 0] }
source $spec_file

open_checkpoint $dbg::orig_dcp
dbg::check_opened_design top
set ::dbg_resolved [dict create]
lassign [rp::resolve_all $::probe_spec] ok_list missing_list

set dump_path [file join $dbg::local_build resolved_probes.tcl]
file mkdir $dbg::local_build
rp::dump $dump_path

# 时钟自检（顺手验证 ILA 时钟找得到）
if {[catch {dbg::get_aiacc_clock_net} msg]} {
    puts "RP CLOCK_CHECK_FAIL $msg"
} else {
    puts "RP CLOCK_CHECK_OK"
}

disconnect_debug_port -quiet
close_design
puts "RP DONE ok=[llength $ok_list] missing=[llength $missing_list]"
if {[llength $missing_list] > 0} { exit 2 }
exit 0
