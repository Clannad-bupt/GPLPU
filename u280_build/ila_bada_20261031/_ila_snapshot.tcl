# _ila_snapshot.tcl — run_hw_ila -trigger_now 立拍当前电平 (post-run 静态)
# -tclargs <outbase> [ltx]
set outb [lindex $argv 0]
set ltx  "/home/zwz/u280_8G_8smc_1031/aiacc_u280_8smc_100mhz_debug_20261031_dicefix.ltx"
if {[llength $argv] >= 2} { set ltx [lindex $argv 1] }
open_hw_manager
connect_hw_server -url 127.0.0.1:3121
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
refresh_hw_device $dev
set ila [lindex [get_hw_ilas -of_objects $dev] 0]
puts "ILA=$ila ltx=$ltx"
set_property CONTROL.DATA_DEPTH 4096 $ila
set_property CONTROL.TRIGGER_POSITION 820 $ila
run_hw_ila -trigger_now $ila
catch {wait_on_hw_ila -timeout 1 $ila} werr
puts "wait err=<$werr>"
set sc 0
catch {set sc [get_property STATUS.SAMPLE_COUNT $ila]}
set st "?"
catch {set st [get_property STATUS.CORE_STATUS $ila]}
puts "SAMPLE_COUNT=$sc CORE_STATUS=$st"
if {$sc > 0} {
    upload_hw_ila_data $ila
    set d [current_hw_ila_data]
    write_hw_ila_data -force /home/zwz/${outb}.ila $d
    catch {write_hw_ila_data -csv_file -force /home/zwz/${outb}.csv $d} cerr
    puts "CSV err=<$cerr>"
    puts "CAPTURE_OK $outb"
} else {
    puts "SNAPSHOT_FAIL"
}
close_hw_target
close_hw_manager
exit
