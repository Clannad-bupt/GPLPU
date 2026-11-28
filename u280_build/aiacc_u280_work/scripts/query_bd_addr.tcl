open_project /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work/build/synth_1smc/aiacc_u280.xpr
open_bd_design [get_files design_1.bd]
foreach obj [list \
    [get_bd_intf_ports M00_AXI_PCIE_MM] \
    [get_bd_intf_pins axi_interconnect_0/M00_AXI] \
    [get_bd_intf_pins axi_interconnect_0/S00_AXI] \
    [get_bd_intf_pins xdma_0/M_AXI] \
    [get_bd_cells axi_interconnect_0] \
    [get_bd_cells xdma_0]] {
    puts "CODEX_OBJ $obj CLASS=[get_property CLASS $obj]"
    foreach prop [lsort [list_property $obj]] {
        if {[string match -nocase "*addr*" $prop]} {
            puts "CODEX_PROP $obj $prop=[get_property $prop $obj]"
        }
    }
}
close_project
exit 0
