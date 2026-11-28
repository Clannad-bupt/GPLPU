# diag13_smc0_nets.tcl — 新增 23 根探针的存活情况普查（SMC0 作用域）
#
# 背景: 用户要在 SMC0 的 user_register / RtoVR / fpmul 数据通路加探针。
#       SMC0 的 SMC_ID=0，所有 *_eff = raw && (smc_id_en >= 0) 会被综合常数折叠
#       成 raw，故 w_ur_*_eff / inst_valid_eff 的独立 net 大概率不存在，
#       需要看它们折叠到了哪根网上（通常是 i_cru_ur / cru_fpmul 的对应位）。
#
# 用法: vivado -mode batch -source scripts/diag13_smc0_nets.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_run synth_1
dbg::check_opened_design top

set SMC0 u_aiacc_top_f/u_smc
set UR   $SMC0/u_user_register
set FM   $SMC0/u_fpmul
set R2V  $SMC0/u_rtovr

puts "==== A. 亚层 cell 是否存在 ===="
foreach c [list $SMC0 $UR $FM $R2V] {
    set r [get_cells -quiet $c]
    puts "CELL {$c} -> [llength $r] {$r}"
}

puts "==== B. u_smc 作用域一阶 net（端口/net 名是否存活） ===="
foreach pat [list cru_ur cru_rtovr cru_fpmul \
                  ur_rdata_0_w ur_rdata_1_w \
                  dvr_fpmul_s0_w dvr_fpmul_s1_w \
                  dr_fpmul_d_w uvr_wdata_0_w] {
    set n [get_nets -quiet $SMC0/${pat}\[\*\]]
    puts "NET $SMC0/$pat\[*\] count=[llength $n]"
    if {[llength $n] > 0 && [llength $n] <= 12} { puts "  -> {$n}" }
}

puts "==== B2. 部分位段抽查 ===="
foreach np [list $SMC0/cru_ur\[0\] $SMC0/cru_ur\[132\] $SMC0/cru_ur\[135\] $SMC0/cru_ur\[143\] \
                 $SMC0/cru_ur\[149\] $SMC0/cru_ur\[152\] $SMC0/cru_ur\[160\] \
                 $SMC0/cru_rtovr\[21\] $SMC0/cru_rtovr\[27\] $SMC0/cru_rtovr\[28\] $SMC0/cru_rtovr\[34\] \
                 $SMC0/cru_rtovr\[245\] $SMC0/cru_rtovr\[251\] \
                 $SMC0/cru_fpmul\[0\] $SMC0/cru_fpmul\[7\]] {
    puts "NET {$np} -> [get_nets -quiet $np]"
}

puts "==== C. 子模块边界 pin ===="
foreach {cell pin} [list $UR i_cru_ur $FM cru_fpmul $FM dr_fpmul_d \
                         $R2V cru_rtovr $R2V dvr_fpmul_s0 $R2V uvr_wdata_0] {
    set p [get_pins -quiet ${cell}/${pin}\[\*\]]
    puts "PINS ${cell}/${pin}[*] count=[llength $p]"
}
puts "PIN $UR/i_cru_ur\[0\]   -> [get_pins -quiet $UR/i_cru_ur\[0\]]"
puts "PIN $UR/i_cru_ur\[132\] -> [get_pins -quiet $UR/i_cru_ur\[132\]]"

puts "==== D. u_user_register 内部 net（可能已折叠） ===="
foreach pat [list w_ur_we_0_eff w_ur_re_0_eff w_ur_re_1_eff \
                  w_ur_wbank_0 w_ur_waddr_0 w_ur_wbe_0 \
                  w_ur_rbank_0 w_ur_raddr_0 w_ur_rbank_1 w_ur_raddr_1] {
    set n1 [get_nets -quiet $UR/$pat]
    set n2 [get_nets -quiet $UR/${pat}\[\*\]]
    puts "NET $UR/$pat -> n1=[llength $n1] n2=[llength $n2]  {$n1}{$n2}"
}

puts "==== E. w_bank_ena ===="
puts "NET $UR/w_bank_ena\[\*\] -> [get_nets -quiet $UR/w_bank_ena\[\*\]]"
puts "glob *bank_ena* (u_ur 下): [get_nets -quiet $UR/*bank_ena*]"

puts "==== F. fpmul 内部 ===="
puts "NET $FM/inst_valid_eff -> [get_nets -quiet $FM/inst_valid_eff]"
puts "NET $FM/v_out          -> [get_nets -quiet $FM/v_out]"
puts "glob *fp32_mul_ip* cell: [get_cells -quiet $SMC0/*fp32_mul_ip*]"
foreach c [get_cells -quiet $SMC0/*fp32_mul_ip*] {
    set p [get_pins -quiet $c/m_axis_result_tvalid]
    puts "  IP $c  m_axis_result_tvalid={$p} net={[get_nets -quiet -of_objects $p]}"
}

puts "==== G. smc_id 常数折叠验证: 比较器是否存在 ===="
puts "glob u_ur 下 *eff* nets: [get_nets -quiet $UR/*eff*]"

puts "DIAG13_OK"
exit 0
