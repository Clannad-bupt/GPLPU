# diag17: why are g_iq27_wri / g_iq27_refill missing in the v12 synth DCP?
open_checkpoint /home/weizhi.zhou/u280_build_20261017/u280_debug/build/synth_orig/top.dcp
puts "DIAG17 inst_queen cells:"
foreach c [get_cells -quiet -hier *smi_iq_inst_queen*] { puts "  CELL $c" }
puts "DIAG17 g_dbg_v12 cells (any module):"
foreach c [get_cells -quiet -hier *g_dbg_v12*] { puts "  CELL $c" }
puts "DIAG17 dbg_iq* nets (leaf match):"
foreach n [get_nets -quiet -hier *dbg_iq*] { puts "  NET $n" }
puts "DIAG17 req_hold/req_served nets:"
foreach n [get_nets -quiet -hier *req_hold*] { puts "  NET $n" }
foreach n [get_nets -quiet -hier *req_served*] { puts "  NET $n" }
puts "DIAG17 wri* nets under u_iq_27:"
foreach n [get_nets -quiet -hier *u_iq_27*wri*] { puts "  NET $n" }
puts "DIAG17 mark_debug nets under inst_queen (via property):"
foreach n [get_nets -quiet -hier *u_smi_iq_inst_queen/*] {
    if {[get_property -quiet MARK_DEBUG $n] eq "1" || [get_property -quiet MARK_DEBUG $n] eq "TRUE"} {
        puts "  MDNET $n"
    }
}
puts "DIAG17 DONE"
exit
