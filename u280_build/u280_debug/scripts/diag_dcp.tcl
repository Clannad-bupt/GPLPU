set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp
puts "DIAG current_design=[current_design]"
puts "DIAG top=[get_property TOP [current_design]] part=[get_property PART [current_design]]"
puts "DIAG top-level cells count=[llength [get_cells -quiet *]]"
foreach c [lrange [lsort [get_cells -quiet *]] 0 39] {
    puts "DIAG L1CELL $c ([get_property REF_NAME $c])"
}
puts "DIAG cells matching *u_smi_top*: [llength [get_cells -quiet -hier *u_smi_top*]]"
puts "DIAG cells matching *u_ldb*:     [llength [get_cells -quiet -hier *u_ldb*]]"
puts "DIAG cells matching *u_iq_26*:   [llength [get_cells -quiet -hier *u_iq_26*]]"
puts "DIAG cells matching *aiacc*:     [llength [get_cells -quiet -hier *aiacc*]]"
puts "DIAG cells total(hier):          [llength [get_cells -quiet -hier *]]"
puts "DIAG clocks: [get_clocks -quiet *]"
puts "DIAG debug cores: [get_debug_cores -quiet *]"
close_design
exit 0
