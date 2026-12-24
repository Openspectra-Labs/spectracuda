# Clock crossings of the LiteX design. Run after synthesis (needs the clocks).
# Every crossing is an async FIFO, a two-flop synchronizer or a reset
# synchronizer; each is bounded by one destination period, see modem_top.xdc.
set sys   [get_clocks -of_objects [get_nets sys_clk]]
# taken at a flop: the net name does not survive synthesis
set modem [get_clocks -of_objects [get_pins modem_host_top/u_mr/u_radio/ce_d_reg/C]]
set rfic  [get_clocks ad9364_rfic_rx_clk_p]
# PCIe Gen1 runs its lane clock at 125 MHz: the 250 MHz input of the clock mux
# (Gen2) is never selected, so it is not analysed.
set sel [get_pins -of_objects [get_cells -hierarchical -filter {REF_NAME == BUFGCTRL}] -filter {REF_PIN_NAME == S1}]
if {[llength $sel] != 1} { error "modem_timing.tcl: expected one BUFGCTRL (PCIe pclk), found [llength $sel]" }
set_case_analysis 0 $sel
set_case_analysis 1 [get_pins -of_objects [get_cells -of_objects $sel] -filter {REF_PIN_NAME == S0}]
# the reference clock, and the transceiver output clock with its MMCM clocks
set pcie [get_clocks -include_generated_clocks {pcie_x1_clk_p txoutclk_*}]
foreach {n c} [list sys $sys modem $modem rfic $rfic] {
    if {[llength $c] != 1} { error "modem_timing.tcl: expected one $n clock, found '$c'" }
}
if {[llength $pcie] < 4} { error "modem_timing.tcl: PCIe clocks not found: $pcie" }
foreach {a b t} [list $sys $modem 10.0  $modem $sys 8.0  $modem $rfic 8.0  $rfic $modem 10.0 \
                      $sys $rfic 8.0  $sys $pcie 8.0  $pcie $sys 8.0] {
    set_max_delay -datapath_only $t -from $a -to $b
}
source [file join [file dirname [info script]] .. vivado top modem_radio_top_cdc_post_synth.xdc]
