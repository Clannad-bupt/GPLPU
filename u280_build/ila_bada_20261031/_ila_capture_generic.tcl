# _ila_capture_generic.tcl — 通用单触发捕获: -tclargs <probe_glob> <compare> <outbase>
# 判别: wait_on_hw_ila 超时静默返回, 以 CORE_STATUS != WAITING FOR TRIGGER 为触发
if {[llength $argv] < 3} {
    puts "usage: -tclargs <probe_glob> <compare> <outbase>"
    exit 1
}
set pglob [lindex $argv 0]
set cmp   [lindex $argv 1]
set outb  [lindex $argv 2]
set ltx   "/home/zwz/u280_8G_8smc_1031/aiacc_u280_8smc_100mhz_debug_20261031_dicefix.ltx"
if {[llength $argv] >= 4} { set ltx [lindex $argv 3] }
open_hw_manager
connect_hw_server -url 127.0.0.1:3121
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROBES.FILE $ltx $dev
refresh_hw_device $dev
set ila [lindex [get_hw_ilas -of_objects $dev] 0]
puts "ILA=$ila"
set_property CONTROL.DATA_DEPTH 4096 $ila
set_property CONTROL.TRIGGER_POSITION 820 $ila
set pl [get_hw_probes -of_objects $ila $pglob]
if {[llength $pl] == 0} {
    puts "PROBE_NOT_FOUND: $pglob — 可用 stb/cru 探针:"
    foreach p [lsort [get_hw_probes -of_objects $ila *stb*]] { puts "  $p" }
    foreach p [lsort [get_hw_probes -of_objects $ila *cru*]] { puts "  $p" }
    exit 1
}
set trig [lindex $pl 0]
puts "trig probe = $trig"
set_property TRIGGER_COMPARE_VALUE $cmp $trig
puts "触发: $trig == $cmp, depth=4096, pos=820"
run_hw_ila $ila
set f [open "/home/zwz/_ila_armed.flag" w]
puts $f "ARMED"
close $f
puts "ILA ARMED, wait_on_hw_ila -timeout 2min..."
catch {wait_on_hw_ila -timeout 2 $ila} werr
puts "wait err=<$werr>"
set sc 0
catch {set sc [get_property STATUS.SAMPLE_COUNT $ila]}
set st "?"
catch {set st [get_property STATUS.CORE_STATUS $ila]}
puts "SAMPLE_COUNT=$sc CORE_STATUS=$st"
if {$st ne "WAITING FOR TRIGGER" && $sc >= 4096} {
    puts "触发! 上传波形..."
    upload_hw_ila_data $ila
    set d [current_hw_ila_data]
    write_hw_ila_data -force /home/zwz/${outb}.ila $d
    catch {write_hw_ila_data -csv_file -force /home/zwz/${outb}.csv $d} cerr
    puts "CSV err=<$cerr>"
    puts "CAPTURE_OK $outb"
} else {
    puts "CAPTURE_TIMEOUT_NEVER_FIRED $outb"
    puts "=> probe 在 armed 窗口内完整跑完, 触发未打中 (SC=$sc ST=$st)"
}
close_hw_target
close_hw_manager
exit
