#!/bin/sh
# modem_radio_top: the modem looped through its AD9361 pins (Verilator).
# Extra arguments go to the simulator, see tb/top/modem_top_tb.v.
set -e
cd "$(dirname "$0")/../.."
out=build/modem_radio_sim; mkdir -p $out
verilator --binary --timing -O3 -j 4 -DRADIO -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
  -Irtl/generated -Irtl -Irtl/rx -Irtl/common -I. --top-module modem_top_tb --Mdir $out/obj -o sim \
  tb/top/modem_top_tb.v rtl/top/modem_top.v rtl/top/modem_radio_top.v rtl/radio/*.v tb/radio/ad9361_model.v tb/radio/xil_io_models.v rtl/tx/*.v rtl/rx/*.v rtl/common/*.v \
  tb/tx/tx_xfft_256_model.v tb/rx/stubs/xfft_256.v > $out/compile.log 2>&1 || { tail -40 $out/compile.log; exit 1; }
$out/obj/sim "$@" | tee $out/result.txt
grep -q "MODEM PASS" $out/result.txt
