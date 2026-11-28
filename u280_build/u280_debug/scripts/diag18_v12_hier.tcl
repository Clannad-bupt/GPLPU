# diag18: where did inst_queen's g_dbg_v12 nets go? root-relative queries (no -hier).
open_checkpoint /home/weizhi.zhou/u280_build_20261017/u280_debug/build/synth_orig/top.dcp
set IQ27 u_aiacc_top_f/u_smi_top/u_iq_27
puts "D18-a nets \$IQ27/u_smi_iq_inst_queen/*dbg*:"
foreach n [get_nets -quiet $IQ27/u_smi_iq_inst_queen/*dbg*] { puts "  $n" }
puts "D18-b nets \$IQ27/*dbg* (flattened into parent?):"
foreach n [get_nets -quiet $IQ27/*dbg*] { puts "  $n" }
puts "D18-c req_hold cells anywhere:"
foreach c [get_cells -quiet -hier *req_hold*] { puts "  $c" }
puts "D18-d req_hold nets under \$IQ27:"
foreach n [get_nets -quiet $IQ27/*req_hold*] { puts "  $n" }
foreach n [get_nets -quiet $IQ27/u_smi_iq_inst_queen/*req_hold*] { puts "  $n" }
puts "D18-e inst_queen state net probe (hierarchy alive?):"
foreach n [get_nets -quiet $IQ27/u_smi_iq_inst_queen/rdi_state*] { puts "  $n" }
foreach n [get_nets -quiet $IQ27/rdi_state*] { puts "  FLAT $n" }
puts "D18-f siq_base nets:"
foreach n [get_nets -quiet -hier *siq_base*] { puts "  $n" }
puts "D18-g how many nets total under inst_queen seg:"
set a [get_nets -quiet $IQ27/u_smi_iq_inst_queen/*]
puts "  count=[llength $a]"
puts "D18-h sample 30:"
foreach n [lrange $a 0 29] { puts "  $n" }
puts "D18 DONE"
exit
