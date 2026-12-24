#!/bin/sh
# modem_host_top: host packets through the modem and the AD9361 pins (Verilator).
set -e
cd "$(dirname "$0")/../.."
out=build/modem_host_sim; mkdir -p $out
verilator --binary --timing -O3 -j 4 -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
  -Irtl/generated -Irtl -Irtl/rx -Irtl/common -I. --top-module modem_host_tb --Mdir $out/obj -o sim \
  tb/top/modem_host_tb.v rtl/top/*.v rtl/host/*.v rtl/radio/*.v tb/radio/ad9361_model.v tb/radio/xil_io_models.v rtl/tx/*.v rtl/rx/*.v rtl/common/*.v \
  tb/tx/tx_xfft_256_model.v tb/rx/stubs/xfft_256.v > $out/compile.log 2>&1 || { tail -40 $out/compile.log; exit 1; }
$out/obj/sim "$@" | tee $out/result.txt
grep -q "HOST PASS" $out/result.txt
