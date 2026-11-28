set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

set SMI u_aiacc_top_f/u_smi_top
set CR  u_aiacc_top_f/u_smi_top/u_ctrl_regs
set LDB u_aiacc_top_f/u_smc/u_ldb
set STB u_aiacc_top_f/u_smc/u_stb

# SMI 侧 net 直查（不打 -hier）
puts "DIAG4 net err_ldb        = [llength [get_nets -quiet $SMI/err_ldb]]"
puts "DIAG4 net err_ldbaxi     = [llength [get_nets -quiet $SMI/err_ldbaxi]]"
puts "DIAG4 net err_stb        = [llength [get_nets -quiet $SMI/err_stb]]"
puts "DIAG4 net err_stbaxi     = [llength [get_nets -quiet $SMI/err_stbaxi]]"
puts "DIAG4 net ir_err         = [llength [get_nets -quiet $SMI/ir_err]]"
puts "DIAG4 net csr_rdi_start  = [llength [get_nets -quiet $SMI/csr_rdi_start]]"
puts "DIAG4 net iq_out24\[\*\]   = [llength [get_nets -quiet $SMI/iq_outstanding_24\[\*\]]] : [get_nets -quiet $SMI/iq_outstanding_24\[\*\]]"
puts "DIAG4 net iq_out26\[\*\]   = [llength [get_nets -quiet $SMI/iq_outstanding_26\[\*\]]] : [get_nets -quiet $SMI/iq_outstanding_26\[\*\]]"
puts "DIAG4 net CR/batch_done  = [llength [get_nets -quiet $CR/batch_done]]"
puts "DIAG4 net CR/smi_iq_done_r = [llength [get_nets -quiet $CR/smi_iq_done_r]]"
puts "DIAG4 pin CR/rdi_start   = [llength [get_pins -quiet $CR/rdi_start]]"
puts "DIAG4 pin CR/ir_err_in   = [llength [get_pins -quiet $CR/ir_err_in]]"

# LDB 端口
foreach p {arvalid arready rvalid rready rlast} {
    puts "DIAG4 LDB pin $p = [llength [get_pins -quiet $LDB/$p]]"
}
puts "DIAG4 LDB pin araddr\[\*\] = [llength [get_pins -quiet $LDB/araddr\[\*\]]]"
puts "DIAG4 LDB pin arlen\[\*\]  = [llength [get_pins -quiet $LDB/arlen\[\*\]]]"
puts "DIAG4 LDB pin arsize\[\*\] = [llength [get_pins -quiet $LDB/arsize\[\*\]]]"
puts "DIAG4 LDB pin arburst\[\*\]= [llength [get_pins -quiet $LDB/arburst\[\*\]]]"
puts "DIAG4 LDB pin rdata\[\*\]  = [llength [get_pins -quiet $LDB/rdata\[\*\]]]"
puts "DIAG4 LDB pin rresp\[\*\]  = [llength [get_pins -quiet $LDB/rresp\[\*\]]]"

# STB 端口
foreach p {awvalid awready wvalid wready wlast bvalid bready} {
    puts "DIAG4 STB pin $p = [llength [get_pins -quiet $STB/$p]]"
}
puts "DIAG4 STB pin awaddr\[\*\] = [llength [get_pins -quiet $STB/awaddr\[\*\]]]"
puts "DIAG4 STB pin awlen\[\*\]  = [llength [get_pins -quiet $STB/awlen\[\*\]]]"
puts "DIAG4 STB pin awsize\[\*\] = [llength [get_pins -quiet $STB/awsize\[\*\]]]"
puts "DIAG4 STB pin awburst\[\*\]= [llength [get_pins -quiet $STB/awburst\[\*\]]]"
puts "DIAG4 STB pin wdata\[\*\]  = [llength [get_pins -quiet $STB/wdata\[\*\]]]"
puts "DIAG4 STB pin wstrb\[\*\]  = [llength [get_pins -quiet $STB/wstrb\[\*\]]]"
puts "DIAG4 STB pin bresp\[\*\]  = [llength [get_pins -quiet $STB/bresp\[\*\]]]"
close_design
exit 0
