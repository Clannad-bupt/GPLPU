set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set project_dir $work_root/build/preflight_bram_ooc
set part_name xcu280-fsvh2892-2L-e

file delete -force $project_dir
file mkdir $project_dir
create_project preflight_bram_ooc $project_dir -part $part_name -force

set xci $work_root/fpga/ip/bank_sram_xilinx/bank_sram_xilinx.xci
import_ip -files $xci
set ip_obj [get_ips bank_sram_xilinx]
config_ip_cache -disable_for_ip $ip_obj
set cache_disabled [config_ip_cache -is_ip_disabled $ip_obj]
puts "CODEX_BRAM_PREFLIGHT_CACHE disabled=$cache_disabled"
if {![string is true -strict $cache_disabled]} {
    error "Failed to disable cache for bank_sram_xilinx"
}
generate_target all $ip_obj

set bank_ooc_xdc [get_files -all -quiet -of_objects $ip_obj \
    -filter {NAME =~ *bank_sram_xilinx_ooc.xdc}]
if {[llength $bank_ooc_xdc] != 1} {
    error "Expected one generated bank OOC XDC, got [llength $bank_ooc_xdc]"
}
set bank_ooc_path [get_property NAME $bank_ooc_xdc]
set fh [open $bank_ooc_path w]
puts $fh {create_clock -name TS_CLKA -period 10.000 [get_ports clka]}
puts $fh {create_clock -name TS_CLKB -period 10.000 [get_ports clkb]}
close $fh
set_property PROCESSING_ORDER EARLY $bank_ooc_xdc
puts "CODEX_BRAM_PREFLIGHT_PATCHED path=$bank_ooc_path cache_disabled=$cache_disabled"

create_ip_run $ip_obj
set run_obj [get_runs bank_sram_xilinx_synth_1]
launch_runs $run_obj -jobs 4
wait_on_run $run_obj

set status [get_property STATUS $run_obj]
set progress [get_property PROGRESS $run_obj]
puts "CODEX_BRAM_PREFLIGHT_RUN progress=$progress status=$status"
if {$progress ne "100%" || ![string match "*Complete*" $status]} {
    error "BRAM OOC synthesis failed"
}

open_run $run_obj
foreach port_name {clka clkb} {
    set port_obj [get_ports -quiet $port_name]
    set clocks [get_clocks -quiet -of_objects $port_obj]
    puts "CODEX_BRAM_PREFLIGHT_PORT port=$port_name ports=[llength $port_obj] clocks=[llength $clocks]"
    if {[llength $clocks] == 0} {
        error "No OOC clock found on $port_name"
    }
    foreach clk $clocks {
        puts "CODEX_BRAM_PREFLIGHT_CLOCK port=$port_name name=[get_property NAME $clk] period=[get_property PERIOD $clk]"
        if {[expr {abs(double([get_property PERIOD $clk]) - 10.0)}] > 0.001} {
            error "BRAM OOC clock on $port_name is not 10 ns"
        }
    }
}

puts "CODEX_BRAM_PREFLIGHT_OK"
close_project
exit 0
