# diag12_rdi_start.tcl — 查 u_aiacc_top_f/u_smi_top/rdi_start0109_out 这根网线的驱动源
#
# 背景: 板上实测 armed(rdi_start==1) 期间跑完整测试不触发，force 抓 4096 拍 rdi_start 恒 0；
#       但 RTL(smi_ctrl_regs.v:302-309) 每派发 batch 必打 rdi_start 一拍，测试 DONE INT 证明
#       batch 确实派发了。怀疑该 net 不是 csr_rdi_start 真身（综合重命名/接错对象）。
#
# 用法: vivado -mode batch -source scripts/diag12_rdi_start.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_checkpoint $dbg::ila_dcp
dbg::check_opened_design top

set n [get_nets -quiet u_aiacc_top_f/u_smi_top/rdi_start0109_out]
puts "DIAG12_NET {$n}"
if {[llength $n] == 0} { error "net rdi_start0109_out not found" }

set drv [get_pins -quiet -of_objects $n -filter {DIRECTION==OUT}]
puts "DIAG12_DRV_PINS {$drv}"
foreach p $drv {
    puts "DIAG12_DRV_CELL_OF_$p = [get_cells -quiet -of_objects $p]"
}
# 若驱动是常量（tie cell / GND），也报出来
set prop [get_property -quiet IS_CONSTANT $n]
puts "DIAG12_NET_IS_CONSTANT {$prop}"

set loads [get_pins -quiet -of_objects $n -filter {DIRECTION==IN}]
puts "DIAG12_LOAD_CNT [llength $loads]"
foreach p $loads { puts "DIAG12_LOAD $p" }

# 对照组1: RTL 里的真身 csr_rdi_start（smi_top.v:224 的 wire）
set n2 [get_nets -quiet u_aiacc_top_f/u_smi_top/csr_rdi_start]
puts "DIAG12_CSR_NET {$n2}"
if {[llength $n2]} {
    puts "DIAG12_CSR_DRV {[get_pins -quiet -of_objects $n2 -filter {DIRECTION==OUT}]}"
}

# 对照组2: u_ctrl_regs 的 rdi_start 输出 pin 实际挂的网
set p3 [get_pins -quiet u_aiacc_top_f/u_smi_top/u_ctrl_regs/rdi_start]
puts "DIAG12_CTRLREGS_PIN {$p3} NET {[get_nets -quiet -of_objects $p3]}"

# 对照组3: 是否存在别的 rdi_start* 网（看综合到底造了几根）
set allrs [get_nets -quiet u_aiacc_top_f/u_smi_top/*rdi_start*]
puts "DIAG12_ALL_RDI_START_NETS {$allrs}"

puts "DIAG12_OK"
exit 0
