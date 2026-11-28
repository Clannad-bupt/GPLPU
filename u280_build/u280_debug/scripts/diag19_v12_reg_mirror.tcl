# diag19: reg mirrors still missing - cells or nets? elaborated at all?
open_checkpoint /home/weizhi.zhou/u280_build_20261017/u280_debug/build/synth_orig/top.dcp
set IQ27IQ u_aiacc_top_f/u_smi_top/u_iq_27/u_smi_iq_inst_queen
puts "D19-a cells -hier *dbg_iq*:"
foreach c [get_cells -quiet -hier *dbg_iq*] { puts "HIT_CELL $c" }
puts "D19-b nets -hier *dbg_iq*:"
foreach n [get_nets -quiet -hier *dbg_iq*] { puts "HIT_NET $n" }
puts "D19-c nets \$IQ27IQ/g_dbg_v12*:"
foreach n [get_nets -quiet $IQ27IQ/g_dbg_v12*] { puts "HIT_NET $n" }
puts "D19-d cells \$IQ27IQ/g_dbg_v12*:"
foreach c [get_cells -quiet $IQ27IQ/g_dbg_v12*] { puts "HIT_CELL $c" }
puts "D19-e anything containing g_dbg under iq27 inst_queen:"
foreach n [get_nets -quiet $IQ27IQ/*g_dbg*] { puts "HIT_NET $n" }
foreach c [get_cells -quiet $IQ27IQ/*g_dbg*] { puts "HIT_CELL $c" }
puts "D19-f wri port nets under inst_queen (sanity):"
foreach n [get_nets -quiet $IQ27IQ/wri_*] { puts "HIT_NET $n" }
puts "D19 DONE"
exit
