# Spectracuda architecture review package

Source audit:2026-10-10, commit7529dc5 plus the pre-existing dirty RX frame_sync change. **No RTL was changed by this documentation task.** Two standalone OOC tops: `rx_top`, `tx_top`; no integrated board-level modem.

| Deliverable | Contents |
| --- | --- |
| [RTL hierarchy](rtl_hierarchy.md) | 37 RX +6 TX instances; parameter expansion, clocks/reset,141 storage arrays, inactive modules and exact port maps |
| [Top-level SVG](spectracuda_top_level.svg) · [PNG](spectracuda_top_level.png) · [PDF](spectracuda_top_level.pdf) | Implemented PHY roots and separate planned system integration |
| [Detailed RX SVG](rx_phy_detailed.svg) · [PNG](rx_phy_detailed.png) · [PDF](rx_phy_detailed.pdf) | TD/FD/BIT panels, FD-local protected header and FIFO/FEC paths |
| [Detailed TX SVG](tx_phy_detailed.svg) · [PNG](tx_phy_detailed.png) · [PDF](tx_phy_detailed.pdf) | Actual inline algorithms, six instantiated modules, buffering/IFFT/CP paths |
| [HDL interfaces](hdl_interface_spec.md) | 15 major contracts, exact widths/packing, handshake, frame and error semantics |
| [Port ledger](interface_ledger.md) | 634 configured top/domain/leaf port rows; vendor core maps in hierarchy |
| [Resource budget](resource_budget.md) | Routed historical per-domain baseline,±5% intervals, later synthesis and failing timing |
| [Modularity assessment](modularity_assessment.md) | Replacement constraints and concrete recommendations; no interface edits |
| [Manifest](audit_manifest.json) · [Evidence](evidence/) | SHA256 source/report provenance and preserved report/IP config snapshots |

Functional BIT→FD configuration feedback is absent. FIFO-ready and Gray read-pointer return paths remain as flow control; FD→TD frame-length configuration remains functional control. PCIe/DMA, AD9361 HDL/transport, MAC/RISC-V, CSR/SPI/IRQ, board clocks, USB and HyperRAM are absent from active tops.

Saved routed RX25168 LUT / TX5765 LUT sum30933; DSP59+9=68; FF18845+5710=24555; BRAM28+11=39 tiles. **Arithmetic sum of separate OOC tops is not combined implementation utilization.** RX WNS−3.242ns and TX−0.111ns fail their targets; RX reports predate current detector/RS/header optimizations. No current-source40MSPS hardware timing closure claimed.

Reproduction:

```sh
python3 fpga/docs/architecture/generate_architecture.py
python3 fpga/docs/architecture/render_previews.py
```

The first script uses a deliberately scoped source parser and explicitly reviewed default generate selections; it is not a synthesis/elaboration replacement. It regenerates hierarchy, ledger, manifest, evidence snapshots and SVGs. Narrative interface/resource/modularity documents are reviewed Markdown. The second script renders PNG and vector PDF using system librsvg/cairo without Python package dependencies. Inspect the full-resolution SVG/PDF for design review.

Validation: all634 non-vendor port widths expand to integers, all current-source active instance maps traced recursively, vendor parameters checked against local XCI/stubs, saved hierarchical reports retain library internals, all7 required files present, SVGs parse and all3 render to PNG/PDF. Source hashes were checked after generation; RTL matches the audited input. Latest functional simulations/Vivado were not rerun for a documentation-only change. No Vivado executable is available on this session's PATH.
