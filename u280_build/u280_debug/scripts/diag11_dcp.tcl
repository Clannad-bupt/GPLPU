# diag11_dcp.tcl — 厘清量产 DCP 中 rdi_done_bus 的 pin↔net 映射及 u_lsu_complete_92 去向
#
# 背景: resolve 发现 u_ctrl_regs/rdi_done_bus[24] 这个 pin 连的 net 名叫
#       rdi_done_bus[26]（偏移 +2），说明综合裁剪常 0 位后 pin 或 net 有一侧
#       被重新编号。必须弄清哪一侧保持了 RTL 位号语义：
#         - 若 net rdi_done_bus[24] 的驱动是 u_lsu_complete_24 → net 名 = RTL 真值
#         - 若 net rdi_done_bus[26] 的驱动是 u_lsu_complete_24 → pin 名 = RTL 真值
#
# 用法: vivado -mode batch -source diag11_dcp.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_checkpoint $dbg::orig_dcp
dbg::check_opened_design top

set CR   u_aiacc_top_f/u_smi_top/u_ctrl_regs
set SMI  u_aiacc_top_f/u_smi_top

puts "== A. u_ctrl_regs/rdi_done_bus\[i\] pin -> 连接的 net =="
for {set i 0} {$i < 94} {incr i} {
    set pin [get_pins -quiet $CR/[format {rdi_done_bus[%d]} $i]]
    if {[llength $pin] == 0} { continue }
    set net [get_nets -quiet -of_objects $pin]
    puts "  PIN\[$i\] -> $net"
}

puts "== B. net u_smi_top/rdi_done_bus\[i\] 的驱动源（判定位号真值）=="
foreach i {22 23 24 25 26 27 28 29 30 63 64 65 66 67 91 92 93} {
    set net [get_nets -quiet $SMI/[format {rdi_done_bus[%d]} $i]]
    if {[llength $net] == 0} {
        puts "  NET\[$i\] (不存在)"
        continue
    }
    set drivers [get_pins -quiet -of_objects $net -filter {DIRECTION == OUT}]
    set loads_n [llength [get_pins -quiet -of_objects $net -filter {DIRECTION == IN}]]
    puts "  NET\[$i\] driver=$drivers loads=$loads_n"
    foreach d $drivers {
        puts "         driver_cell=[get_cells -quiet -of_objects $d]"
    }
}

puts "== C. u_smi_top 下 *lsu_complete* cell 清单 =="
set cells [get_cells -quiet $SMI/*lsu_complete*]
puts "  count=[llength $cells]"
foreach c $cells { puts "  CELL $c" }

puts "== D. u_lsu_complete_{24,25,26,27,92} 的输出 pin 及其 net =="
foreach n {24 25 26 27 92} {
    set cell [get_cells -quiet $SMI/u_lsu_complete_$n]
    if {[llength $cell] == 0} {
        puts "  LSU$n cell 不存在"
        continue
    }
    foreach p [get_pins -quiet -of_objects $cell -filter {DIRECTION == OUT}] {
        puts "  LSU$n OUT pin=$p net=[get_nets -quiet -of_objects $p]"
    }
}

puts "DIAG11_DONE"
close_design
exit 0
