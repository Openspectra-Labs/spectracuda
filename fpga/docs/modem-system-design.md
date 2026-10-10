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
| Bandwidth / sample rate | 10, 20 and 40 Msps (10 / 20 / 40 MHz). **One FPGA build for all three**; the rate is set once at init by the MCU (AD9364 configuration + modem CSRs) and a change takes effect at the next power cycle — never mid-operation. |
| Modulation | QPSK, 16-QAM, 64-QAM (adaptive, chosen per frame by the MAC) |
| Code rate | fixed 1/2 (K=7 convolutional) — no puncturing |
| Duplexing | **TDD**: 8 ms air -> ground, 2 ms ground -> air, 10 ms period; **200 us guard** at each switch (RF TX/RX switch + AGC settling), taken from the slot -> 7.8 ms / 1.8 ms usable. FDD later. |
| Frame format | protected header, DMRS (v1); C2 / MAVLink region (v2) |
| Frequency hopping | v3 (MCU "hop control"; not in v1/v2) |
| Outer coding | Reed-Solomon RS(255,223) + CRC, in the FPGA |
| MAC | lower MAC on a RISC-V MCU inside the FPGA; upper MAC + video on the host |
| Hardware | Spectra M.2 SDR (rev 4.1): **XC7A50T-2CSG325I** (speed grade **-2**), AD9364 RFIC (SISO), 8 MB HyperRAM, 40 MHz TCXO, host over **PCIe Gen2 x2 and USB 2.0 HS** (both) |
| Radio | AD9364 on the board; the AD9361 HDL interface is common to both and v1 is SISO, so the modem HDL treats it as "AD9361" |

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
     header: FD decodes it (32-state/clock Viterbi, ~5.5 us, < 1 symbol at 40 Msps),
           publishes mod / DMRS / length to FD + TD, sends a descriptor to BIT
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
every 16 symbols and the TDD split with the 200 us guards (7.8 ms down /
1.8 ms up usable per 10 ms), Mbit/s:

| | Downlink QPSK / 16 / 64 | Uplink QPSK / 16 / 64 | Max uplink frame (data + DMRS symbols) |
|---|---|---|---:|
| 10 Msps | 4.6 / 9.3 / 13.9 | 1.0 / 2.1 / 3.1 | 58 |
| 20 Msps | 9.4 / 18.7 / 28.1 | 2.2 / 4.3 / 6.5 | 121 |
| 40 Msps | 18.8 / 37.6 / 56.3 | 4.3 / 8.7 / 13.0 | 128 |

The guards cost ~4% of airtime (2 x 200 us per 10 ms).

Even the most robust mode (10 Msps QPSK) carries 720p video.

**Frames must fit their TDD slot.** A maximum frame is 37,984 samples =
3.80 / 1.90 / 0.95 ms at 10 / 20 / 40 Msps. The 1.8 ms usable uplink therefore takes
only shorter frames at 10 Msps (up to 58 symbols). Frame sizing per slot is
the lower MAC's job.

**Per-rate configuration (set by the MCU at init):** the modem's TD / FD run
at a fixed 100 MHz and take one sample every 10 / 5 / 2.5 clocks — already
supported (the RX is rate-invariant, tested at 1..20 clocks per sample), and
the CDC FIFOs absorb the AD9364 data clock change. What the MCU programs per
rate: the TDD timer (8 ms = 80k / 160k / 320k samples, 2 ms = 20k / 40k / 80k),
the maximum frame size per slot, and the DMRS spacing (the channel ages in
time, not symbols — see `docs/reports/2026-09-21-dmrs-interval-operating-guidance.md`).

**Peak FPGA throughput** (40 Msps 64-QAM, during a downlink burst): 90 Mbit/s
into the Viterbi. The overlapped soft Viterbi (0.96 bit/clock at 125 MHz,
~120 Mbit/s) covers it; RS at 1 byte/clock is far above the need.

## 5. Hardware partition

![Programmable Modem SoC architecture](img/modem-soc-architecture.png)

*XC7A50T modem SoC: TX and RX chains (bit domain @ 125 MHz, frequency + time
domains @ 100 MHz, async FIFO / CDC between them), RISC-V lower MAC / control
CPU on a Wishbone / CSR bus, TX / RX packet buffers, host & I/O (PCIe DMA,
USB 2.0, JTAG, CSR, debug), AD9361-family radio interface.*

### Base platform: the existing LiteX SoC

The modem is built **into** the board's existing gateware, not from scratch:
`~/work/spectra_sdr/spectra-sdr` (LiteX, rev 4.1, `spectra_target.py`). It
already provides, timing-closed on the -2 part (WNS +0.275 ns), for
**5,770 LUT, 28 BRAM, 0 DSP**:

| Function | Implementation |
|---|---|
| PCIe Gen2 x2 | hard `PCIE_2_1` + LitePCIe DMA; PCIe -> Wishbone bridge (BAR0 reaches the CSR bus) |
| USB 2.0 HS | USB3320 ULPI; `usb_iq_device.v` (EP1/EP2 IQ, EP3 register commands); USB -> Wishbone bridge |
| Stream routing | IQ stream mux: PCIe when the link is up, USB otherwise |
| Radio | AD9364 LVDS PHY (RX + TX, 6-bit DDR), SPI master, reset CSR |
| Control | Wishbone / CSR bus, 125 MHz `sys` clock (40 MHz TCXO -> PLL), JTAGBone, ICAP, XADC, DNA |
| Memory | HyperRAM controller (8 MB), QSPI flash (boot) |

