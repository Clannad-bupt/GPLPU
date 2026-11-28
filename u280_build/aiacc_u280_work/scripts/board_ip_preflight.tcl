set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_dir $work_root/build/board_ip_preflight
set ip_root $work_root/fpga/ip

set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
if {[llength [get_board_parts -quiet xilinx.com:au280:part0:1.1]] != 1} {
    error "AU280 board part is unavailable"
}

file delete -force $project_dir
file mkdir $project_dir
create_project board_ip_preflight $project_dir -part xcu280-fsvh2892-2L-e -force
set_property BOARD_PART xilinx.com:au280:part0:1.1 [current_project]

foreach ip_name [list axi_dwidth_converter_0 bank_sram_xilinx clk_wiz_hbm hbm_0] {
    set xci $ip_root/$ip_name/$ip_name.xci
    if {![file exists $xci]} {
        error "Missing XCI: $xci"
    }
    read_ip $xci
}

set dwc [get_ips axi_dwidth_converter_0]
puts "CODEX_DWC_BEFORE si_id_width=[get_property CONFIG.SI_ID_WIDTH $dwc] si_data_width=[get_property CONFIG.SI_DATA_WIDTH $dwc] mi_data_width=[get_property CONFIG.MI_DATA_WIDTH $dwc] addr_width=[get_property CONFIG.ADDR_WIDTH $dwc]"
set_property CONFIG.SI_ID_WIDTH 12 $dwc
if {[get_property CONFIG.SI_ID_WIDTH $dwc] ne "12"} {
    error "Failed to set axi_dwidth_converter_0 SI_ID_WIDTH=12"
}
puts "CODEX_DWC_AFTER si_id_width=[get_property CONFIG.SI_ID_WIDTH $dwc] si_data_width=[get_property CONFIG.SI_DATA_WIDTH $dwc] mi_data_width=[get_property CONFIG.MI_DATA_WIDTH $dwc] addr_width=[get_property CONFIG.ADDR_WIDTH $dwc]"

set protocol_ip_name axi_protocol_converter_hbm
set protocol_xci $ip_root/$protocol_ip_name/$protocol_ip_name.xci
if {[file exists $protocol_xci]} {
    read_ip $protocol_xci
} else {
    create_ip -name axi_protocol_converter -vendor xilinx.com -library ip -version 2.1 \
        -module_name $protocol_ip_name -dir $ip_root
}

set protocol_ip [get_ips $protocol_ip_name]
set_property -dict [list \
    CONFIG.SI_PROTOCOL {AXI4} \
    CONFIG.MI_PROTOCOL {AXI3} \
    CONFIG.TRANSLATION_MODE {2} \
    CONFIG.READ_WRITE_MODE {READ_WRITE} \
    CONFIG.ADDR_WIDTH {32} \
    CONFIG.DATA_WIDTH {256} \
    CONFIG.ID_WIDTH {0} \
] $protocol_ip

puts "CODEX_PROTOCOL_CONFIG si=[get_property CONFIG.SI_PROTOCOL $protocol_ip] mi=[get_property CONFIG.MI_PROTOCOL $protocol_ip] translation=[get_property CONFIG.TRANSLATION_MODE $protocol_ip] rw=[get_property CONFIG.READ_WRITE_MODE $protocol_ip] addr=[get_property CONFIG.ADDR_WIDTH $protocol_ip] data=[get_property CONFIG.DATA_WIDTH $protocol_ip] id=[get_property CONFIG.ID_WIDTH $protocol_ip]"

generate_target all [get_ips]
generate_target instantiation_template $protocol_ip
report_ip_status

set hbm [get_ips hbm_0]
foreach index {00 01 02 03 04 05 06 07} {
    set prop CONFIG.USER_SAXI_$index
    puts "CODEX_HBM_PORT_$index=[get_property $prop $hbm]"
}

close_project
puts "CODEX_BOARD_IP_PREFLIGHT_OK"
exit 0
