# diag9: 预演 DCP 上 u_hbm_axi_path_0 的时钟相关 pin、BUFG 输出、aclk 网段
# 目的: 找出 ILA 采样时钟在 pre_ctrlfix DCP 里的正确取法
set dcp [file normalize [file join [file dirname [file normalize [info script]]] .. build synth_orig top.dcp]]
open_checkpoint $dcp
puts [clock format [clock seconds]]

puts "== A. u_hbm_axi_path_0 上含 clk/rst 的边界 pin =="
set cell u_hbm_axi_path_0
foreach p [get_pins -quiet -of_objects [get_cells -quiet $cell] \
        -filter {NAME =~ *clk* || NAME =~ *rst*}] {
    puts "  PIN $p  dir=[get_property DIRECTION $p]"
}

puts "== B. get_pins u_hbm_axi_path_0/aclk （精确） =="
puts "  >> [get_pins -quiet $cell/aclk]"

puts "== C. BUFG clkout1 pin =="
set bg [get_pins -quiet u_design_1_wrapper/design_1_i/clk_wiz_1/inst/clkout1_buf/O]
puts "  >> $bg  ([llength $bg])"
if {[llength $bg] == 1} {
    puts "  NET on it: [get_nets -quiet -of_objects $bg]"
    puts "  CLK on it: [get_clocks -quiet -of_objects $bg]"
}

puts "== D. 本 DCP 里的所有时钟对象 =="
puts "  >> [get_clocks -quiet]"
puts "== E. HBM IP/BD 相关 clock net 候选 =="
foreach n [get_nets -quiet -hier -filter {NAME =~ *bmc_aclk*}] { puts "  NET $n" }
foreach n [get_nets -quiet -hier -filter {NAME =~ *clk_out1*}] { puts "  NET $n" }

puts "== F. s_axi_arvalid pin 的反例验证（应=1） =="
puts "  >> [get_pins -quiet $cell/s_axi_arvalid]"
puts "DIAG9_DONE"
