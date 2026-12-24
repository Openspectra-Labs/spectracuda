# modem_top clocks: clk = TD + FD + IQ ports, clk_bit = bit domains.
create_clock -name clk -period 10.000 [get_ports clk]
create_clock -name clk_bit -period 8.000 [get_ports clk_bit]
set_false_path -from [get_ports arst]
# The clocks are asynchronous. Do NOT use set_clock_groups here: it overrides
# set_max_delay, so the FIFO crossings would go unchecked. Every crossing path
# is bounded by one destination period instead (no hold check, no skew).
set_max_delay -datapath_only 8.000  -from [get_clocks clk]     -to [get_clocks clk_bit]
set_max_delay -datapath_only 10.000 -from [get_clocks clk_bit] -to [get_clocks clk]
