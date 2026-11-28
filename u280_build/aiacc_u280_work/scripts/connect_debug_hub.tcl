# Runs after link_design and immediately before opt_design.
# The HBM-enabled design contains an automatically inserted dbg_hub.  Its
# clock port must be connected in the linked design; doing this in a run hook
# avoids changing synthesis inputs or requiring a new synthesis run.

set debug_hubs [get_debug_cores -quiet dbg_hub]
if {[llength $debug_hubs] != 1} {
    error "Expected exactly one dbg_hub after link_design, got [llength $debug_hubs]"
}

set debug_clock_driver_pin [get_pins -quiet \
    u_design_1_wrapper/design_1_i/clk_wiz_1/inst/clkout1_buf/O]
if {[llength $debug_clock_driver_pin] != 1} {
    error "Expected exactly one AIACC clock BUFG output pin, got [llength $debug_clock_driver_pin]"
}

set debug_clock [get_clocks -quiet -of_objects $debug_clock_driver_pin]
if {[llength $debug_clock] != 1} {
    set debug_clock [get_clocks -quiet clk_out1_design_1_clk_wiz_1_0]
}
if {[llength $debug_clock] != 1} {
    error "Expected exactly one 100 MHz AIACC debug clock, got [llength $debug_clock]"
}
set debug_clock_period [get_property PERIOD [lindex $debug_clock 0]]
if {![string is double -strict $debug_clock_period] ||
    [expr {abs(double($debug_clock_period) - 10.0)}] > 0.001} {
    error "Debug-hub clock period must be 10.000 ns, got '$debug_clock_period'"
}

set debug_clock_nets [get_nets -quiet -of_objects $debug_clock_driver_pin]
if {[llength $debug_clock_nets] != 1} {
    error "Expected exactly one direct AIACC clock net for dbg_hub, got [llength $debug_clock_nets]"
}

set debug_hub [lindex $debug_hubs 0]
set_property C_CLK_INPUT_FREQ_HZ 100000000 $debug_hub
set_property C_ENABLE_CLK_DIVIDER false $debug_hub
connect_debug_port dbg_hub/clk [lindex $debug_clock_nets 0]

puts "CODEX_DEBUG_HUB_CLOCK_OK core=$debug_hub driver_pin=$debug_clock_driver_pin net=[lindex $debug_clock_nets 0] clock=[get_property NAME [lindex $debug_clock 0]] period=$debug_clock_period"
