# debug_common.tcl — U280 debug build 共享配置与工具函数
# 被 insert_ila.tcl / implement_debug.tcl 公用。
# 全程只读 /home/bupt 下文件，所有输出写入 /home/juno1023/u280_debug/build。

namespace eval dbg {
    # ---- 路径 ----
    set script_dir [file dirname [file normalize [info script]]]
    set local_build [file normalize [file join $script_dir .. build]]
    if {[info exists ::env(U280_WORK_ROOT)]} {
        set work_root [file normalize $::env(U280_WORK_ROOT)]
    } else {
        set work_root [file normalize [file join $script_dir .. .. aiacc_u280_work]]
    }

    # 综合 DCP（bupt 开放读权限后可用；也可用环境变量 U280_SRC_DCP 覆盖，
    # 例如先指到 build/pre_ctrlfix_20260728T142545Z_synth_8smc/.../top.dcp 做预演）
    variable src_dcp
    if {[info exists ::env(U280_SRC_DCP)]} {
        set src_dcp $::env(U280_SRC_DCP)
    } else {
        set src_dcp $work_root/build/synth_8smc/aiacc_u280.runs/synth_1/top.dcp
    }

    # 本地副本路径（open_checkpoint 直接打开远程路径会在其旁边写 .Xil，必须拷本地）
    set orig_dcp_dir $local_build/synth_orig
    set orig_dcp     $local_build/synth_orig/top.dcp
    set ila_dcp_dir  $local_build/synth_ila
    set ila_dcp      $local_build/synth_ila/top_ila.dcp
    set impl_dir     $local_build/impl_ila

    # 工程副本（copyproj 阶段拷入，排除旧 impl_1）。
    # 必须在工程上下文里插 ILA/实现：standalone 打开 top.dcp 时全部 IP 是黑盒
    # （INBB-3），HBM 也不会插入 dbg_hub；工程上下文能解析 .runs 下各 IP 子 DCP。
    set proj_dir     $local_build/project_synth_8smc
    set proj_xpr     $proj_dir/aiacc_u280.xpr

    # ---- 器件/时钟 ----
    set expected_part xcu280-fsvh2892-2L-e
    # 100 MHz AIACC 时钟的 BUFG 输出 pin（与 connect_debug_hub.tcl多措并举保持一致）
    set clk_driver_pin u_design_1_wrapper/design_1_i/clk_wiz_1/inst/clkout1_buf/O
    set clk_fallback_name clk_out1_design_1_clk_wiz_1_0
    set expected_clk_period_ns 10.0

    # ---- ILA 参数（可用环境变量覆盖）----
    variable ila_depth
    if {[info exists ::env(U280_ILA_DEPTH)]} {
        set ila_depth $::env(U280_ILA_DEPTH)
    } else {
        set ila_depth 4096
    }

    set jobs 8
    if {[info exists ::env(VIVADO_JOBS)]} { set jobs $::env(VIVADO_JOBS) }
}

proc dbg::require_one {objects desc} {
    if {[llength $objects] != 1} {
        error "Expected exactly one $desc, got [llength $objects]: $objects"
    }
    return [lindex $objects 0]
}

# 取得 100 MHz AIACC 时钟 net（综合后未实现阶段 net 在 BUFG 输出上）
proc dbg::get_aiacc_clock_net {} {
    set pin [get_pins -quiet $dbg::clk_driver_pin]
    if {[llength $pin] == 1} {
        set clk [get_clocks -quiet -of_objects $pin]
        set net [get_nets -quiet -of_objects $pin]
    }
    if {![info exists net] || [llength $net] != 1} {
        set clk [get_clocks -quiet $dbg::clk_fallback_name]
        set net [get_nets -quiet -of_objects [get_pins -quiet -leaf \
            -of_objects [get_nets -quiet -segments -hier \
                -filter "NAME =~ *clkout1*"] ]]
        # fallback 到直接按时钟找下游 net
        if {[llength $clk] == 1} {
            set clk_net_candidates [get_nets -quiet -of_objects $clk]
            if {[llength $clk_net_candidates] >= 1} {
                set net [list [lindex $clk_net_candidates 0]]
            }
        }
    }
    if {[llength $clk] != 1} {
        error "AIACC 100 MHz clock not found (expected $dbg::clk_fallback_name)"
    }
    set period [get_property PERIOD [lindex $clk 0]]
    if {![string is double -strict $period] ||
        [expr {abs(double($period) - $dbg::expected_clk_period_ns)}] > 0.001} {
        error "AIACC clock period mismatch: expected $dbg::expected_clk_period_ns ns, got '$period'"
    }
    set net1 [dbg::require_one $net "AIACC clock net on BUFG output"]
    puts "DBG_CLK_OK net=$net1 clock=[get_property NAME [lindex $clk 0]] period=$period"
    return $net1
}

# 校验 DCP 器件与设计名
proc dbg::check_opened_design {expected_top} {
    set part [get_property PART [current_design]]
    if {$part ne $dbg::expected_part} {
        error "Part mismatch: expected $dbg::expected_part, got $part"
    }
    set top [get_property TOP [current_design]]
    puts "DBG_DESIGN_OK top=$top part=$part"
}
