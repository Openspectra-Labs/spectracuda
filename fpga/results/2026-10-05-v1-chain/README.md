# v1 chain verification results (2026-10-05)

RTL: branch `fpga-restructure-soft`, commit `6069391` (steps 1-3: protected
header, IL2, DMRS, payload crc16 + RS(255,223) in fabric) plus the harness
record changes committed with this folder (output labels and result files
only; no RTL change).
Golden model: spectracuda `acb8434` (`fpga/sim/golden_ref_v3.py`).
Simulator: Verilator 5.020. **No Vivado run** (resources and timing not
measured for this round).

Chain under test, TX and RX:

    payload bytes -> crc16 -> RS(255,223) -> block (byte) interleaver
      -> conv_v27 (r 1/2) -> pad -> interleaver2 (per symbol)
      -> QPSK / 16-QAM / 64-QAM, DMRS every 16/32/64 data symbols
    protected 2-symbol BPSK header (crc16 + conv_v27); 4-bit soft decision

C = clocks per input sample at 100 MHz: C = 2.5 is 40 Msps, 5 is 20 Msps,
10 is 10 Msps; C = 1 is a 2.5x over-rate stress.

## Summary

| Suite | What it checks | Result | Output file |
|---|---|---|---|
| RS decoder unit | `rs_dec.v` vs Python `ReedSolomonCode`, 285 codewords (full + shortened), 0-40 symbol errors, full rate and with gaps | 285/285 both runs, 0 wrong bytes / flags (101 uncorrectable in Python, all flagged) | `rs_dec_results.json` |
| TX bit domain | `tx_bit_domain.v` output stream vs Python (header, crc, RS, interleavers, conv, IL2, DMRS tokens), with and without output stalls | 46/46 bit-exact | `tx_bit_results.json` |
| RTL TX -> Python RX | `tx_top` IQ samples vs Python's own IFFT grids (1 LSB oracle), plus underrun and bad-symbol recovery runs; Python `rx_process` on the RTL samples | 3/3 runs sample-exact; 8/8 frames decoded by Python, payload exact (8 to 60,000 bits) | `tx_top_results.json` |
| Python TX -> RTL RX | full `rx_top` on Python frames, clean and with CFO + AWGN (6-35 dB), C = 1 to 20 | 14/14 | `frame_v3.txt`, `frame_v3_results.json` |
| RTL TX -> RTL RX | `tx_top` IQ straight into `rx_top`, 40 Msps, no Python in the signal path | 7/7, bytes exact, crc_ok and rs_ok set | `loopback.txt`, `loopback_results.json` |
| Golden fixtures | 7 frames, bit-exact vs Python and every dump identical at C = 1 and C = 10; stored in `fpga/fixtures/frames/` | 7/7 | `capture_golden.txt` |
| Rate matrix (Rule 0) | 10 configs x C = 1, 2.5, 5, 10, 20, bit-exact vs Python and FFT output (I1) identical across rates | 49/49 (long-frame config skips C = 1, see limits) | `rate_matrix_results.txt`, `rate_matrix.console.txt` |
| FD stage | `rx_freq_domain` alone vs the fixtures: normal, stalls, late config, wrap, collision, no-training, error | 87/87 | `fd_stage.txt` |
| BD stage | `rx_bit_domain` alone vs the fixtures: normal, two frames, error header, rates | 44/44 | `bd_stage.txt` |

## Python TX -> RTL RX, per case

Every case: header fields equal (length, mod, crc16, rs_m8, conv_v27, DMRS
code, user bytes); RTL payload bytes equal Python's decode; bit domain exact
on its own inputs (Python decoding the RTL's soft values gives the RTL's
bytes); crc_ok / rs_ok as Python; no FIFO overflow or error flag.

| bits | mod | DMRS | CFO | SNR dB | C | soft values identical / within 1 | B1 peak (of 2,048) |
|---|---|---|---|---|---|---|---|
| 64 | QPSK | off | 0 | clean | 1 | 100% / 100% | 512 |
| 2,000 | 16-QAM | 16 | 0 | clean | 1 | 100% / 100% | 1,189 |
| 16,384 | 64-QAM | 16 | 0 | clean | 1 | 100% / 100% | 1,264 |
| 8,000 | QPSK | 32 | 0 | clean | 1 | 100% / 100% | 1,248 |
| 24,000 | 16-QAM | 64 | 0 | clean | 2.5 | 100% / 100% | 342 |
| 16,384 | 64-QAM | 16 | 0.003 | 30 | 1 | 96.2% / 100% | 1,264 |
| 8,000 | 16-QAM | 16 | -0.002 | 25 | 2.5 | 96.0% / 100% | 262 |
| 4,000 | QPSK | 16 | 0.001 | 15 | 10 | 91.6% / 99.2% | 2 |
| 30,000 | 64-QAM | 32 | 0 | 35 | 2.5 | 97.3% / 100% | 348 |
| 512 | 64-QAM | off | 0 | clean | 5 | 100% / 100% | 2 |
| 8,000 | 16-QAM | 16 | 0 | 12 | 1 | 81.4% / 97.6% | 1,231 |
| 8,000 | QPSK | 16 | 0.001 | 6 | 2.5 | 81.5% / 96.9% | 280 |
| 16,384 | 64-QAM | 16 | 0 | 20 | 20 | 89.2% / 99.7% | 2 |
| 60,000 | 64-QAM | 64 | 0 | clean | 2.5 | 100% / 100% | 447 |

All 14 deliver the sent payload with 0 byte errors.

## Commands (from `fpga/`, `PY=../.venv/bin/python`)

    $PY sim/run_rs_dec.py
    $PY sim/tx/run_bit_tests.py
    $PY sim/tx/run_top_tests.py
    $PY sim/run_frame_v3.py --jobs 7
    $PY sim/tx/run_loopback.py
    sim/capture_golden.sh
    sim/rate_matrix.sh
    $PY sim/run_fd_stage.py
    $PY sim/run_bd_stage.py

Each writes its full output under `fpga/build/` (gitignored); this folder
keeps the summaries.

## Known limits and open items

- Soft values differ from Python below ~20 dB because the RTL's FFT window
  can sit 2-5 samples from Python's (both inside the CP; sync front end).
  Bytes still match (RS corrects); soft-value identity is gated at >= 20 dB.
- C = 1 cannot carry frames over ~16 kbit (64-QAM brings 4.5 coded
  bits/clock there, the Viterbi takes ~2): the long-frame config runs at
  C >= 2.5 only. At the real rates every frame size passes.
- RX accepts only the v1 profile (crc16, rs_m8, conv_v27); other header
  codes give cfg_err.
- FFT/IFFT are simulation models (`tb/rx/stubs/xfft_256.v`,
  `tb/tx/tx_xfft_256_model.v`), not the Xilinx IP netlist.
- Not yet measured: LUT / BRAM / DSP and timing at -1 for this round.
