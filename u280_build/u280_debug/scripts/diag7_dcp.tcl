set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

set bmc [get_cells -quiet u_aiacc_top_f/u_atcbmc300]
if {![llength $bmc]} {
    set bmc [get_cells -quiet -hier -filter {REF_NAME =~ atcbmc300*}]
    puts "DIAG7 bmc fallback cells: $bmc"
    set bmc [lindex $bmc 0]
}
puts "DIAG7 BMC cell = $bmc REF=[get_property REF_NAME $bmc]"

foreach spec [list \
    {us3_arvalid 1} {us3_arready 1} {us3_araddr[*] 40} {us3_arlen[*] 8} {us3_arsize[*] 3} {us3_arburst[*] 2} \
    {us3_rvalid 1} {us3_rready 1} {us3_rdata[*] 128} {us3_rresp[*] 2} {us3_rlast 1} \
    {us3_awvalid 1} {us3_awready 1} {us3_awaddr[*] 40} {us3_awlen[*] 8} {us3_awsize[*] 3} {us3_awburst[*] 2} \
    {us3_wvalid 1} {us3_wready 1} {us3_wdata[*] 128} {us3_wstrb[*] 16} {us3_wlast 1} \
    {us3_bvalid 1} {us3_bready 1} {us3_bresp[*] 2}] {
    lassign $spec p expect
    set n [llength [get_pins -quiet $bmc/$p]]
    set flag [expr {$n == $expect ? "OK" : "!!"}]
    puts "DIAG7 BMC PIN $p = $n (expect $expect) $flag"
}

# 顺带确认 CR done/ready 类 pin
set CR u_aiacc_top_f/u_smi_top/u_ctrl_regs
puts "DIAG7 CR rdi_done_bus pins: [get_pins -quiet $CR/rdi_done_bus\[\*\]]"
puts "DIAG7 CR rdi_start pin:   [get_pins -quiet $CR/rdi_start]"
puts "DIAG7 CR smi_iq_done_r_reg_0: [get_pins -quiet $CR/smi_iq_done_r_reg_0]"
close_design
exit 0
