# diag15_final_verify.tcl — 最终拟定取点的逐一验证（新增 23 探针）
#
# diag13/14 结论:
#   - u_smc 边界保留: cru_ur[200] net 存活; u_rtovr/u_fpmul/u_user_register 边界已打散
#   - cru_rtovr 输入 net 改名 → 计划从 u_smc 边界 pin 反查
#   - FP IP 边界保留: u_fpmul/fpmul_lanes[0..3].u_fp32_mul_ip
#   - inst_valid_eff=IP 的 s_axis_a_tvalid; v_out=lane0 IP 的 m_axis_result_tvalid
#   - cru_fpmul 输入值 = u_fpmul/cru_fpmul_o_reg[0..7] 的 D pin 所挂 net
#
# 用法: vivado -mode batch -source scripts/diag15_final_verify.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_run synth_1
dbg::check_opened_design top

set SMC0 u_aiacc_top_f/u_smc
set UR   $SMC0/u_user_register
set FM   $SMC0/u_fpmul

puts "==== A. u_smc 边界 pin: cru_rtovr 三段 ===="
foreach b {21 22 23 24 25 26 27 28 29 30 31 32 33 34 245 246 247 248 249 250 251} {
    set p [get_pins -quiet $SMC0/cru_rtovr\[$b\]]
    if {[llength $p] != 1} { puts "PIN cru_rtovr\[$b\] BAD count=[llength $p]"; continue }
    puts "PIN cru_rtovr\[$b\] ok NET [get_nets -quiet -of_objects $p]"
}

puts "==== B. FP IP lane cell 与关键 pin ===="
foreach L {0 1 2 3} {
    set cell $FM/fpmul_lanes\[$L\].u_fp32_mul_ip
    set c [get_cells -quiet $cell]
    puts "CELL {$cell} count=[llength $c]"
    if {[llength $c] != 1} { continue }
    foreach {pin w} {s_axis_a_tvalid 1 s_axis_b_tvalid 1 s_axis_a_tdata 32 s_axis_b_tdata 32 m_axis_result_tvalid 1 m_axis_result_tdata 32} {
        if {$w == 1} {
            set p [get_pins -quiet ${c}/${pin}]
        } else {
            set p [get_pins -quiet ${c}/${pin}\[\*\]]
        }
        puts "  LANE$L $pin count=[llength $p]"
    }
}
# lane0 的 v_out / inst_valid_eff 对应 net 名记录
set c0 [get_cells -quiet $FM/fpmul_lanes\[0\].u_fp32_mul_ip]
foreach pin {s_axis_a_tvalid m_axis_result_tvalid} {
    set p [get_pins -quiet $c0/$pin]
    puts "V0NET $pin -> [get_nets -quiet -of_objects $p]"
}

puts "==== C. cru_fpmul_o_reg D pin（= 输入 cru_fpmul） ===="
foreach i {0 1 2 3 4 5 6 7} {
    set cell $FM/cru_fpmul_o_reg\[$i\]
    set c [get_cells -quiet $cell]
    if {[llength $c] != 1} { puts "CRUFM reg\[$i\] BAD count=[llength $c]"; continue }
    set d [get_pins -quiet $c/D]
    puts "CRUFM $i CELL $c D_net [get_nets -quiet -of_objects $d]"
}

puts "==== D. 已存活 net 抽查（ur_rdata/uvr/dr/w_bank_ena/cru_ur 边界） ===="
foreach np [list $SMC0/ur_rdata_0_w\[0\] $SMC0/ur_rdata_1_w\[127\] \
                 $SMC0/uvr_wdata_0_w\[0\] $SMC0/dr_fpmul_d_w\[127\] \
                 $UR/w_bank_ena_0 $UR/w_bank_ena_7 \
                 $SMC0/cru_ur\[0\] $SMC0/cru_ur\[27\] $SMC0/cru_ur\[160\]] {
    puts "CHK $np -> [get_nets -quiet $np]"
}

puts "==== E. cru_rtovr 输入 pin 的外层 net 驱动来源（看 k3 其中一位） ===="
set p [get_pins -quiet $SMC0/cru_rtovr\[21\]]
if {[llength $p]} {
    set n [get_nets -quiet -of_objects $p]
    puts "K3_BIT21 net=$n drv=[get_pins -quiet -of_objects $n -filter {DIRECTION==OUT}]"
}

puts "DIAG15_OK"
exit 0
