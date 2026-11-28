set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

set AIACC u_aiacc_top_f
set SMC   u_aiacc_top_f/u_smc
set SMI   u_aiacc_top_f/u_smi_top

# 1) u_ldb / u_stb 的存活 pin 叶子名（按关键词过滤、去重）
proc dump_pins {cell kw} {
    set names {}
    foreach p [get_pins -quiet $cell/*] {
        set leaf [file tail $p]
        if {[regexp $kw $leaf]} { lappend names $leaf }
    }
    set names [lsort -unique $names]
    puts "DIAG5 PINS $cell ([llength $names] matched '$kw'):"
    puts "DIAG5   $names"
}
dump_pins u_aiacc_top_f/u_smc/u_ldb {valid|ready|addr|len|size|burst|resp|last|strb|ar|r|aw|w|b}
dump_pins u_aiacc_top_f/u_smc/u_stb {valid|ready|addr|len|size|burst|resp|last|strb|ar|r|aw|w|b}

# 2) u_smc 范围内与 ldb/stb 相关的 net 叶子名
foreach pat {*ldb*arvalid* *ldb*arready* *ldb*araddr* *stb*awready* *stb*wready* *stb*awsize* *stb*awburst* *stb*bresp*} {
    set hits {}
    foreach n [get_nets -quiet $SMC/$pat] { lappend hits [string range $n [string length "$SMC/"] end] }
    puts "DIAG5 SMCNET $pat ([llength $hits]): [lrange $hits 0 6]"
}

# 3) aiacc_top_f 范围的 de_ldb/de_stb 打包网
foreach pat {de_ldb_arvalid* de_ldb_araddr* de_ldb_rvalid* de_stb_awvalid* de_stb_awaddr* de_stb_wvalid*} {
    set hits {}
    foreach n [get_nets -quiet $AIACC/$pat] { lappend hits [string range $n [string length "$AIACC/"] end] }
    puts "DIAG5 AIACCNET $pat ([llength $hits]): [lrange $hits 0 10]"
}

# 4) SMI: err_stb / outstanding / done 的去向
foreach pat {*err_stb* *iq_outstanding* *outstanding_inst_num* *smi_iq_done* *batch_done*} {
    set hits {}
    foreach n [get_nets -quiet $SMI/$pat] { lappend hits [string range $n [string length "$SMI/"] end] }
    puts "DIAG5 SMINET $pat ([llength $hits]): [lrange $hits 0 10]"
}
puts "DIAG5 lsu cells: [get_cells -quiet $SMI/u_lsu_complete_*]"
foreach lc [get_cells -quiet $SMI/u_lsu_complete_*] {
    set pins {}
    foreach p [get_pins -quiet $lc/*] { lappend pins [file tail $p] }
    puts "DIAG5 $lc pins: [lsort $pins]"
}
puts "DIAG5 CR pins *done*/*done*: [get_pins -quiet $SMI/u_ctrl_regs/*done*]"
close_design
exit 0
