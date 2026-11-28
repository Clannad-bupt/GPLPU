set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_dir $work_root/build/ip_preflight

set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore
file delete -force $project_dir
file mkdir $project_dir

create_project ip_preflight $project_dir -part xcu280-fsvh2892-2L-e -force
set_property BOARD_PART xilinx.com:au280:part0:1.1 [current_project]

set fp_xci_files [glob -nocomplain $work_root/fpga/ip/floating_point_*/*.xci]
if {[llength $fp_xci_files] != 6} {
    error "Expected six floating-point XCI files, got [llength $fp_xci_files]"
}

foreach xci $fp_xci_files {
    read_ip $xci
}

source $work_root/scripts/config_fp_latency.tcl

close_project
puts "CODEX_IP_PREFLIGHT_OK"
exit 0
