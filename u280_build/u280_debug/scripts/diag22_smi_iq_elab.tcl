# diag22: elaborate smi_iq as top with PARA_IQ_ID=27 (real LSU macro param spirit).
# Decisive: does inst_queen's g_dbg_v12 elaborate when its parent computes the params?
read_verilog -sv { /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_inst_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_iic.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_dly_queen.v /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq.v }
synth_design -top smi_iq -part xcu280-fsvh2892-2L-e -mode out_of_context -generic "PARA_IQ_ID=27"
puts "D22-a dbg cells under inst_queen:"
foreach c [get_cells -quiet -hier *u_smi_iq_inst_queen*dbg*] { puts "HIT_CELL $c ref=[get_property REF_NAME $c]" }
puts "D22-b dbg nets under inst_queen (first 12):"
set nn [get_nets -quiet -hier *u_smi_iq_inst_queen*dbg*]
puts "  cnt=[llength $nn]"
foreach n [lrange $nn 0 11] { puts "HIT_NET $n" }
puts "D22-c dbg cells under iic (control - should exist):"
set cc [get_cells -quiet -hier *u_smi_iq_iic*dbg*]
puts "  cnt=[llength $cc]"
foreach c [lrange $cc 0 3] { puts "HIT_CELL $c" }
puts "D22 DONE"
exit