The platform is CPU-less today (`cpu_type = None`); LiteX adds a VexRiscv on
the same Wishbone bus with one option. JTAGBone costs ~3,400 LUT and can be
dropped from release builds.

### Where the modem goes

```
today:      AD9364 PHY  <->  IQ stream mux  <->  PCIe DMA / USB IQ endpoints
with modem: AD9364 PHY  <->  RX / TX modem  <->  RX / TX packet buffers  <->  PCIe DMA / USB
                                   ^                      ^
                                   +--- Wishbone / CSR ---+--- RISC-V lower MAC (VexRiscv)
```

- **Data path never through the CPU.** Payload bytes move between the packet
  buffers and the PCIe / USB DMA in hardware. The MCU handles headers,
  descriptors, sequence numbers, scheduling and control over Wishbone.
- **TX / RX packet buffers (SRAM / FIFO)** sit between the modem's bit
  domains and the DMA, holding whole frames. BRAM for the frames in flight;
  **HyperRAM (8 MB)** for deep queues and AM retransmission buffers, so they
  do not cost BRAM.
- **Clocks:** the bit domain runs on the platform's 125 MHz `sys` clock
  (same as today's BIT clock); TD / FD at 100 MHz (or locked to the AD9364
  sample clock); samples cross from the AD9364 clock domain through CDC
  FIFOs, as the modem already does between its own domains.
- **TDD switching is hardware-timed** (FPGA timer, microsecond-exact); the
  MCU programs the schedule each period.
- **AGC:** the radio's own fast AGC does the gain control; the MCU
  configures it over SPI and reads gain / RSSI for link quality.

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
| **LiteX platform** (PCIe x2, USB 2.0, AD9364 PHY, HyperRAM, bridges, JTAGBone) | **5,770** (~2,400 without JTAGBone) | **28** | 0 | measured, rev 4.1 |
| RX (today, soft decision) | 15,533 | 25 | 57 | measured 2026-10-05, timing met at -1 (100 MHz +0.096, 125 MHz +0.187) |
| TX (today, old format) | 5,503 | 8 | 9 | measured |
| Protected header + DMRS (TX + RX), lean | <= 1,500 | <= 2 | 0 | header decoded on the shared soft Viterbi |
| RS(255,223) encode + decode, CRC, byte interleaver | <= 4,000 | <= 4 | 0 | estimate |
| C2 region (v2) | <= 1,000 | <= 2 | 0 | estimate |
| RISC-V MCU (VexRiscv, LiteX) | <= 3,000 | <= 16 | 0-4 | VexRiscv class |
| TX / RX packet buffers | <= 500 | <= 8 | 0 | whole frames in flight; deep queues in HyperRAM |
| TDD timer + modem <-> platform glue | <= 1,000 | <= 1 | 0 | estimate (AD9364 PHY is in the platform) |
| **Total** | **~38,000 (over 32,600: must come down)** | **~94 (over 75)** | **~70** | see below |

The total is over the part with everything at today's sizes. Planned
reductions: coded FIFO 27 -> 3 BRAM (already in the RX line), JTAGBone out of
release builds (-3,400 LUT), soft block <= 500 LUT, the protected header
decoded on the shared Viterbi, AM buffers in HyperRAM.
The platform's 28 BRAM include IQ streaming FIFOs that the modem's packet
buffers may replace; to be measured at integration (step 5).

**Timing policy: all modem builds target the slower -1 grade
(`xc7a50tcsg325-1`)**, although the board carries the -2 part. A design that
closes at -1 closes at -2 with margin. The LiteX platform has so far only
been closed at -2 (WNS +0.275 ns); at integration (step 5) the full build
is checked at -1 as well, or the platform alone is accepted at -2 — decided
then.

Every new block gets its budget line here **before** RTL is written, and is
compared against the OpenOFDM equivalent
(`reference/openofdm/vivado_synth/`). Today the RX matches OpenOFDM in LUT
(15.8k vs 15.8k), uses fewer DSP (57 vs 69), and more BRAM (49 vs 13.5).

## 7. Order of work

| # | Step | Done when |
|---|---|---|
| 0 | Close timing (100 MHz, 125 MHz); coded FIFO 27 -> 3 BRAM; soft block <= 500 LUT | timing met in one Vivado run; FD/BD/loopback pass |
| 1 | Protected header, TX + RX — **done** (decoder in FD since 2026-10-10, no BIT round trip) | header test vs Python; frames decode; within budget |
| 2 | DMRS, TX + RX — **done in sim** | v3 RX matrix + TX vs Python + loopback pass with DMRS 16/32/64 |
| 3 | RS(255,223) + CRC + byte interleaver into TX and RX — **done in sim** | bytes in == bytes out through the full FPGA chain, incl. corrected errors |
| 4 | RISC-V MCU + lower MAC: TDD timer + scheduler, frame sizing, AD9361 control, UM/AM | TDD loop runs on the board; MAC matches Python behaviour |
| 5 | Integrate the modem into the LiteX platform (AD9364 PHY, packet buffers, PCIe / USB DMA); over-the-air test | packets over the air between two boards |
| 6 (v2) | C2 / MAVLink region | MAVLink survives when video does not |
| 7 (v3) | Frequency hopping (MCU hop control, radio fast-lock) | link hops without losing frames |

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
| RISC-V core | VexRiscv (LiteX-native, recommended) or NEORV32 | step 4 |
| FDD | later (v2+) | - |
