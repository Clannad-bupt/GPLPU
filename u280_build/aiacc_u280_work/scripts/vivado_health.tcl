set_param board.repoPaths /home/weizhi.zhou/board_repo/XilinxBoardStore

puts "CODEX_VIVADO_VERSION=[version -short]"
puts "CODEX_PART_COUNT=[llength [get_parts -quiet xcu280-fsvh2892-2L-e]]"
puts "CODEX_BOARD_COUNT=[llength [get_board_parts -quiet xilinx.com:au280:part0:1.1]]"

if {[llength [get_parts -quiet xcu280-fsvh2892-2L-e]] != 1} {
    error "xcu280 part is unavailable"
}
if {[llength [get_board_parts -quiet xilinx.com:au280:part0:1.1]] != 1} {
    error "AU280 board part is unavailable"
}

puts "CODEX_VIVADO_HEALTH_OK"
exit 0
