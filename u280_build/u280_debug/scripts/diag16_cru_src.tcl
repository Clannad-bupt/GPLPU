# diag16_cru_src.tcl — cru_rtovr / cru_fpmul 在源头 u_smi_top 侧的取点验证
#
# 背景: u_smc 边界 pin 名未存活(cru_rtovr)，但 RTL 里 cru_rtovr 是
#       u_smi_top 的输出 o_cru_rtovr 驱动的 aiacc_top_f 层 wire，
#       u_smi_top 边界保留良好（既有探针都在用）。
#
# 用法: vivado -mode batch -source scripts/diag16_cru_src.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_run synth_1
dbg::check_opened_design top

set TOP u_aiacc_top_f
set SMI u_aiacc_top_f/u_smi_top

puts {==== A. aiacc_top_f 层 net cru_rtovr[N] ====}
foreach b {21 24 27 28 31 34 245 248 251} {
    puts "NET $TOP/cru_rtovr\[$b\] -> [get_nets -quiet $TOP/cru_rtovr\[$b\]]"
}

puts {==== B. u_smi_top 输出 pin o_cru_rtovr[N] ====}
set cnt [llength [get_pins -quiet $SMI/o_cru_rtovr\[\*\]]]
puts "PINS $SMI/o_cru_rtovr\[\*\] count=$cnt"
foreach b {21 24 27 28 31 34 245 248 251} {
    set p [get_pins -quiet $SMI/o_cru_rtovr\[$b\]]
    puts "PIN o_cru_rtovr\[$b\] -> $p NET [get_nets -quiet -of_objects $p]"
}

puts {==== C. u_smi_top 输出 pin o_cru_fpmul[*] ====}
set p [get_pins -quiet $SMI/o_cru_fpmul\[\*\]]
puts "PINS $SMI/o_cru_fpmul\[\*\] count=[llength $p]"
foreach pp $p { puts "  $pp NET [get_nets -quiet -of_objects $pp]" }

puts "DIAG16_OK"
exit 0
