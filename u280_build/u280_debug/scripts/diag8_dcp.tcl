set script_dir [file dirname [file normalize [info script]]]
source $script_dir/debug_common.tcl
open_checkpoint $dbg::orig_dcp

proc census {kw} {
    set pins [get_pins -quiet -hier *$kw*]
    puts "DIAG8 KW $kw pins=[llength $pins]"
    set shown 0
    foreach p $pins {
        if {[string match "*u_atcbmc300*" $p] || [string match "*hbm_axi_path*" $p] ||
            [string match "*u_smc/*" $p] || [string match "*u_aiacc_top_f/*" $p]} {
            puts "DIAG8    pin $p"
            incr shown
            if {$shown >= 8} break
        }
    }
}

foreach kw {arready araddr arlen arsize arburst rvalid rresp rlast awready awlen awburst wready bvalid bresp} {
    census $kw
}
close_design
exit 0
