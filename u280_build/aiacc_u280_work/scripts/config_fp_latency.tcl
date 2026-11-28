set fp_latency_map [dict create \
    floating_point_Add_FP16_L3_FPADD 2 \
    floating_point_Add_FP32_L3_FPADD 2 \
    floating_point_Add_FP32_L1_FP5TO1 1 \
    floating_point_Mul_FP16_L4_FPMUL 2 \
    floating_point_Mul_FP32_L4_FPMUL 2 \
    floating_point_Mul_FP32_L3_FP16MUL 2 \
]
set fp_ooc_clock_hz 100000000

set fp_invariant_properties [list \
    CONFIG.Maximum_Latency \
    CONFIG.C_Rate \
    CONFIG.Operation_Type \
    CONFIG.Add_Sub_Value \
    CONFIG.A_Precision_Type \
    CONFIG.Result_Precision_Type \
    CONFIG.C_Optimization \
    CONFIG.C_Mult_Usage \
    CONFIG.Flow_Control \
    CONFIG.Has_RESULT_TREADY \
    CONFIG.Has_ACLKEN \
    CONFIG.Has_ARESETn \
]

proc fp_summary {stage ip_obj} {
    puts "CODEX_FP_${stage} name=[get_property NAME $ip_obj] latency=[get_property CONFIG.C_Latency $ip_obj] ooc_clock_hz=[get_property CONFIG.ACLK_INTF.FREQ_HZ $ip_obj] rate=[get_property CONFIG.C_Rate $ip_obj] operation=[get_property CONFIG.Operation_Type $ip_obj] add_sub=[get_property CONFIG.Add_Sub_Value $ip_obj] a_precision=[get_property CONFIG.A_Precision_Type $ip_obj] result_precision=[get_property CONFIG.Result_Precision_Type $ip_obj] optimization=[get_property CONFIG.C_Optimization $ip_obj] mult_usage=[get_property CONFIG.C_Mult_Usage $ip_obj]"
}

set fp_before [dict create]
set fp_ip_objects {}

dict for {ip_name latency} $fp_latency_map {
    set ip_obj [get_ips -quiet $ip_name]
    if {[llength $ip_obj] != 1} {
        error "Expected exactly one IP named $ip_name, got [llength $ip_obj]"
    }

    set maximum_latency [string tolower [get_property CONFIG.Maximum_Latency $ip_obj]]
    if {$maximum_latency ni {false 0}} {
        error "$ip_name has unexpected Maximum_Latency=$maximum_latency"
    }

    foreach prop $fp_invariant_properties {
        dict set fp_before $ip_name $prop [get_property $prop $ip_obj]
    }

    fp_summary BEFORE $ip_obj
    set_property -dict [list \
        CONFIG.C_Latency $latency \
        CONFIG.ACLK_INTF.FREQ_HZ $fp_ooc_clock_hz \
    ] $ip_obj
    if {[get_property CONFIG.C_Latency $ip_obj] ne $latency} {
        error "Latency update failed for $ip_name"
    }
    if {[get_property CONFIG.ACLK_INTF.FREQ_HZ $ip_obj] ne "$fp_ooc_clock_hz"} {
        error "$ip_name OOC clock frequency update failed"
    }
    fp_summary AFTER_SET $ip_obj
    lappend fp_ip_objects $ip_obj
}

dict for {ip_name latency} $fp_latency_map {
    set ip_obj [get_ips $ip_name]
    foreach prop $fp_invariant_properties {
        set before_value [dict get $fp_before $ip_name $prop]
        set after_value [get_property $prop $ip_obj]
        if {$before_value ne $after_value} {
            error "$ip_name unexpectedly changed $prop: '$before_value' -> '$after_value'"
        }
    }
}

generate_target all $fp_ip_objects
report_ip_status

dict for {ip_name latency} $fp_latency_map {
    set ip_obj [get_ips $ip_name]
    if {[get_property CONFIG.C_Latency $ip_obj] ne $latency} {
        error "$ip_name latency changed after generate_target"
    }
    if {[get_property CONFIG.ACLK_INTF.FREQ_HZ $ip_obj] ne "$fp_ooc_clock_hz"} {
        error "$ip_name OOC clock frequency changed after generate_target"
    }
    fp_summary AFTER_GENERATE $ip_obj
}

puts "CODEX_FP_LATENCY_CONFIG_OK"
