#!/usr/bin/env python3
"""The whole FPGA: PCIe <-> modem <-> AD9361, put together by LiteX.

  PCIe Gen1 x1 + DMA   LitePCIe, packets as in rtl/host/host_tx.v, host_rx.v
  registers            modem reset / status, AD9361 control pins and SPI
  modem_host_top       our Verilog (rtl/), placed as one block

Clocks, all from the 40 MHz input: sys 125 MHz (PCIe, registers, the modem's
bit domain) and modem 100 MHz (its time and frequency domains).

    ~/litex-venv/bin/python3 soc/spectra_modem.py            # generate only
    ~/litex-venv/bin/python3 soc/spectra_modem.py --build    # + Vivado, no bitstream
    ... --build --bitstream                                  # + bitstream

Output: build/soc/ (csr.csv, csr.json, gateware/, software/).
"""
import argparse, glob, os, shutil, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
FPGA = os.path.dirname(HERE)
sys.path.insert(0, HERE)

from migen import *
from migen.genlib.cdc import MultiReg
from litex.gen import *
from litex.soc.cores.clock import S7PLL
from litex.soc.cores.xadc import XADC
from litex.soc.integration.soc_core import SoCCore
from litex.soc.integration.builder import Builder
from litex.soc.interconnect.csr import *
from litepcie.phy.s7pciephy import S7PCIEPHY
from litepcie.core import LitePCIeEndpoint, LitePCIeMSI
from litepcie.frontend.dma import LitePCIeDMA
from litepcie.frontend.wishbone import LitePCIeWishboneMaster
from litepcie.software import generate_litepcie_software_headers

from spectra_platform import Platform
from ad9361_spi import AD9361SPIMaster

VIVADO = "/home/abhi/work/xilinx/2025.2/Vivado/bin/vivado"


def rx_packet_irq(writer):
    """One pulse per RX packet. LitePCIe's own writer.irq only fires when a
    descriptor is filled completely, not when a packet ends early."""
    return writer.table.source.valid & writer.table.source.ready


class CRG(LiteXModule):
    def __init__(self, platform, speed):
        self.rst      = Signal()
        self.cd_sys   = ClockDomain()
        self.cd_modem = ClockDomain(reset_less=True)
        self.pll = pll = S7PLL(speedgrade=-speed)
        self.comb += pll.reset.eq(self.rst)
        clk40 = platform.request("clk40")
        platform.add_period_constraint(clk40, 25.0)
        pll.register_clkin(clk40, 40e6)
        pll.create_clkout(self.cd_sys,   125e6)
        pll.create_clkout(self.cd_modem, 100e6, with_reset=False)
        # sys_rst comes from registers of sys: not a path to the 40 MHz input
        platform.add_false_path_constraints(self.cd_sys.clk, clk40)


class Modem(LiteXModule):
    """modem_host_top with its registers. sink / source: 64-bit DMA streams."""
    def __init__(self, platform, pads, sink, source):
        self.control = CSRStorage(fields=[
            CSRField("reset", size=1, offset=0, reset=1, description=
                "Hold the modem in reset. Release it once the AD9361 outputs DATA_CLK; "
                "set it again before restarting the DMA."),
        ])
        self.tx_packets = CSRStatus(fields=[
            CSRField("sent", size=16, description="Packets given to the transmitter."),
            CSRField("bad",  size=16, description="Packets skipped: bad length or modulation."),
        ])
        self.rx_packets = CSRStatus(fields=[
            CSRField("frames",  size=16, description="Frames decoded, dropped ones included."),
            CSRField("dropped", size=16, description="Frames lost because the host was too slow."),
        ])
        self.flags = CSRStatus(16, description="Sticky modem errors, bits in modem_host_top.v.")

        self.rfic_control = CSRStorage(fields=[
            CSRField("rst_n",  size=1, offset=0, reset=1, description="AD9361 RESETB."),
            CSRField("enable", size=1, offset=1, reset=1, description="AD9361 ENABLE."),
            CSRField("txnrx",  size=1, offset=4, description="AD9361 TXNRX."),
        ])
        self.rfic_status = CSRStatus(fields=[
            CSRField("lock",  size=1, description="AD9361 CTRL_OUT[0] (BBPLL lock)."),
            CSRField("alert", size=1, description="AD9361 CTRL_OUT[1]."),
        ])

        # # #

        c = self.rfic_control.fields
        self.sync += [pads.rst_n.eq(c.rst_n), pads.enable.eq(c.enable), pads.txnrx.eq(c.txnrx)]
        self.specials += [
            MultiReg(pads.lock_detect, self.rfic_status.fields.lock),
            MultiReg(pads.alert,       self.rfic_status.fields.alert),
        ]
        rst = Signal(reset=1)                   # from a register: no glitches
        self.sync += rst.eq(self.control.fields.reset)
        lvds = {}
        for d, sigs in (("i", ("rx_clk", "rx_frame", "rx_data")), ("o", ("tx_clk", "tx_frame", "tx_data"))):
            for s in sigs:
                for pn in "pn":
                    lvds[f"{d}_rfic_{s}_{pn}"] = getattr(pads, f"{s}_{pn}")
        self.specials += Instance("modem_host_top", name="modem_host_top",
            i_clk       = ClockSignal("modem"),
            i_clk_bit   = ClockSignal("sys"),
            i_modem_rst = rst,
            i_s_valid   = sink.valid,   o_s_ready = sink.ready,   i_s_data = sink.data,
            o_m_valid   = source.valid, i_m_ready = source.ready, o_m_data = source.data, o_m_last = source.last,
            o_st_tx_sent    = self.tx_packets.fields.sent,
            o_st_tx_bad     = self.tx_packets.fields.bad,
            o_st_rx_frames  = self.rx_packets.fields.frames,
            o_st_rx_dropped = self.rx_packets.fields.dropped,
            o_st_flags      = self.flags.status,
            **lvds)

        for d in ("top", "host", "radio", "tx", "rx", "common"):
            for f in sorted(glob.glob(f"{FPGA}/rtl/{d}/*.v")):
                platform.add_source(f, language="systemverilog")
        for d in ("rtl", "rtl/rx", "rtl/common", "rtl/generated"):
            platform.add_verilog_include_path(f"{FPGA}/{d}")
        for ip in ("xfft_256", "tx_xfft_256"):
            # a copy: Vivado retargets the core to this build's speed grade
            os.makedirs(f"{FPGA}/build/soc/ip/{ip}", exist_ok=True)
            shutil.copy(f"{FPGA}/build/ip/{ip}/{ip}.xci", f"{FPGA}/build/soc/ip/{ip}/")
            platform.add_ip(f"{FPGA}/build/soc/ip/{ip}/{ip}.xci")
        platform.add_period_constraint(pads.rx_clk_p, 8.138)       # 122.88 MHz max in 1R1T


