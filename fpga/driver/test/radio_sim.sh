#!/bin/bash
# Runs modem_radio against test/fake_board.c. Usage: radio_sim.sh <program>
P=$1; fail=0
# name, exit code, text expected in the output, environment, arguments
t() {
	local out rc; out=$(env $4 "$P" $5 2>&1); rc=$?
	if [ $rc = "$2" ] && grep -qE -- "$3" <<<"$out"; then echo "PASS $1"
	else echo "FAIL $1 (exit $rc)"; echo "$out" | sed 's/^/     /'; fail=1; fi
}
t "defaults, TX muted"      0 'rate 10000000 10000000 lo 2400000000 2400000000 delay 01 05 att 359 loop 0 state a .*loudest 359 running 0 rate_in_run 0'  "FAKE_RX=-4:6 FAKE_TX=1:9"
t "40 MSPS, separate freqs" 0 'rate 40000000 40000000 lo 245000000[01] 580000000[01] .* att 80 '  "FAKE_RX=-4:6 FAKE_TX=1:9" "--rate 40e6 --freq 2.45e9 --tx-freq 5.8e9 --tx-att 20 --rx-gain 40"
t "low rate, FIR, loopback" 0 'rate 1000000 1000000 .* loop 1 .*agc 2'                      "FAKE_RX=-4:6 FAKE_TX=1:9" "--rate 1e6 --loopback --rx-gain auto"
t "timing far from usual"   0 'delay 90 a0 '                                              "FAKE_RX=-12:-6 FAKE_TX=-13:-7"
t "timing at the other end" 0 'delay 0c 0c '                                              "FAKE_RX=8:15 FAKE_TX=10:14"
t "small window warns"      0 'little margin'                                             "FAKE_RX=2:4 FAKE_TX=5:7"
t "no timing works"         1 'no timing works'                                           "FAKE_RX=20:20"
t "no AD9361"               1 'AD9361 setup: No such device'                              "FAKE_NO_CHIP=1"
t "modem in use"            1 "can't get the modem: .*busy"                               "FAKE_BUSY=1"
t "no board"                1 'spectra_modem0: No such file'                              "FAKE_NONE=1"
t "rate too high"           2 'rate must be'                                              "A=1" "--rate 50e6"
exit $fail
