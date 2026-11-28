# hbm_2stack_probe.tcl — 8G 双 stack 配置演练(不改源文件,只验证 IP 重参数化)
# 目的:
#   1) 验证 hbm_0 从 1 stack/4GB -> 2 stack/8GB、SAXI_00..03+SAXI_16..19、
#      AXI_ADDR_SIZE=33 的 set_property 序列能被 Vivado 接受并重新生成;
#   2) 生成后从 hbm_0.veo 导出真实端口表(AXI_16..19 / HBM_REF_CLK_1 /
#      APB_1 / DRAM_1 / apb_complete_1 是否存在),供 top.v 改端口映射;
#   3) 验证两个转换器 IP ADDR_WIDTH 32->33。
# 用法: run_vivado_job.sh synth_probe scripts/hbm_2stack_probe.tcl 3600
set work_root /home/weizhi.zhou/u280_build_20260911/aiacc_u280_work
set probe_dir $work_root/work/hbm_probe
file delete -force $probe_dir
file mkdir $probe_dir
set_param general.maxThreads 8

create_project hbm_probe $probe_dir/proj -part xcu280-fsvh2892-2L-e -force

# ---- 1. HBM IP: 复刻 synth_project.tcl 的 import + DIS_REF_CLK_BUFG ----
import_ip -files $work_root/fpga/ip/hbm_0/hbm_0.xci
set hbm_ip [get_ips hbm_0]
if {[llength $hbm_ip] != 1} { error "import hbm_0 failed" }
set_property CONFIG.USER_DIS_REF_CLK_BUFG true $hbm_ip

# ---- 2. 8G 双 stack 增量(与 synth_project.tcl 将写入的保持一致) ----
foreach {prop val} [list \
    USER_HBM_STACK       2 \
    USER_AXI_ADDR_SIZE   33 \
    USER_SAXI_04         false \
    USER_SAXI_05         false \
    USER_SAXI_06         false \
    USER_SAXI_07         false \
    USER_SAXI_16         true \
    USER_SAXI_17         true \
    USER_SAXI_18         true \
    USER_SAXI_19         true \
    USER_SWITCH_ENABLE_01 TRUE \
] {
    set rc [catch {set_property CONFIG.$prop $val $hbm_ip} msg]
    puts "PROBE_SET CONFIG.$prop <- $val rc=$rc $msg"
}

foreach prop [list \
    USER_HBM_STACK USER_HBM_DENSITY USER_MEMORY_DISPLAY USER_AXI_ADDR_SIZE \
    USER_SINGLE_STACK_SELECTION USER_SWITCH_ENABLE_00 USER_SWITCH_ENABLE_01 \
    USER_DIS_REF_CLK_BUFG USER_HBM_REF_CLK_0 USER_HBM_REF_CLK_1 \
] {
    set rc [catch {get_property CONFIG.$prop $hbm_ip} msg]
    puts "PROBE_PARAM $prop rc=$rc value=$msg"
}
for {set i 0} {$i < 32} {incr i} {
    set p [format "USER_SAXI_%02d" $i]
    puts "PROBE_SAXI [format %02d $i] = [get_property CONFIG.$p $hbm_ip]"
}

# ---- 3. 两个转换器: ADDR_WIDTH 32 -> 33 ----
import_ip -files $work_root/fpga/ip/axi_dwidth_converter_0/axi_dwidth_converter_0.xci
import_ip -files $work_root/fpga/ip/axi_protocol_converter_hbm/axi_protocol_converter_hbm.xci
set dwc [get_ips axi_dwidth_converter_0]
set pc  [get_ips axi_protocol_converter_hbm]
foreach {obj name} [list $dwc dwc $pc pc] {
    set rc [catch {set_property CONFIG.ADDR_WIDTH 33 $obj} msg]
    puts "PROBE_SET $name ADDR_WIDTH <- 33 rc=$rc $msg"
    puts "PROBE_PARAM $name ADDR_WIDTH = [get_property CONFIG.ADDR_WIDTH $obj]"
}

# ---- 4. 生成全部 IP 输出产品(不综合) ----
generate_target all [get_ips]
puts "PROBE_GENERATE_DONE"

# ---- 5. 导出 hbm_0 端口表(.veo 例化模板) ----
set veo [glob -nocomplain $probe_dir/proj/hbm_probe.gen/sources_1/ip/hbm_0/hbm_0.veo]
if {$veo eq ""} { error "hbm_0.veo not generated" }
set fp [open $veo r]
set text [read $fp]
close $fp
set portfile [open $probe_dir/hbm_0_ports.txt w]
foreach line [split $text "\n"] {
    if {[regexp {^\s*\.([A-Za-z_0-9]+)\s*\(} $line -> pname]} {
        puts $portfile $pname
    }
}
close $portfile
puts "PROBE_PORTS_DUMPED $probe_dir/hbm_0_ports.txt"
close_project
puts "PROBE_OK"
exit 0
