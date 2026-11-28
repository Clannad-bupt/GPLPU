set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

set SMI u_aiacc_top_f/u_smi_top
set LDB u_aiacc_top_f/u_smc/u_ldb
set STB u_aiacc_top_f/u_smc/u_stb

# 1) get_cells 模式变体对比
puts "DIAG3 P1 nohier exact : [llength [get_cells -quiet $SMI/u_iq_26]]"
puts "DIAG3 P2 hier leaf    : [llength [get_cells -quiet -hier u_iq_26]]"
puts "DIAG3 P3 hier fullpath: [llength [get_cells -quiet -hier $SMI/u_iq_26]]"

# 2) u_iq_NN 的全部 pin（找 err / outstanding 实际名称）
foreach iq {u_iq_24 u_iq_25 u_iq_26 u_iq_27} {
    puts "DIAG3 PINS $iq :"
    foreach p [lsort [get_pins -quiet $SMI/$iq/*]] {
        puts "DIAG3    pin $p"
    }
}

# 3) u_ctrl_regs pins
puts "DIAG3 PINS u_ctrl_regs (rdi/ir/batch/done 相关):"
foreach p [lsort [get_pins -quiet $SMI/u_ctrl_regs/*rdi* $SMI/u_ctrl_regs/*ir_err* $SMI/u_ctrl_regs/*done* $SMI/u_ctrl_regs/*batch*]] {
    puts "DIAG3    pin $p"
}
puts "DIAG3 NETS in u_ctrl_regs batch/done: [get_nets -quiet -hier $SMI/u_ctrl_regs/*done* ] [get_nets -quiet -hier $SMI/u_ctrl_regs/*batch*]"

# 4) LDB / STB 端口名核对
puts "DIAG3 LDB ar* pins: [lsort [get_pins -quiet $LDB/ar*]]"
puts "DIAG3 LDB r*  pins: [lsort [get_pins -quiet $LDB/rvalid $LDB/rready $LDB/rlast]] [llength [get_pins -quiet $LDB/rdata\[\*\]]] [llength [get_pins -quiet $LDB/rresp\[\*\]]]"
puts "DIAG3 STB aw* pins: [lsort [get_pins -quiet $STB/awvalid $STB/awready]] awaddr=[llength [get_pins -quiet $STB/awaddr\[\*\]]] awlen=[llength [get_pins -quiet $STB/awlen\[\*\]]]"
puts "DIAG3 STB w/b pins: wvalid=[llength [get_pins -quiet $STB/wvalid]] wdata=[llength [get_pins -quiet $STB/wdata\[\*\]]] wstrb=[llength [get_pins -quiet $STB/wstrb\[\*\]]] bresp=[llength [get_pins -quiet $STB/bresp\[\*\]]]"

# 5) outstanding nets 直查
puts "DIAG3 NETS iq_outstanding_26: [get_nets -quiet -hier $SMI/iq_outstanding_26\[\*\]]"
puts "DIAG3 NETS ir_err: [get_nets -quiet -hier $SMI/ir_err]"
puts "DIAG3 NETS csr_rdi_start: [get_nets -quiet -hier $SMI/csr_rdi_start]"
close_design
exit 0
