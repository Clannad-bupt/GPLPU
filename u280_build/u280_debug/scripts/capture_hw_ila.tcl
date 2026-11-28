# Arm u_ila_0, wait for one trigger, and export both CSV and native ILA data.
# Usage: vivado -mode batch -source capture_hw_ila.tcl \
#          -tclargs download|download_any|load|hang|start OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN
#          -tclargs download_addr OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN HEX_ADDR
#            (HEX_ADDR = SLV1 window byte offset, e.g. 0x1090; triggers on accept && addr[13:0]==HEX_ADDR)
#          -tclargs download_wstrb OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN HEX_ADDR HEX_WSTRB
#            (HEX_WSTRB = 16-bit strobe, e.g. 0x000f; phantom-immune T5 trigger)

proc fail {message {code 1}} {
    puts stderr "AIACC_ILA_ERROR: $message"
    flush stderr
    exit $code
}

proc find_user_ila {device} {
    foreach ila [get_hw_ilas -quiet -of_objects $device] {
        set name [get_property NAME $ila]
        set cell_name [get_property -quiet CELL_NAME $ila]
        if {[string match "*u_ila_0*" $name] ||
            [string match "*u_ila_0*" $cell_name]} {
            return $ila
        }
    }

    # The HBM debug object is not a hw_ila. Accept the only ILA if Vivado has
    # renamed u_ila_0 to hw_ila_1 in Hardware Manager.
    set ilas [get_hw_ilas -quiet -of_objects $device]
    if {[llength $ilas] == 1} {
        return [lindex $ilas 0]
    }
    return ""
}

proc find_probe {ila pattern} {
    foreach probe [get_hw_probes -quiet -of_objects $ila] {
        set name [get_property NAME $probe]
        if {[string match $pattern $name]} {
            return $probe
        }
    }
    return ""
}

if {$argc < 5} {
    fail "usage: MODE OUT_DIR HW_SERVER_URL LTX_FILE TIMEOUT_MIN \[HEX_ADDR for download_addr\]" 2
}

set mode [lindex $argv 0]
set out_dir [file normalize [lindex $argv 1]]
set hw_server_url [lindex $argv 2]
set ltx_file [file normalize [lindex $argv 3]]
set timeout_min [lindex $argv 4]
set trig_addr ""
set trig_wstrb ""
if {$mode eq "download_addr" || $mode eq "download_wstrb"} {
    if {$argc < 6} {
        fail "$mode needs HEX_ADDR as 6th tclarg (SLV1 window byte offset, e.g. 0x1090)" 2
    }
    set trig_addr [lindex $argv 5]
}
if {$mode eq "download_wstrb"} {
    if {$argc < 7} {
        fail "download_wstrb needs HEX_WSTRB as 7th tclarg (16-bit strobe, e.g. 0x000f)" 2
    }
    set trig_wstrb [lindex $argv 6]
}

if {$mode ni {download download_any download_addr download_wstrb load hang start}} {
    fail "unsupported mode '$mode'; expected download, download_any, download_addr, download_wstrb, load, hang, or start" 2
}
if {![file isfile $ltx_file]} {
    fail "LTX does not exist: $ltx_file" 2
}
file mkdir $out_dir

open_hw_manager
if {[catch {connect_hw_server -url $hw_server_url} error]} {
    fail "connect_hw_server $hw_server_url failed: $error"
}
if {[catch {open_hw_target} error]} {
    fail "open_hw_target failed: $error"
}

set selected_device ""
set selected_ila ""
foreach device [get_hw_devices -quiet] {
    current_hw_device $device
    catch {set_property PROBES.FILE $ltx_file $device}
    catch {set_property FULL_PROBES.FILE $ltx_file $device}
    if {[catch {refresh_hw_device $device} refresh_error]} {
        puts "AIACC_ILA_INFO: skip device $device: $refresh_error"
        continue
    }
    set ila [find_user_ila $device]
    if {$ila ne ""} {
        set selected_device $device
        set selected_ila $ila
        break
    }
}

if {$selected_ila eq ""} {
    fail "u_ila_0 was not found; verify the debug bit and matching LTX are loaded"
}

current_hw_device $selected_device
current_hw_ila $selected_ila

# This is essential: stale probe compare values can cause an immediate trigger
# that captures only idle bus levels. reset_hw_ila restores all comparators to X.
reset_hw_ila $selected_ila
set_property CONTROL.DATA_DEPTH 4096 $selected_ila

# Vivado 2021.2 exposes these as read-only when the ILA was generated without
# advanced trigger/capture options. reset_hw_ila already restores the required
# BASIC_ONLY + AND + ALWAYS defaults, so do not write those properties here.

