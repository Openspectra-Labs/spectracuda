#!/usr/bin/env python3
"""Checks LitePCIe's DMA the way driver/ uses it: one descriptor per packet.

RX: packets padded to 512 bytes, `last` on the final word, each in a buffer of
its own. TX: descriptors as long as the packet. Checked: contents, the count of
finished descriptors (loop_status), and one interrupt per packet.

    ~/litex-venv/bin/python3 soc/test_dma_packets.py
"""
import os, random, sys
import litepcie
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(litepcie.__file__))))

from litex.gen import *
from litepcie.common import *
from litepcie.core import LitePCIeEndpoint
from litepcie.frontend.dma import LitePCIeDMAWriter, LitePCIeDMAReader
from test.model.host import Host
from spectra_modem import rx_packet_irq

BUF  = 8704
TX_W = [2 + 1, 2 + 12, 2 + 63, 2 + 200, 2 + 1024, 2 + 5]     # 64-bit words
RX_W = [64, 128, 64, 1088, 192, 64]


class DUT(LiteXModule):
    def __init__(self, payload):
        self.host = Host(64, 0x100, 0x400)
        self.host.phy.max_payload_size = Signal(16, reset=payload)
        self.endpoint = LitePCIeEndpoint(self.host.phy, max_pending_requests=2)
        xb = self.endpoint.crossbar
        self.reader = LitePCIeDMAReader(self.endpoint, xb.get_master_port(read_only=True),  table_depth=64)
        self.writer = LitePCIeDMAWriter(self.endpoint, xb.get_master_port(write_only=True), table_depth=64)
        self.irq = Signal()
        self.comb += self.irq.eq(rx_packet_irq(self.writer))


def run(payload):
    dut, rnd = DUT(payload), random.Random(1)
    n = {"irq": 0, "stock_irq": 0, "tx_irq": 0}
    tx_exp = [rnd.getrandbits(64) for _ in range(sum(TX_W))]
    rx_exp = [[rnd.getrandbits(64) for _ in range(w)] for w in RX_W]
    tx_got = []
    # The host model keeps dwords as in the TLP, first byte on top: swap them
    # to get what a little-endian CPU has in memory.
    swap  = lambda x: int.from_bytes(x.to_bytes(4, "little"), "big")
    split = lambda ws: [swap(x) for w in ws for x in (w & 0xffffffff, w >> 32)]
    rx_base = 64*1024

    def program(dma, addr, length):
        yield from dma.table.value.write(addr | length << 32)
        yield from dma.table.we.write(0)
        yield

    def main():
        host = dut.host
        host.malloc(0, rx_base + BUF*len(RX_W))
        host.chipset.enable()
        a, p = 0, 0
        for d in (dut.reader, dut.writer):
            yield from d.table.loop_prog_n.write(0)
            yield from d.table.reset.write(1)
            yield
            yield from d._enable.write(1)
        for i in range(len(RX_W)):
            yield from program(dut.writer, rx_base + i*BUF, BUF)
        for w in TX_W:                              # programmed while running
            host.write_mem(a, split(tx_exp[p:p+w]))
            yield from program(dut.reader, a, 8*w)
            a += (8*w + 4095)//4096*4096; p += w
        for _ in range(40000):
            yield
            if len(tx_got) >= len(tx_exp) and n["irq"] >= len(RX_W): break
        for _ in range(500): yield
        for d, k in ((dut.writer, "rx_done"), (dut.reader, "tx_done")):
            st   = d.table.loop_status.fields
            n[k] = (yield st.index) | (yield st.count) << 16

    def source():
        for pkt in rx_exp:
            for i, w in enumerate(pkt):
                yield dut.writer.sink.valid.eq(1)
                yield dut.writer.sink.data.eq(w)
                yield dut.writer.sink.last.eq(i == len(pkt) - 1)
                yield
                while not (yield dut.writer.sink.ready): yield
            yield dut.writer.sink.valid.eq(0)
            for _ in range(rnd.randrange(0, 300)): yield

    def start_source():
        for _ in range(150): yield                  # after the DMA is enabled
        yield from source()

    @passive
    def monitor():
        while True:
            yield dut.reader.source.ready.eq(rnd.random() < 0.8)
            n["irq"]       += (yield dut.irq)
            n["stock_irq"] += (yield dut.writer.irq)
            n["tx_irq"]    += (yield dut.reader.irq)
            if (yield dut.reader.source.valid) and (yield dut.reader.source.ready):
                tx_got.append((yield dut.reader.source.data))
            yield

    phy = dut.host.phy
    run_simulation(dut, [main(), start_source(), monitor(), dut.host.generator(),
        dut.host.chipset.generator(), phy.phy_sink.generator(), phy.phy_source.generator()])
    ok = tx_got == tx_exp
    for i, pkt in enumerate(rx_exp):
        ok &= dut.host.read_mem(rx_base + i*BUF, 8*len(pkt)) == split(pkt)
    good = ok and n["rx_done"] == n["irq"] == len(RX_W) and n["tx_done"] == n["tx_irq"] == len(TX_W)
    print(f"{'PASS' if good else 'FAIL'} payload {payload}: data {'ok' if ok else 'WRONG'}, {n}")
    return good


if __name__ == "__main__":
    sys.exit(not all([run(p) for p in ([int(sys.argv[1])] if len(sys.argv) > 1 else (128, 256, 512))]))
