# UAV modem — system design (v1)

Top-down design of the FPGA modem: what it must do, how the waveform and
hardware follow from that, the budgets every block is held to, and the
order of work. Decisions recorded here are the reference; change them here
first, then in code. Status of the code today:
[2026-10-05-hdl-rx-tx-status.md](2026-10-05-hdl-rx-tx-status.md).

## 1. Requirements

| Item | v1 decision |
|---|---|
| Application | UAV data link: video + telemetry/control (air unit <-> ground station) |
| Bandwidth / sample rate | 10, 20 and 40 Msps (10 / 20 / 40 MHz) |
| Modulation | QPSK, 16-QAM, 64-QAM (adaptive, chosen per frame by the MAC) |
| Code rate | fixed 1/2 (K=7 convolutional) — no puncturing |
| Duplexing | **TDD**: 8 ms air -> ground, 2 ms ground -> air, 10 ms period. FDD later. |
| Frame format | protected header, DMRS (v1); C2 / MAVLink region (v2) |
| Outer coding | Reed-Solomon RS(255,223) + CRC, in the FPGA |
| MAC | lower MAC on a RISC-V MCU inside the FPGA; upper MAC + video on the host |
| Hardware | Spectra M.2 SDR: AD9361 + XC7A50T, host over USB 2.0 / PCIe |

## 2. Waveform

| Parameter | Value |
|---|---|
| FFT / CP | 256 / 32 samples (OFDM symbol = 288 samples) |
| Subcarriers | 216 data, 8 pilots, DC + guard nulls |
| Preamble | Schmidl-Cox, 256 samples, no CP |
| Training | 1 symbol (LS channel estimate) |
| Header | protected: 112 info bits + CRC-16, rate-1/2 conv + tail = 268 bits, scrambled, BPSK over 2 symbols |
| DMRS | training symbol re-sent after every 16 / 32 / 64 data symbols (header field), trailing one suppressed |
| Payload | QPSK / 16 / 64-QAM, interleaver2 (per symbol), padded to whole symbols |
| Max frame | 128 symbols of data + DMRS (`MAX_PAYLOAD_SYMBOLS`) |
| Soft decision | 4-bit, "thresh_wq" metric: fixed-scale max-log x power-of-two channel weight (lookup table) |

Python (`spectracuda/`) is the golden model for all of it.

## 3. Processing chain

```
TX:  bytes -> CRC -> RS(255,223) -> byte interleaver -> conv 1/2 -> interleaver2
           -> FD: map + grid (pilots, DMRS)  -> TD: IFFT + CP + preamble -> AD9361
RX:  AD9361 -> TD: sync, CFO, FFT -> FD: chan-est (+DMRS), MMSE, CPE, soft demap
           -> de-interleaver2 -> soft Viterbi -> byte de-interleaver -> RS -> CRC -> bytes
```

TX and RX are separate chains. Each is three stages on documented interfaces:
time domain (TD), frequency domain (FD), bit domain (BIT) — see
[rx_modular_architecture.md](rx_modular_architecture.md).

## 4. What each mode delivers

Raw PHY rate (rate 1/2, before any overhead), Mbit/s:

| | QPSK | 16-QAM | 64-QAM |
|---|---:|---:|---:|
| 10 Msps | 7.5 | 15.0 | 22.5 |
| 20 Msps | 15.0 | 30.0 | 45.0 |
| 40 Msps | 30.0 | 60.0 | 90.0 |

Net user data after RS(255,223), preamble + training + 2-symbol header, DMRS
every 16 symbols and the 8/2 ms TDD split (switching guard not included,
a few % more), Mbit/s:

| | Downlink QPSK / 16 / 64 | Uplink QPSK / 16 / 64 |
|---|---|---|
| 10 Msps | 4.8 / 9.6 / 14.3 | 1.2 / 2.3 / 3.5 |
| 20 Msps | 9.6 / 19.2 / 28.8 | 2.4 / 4.7 / 7.1 |
| 40 Msps | 19.2 / 38.5 / 57.7 | 4.8 / 9.6 / 14.3 |

Even the most robust mode (10 Msps QPSK) carries 720p video.

**Frames must fit their TDD slot.** A maximum frame is 37,984 samples =
3.80 / 1.90 / 0.95 ms at 10 / 20 / 40 Msps. The 2 ms uplink therefore takes
only shorter frames at 10 Msps (up to ~65 symbols). Frame sizing per slot is
the lower MAC's job.

**Peak FPGA throughput** (40 Msps 64-QAM, during a downlink burst): 90 Mbit/s
into the Viterbi. The overlapped soft Viterbi (0.96 bit/clock at 125 MHz,
~120 Mbit/s) covers it; RS at 1 byte/clock is far above the need.

## 5. Hardware partition

```
            +------------------------ XC7A50T ---------------------------+
 AD9361 <-> | AD9361 IF | TX chain (TD/FD/BIT + RS/CRC)  | host IF (USB/PCIe) | <-> host
   (LVDS)   |           | RX chain (TD/FD/BIT + RS/CRC)  |   + DMA / FIFOs    |   (upper MAC,
            |  TDD timer (hardware, us-exact)           |                    |    video)
            |  RISC-V MCU: lower MAC, AD9361 SPI, AGC config, scheduling     |
            +-----------------------------------------------------------+
```