# 2026-11-05 (probe_spec v13): SMC 侧探针全删后，load/compute/store 三个
# 旧触发锚（cru_vin0/cru_fp16mul/cru_vout0）随之移除。v13 模式：
#   download     = dbg_smi_gif_wr 首个 sid0 IQ 写拍（[62]accept=1 且 addr[13:12]=01）
#   download_any = dbg_smi_gif_wr 首个 accept 拍（不限 region，P.4 触发 B：判别错配路由）
#   download_addr= dbg_smi_gif_wr accept=1 且 addr[13:0]==HEX_ADDR（附录 R.4，T3 线级仲裁）
#   start        = dbg_smi_rdi_start（不变）
#   hang         = dbg_smi_addr_clr 上升沿（stage 起点，窗口居中看全程下载+启动）
switch -- $mode {
    download {
        # gif_wr[62]=accept_qual, [61:48]=addr[13:0]；IQ sid0 区 addr[13:12]=2'b01
        # → 63b 比较：bit62=1, bit61=0, bit60=1, 其余 X
        set probe_patterns [list "*dbg_smi_gif_wr\[*" "*dbg_smi_gif_wr"]
        set compare_value eq63'b101XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
        set trigger_position 64
    }
    download_any {
        # 附录 P.4 触发 B：accept=1 即可触发，addr 全 X——beats 到 GIF 但错配
        # region/sid 时本触发必中，capture 的 addr 字段点名错配目标
        set probe_patterns [list "*dbg_smi_gif_wr\[*" "*dbg_smi_gif_wr"]
        set compare_value eq63'b1XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
        set trigger_position 64
    }
    download_addr {
        # 附录 R.4：精确地址触发——accept=1 且 addr[13:0]==HEX_ADDR（SLV1 窗内字节偏移）
        # 用途（T3 线级仲裁）：arm 0x1090 跑 mm_down 到挂死——从未触发=尾部未达 GIF（线级实证）
        set addr_int [expr {$trig_addr & 0x3FFF}]
        set addr_bits ""
        for {set i 13} {$i >= 0} {incr i -1} {
            append addr_bits [expr {($addr_int >> $i) & 1}]
        }
        set probe_patterns [list "*dbg_smi_gif_wr\[*" "*dbg_smi_gif_wr"]
        set compare_value "eq63'b1${addr_bits}XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
        set trigger_position 64
    }
    download_wstrb {
        # 附录 W.7 (T5)：精确地址+精确 strobe 触发——accept=1 且 addr[13:0]==HEX_ADDR
        # 且 wstrb==HEX_WSTRB。幻影空写拍 (wstrb=0) 天然免疫；用于 run#878 次拍
        # (0x1090/0x000F) 等唯一签名拍的二值判决
        set addr_int [expr {$trig_addr & 0x3FFF}]
        set addr_bits ""
        for {set i 13} {$i >= 0} {incr i -1} {
            append addr_bits [expr {($addr_int >> $i) & 1}]
        }
        set wstrb_int [expr {$trig_wstrb & 0xFFFF}]
        set wstrb_bits ""
        for {set i 15} {$i >= 0} {incr i -1} {
            append wstrb_bits [expr {($wstrb_int >> $i) & 1}]
        }
        set probe_patterns [list "*dbg_smi_gif_wr\[*" "*dbg_smi_gif_wr"]
        set compare_value "eq63'b1${addr_bits}${wstrb_bits}XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
        set trigger_position 64
    }
    load {
        # 兼容别名：v13 的 load 阶段观测 = download
        set probe_patterns [list "*dbg_smi_gif_wr\[*" "*dbg_smi_gif_wr"]
        set compare_value eq63'b101XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
        set trigger_position 64
    }
    hang {
        # stage 起点（计数清零沿）：前置 512 拍看上一 stage 尾，后 512 拍看下载流
        set probe_patterns [list "*dbg_smi_addr_clr*"]
        set compare_value eq1'b1
        set trigger_position 512
    }
    start {
        set probe_patterns [list "*dbg_smi_rdi_start*" "*rdi_start0109_out*"]
        set compare_value eq1'b1
        set trigger_position 0
    }
}

set trigger_probe ""
set matched_pattern ""
foreach probe_pattern $probe_patterns {
    set trigger_probe [find_probe $selected_ila $probe_pattern]
    if {$trigger_probe ne ""} {
        set matched_pattern $probe_pattern
        break
    }
}
if {$trigger_probe eq ""} {
    puts stderr "AIACC_ILA_AVAILABLE_PROBES:"
    foreach probe [get_hw_probes -quiet -of_objects $selected_ila] {
        puts stderr "  [get_property NAME $probe]"
    }
    fail "none of trigger probes '$probe_patterns' was found on $selected_ila"
}

set_property CONTROL.TRIGGER_POSITION $trigger_position $selected_ila
set_property TRIGGER_COMPARE_VALUE $compare_value $trigger_probe

puts "AIACC_ILA_DEVICE: [get_property NAME $selected_device]"
puts "AIACC_ILA_CORE: [get_property NAME $selected_ila]"
puts "AIACC_ILA_TRIGGER: [get_property NAME $trigger_probe] == $compare_value"
puts "AIACC_ILA_TRIGGER_PATTERN: $matched_pattern"
puts "AIACC_ILA_TRIGGER_POSITION: $trigger_position"
puts "AIACC_ILA_DEPTH: 4096"

run_hw_ila $selected_ila
puts "AIACC_ILA_ARMED: mode=$mode"
flush stdout

if {[catch {wait_on_hw_ila -timeout $timeout_min $selected_ila} wait_error]} {
    puts stderr "AIACC_ILA_TIMEOUT: $wait_error"
    flush stderr
    exit 3
}

# Vivado 2021.2 can return from wait_on_hw_ila at timeout without raising a
# Tcl error. Refuse to export an empty two-line CSV as if it were a capture.
set core_status [get_property STATUS.CORE_STATUS $selected_ila]
set sample_count [get_property STATUS.SAMPLE_COUNT $selected_ila]
puts "AIACC_ILA_STATUS: core_status=$core_status sample_count=$sample_count"
if {$sample_count <= 0} {
    puts stderr "AIACC_ILA_TIMEOUT: no samples captured; status=$core_status"
    flush stderr
    exit 3
}

set ila_data [upload_hw_ila_data $selected_ila]
set csv_file [file join $out_dir "${mode}_capture.csv"]
set native_file [file join $out_dir "${mode}_capture.ila"]
write_hw_ila_data -force -csv_file $csv_file $ila_data
write_hw_ila_data -force $native_file $ila_data

puts "AIACC_ILA_CAPTURED: $csv_file"
puts "AIACC_ILA_NATIVE: $native_file"
flush stdout
close_hw_manager
exit 0
