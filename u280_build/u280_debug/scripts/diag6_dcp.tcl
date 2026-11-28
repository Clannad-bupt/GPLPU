set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

set A u_aiacc_top_f
set SMI u_aiacc_top_f/u_smi_top
set CR  u_aiacc_top_f/u_smi_top/u_ctrl_regs

foreach probe [list \
    {us3_arvalid} {us3_arready} {us3_araddr[*]} {us3_arlen[*]} {us3_arsize[*]} {us3_arburst[*]} \
    {us3_rvalid} {us3_rready} {us3_rdata[*]} {us3_rresp[*]} {us3_rlast} \
    {us3_awvalid} {us3_awready} {us3_awaddr[*]} {us3_awlen[*]} {us3_awsize[*]} {us3_awburst[*]} \
    {us3_wvalid} {us3_wready} {us3_wdata[*]} {us3_wstrb[*]} {us3_wlast} \
    {us3_bvalid} {us3_bready} {us3_bresp[*]}] {
    puts "DIAG6 $probe = [llength [get_nets -quiet $A/$probe]]"
}

# SMI 侧: 所有 err/outstanding/batch 相关的 net 叶子名（限量打印）
foreach pat {*err* *outstand* *batch*} {
    set hits {}
    foreach n [get_nets -quiet $SMI/$pat] { lappend hits [string range $n 24 end] }
    puts "DIAG6 SMINET $pat ([llength $hits]): [lrange $hits 0 24]"
}
puts "DIAG6 SMIPIN *batch* = [get_pins -quiet $CR/*batch*]"
puts "DIAG6 SMIPIN smi_iq_done_r_reg_0 = [get_pins -quiet $CR/smi_iq_done_r_reg_0]"
puts "DIAG6 SMI all iq cells u_iq_2x: [get_cells -quiet $SMI/u_iq_2?]"
close_design
exit 0
