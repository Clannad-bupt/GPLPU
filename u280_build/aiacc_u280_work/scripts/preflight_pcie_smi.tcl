set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_dir $work_root/build/preflight_pcie_smi_4x4_64k
set report_dir $work_root/reports/preflight_pcie_smi_4x4_64k
set part_name xcu280-fsvh2892-2L-e
set board_name xilinx.com:au280:part0:1.1

file delete -force $project_dir
file delete -force $report_dir
file mkdir $project_dir
file mkdir $report_dir

set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
create_project pcie_smi_preflight $project_dir -part $part_name -force
set_property BOARD_PART $board_name [current_project]
set_property target_language Verilog [current_project]

source $work_root/.ctrlfix_stage/design_1.tcl
validate_bd_design
save_bd_design

set xdma [get_bd_cells -quiet xdma_0]
if {[llength $xdma] != 1} {
    error "Expected exactly one xdma_0 cell"
}
foreach {property expected} [list \
    axilite_master_en true \
    axilite_master_size 64 \
    axilite_master_scale Kilobytes \
    pciebar2axibar_axil_master 0x80000000 \
    xdma_rnum_chnl 4 \
    xdma_wnum_chnl 4 \
] {
    set actual [get_property CONFIG.$property $xdma]
    if {![string equal -nocase $actual $expected]} {
        error "Preflight mismatch: CONFIG.$property=$actual expected=$expected"
    }
    puts "CODEX_XDMA_PROPERTY CONFIG.$property=$actual"
}

set axil_space [get_bd_addr_spaces -quiet xdma_0/M_AXI_LITE]
if {[llength $axil_space] != 1} {
    error "Expected exactly one XDMA M_AXI_LITE address space"
}
set axil_segments [get_bd_addr_segs -quiet -of_objects $axil_space]
if {[llength $axil_segments] != 1} {
    error "Expected exactly one M_AXI_LITE segment, got $axil_segments"
}
set axil_offset [get_property OFFSET $axil_segments]
set axil_range [get_property RANGE $axil_segments]
puts "CODEX_XDMA_AXIL_SEGMENT name=$axil_segments offset=$axil_offset range=$axil_range"
proc numeric_value {value} {
    if {[regexp -nocase {^([0-9]+)([KMG])$} $value -> count suffix]} {
        set shifts [dict create K 10 M 20 G 30]
        return [expr {$count << [dict get $shifts [string toupper $suffix]]}]
    }
    return [expr {$value}]
}
if {[numeric_value $axil_offset] != 0x80000000 ||
    [numeric_value $axil_range] != 0x00010000} {
    error "M_AXI_LITE segment mismatch: offset=$axil_offset range=$axil_range"
}

report_ip_status -file $report_dir/ip_status.rpt
write_bd_tcl -force $report_dir/design_1_resolved.tcl
puts "CODEX_PCIE_SMI_PREFLIGHT_OK h2c=4 c2h=4 user_bar_bytes=65536 axi_base=0x80000000 axi_range=0x00010000"
close_project
exit 0
