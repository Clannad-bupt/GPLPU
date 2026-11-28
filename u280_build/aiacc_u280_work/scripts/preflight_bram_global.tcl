set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_dir $work_root/build/preflight_bram_global
set part_name xcu280-fsvh2892-2L-e

file delete -force $project_dir
file mkdir $project_dir
create_project preflight_bram_global $project_dir -part $part_name -force

set xci $work_root/fpga/ip/bank_sram_xilinx/bank_sram_xilinx.xci
import_ip -files $xci
set ip_obj [get_ips bank_sram_xilinx]
set xci_obj [get_files -all */bank_sram_xilinx.xci]
if {[llength $xci_obj] != 1} {
    error "Expected one imported bank_sram_xilinx XCI, got [llength $xci_obj]"
}
set_property GENERATE_SYNTH_CHECKPOINT false $xci_obj
if {[string tolower [get_property GENERATE_SYNTH_CHECKPOINT $xci_obj]] ni {false 0}} {
    error "Failed to disable BRAM OOC checkpoint"
}
generate_target all $ip_obj

read_verilog $work_root/scripts/preflight_bram_global_top.v
add_files -fileset constrs_1 $work_root/scripts/preflight_bram_global.xdc
set_property top preflight_bram_global_top [get_filesets sources_1]
update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 4
wait_on_run synth_1
set run_obj [get_runs synth_1]
set status [get_property STATUS $run_obj]
set progress [get_property PROGRESS $run_obj]
puts "CODEX_BRAM_GLOBAL_RUN progress=$progress status=$status"
if {$progress ne "100%" || ![string match "*Complete*" $status]} {
    error "BRAM global synthesis failed"
}

if {[llength [get_runs -quiet bank_sram_xilinx_synth_1]] != 0} {
    error "Unexpected BRAM OOC run exists while checkpoint generation is disabled"
}

open_run synth_1
set clocks [get_clocks -quiet -of_objects [get_ports clk]]
if {[llength $clocks] != 1} {
    error "Expected one top-level 100 MHz clock, got [llength $clocks]"
}
set period [get_property PERIOD [lindex $clocks 0]]
puts "CODEX_BRAM_GLOBAL_CLOCK period=$period"
if {[expr {abs(double($period) - 10.0)}] > 0.001} {
    error "Top-level BRAM clock is not 10 ns"
}

set brams [get_cells -hier -filter {REF_NAME =~ RAMB*}]
puts "CODEX_BRAM_GLOBAL_PRIMITIVES count=[llength $brams]"
if {[llength $brams] == 0} {
    error "No RAMB primitives were inferred"
}

puts "CODEX_BRAM_GLOBAL_OK"
close_project
exit 0
