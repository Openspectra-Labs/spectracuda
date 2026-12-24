#!/bin/sh
# ad9361_phy against Xilinx's unisim IO primitives (xsim).
set -e
V=${VIVADO_BIN:-/home/abhi/work/xilinx/2025.2/Vivado/bin}
R=$(cd "$(dirname "$0")/../.." && pwd); mkdir -p $R/build/phy_xsim; cd $R/build/phy_xsim
$V/xvlog -sv $R/rtl/radio/ad9361_phy.v $R/tb/radio/ad9361_model.v $R/tb/radio/ad9361_phy_tb.v $V/../data/verilog/src/glbl.v > xvlog.txt
$V/xelab -L unisims_ver ad9361_phy_tb glbl -s top -timescale 1ns/1ps > xelab.txt
$V/xsim top -R | tee result.txt
grep -q "PHY PASS" result.txt
