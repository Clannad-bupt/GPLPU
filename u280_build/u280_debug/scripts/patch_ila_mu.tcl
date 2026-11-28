# patch_ila_mu.tcl — 就地把 top_ila.dcp 的 ILA ALL_PROBE_SAME_MU_CNT 从 1 改成 2
#
# 背景: C_EN_STRG_QUAL=true 时 ILA IP 要求 ALL_PROBE_SAME_MU_CNT ∈ [2,16]，
#       否则 opt_design 的 "Generate And Synthesize Debug Cores" 报
#       ERROR [IP_Flow 19-3458]（2026-08-20 impl 首跑实测）。
#       insert_ila.tcl 已同步修复；本脚本仅用于免重插地修补现有 DCP。
#
# 用法: vivado -mode batch -source patch_ila_mu.tcl

set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

open_project $dbg::proj_xpr
open_checkpoint $dbg::ila_dcp
dbg::check_opened_design top

set core [get_debug_cores u_ila_0]
if {[llength $core] != 1} { error "u_ila_0 not found in $dbg::ila_dcp" }
puts "DBG_PATCH_BEFORE mu_cnt=[get_property ALL_PROBE_SAME_MU_CNT $core]"
set_property ALL_PROBE_SAME_MU_CNT 2 $core
puts "DBG_PATCH_AFTER  mu_cnt=[get_property ALL_PROBE_SAME_MU_CNT $core]"

# 重写 checkpoint 前复核 dbg_hub 时钟连接仍在
set hub_clk [get_nets -quiet -of_objects [get_pins -quiet dbg_hub/clk]]
if {[llength $hub_clk] == 0} { error "dbg_hub clk unconnected before rewrite" }
puts "DBG_PATCH_HUB_CLK net=[lindex $hub_clk 0]"

write_checkpoint -force $dbg::ila_dcp
puts "DBG_PATCH_OK dcp=$dbg::ila_dcp"
exit 0
