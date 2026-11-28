# diag23: module-level mark_debug regs in inst_queen - do they survive a full (non-OOC) synth?
read_verilog -sv { /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_inst_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_iic.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_dly_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq.v }
synth_design -top smi_iq -part xcu280-fsvh2892-2L-e -generic "PARA_IQ_ID=27"
puts "D23-a dbg FF cells under inst_queen:"
set cc [get_cells -quiet -hier *u_smi_iq_inst_queen*dbg_iq*]
puts "  cnt=[llength $cc]"
foreach c [lrange $cc 0 3] { puts "HIT_CELL $c ref=[get_property REF_NAME $c]" }
puts "D23-b dbg nets under inst_queen (probe_spec shape):"
set n1 [get_nets -quiet u_smi_iq_inst_queen/dbg_iq_wri\[\*\]]
set n2 [get_nets -quiet u_smi_iq_inst_queen/dbg_iq_refill\[\*\]]
puts "  wri_nets=[llength $n1] refill_nets=[llength $n2]"
foreach n [lrange $n1 0 1] { puts "HIT_NET $n mark_debug=[get_property -quiet MARK_DEBUG $n]" }
puts "D23-c iic control:"
set ci [get_nets -quiet -hier *dbg_iic_fetch*]
puts "  iic_nets=[llength $ci]"
puts "D23 DONE"
exit