class SpectraModem(SoCCore):
    def __init__(self, speed=1):
        platform = Platform(speed)
        self.crg = CRG(platform, speed)
        SoCCore.__init__(self, platform, int(125e6), cpu_type=None, integrated_sram_size=0,
            with_uart=False, with_timer=False, ident="Spectra OFDM modem", ident_version=True)

        # PCIe Gen1 x1: ~200 MB/s each way, the modem needs ~10. Gen2 is not
        # available at speed grade -1.
        self.pcie_phy = S7PCIEPHY(platform, platform.request("pcie_x1"), data_width=64,
            bar0_size=0x20000, mmcm_speedgrade=-speed,
            # One clock buffer in front of PIPECLK, as for USERCLK. With the
            # default (two) the PCIe block's PIPECLK-USERCLK skew limit is
            # missed by 0.016 ns.
            pclk_mux_direct_from_mmcm=True)
        self.pcie_phy.update_config({"Link_Speed": "2.5_GT/s", "Trgt_Link_Speed": "4'h1",
            "Device_ID": "7053"})       # our own: the IQ streamer's driver must not take this board
        self.pcie_endpoint = LitePCIeEndpoint(self.pcie_phy, max_pending_requests=2)
        self.pcie_wishbone = LitePCIeWishboneMaster(self.pcie_endpoint)
        self.bus.add_master(name="pcie", master=self.pcie_wishbone.wishbone)

        # Table in prog mode, one descriptor per packet. No extra buffering:
        # host_rx holds whole frames, and TX may pause.
        self.pcie_dma0 = LitePCIeDMA(self.pcie_phy, self.pcie_endpoint, table_depth=64)
        self.pcie_msi  = LitePCIeMSI(width=2)
        self.comb += [
            self.pcie_msi.source.connect(self.pcie_phy.msi),
            self.pcie_msi.irqs[0].eq(self.pcie_dma0.reader.irq),
            self.pcie_msi.irqs[1].eq(rx_packet_irq(self.pcie_dma0.writer)),
        ]
        self.add_constant("PCIE_DMA0_READER_INTERRUPT", 0)
        self.add_constant("PCIE_DMA0_WRITER_INTERRUPT", 1)
        self.add_constant("DMA_CHANNELS",   1)
        self.add_constant("DMA_ADDR_WIDTH", 32)

        self.modem = Modem(platform, platform.request("ad9364_rfic"),
            sink=self.pcie_dma0.source, source=self.pcie_dma0.sink)
        self.rfic_spi = AD9361SPIMaster(platform.request("ad9364_spi"), data_width=24, clk_divider=8)
        self.xadc     = XADC()

        platform.toolchain.pre_placement_commands.add(f"source {HERE}/modem_timing.tcl")
        # FPGA alive / PCIe link up
        blink = Signal(26)
        self.sync += blink.eq(blink + 1)
        self.comb += [
            platform.request("user_led", 0).eq(blink[25]),
            platform.request("user_led", 1).eq(self.pcie_phy._link_status.fields.status),
        ]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--build",     action="store_true", help="run Vivado")
    ap.add_argument("--bitstream", action="store_true", help="also write the bitstream")
    ap.add_argument("--speed", type=int, default=1, choices=(1, 2), help="speed grade to close timing at")
    a = ap.parse_args()
    out = f"{FPGA}/build/soc"
    soc = SpectraModem(a.speed)
    b = Builder(soc, output_dir=out, compile_software=False, csr_csv=f"{out}/csr.csv", csr_json=f"{out}/csr.json")
    b.build(run=False, build_name="spectra_modem")
    os.makedirs(f"{out}/software/kernel", exist_ok=True)
    generate_litepcie_software_headers(soc, f"{out}/software/kernel")
    # The memory files in rtl/ are named relative to fpga/: Vivado runs there.
    gw  = f"{out}/gateware"
    tcl = open(f"{gw}/spectra_modem.tcl").read()
    if not a.bitstream:
        tcl = tcl[:tcl.index("# Bitstream generation")] + "\nquit\n"
    open(f"{gw}/run.tcl", "w").write(tcl)
    if a.build:
        if not os.path.lexists(f"{gw}/rtl"): os.symlink(f"{FPGA}/rtl", f"{gw}/rtl")
        with open(f"{gw}/vivado.log", "w") as log:
            sys.exit(subprocess.call([VIVADO, "-mode", "batch", "-nojournal", "-nolog", "-source", "run.tcl"],
                cwd=gw, stdout=log, stderr=subprocess.STDOUT))


if __name__ == "__main__":
    main()
