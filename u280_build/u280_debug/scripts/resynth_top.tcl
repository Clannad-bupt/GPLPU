# Re-synthesize top after enabling VIN/VOUT and adding MARK_DEBUG nets.
set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl

if {![file exists $dbg::proj_xpr]} {
    error "Project copy missing: $dbg::proj_xpr (run copyproj first)"
}
open_project $dbg::proj_xpr
set synth_run [get_runs -quiet synth_1]
if {[llength $synth_run] != 1} { error "Expected one synth_1 run" }
# This package changes functional RTL. Never seed synthesis from the old DCP.
catch {set_property AUTO_INCREMENTAL_CHECKPOINT false $synth_run}
catch {set_property INCREMENTAL_CHECKPOINT {} $synth_run}
reset_run $synth_run
launch_runs $synth_run -jobs $dbg::jobs
wait_on_run $synth_run
set status [get_property STATUS $synth_run]
puts "DBG_RESYNTH_STATUS $status"
if {![string match {*Complete*} $status]} {
    error "synth_1 did not complete: $status"
}
open_run $synth_run
dbg::check_opened_design top
set marked [get_nets -quiet -hier -filter {MARK_DEBUG == 1 && NAME =~ *dbg_rtovr*}]
puts "DBG_RTOVR_MARKED_NETS count=[llength $marked]"
if {[llength $marked] < 2347} {
    error "Expected at least 2347 marked RtoVR bits, got [llength $marked]"
}
set smi_marked [get_nets -quiet -hier -filter {MARK_DEBUG == 1 && NAME =~ *dbg_smi*}]
puts "DBG_SMI_MARKED_NETS count=[llength $smi_marked]"
if {[llength $smi_marked] < 30} {
    error "Expected at least 30 marked SMI VIN/VOUT bits, got [llength $smi_marked]"
}
exit 0
