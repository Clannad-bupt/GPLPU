# diag21: standalone elaboration of smi_iq_inst_queen with PARA_IQ_ID=27.
# Decisive: does g_dbg_v12 elaborate in isolation?
read_verilog /home/weizhi.zhou/u280_build_20261017/u280_debug/src/SMI/smi_iq_inst_queen.v
synth_design -top smi_iq_inst_queen -part xcu280-fsvh2892-2L-e -mode out_of_context -generic "PARA_IQ_ID=27"
puts "D21-a dbg cells:"
foreach c [get_cells -quiet -hier *dbg*] { puts "HIT_CELL $c ref=[get_property REF_NAME $c]" }
puts "D21-b dbg nets (first 10):"
set nn [get_nets -quiet -hier *dbg*]
puts "  cnt=[llength $nn]"
foreach n [lrange $nn 0 9] { puts "HIT_NET $n" }
puts "D21-c g_dbg_v12 scope cells:"
foreach c [get_cells -quiet -hier *g_dbg_v12*] { puts "HIT_CELL $c" }
puts "D21 DONE"
exit
