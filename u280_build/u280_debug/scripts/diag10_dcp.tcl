# diag10: 量产 DCP（本地副本）上的细节确认
# 1) u_ctrl_regs/rdi_done_bus 全部 pin 索引（决定 g_lsu_done 取哪几位）
# 2) 根网 bmc_aclk 是否存在
# 3) dbg_hub 是否存在（standalone 打开时）
# 4) clock 对象列表（standalone 是否有约束）
set dcp [file normalize [file join [file dirname [file normalize [info script]]] .. build synth_orig top.dcp]]
open_checkpoint $dcp

puts "== A. u_ctrl_regs/rdi_done_bus[*] pin 列表 =="
set pins [get_pins -quiet u_aiacc_top_f/u_smi_top/u_ctrl_regs/rdi_done_bus\[\*\]]
puts "  count=[llength $pins]"
foreach p [lsort $pins] { puts "  PIN $p" }

puts "== B. 根网 bmc_aclk =="
puts "  >> [get_nets -quiet bmc_aclk]"

puts "== C. dbg_hub (standalone) =="
puts "  >> [get_debug_cores -quiet dbg_hub]"

puts "== D. clock 对象 (standalone) =="
foreach c [get_clocks -quiet] { puts "  CLK $c period=[get_property -quiet PERIOD $c]" }
if {[llength [get_clocks -quiet]] == 0} { puts "  (none)" }

puts "DIAG10_DONE"