- **Data path never through the CPU.** Payload bytes move host <-> TX/RX
  chains by hardware FIFOs / DMA. The MCU handles headers, descriptors,
  sequence numbers and control.
- **TDD switching is hardware-timed** (FPGA timer, microsecond-exact); the
  MCU programs the schedule each period.
- **AGC:** the AD9361's own fast AGC does the gain control; the MCU
  configures it and reads gain/RSSI for link quality.

### RISC-V MCU and lower MAC

Sized from the Python MAC (`spectracuda/mac/`, ~1,900 lines: segmentation /
reassembly, TM / UM / AM with window 32 and 4 retries, bind handshake, link
quality, adaptive MCS) plus what the MCU adds (TDD scheduler, frame sizing,
AD9361 SPI control, C2 priority):

- about 3-5k lines of C -> 32-64 KB code + ~32 KB data;
- about 5 MIPS of load at the peak frame rate (~800 frames/s at 40 Msps);
- **core: VexRiscv or NEORV32, RV32IMC at ~100 MHz** (~2-3k LUT, 8-16 BRAM),
  i.e. ~15-20x headroom, gcc / FreeRTOS-capable.

**MAC policy:** video uses UM (no retransmission); C2 / MAVLink uses AM
(ARQ). AM buffers hold only small control messages, so they stay small.

## 6. Budgets (XC7A50T: 32,600 LUT, 75 BRAM tiles, 120 DSP)

| Block | LUT | BRAM | DSP | Basis |
|---|---:|---:|---:|---|
| RX (today, soft decision) | 15,757 | 49 -> ~25 | 57 | measured; coded FIFO 27 -> 3 BRAM |
| TX (today, old format) | 5,503 | 8 | 9 | measured |
| Protected header + DMRS (TX + RX), lean | <= 1,500 | <= 2 | 0 | header decoded on the shared soft Viterbi |
| RS(255,223) encode + decode, CRC, byte interleaver | <= 4,000 | <= 4 | 0 | estimate |
| C2 region (v2) | <= 1,000 | <= 2 | 0 | estimate |
| RISC-V MCU + peripherals | <= 3,000 | <= 16 | 0-4 | VexRiscv / NEORV32 class |
| AD9361 interface + TDD timer | <= 1,000 | <= 1 | 0 | estimate |
| Host interface + DMA | 2,000-6,000 | <= 4 | 0 | USB 2.0 smaller than PCIe |
| **Total** | **~34,000 (soft ceiling)** | **~62** | **~70** | must be reduced as blocks land |

Every new block gets its budget line here **before** RTL is written, and is
compared against the OpenOFDM equivalent
(`reference/openofdm/vivado_synth/`). Today the RX matches OpenOFDM in LUT
(15.8k vs 15.8k), uses fewer DSP (57 vs 69), and more BRAM (49 vs 13.5).

## 7. Order of work

| # | Step | Done when |
|---|---|---|
| 0 | Close timing (100 MHz, 125 MHz); coded FIFO 27 -> 3 BRAM; soft block <= 500 LUT | timing met in one Vivado run; FD/BD/loopback pass |
| 1 | Protected header, TX + RX (RX decodes it on the shared soft Viterbi) | header test vs Python; frames decode; within budget |
| 2 | DMRS, TX + RX (port from `wip/v3-dmrs-soft`) | v3 RX matrix + TX vs Python + loopback pass with DMRS 16/32/64 |
| 3 | RS(255,223) + CRC + byte interleaver into TX and RX | bytes in == bytes out through the full FPGA chain, incl. corrected errors |
| 4 | RISC-V MCU + lower MAC: TDD timer + scheduler, frame sizing, AD9361 control, UM/AM | TDD loop runs on the board; MAC matches Python behaviour |
| 5 | AD9361 + host interface; over-the-air test | packets over the air between two units |
| 6 (v2) | C2 / MAVLink region | MAVLink survives when video does not |

## 8. How each step is done

1. **Budget first:** LUT / BRAM / DSP line in section 6, OpenOFDM comparison.
2. **Python first:** the Python model must be streaming-friendly (no
   frame-wide statistics a streaming receiver cannot have) and have a
   fixed-point form the RTL can match bit for bit. Fix Python first if not.
3. **RTL,** iterated with the quick test subset (~2 min) and post-synthesis
   timing estimates.
4. **One** full regression + Vivado run per step, then commit on
   `fpga-restructure-soft`.

## 9. Open decisions

| Decision | Options | Needed by |
|---|---|---|
| Host interface | USB 2.0 (~280 Mbit/s, small) or PCIe (larger) | step 5 |
| RISC-V core | VexRiscv or NEORV32 (both RV32IMC ~100 MHz) | step 4 |
| TDD guard time | AD9361 TX <-> RX switch + PA settling (tens of us) | step 4 |
| One FPGA build for all of 10/20/40 Msps | runtime-switchable vs per-rate builds | step 5 |
| FDD | later (v2+) | - |
