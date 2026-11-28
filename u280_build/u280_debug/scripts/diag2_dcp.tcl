set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

puts "DIAG2 full u_iq_26:   [get_cells -quiet -hier *u_iq_26*]"
puts "DIAG2 full u_smi_top: [get_cells -quiet -hier *u_smi_top*]"
puts "DIAG2 ldb inst (filter REF=ldb_top):"
set c 0
foreach cell [get_cells -quiet -hier -filter {REF_NAME == ldb_top}] {
    puts "DIAG2   LDBTOP $cell"
    incr c
    if {$c >= 12} break
}
puts "DIAG2 stb inst (filter REF=stb_top):"
set c 0
foreach cell [get_cells -quiet -hier -filter {REF_NAME == stb_top}] {
    puts "DIAG2   STBTOP $cell"
    incr c
    if {$c >= 12} break
}
puts "DIAG2 ctrl regs: [get_cells -quiet -hier -filter {REF_NAME == smi_ctrl_regs}]"
set iq26 [get_cells -quiet -hier *u_iq_26]
if {[llength $iq26]} {
    puts "DIAG2 iq26 REF=[get_property REF_NAME $iq26]"
    puts "DIAG2 iq26 err pins: [get_pins -quiet $iq26/err*]"
    puts "DIAG2 iq26 outst pins: [get_pins -quiet $iq26/outstanding_inst_num*]"
}
set clkpin [get_pins -quiet -hier -filter {NAME =~ *clkout1_buf/O}]
puts "DIAG2 clkout1_buf pins: $clkpin"
close_design
exit 0
