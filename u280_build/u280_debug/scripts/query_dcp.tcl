# query_dcp.tcl — 在新综合 DCP 上查询 iq_done 管脚与 100MHz 时钟的真实名字
# 用法: vivado -mode batch -source query_dcp.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_checkpoint $dbg::orig_dcp
puts "Q_OPENED [current_design]"

puts "=== cells *ctrl_regs* ==="
foreach c [get_cells -quiet -hierarchical *ctrl_regs*] { puts "Q_CELL $c" }

puts "=== pins u_ctrl_regs/*iq_done* ==="
foreach p [get_pins -quiet u_aiacc_top_f/u_smi_top/u_ctrl_regs/*iq_done*] { puts "Q_PIN $p" }

puts "=== pins hier *iq_done* ==="
foreach p [get_pins -quiet -hierarchical *iq_done*] { puts "Q_HPIN $p" }

puts "=== cells *smi_iq_done* ==="
foreach c [get_cells -quiet -hierarchical *smi_iq_done*] { puts "Q_RCELL $c" }

puts "=== nets hier *iq_done* ==="
foreach n [get_nets -quiet -hierarchical *iq_done*] { puts "Q_NET $n" }

puts "=== clocks ==="
foreach cl [get_clocks -quiet] { puts "Q_CLK $cl" }

puts "=== pins hier *clkout1* ==="
foreach p [get_pins -quiet -hierarchical *clkout1*] { puts "Q_CKPIN $p" }

puts "=== nets hier *clkout1* ==="
foreach n [get_nets -quiet -hierarchical *clkout1*] { puts "Q_CKNET $n" }

puts "=== clk_wiz cells ==="
foreach c [get_cells -quiet -hierarchical *clk_wiz*] { puts "Q_WIZCELL $c" }

puts "Q_DONE"
close_design
exit 0
