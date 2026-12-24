# Out-of-context synthesis + place & route of the modem with its AD9361 pins.
# Only the AD9361 pins are placed, no bitstream: this measures size and timing.
#   vivado -mode batch -nojournal -nolog -source vivado/top/impl_modem_radio.tcl
# Needs build/ip/{xfft_256,tx_xfft_256} (gen_fft_ip.tcl, tx/create_ifft.tcl).
set part xc7a50tcsg325-1
set root [file normalize [file join [file dirname [info script]] .. ..]]  ;# fpga/
cd $root   ;# generated files name their .mem files relative to fpga/
set out "$root/build/vivado_modem_radio"
file mkdir $out
create_project -in_memory -part $part
set_property target_language Verilog [current_project]
foreach ip {xfft_256 tx_xfft_256} {
    read_ip "$root/build/ip/$ip/$ip.xci"
    generate_target synthesis [get_ips $ip]
    synth_ip [get_ips $ip]
}
# rtl/vendor is unused by the current RX / TX
add_files [concat [glob $root/rtl/top/*.v] [glob $root/rtl/radio/*.v] [glob $root/rtl/tx/*.v] [glob $root/rtl/rx/*.v] [glob $root/rtl/common/*.v]]
set_property file_type SystemVerilog [get_files $root/rtl/*.v]
set_property include_dirs [list "$root/rtl" "$root/rtl/rx" "$root/rtl/common" "$root/rtl/generated"] [current_fileset]
read_xdc "$root/vivado/top/modem_radio_top.xdc"

synth_design -top modem_radio_top -part $part -mode out_of_context
source "$root/vivado/top/modem_radio_top_cdc_post_synth.xdc"
write_checkpoint -force "$out/synth.dcp"
report_utilization -hierarchical -file "$out/synth_util_hier.txt"
report_timing_summary -file "$out/synth_timing.txt"

opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force "$out/routed.dcp"
report_utilization               -file "$out/impl_util.txt"
report_utilization -hierarchical -file "$out/impl_util_hier.txt"
report_timing_summary -max_paths 20 -file "$out/impl_timing.txt"
foreach c {clk clk_bit rfic_clk} {
    report_timing -from [get_clocks $c] -to [get_clocks $c] -max_paths 20 -nworst 1 -file "$out/impl_paths_$c.txt"
}
report_bus_skew   -file "$out/bus_skew.txt"
report_exceptions -file "$out/exceptions.txt"
report_cdc -details -file "$out/cdc.txt"
report_route_status -file "$out/route_status.txt"
report_drc        -file "$out/drc.txt"
puts "=== MODEM_RADIO IMPL DONE ==="
exit
