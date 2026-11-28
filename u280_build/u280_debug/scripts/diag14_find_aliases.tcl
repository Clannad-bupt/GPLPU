# diag14_find_aliases.tcl — 找 diag13 中未存活点位的综合后别名
#
# diag13 结果: u_smc/cru_rtovr、cru_fpmul、dvr_fpmul_s0_w、dvr_fpmul_s1_w 的
# RTL 名未存活；u_fpmul 下 *fp32_mul_ip* glob 只搜一层所以没找到。
# 本脚本用同层 glob 别名 + pin-of-cell 反查定位真实 net。
#
# 用法: vivado -mode batch -source scripts/diag14_find_aliases.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_run synth_1
dbg::check_opened_design top

set SMC0 u_aiacc_top_f/u_smc
set UR   $SMC0/u_user_register
set FM   $SMC0/u_fpmul
set R2V  $SMC0/u_rtovr

puts "==== A. u_smc 同层 net 别名 glob ===="
foreach pat [list *rtovr* *cru_fpmul* *dvr_fpmul*] {
    set n [lsort [get_nets -quiet $SMC0/$pat]]
    puts "GLOB $SMC0/$pat count=[llength $n]"
    if {[llength $n] > 0 && [llength $n] <= 40} { puts "  [lrange $n 0 39]" } else { puts "  [lrange $n 0 11] ..." }
}

puts "==== B. u_rtovr / u_fpmul 的 pin 名册（采样） ===="
set pins [lsort [get_pins -quiet $R2V/*]]
puts "PINS $R2V total=[llength $pins]"
puts "  sample: [lrange $pins 0 24]"
set pins [lsort [get_pins -quiet $FM/*]]
puts "PINS $FM total=[llength $pins]"
puts "  sample: [lrange $pins 0 24]"

puts "==== C. u_fpmul 内部 cell（找 FP IP 实例真名） ===="
set cs [lsort [get_cells -quiet $FM/*]]
puts "CELLS $FM count=[llength $cs]"
foreach c [lrange $cs 0 29] { puts "  CELL $c" }

puts "==== D. v_out 等价物: m_axis_result_tvalid ===="
set vpins [get_pins -quiet -hier -filter {NAME =~ *u_fpmul*m_axis_result_tvalid*}]
puts "PINS -hier *u_fpmul*m_axis_result_tvalid*: {$vpins}"
foreach p $vpins { puts "  VPIN $p NET {[get_nets -quiet -of_objects $p]}" }

puts "==== E. w_bank_ena_N 驱动验证 ===="
foreach i {0 1 7} {
    set n [lindex [get_nets -quiet $UR/w_bank_ena_$i] 0]
    if {$n ne ""} {
        puts "NET $n DRV [get_pins -quiet -of_objects $n -filter {DIRECTION==OUT}] LOAD_CNT [llength [get_pins -quiet -of_objects $n -filter {DIRECTION==IN}]]"
    }
}

puts "==== F. cru_rtovr/cru_fpmul 的上游驱动别名（从 u_rtovr/u_fpmul 侧反查） ===="
# u_rtovr 的 cru 输入 pin 综合后叫什么？看它前 5 个 IN pin 的名字规律
set inp [lsort [get_pins -quiet $R2V/* -filter {DIRECTION==IN}]]
puts "R2V IN pin count=[llength $inp] sample=[lrange $inp 0 9]"
set inp2 [lsort [get_pins -quiet $FM/* -filter {DIRECTION==IN}]]
puts "FM IN pin count=[llength $inp2] sample=[lrange $inp2 0 9]"

puts "DIAG14_OK"
exit 0
