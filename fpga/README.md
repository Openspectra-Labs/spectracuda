# fpga/ — the Verilog OFDM modem

Hand-written Verilog RX and TX for the spectracuda waveform, target XC7A50T
(Artix-7) on the Spectra M.2 SDR. The Python package (`spectracuda/`) is the
golden model: every block is checked against it. The FPGA does the whole
modem, RS and CRC included, and connects to the PC over PCIe. The MAC and
frequency hopping run in software on the PC (not written yet).

- **The big picture** (requirements, rates, partition, budgets, order of
  work): [docs/modem-system-design.md](docs/modem-system-design.md)
- **Current state** and the comparison with OpenOFDM:
  [docs/2026-10-05-hdl-rx-tx-status.md](docs/2026-10-05-hdl-rx-tx-status.md)

![FPGA block diagram](docs/img/modem-block-diagram.svg)

## Layout

| Folder | Contents |
|---|---|
| `rtl/rx/` | Receiver: `rx_top` = time domain (sync, CFO, FFT) -> frequency domain (channel estimate, MMSE, CPE, soft demapper) -> bit domain (Viterbi, deinterleave) |
| `rtl/tx/` | Transmitter: `tx_top` = bit domain (header, interleaver, conv code) -> frequency domain (mapper, grid) -> time domain (IFFT, CP, preamble) |
| `rtl/radio/`, `rtl/host/`, `rtl/top/` | AD9361 LVDS interface; host packets <-> modem; `modem_top`, `modem_radio_top`, `modem_host_top` |
| `soc/` | LiteX script for the whole FPGA: PCIe + modem + AD9361 (`spectra_modem.py`) |
| `driver/` | Linux PCIe driver (`/dev/spectra_modem0`, one packet per read / write), `modem_radio` (AD9361 setup) and `modem_test` |
| `rtl/common/` | Shared: Viterbi decoders (hard, overlapped, soft), CDC FIFOs, sync FIFO |
| `rtl/vendor/` | Small helper blocks taken from OpenOFDM |
| `rtl/generated/` | Tables and constants generated from Python (`gen/`); `generated/tx/` for TX |
| `tb/rx/`, `tb/tx/` | Testbenches (Verilator unless noted) |
| `sim/`, `sim/tx/` | Test runners (Python / shell) |
| `gen/` | Table generators: `python -m fpga.gen.emit_rtl`, `emit_soft_table` |
| `vivado/`, `vivado/tx/` | Synthesis / implementation tcl and constraints (`.xdc`) |
| `fixtures/frames/` | Captured full-frame interface dumps for the stage testbenches |
| `fixtures/blocks/` | Per-block golden vectors |
| `docs/` | `modem-system-design.md` (the big picture), `rundown.md`, RX architecture, status, TX docs |
| `refs/` | Pinned Python reference worktrees (ignored; `sim/setup_ref.sh`) |
| `build/` | All generated output (ignored) |

All runners work from any directory; they locate `fpga/` themselves.

## Toolchain

| Tool | Path |
|---|---|
| Vivado 2025.2 | `/home/abhi/work/xilinx/2025.2/Vivado/bin/vivado` (not on PATH) |
| xsim | `xvlog`, `xelab`, `xsim` in `/home/abhi/work/xilinx/2025.2/Vivado/bin/`; glbl: `…/Vivado/data/verilog/src/glbl.v` |
| Verilator 5.020 | `/usr/bin/verilator` (default simulator) |
| Python | `.venv/bin/python` at the repo root |

Board part XC7A50T-2CSG325I; builds close timing at -1 (`xc7a50tcsg325-1`) for margin. More detail (licensing, xsim with IP netlists) in the
repo-root `CLAUDE.md`.

## Common commands (from the repo root)

```sh
fpga/sim/setup_ref.sh                          # once: pinned Python reference
.venv/bin/python fpga/sim/run_frame.py --bits 2000 --modem qam64   # one frame, RX vs Python
fpga/sim/top/run_modem_host.sh                 # host packets -> modem -> AD9361 pins -> back
~/litex-venv/bin/python3 fpga/soc/spectra_modem.py --speed 2 --build   # whole FPGA, no bitstream (~25 min)
make -C fpga/driver                            # kernel module, modem_radio, modem_test
make -C fpga/driver test                       # driver and modem_radio against software models
fpga/sim/rate_matrix.sh                        # RX regression across sample rates
.venv/bin/python fpga/sim/run_false_trigger.py # frames next to a tone / DC offset, RX vs Python (~30 s)
.venv/bin/python fpga/sim/run_mobility.py      # up to 128 symbols, noise, 300 km/h, echo (~12 min)
.venv/bin/python fpga/sim/run_fd_stage.py      # FD stage suite
.venv/bin/python fpga/sim/run_bd_stage.py      # BD stage suite
.venv/bin/python fpga/sim/run_demap_soft.py    # soft demapper vs Python table model
.venv/bin/python fpga/sim/tx/run_bit_tests.py  # TX bit domain
.venv/bin/python fpga/sim/tx/run_top_tests.py  # TX full chain (+ underrun / bad symbol)
.venv/bin/python fpga/sim/tx/run_loopback.py   # TX RTL -> RX RTL
/home/abhi/work/xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog -source fpga/vivado/impl_rx_top.tcl   # RX P&R
```
