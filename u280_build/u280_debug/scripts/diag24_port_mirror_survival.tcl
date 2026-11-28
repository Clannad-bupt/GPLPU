# diag24: v12 respin #3 — port-based mirror survival proof (non-OOC).
# inst_queen now drives dbg_iq_refill_o (output port) -> smi_iq mark_debug wire.
# Question: does the cone survive synth, and under what net names?
read_verilog -sv { /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_inst_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_iic.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_dly_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq.v }
synth_design -top smi_iq -part xcu280-fsvh2892-2L-e -generic "PARA_IQ_ID=27"
puts "D24-a smi_iq-level mirror wire nets (top scope):"
set n1 [get_nets -quiet dbg_iq_refill\[\*\]]
puts "  refill_nets=[llength $n1] (expect 71)"
if {[llength $n1] > 0} { puts "  mark_debug=[get_property -quiet MARK_DEBUG [lindex $n1 0]]" }
puts "D24-b inst_queen port nets:"
set n2 [get_nets -quiet u_smi_iq_inst_queen/dbg_iq_refill_o\[\*\]]
puts "  port_nets=[llength $n2]"
puts "D24-c any net with dbg_iq_refill in name (hier sweep):"
set n3 [get_nets -quiet -hier *dbg_iq_refill*]
puts "  hier_cnt=[llength $n3]"
foreach n [lrange $n3 0 4] { puts "HIT_NET $n md=[get_property -quiet MARK_DEBUG $n]" }
puts "D24-d cone sanity: cells driving first mirror bit"
if {[llength $n1] > 0} {
    set dr [all_fanout -quiet -from [get_pins -quiet -of [get_nets [lindex $n1 0]] -filter {IS_LEAF && DIRECTION==OUT}] -only_cells -endpoints_only]
    puts "  driver_cells=[llength $dr]"
}
puts "D24-e iic control (must stay alive):"
set ci [get_nets -quiet -hier *dbg_iic_fetch*]
puts "  iic_nets=[llength $ci] (expect 27)"
puts "D24-f dly_queen control:"
set cq [get_nets -quiet -hier *dbg_queen_mem_cnt*]
puts "  memcnt_nets=[llength $cq] (expect 12)"
puts "D24 DONE"
exit
