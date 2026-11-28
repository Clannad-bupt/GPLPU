# diag20: 3670 DCP - is F1 logic there? are dbg reg FFs there? what ARE the inferred cells?
open_checkpoint /home/weizhi.zhou/u280_build_20261017/u280_debug/build/synth_orig/top.dcp
puts "D20-a F1 regs (r_req_hold) count:"
puts "  cnt=[llength [get_cells -quiet -hier *req_hold*]]"
puts "D20-b dbg_iq_wri FF cells:"
foreach c [get_cells -quiet -hier *dbg_iq_wri*] { puts "HIT $c ref=[get_property REF_NAME $c]" }
puts "D20-c dbg_iq_refill FF cells:"
foreach c [get_cells -quiet -hier *dbg_iq_refill*] { puts "HIT $c ref=[get_property REF_NAME $c]" }
puts "D20-d inferred cell types:"
foreach c [get_cells -quiet -hier *dbg_iic_fetch_inferred*] { puts "HIT $c ref=[get_property REF_NAME $c]" }
puts "D20-e iic F5 regs (r_start_pending) count:"
puts "  cnt=[llength [get_cells -quiet -hier *start_pending*]]"
puts "D20-f first 5 nets matching -hier *dbg_iq*:"
set nn [get_nets -quiet -hier *dbg_iq*]
puts "  cnt=[llength $nn]"
foreach n [lrange $nn 0 4] { puts "HIT $n" }
puts "D20 DONE"
exit
