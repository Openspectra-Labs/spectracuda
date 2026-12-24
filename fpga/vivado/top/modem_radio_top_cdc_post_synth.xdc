# Applied after synthesis. Gray pointers of all async FIFOs: the bits of
# one pointer must arrive within one source period of each other.
# "names" fails loudly rather than silently matching nothing.
# The optional prefix lets the LiteX design (soc/modem_timing.tcl) use it too.
proc names {re} {
    set c [get_cells -hier -regexp -filter {IS_SEQUENTIAL} "(.*/)?$re"]
    if {![llength $c]} { error "modem_radio_top_cdc_post_synth.xdc: no cells match $re" }
    return $c
}
set_bus_skew 8.000  -from [names {u_modem/u_tx/crossing/wg_reg\[[0-9]+\]}] -to [names {u_modem/u_tx/crossing/wg1_reg\[[0-9]+\]}]
set_bus_skew 10.000 -from [names {u_modem/u_tx/crossing/rg_reg\[[0-9]+\]}] -to [names {u_modem/u_tx/crossing/rg1_reg\[[0-9]+\]}]
foreach f {u_i2_cdc u_dsc_cdc} {
    set_bus_skew 10.000 -from [names "u_modem/u_rx/$f/wgray_reg\\\[\[0-9\]+\\\]"] -to [names "u_modem/u_rx/$f/wgray_r1_reg\\\[\[0-9\]+\\\]"]
}
# u_dsc_cdc's write side never looks at "full", so its read pointer has no
# return crossing; only u_i2_cdc has one.
set_bus_skew 8.000 -from [names {u_modem/u_rx/u_i2_cdc/rgray_reg\[[0-9]+\]}] -to [names {u_modem/u_rx/u_i2_cdc/rgray_w1_reg\[[0-9]+\]}]
# Radio FIFOs. The RX one is always read, so its full flag only feeds the
# overflow status; its read pointer still crosses back.
set_bus_skew 8.000  -from [names {u_radio/u_rx_fifo/wgray_reg\[[0-9]+\]}] -to [names {u_radio/u_rx_fifo/wgray_r1_reg\[[0-9]+\]}]
set_bus_skew 10.000 -from [names {u_radio/u_rx_fifo/rgray_reg\[[0-9]+\]}] -to [names {u_radio/u_rx_fifo/rgray_w1_reg\[[0-9]+\]}]
set_bus_skew 10.000 -from [names {u_radio/u_tx_fifo/wgray_reg\[[0-9]+\]}] -to [names {u_radio/u_tx_fifo/wgray_r1_reg\[[0-9]+\]}]
set_bus_skew 8.000  -from [names {u_radio/u_tx_fifo/rgray_reg\[[0-9]+\]}] -to [names {u_radio/u_tx_fifo/rgray_w1_reg\[[0-9]+\]}]
