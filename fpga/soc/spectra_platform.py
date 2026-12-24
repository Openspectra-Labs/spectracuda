# Spectra M.2 SDR board: the pins this design uses. From the IQ streamer's
# spectra_platform.py (schematic rev 4.1); USB, HyperRAM and JTAG left out.
from litex.build.generic_platform import *
from litex.build.xilinx import Xilinx7SeriesPlatform

_lvds_in = [IOStandard("LVDS_25"), Misc("DIFF_TERM=TRUE")]
_io = [
    ("clk40", 0, Pins("P4"), IOStandard("LVCMOS18")),           # 40 MHz TCXO
    ("user_led", 0, Pins("N17"), IOStandard("LVCMOS33")),
    ("user_led", 1, Pins("N18"), IOStandard("LVCMOS33")),
    ("pcie_x1", 0,
        Subsignal("rst_n", Pins("T18"), IOStandard("LVCMOS33"), Misc("PULLUP=TRUE")),
        Subsignal("clk_p", Pins("D6")), Subsignal("clk_n", Pins("D5")),
        Subsignal("rx_p",  Pins("E4")), Subsignal("rx_n",  Pins("E3")),
        Subsignal("tx_p",  Pins("H2")), Subsignal("tx_n",  Pins("H1")),
    ),
    ("ad9364_rfic", 0,
        Subsignal("rx_clk_p",   Pins("E16"), *_lvds_in),
        Subsignal("rx_clk_n",   Pins("D16"), *_lvds_in),
        Subsignal("rx_frame_p", Pins("D8"),  *_lvds_in),
        Subsignal("rx_frame_n", Pins("C8"),  *_lvds_in),
        Subsignal("rx_data_p",  Pins("C16 E17 C17 H16 G15 G17"), *_lvds_in),
        Subsignal("rx_data_n",  Pins("B17 D18 C18 G16 F15 F18"), *_lvds_in),
        Subsignal("tx_clk_p",   Pins("D13"), IOStandard("LVDS_25")),
        Subsignal("tx_clk_n",   Pins("C13"), IOStandard("LVDS_25")),
        Subsignal("tx_frame_p", Pins("B10"), IOStandard("LVDS_25")),
        Subsignal("tx_frame_n", Pins("A10"), IOStandard("LVDS_25")),
        Subsignal("tx_data_p",  Pins("B14 D11 B12 C11 B9 D9"),   IOStandard("LVDS_25")),
        Subsignal("tx_data_n",  Pins("A15 C12 A12 B11 A9 C9"),   IOStandard("LVDS_25")),
        Subsignal("rst_n",       Pins("C14"), IOStandard("LVCMOS25")),
        Subsignal("enable",      Pins("H18"), IOStandard("LVCMOS25")),
        Subsignal("txnrx",       Pins("F14"), IOStandard("LVCMOS25")),
        Subsignal("lock_detect", Pins("D10"), IOStandard("LVCMOS25")),
        Subsignal("alert",       Pins("H14"), IOStandard("LVCMOS25")),
    ),
    ("ad9364_spi", 0,
        Subsignal("clk",  Pins("F17")), Subsignal("cs_n", Pins("E18")),
        Subsignal("mosi", Pins("D14")), Subsignal("miso", Pins("G14")),
        IOStandard("LVCMOS25"),
    ),
]


class Platform(Xilinx7SeriesPlatform):
    def __init__(self, speed=1):
        # The board carries a -2; timing is closed at -1 for margin.
        Xilinx7SeriesPlatform.__init__(self, f"xc7a50tcsg325-{speed}", _io, toolchain="vivado")
        self.toolchain.bitstream_commands = [
            "set_property BITSTREAM.CONFIG.UNUSEDPIN Pulldown [current_design]",
            "set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]",
            "set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]",
            "set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]",
            "set_property CFGBVS VCCO [current_design]",
            "set_property CONFIG_VOLTAGE 3.3 [current_design]",
        ]
