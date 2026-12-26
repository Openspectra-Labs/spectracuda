# Preamble search fix: real frames lost next to a tone or DC offset

Date: 2026-12-26. File: `rtl/rx/frame_sync.v`. All results are simulation
(Verilator, behavioural FFT model), not hardware.

## What failed

With a steady tone or a DC offset at about the noise level or above, the
Verilog receiver missed most real frames, although the frames were 10 to 20 dB
stronger than the tone. Python decoded every one of them.

## Why

Schmidl-Cox looks for a signal that repeats. A steady tone and a DC offset
repeat too, so both receivers trigger falsely on them.

- **Verilog, before:** the search has one waiting slot (`pend`). While the
  receiver replayed one false frame (about 1,000 samples), the next false peak
  took the slot, and the search then ignored everything else, including a
  much stronger real preamble.
- **Python:** after a bad header it moves one sample on and searches the same
  buffered samples again, taking the strongest peak. It loses nothing.

The existing tests used clean frames, noise and frequency offset, never a
tone or DC, so they could not show this.

## Fix

A stronger peak now replaces the one in the waiting slot.

```verilog
// before
if (!pend && over_thresh && (!have_best || better)) begin
// after
if (over_thresh && (!have_best || better)) begin
    pend <= 1'b0;
```

## Before and after

`sim/run_false_trigger.py`: 60 QPSK frames of 125 bytes per case, 40 Msps,
CFO 0.1 subcarrier. Levels are relative to the noise; frames are at 20 dB SNR
except "noise 10 dB". Before: 13 of 16 cases fail. After: 0 of 16.

| Case | RTL before | RTL after | Python | Triggers before | Triggers after |
|---|---|---|---|---|---|
| clean 20 dB | 60 | **60** | 60 | 60 | 60 |
| noise 10 dB | 60 | **60** | 60 | 60 | 60 |
| back to back | 60 | **60** | 60 | 60 | 60 |
| back to back + tone | 59 | **60** | 60 | 66 | 65 |
| dc -1 dB | 58 | **60** | 60 | 89 | 87 |
| dc +0 dB | 40 | **60** | 60 | 170 | 164 |
| dc +3 dB | 16 | **60** | 60 | 191 | 181 |
| dc +10 dB | 12 | **60** | 60 | 193 | 185 |
| tone -1 dB | 58 | **60** | 60 | 95 | 95 |
| tone +0 dB | 32 | **60** | 60 | 165 | 158 |
| tone +3 dB | 13 | **60** | 60 | 187 | 179 |
| tone +10 dB | 12 | **60** | 60 | 195 | 183 |
| two -1 dB | 58 | **60** | 60 | 86 | 86 |
| two +0 dB | 31 | **60** | 60 | 160 | 155 |
| two +3 dB | 9 | **60** | 60 | 186 | 177 |
| two +10 dB | 12 | **60** | 60 | 193 | 179 |

False triggers still happen (triggers above 60). They no longer cost strong
frames. Frames close in strength to the tone are not tested.

## Regression with the fix

| Suite | Result |
|---|---|
| RX, 10 frame types x 5 sample rates (the `rate_matrix.sh` cases) | 49 / 49 bit-exact, FFT output identical at every rate |
| `run_frame_v3.py` | 14 / 14 |
| `run_header_v3.py` | 80 / 80 |
| `run_fd_stage.py`, `run_bd_stage.py`, `run_rs_dec.py`, `run_viterbi_soft.py` | pass |
| `tx/run_bit_tests.py`, `run_freq_tests.py`, `run_top_tests.py` | 46 / 46, 4 / 4, pass |
| `tx/run_loopback.py` (6 cases added, up to 128 symbols) | 13 / 13 |
| `top/run_modem_top.sh`, `run_modem_radio.sh`, `run_modem_host.sh` | pass |

Two scripts fail, the same way without the fix:

- `run_demap_soft.py`: wrong import path. With `PYTHONPATH` set to the repo
  root it passes, 36,000 of 36,000 soft values identical.
- `run_viterbi_ovl.py`: the two hard-decision decoders differ at 6 and 10%
  input bit errors, where the new one makes fewer errors.

## Long frames at 300 km/h (`sim/run_mobility.py`)

New test, 5.8 GHz, 1,611 Hz Doppler, 20 frames per case, RTL against Python.

| Part | Result |
|---|---|
| 100, 113 and 128 symbols, midambles off / 16 / 32 / 64 | 40 / 40; frames over 128 symbols refused |
| 300 km/h with noise | 35 / 36 |
| 300 km/h plus a 20% echo at 100 ns | 84 / 84 agree with Python |

64-QAM reaches at most 123 symbols: the header length field allows 8,191 bytes.

- **The one mismatch:** QPSK at 6 dB, 20 Msps, midamble 16: RTL 12, Python 18
  of 20. Over 400 more frames from 5.5 to 7.5 dB: RTL 299, Python 323, roughly
  0.2 dB. Cause not confirmed.
- **No frames lost without an echo:** QPSK at 8 dB, 16-QAM at 12 dB, 64-QAM at 18 dB.
- **With the echo:** QPSK (15 dB) and 16-QAM (22 dB) lost none at any
  setting. 64-QAM (30 dB) survives a 1,611 Hz Doppler difference only at
  40 Msps with midamble 16, and no setting survives 3,222 Hz. "Agree with
  Python" includes the cases where both lose every frame.
