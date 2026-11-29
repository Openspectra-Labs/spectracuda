# Resource baseline and timing evidence

The newest local **whole-PHY routed** reports are Oct10 2026, Vivado2025.2, `xc7a50tcsg325-1`, out of context. They measure **separate RX and TX**, not an integrated FPGA modem. Copies with SHA256 provenance are preserved in [evidence/](evidence/) and [audit_manifest.json](audit_manifest.json). No resource estimates are used in this document.

**Source mismatch:** RX routed report contains `u_td/u_fs/u_mag`, removed by the pre-existing dirty `frame_sync.v`, and old `u_rs/ds_reg`/`dd_reg` endpoints absent from current RS RTL. Subsequent standalone RS/header synthesis reports measure later versions. There is no new whole-RX implementation covering these changes. Therefore the routed numbers below are a historical measured baseline, not current source signoff. The board design document calls for -2; measurements use -1.

| Block | LUT | FF | DSP48 | BRAM36-equivalent tiles (RAMB36/RAMB18) | Clock | Timing |
| --- | ---: | ---: | ---: | --- | --- | --- |
| RX TD (inclusive FFT) | 7,035 | 8,737 | 28 | 7.5 (4/7) | clk,100MHz target | clk WNS−0.054ns; failing path in replay→CFO rotation |
| RX FD (inclusive local header) | 7,531 | 5,345 | 29 | 13 (8/10) | clk,100MHz target | same domain; per-block routed WNS not reported |
| RX BIT (inclusive RS/FEC) | 10,480 | 4,686 | 2 | 7.5 (7/1) | clk_bd,125MHz target | domain WNS−3.242ns, old RS critical path |
| TX TD (inclusive IFFT) | 3,100 | 3,955 | 9 | 2.5 (0/5) | clk_sample,100MHz target | domain WNS+1.714ns |
| TX FD | 583 | 120 | 0 | 0.5 (0/1) | clk_sample,100MHz target | same domain; per-block routed WNS not reported |
| TX BIT | 2,018 | 1,548 | 0 | 8 (8/0) | clk_bit,125MHz target | WNS−0.111ns,2 failing endpoints |
| FIFOs / buffers | included in owners | included | included | included | domain-specific | see hierarchy; do not add a second buffer total |
| RX descriptor CDC u_dsc_cdc | 82 | 22 | 0 | 0 (0/0) | clk↔clk_bd | asynchronous paths omitted by grouping |
| TX stream crossing | 66 | 83 | 0 | 0 (0/0) | clk_bit↔clk_sample | max-delay rows+6.701/+8.376ns; not clock Fmax |
| System / control | no integrated system measured | — | — | — | — | reset/adapter logic included in separate tops |
| Overall RX OOC | **25,168** | **18,845** | **59** | **28 (19/18)** | 100/125MHz targets | **WNS−3.242ns**, fails |
| Overall TX OOC | **5,765** | **5,710** | **9** | **11 (8/6)** | 125/100MHz targets | **WNS−0.111ns**, fails |
| Arithmetic sum of separate tops | **30,933** | **24,555** | **68** | **39 (27/24)** | separate tops | **not a combined synthesis/place/route result** |
| Integrated board design | unavailable | unavailable | unavailable | unavailable | unavailable | no integrated top or board implementation |

Source: [RX hierarchical utilization](evidence/rx_top_impl_util_hier.txt), [TX hierarchical utilization](evidence/vivado_tx_impl_util_hier.txt). Inclusive rows overlap their child blocks. Child LUT totals can differ from parent totals due to cross-hierarchy LUT combining (TX child sum5767 vs top5765); do not force arithmetic closure. RX infrastructure such as I2 CDC/reset and some small BIT FIFOs may be absorbed/omitted in the hierarchical report; use total netlist counts rather than assigning fabricated residual counts to blocks.

XC7A50T report capacities:32600 LUT,65200 FF,120 DSP,75 BRAM36-equivalent tiles. RX77.20% LUT,28.90% FF,49.17% DSP,37.33% BRAM; TX17.68% LUT,8.76% FF,7.50% DSP,14.67% BRAM. Separate-top sum94.89% LUT,37.66% FF,56.67% DSP,52.00% BRAM is a planning arithmetic sum only. Preliminary30000 LUT/65 DSP thus understates these reports by933 LUT/3 DSP; FF below50% and BRAM about50% are consistent with the sum. RX also uses7560/8150 slices92.76%; LUT percentage alone understates placement pressure.

## Timing and physical status

| Run / clock | Period target | WNS ns | TNS ns | Failing setup endpoints | WHS ns | Failing hold endpoints |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| RX clk | 10ns /100MHz | −0.054 | −0.058 | 2 | +0.037 | 0 |
| RX clk_bd | 8ns /125MHz | −3.242 | −990.690 | 1740 | +0.067 | 0 |
| RX overall | — | −3.242 | −990.748 | 1742 | +0.037 | 0 |
| TX clk_bit | 8ns /125MHz | −0.111 | −0.181 | 2 | +0.025 | 0 |
| TX clk_sample | 10ns /100MHz | +1.714 | 0 | 0 | +0.052 | 0 |
| TX overall | — | −0.111 | −0.181 | 2 | +0.025 | 0 |

Source: [RX timing](evidence/rx_top_impl_timing.txt), [TX timing](evidence/vivado_tx_impl_timing.txt). **Achieved whole-design frequency is not established**; these are constrained targets with measured slack. Do not convert WNS to an assured Fmax or assert40MSPS hardware closure. No pulse-width violations reported. RX clk worst path `u_td/u_fs/buf_i_reg_1/CLKBWRCLK`→`u_td/u_cfo_cor/rot_inst/x_reg[0][18]/D`; clk_bd old RS `ds_reg[11][5]`→`dd_reg[7]`. TX BIT failing path is bit-buffer write circuitry (see timing report).

OOC means no board I/O buffers, pin assignment or external setup/hold closure. RX has34 inputs/153 outputs without delays; TX84/63. No unconstrained internal endpoints reported, but that does not validate excluded CDC paths. RX `set_clock_groups -asynchronous` suppresses interclock timing despite subsequent max-delay statements; verify exception precedence and Gray skew explicitly. TX CDC report [cdc.txt](evidence/vivado_tx_cdc.txt) and DRC are retained; neither proves end-to-end integration. RX DRC has86 warnings: input/output DSP pipelining, RAM async controls, missing board configuration voltage, no routable loads. No DRC errors in saved summary. TX CDC summary reports48 endpoints safe and0 unsafe/unknown; this is a tool classification for the standalone run, not integrated signoff. TX DRC is separately preserved. Board and current-source CDC/timing signoff remain required.

## Later standalone synthesis results — do not mix with routed totals

| Block-only report | Date/time | LUT | FF | DSP | BRAM | Clock / WNS | Phase |
| --- | --- | ---: | ---: | ---: | --- | --- | --- |
| rs_dec | Oct10 05:43:44 | 2802 | 2218 | 0 | 0RAMB36+1RAMB18 |100MHz /+0.095ns | synthesis estimate |
| header_decode_v3 | Oct10 06:03:20 | 2116 | 1771 | 0 | 0RAMB36+1RAMB18 |100MHz /+2.602ns | synthesis estimate |

Sources: [RS synthesis](evidence/rs_dec_util_hier.txt), [RS timing](evidence/rs_dec_timing.txt), [header synthesis](evidence/header_decode_v3_util_hier.txt), [header timing](evidence/header_decode_v3_timing.txt).

These reports do **not** establish RS125MHz or placed/routed improvement. Comparing historical RX nested RS5387 LUT to standalone2802 suggests a candidate reduction of2585 measured cells across different synthesis contexts; header3087 vs2116 similarly differs by971. Neither difference is a valid realized modem savings, and the current dirty magnitude change is unmeasured. No current per-domain baseline should be substituted by adding these standalone deltas to the old top.

## ±5% tracking baseline and optimization objective

Use the historical routed per-domain measurements as the initial **provisional** baseline. Record phase/tool/part/source hash/run constraints on every replacement; rebase all rows after implementing the exact audited sources. A change exceeding±5% of LUT/FF/DSP/BRAM requires review; a zero baseline resource must remain0 unless explicitly approved. Integer resource granularity matters (±5% of9 DSP allows no integer change). This is a tracking rule, not a claim the design can tolerate added utilization.

| Domain | LUT baseline / ±5% interval | FF baseline / ±5% interval | DSP baseline | BRAM tiles baseline |
| --- | --- | --- | ---: | ---: |
| RX TD | 7035 / 6684..7386 | 8737 / 8301..9173 | 28 | 7.5 |
| RX FD | 7531 / 7155..7907 | 5345 / 5078..5612 | 29 | 13 |
| RX BIT | 10480 / 9956..11004 | 4686 / 4452..4920 | 2 | 7.5 |
| TX TD | 3100 / 2945..3255 | 3955 / 3758..4152 | 9 | 2.5 |
| TX FD | 583 / 554..612 | 120 / 114..126 | 0 | 0.5 |
| TX BIT | 2018 / 1918..2118 | 1548 / 1471..1625 | 0 | 8 |


Goal27000 LUT is a whole integrated-modem planning cap. Recovering3000 from the available separate-top sum30933 would yield27933 arithmetically; reaching27000 requires3933, before the LUT cost of planned integrations. A preliminary30000→27000 goal should therefore be rebaselined. Per-block savings targets remain **TBD** until current whole-design routing and optimization choices are reviewed; do not invent allocations. Prioritize measured old RX RS5387, soft Viterbi3892, local header3087 and TD detector2238 for investigations. Area improvements must preserve FEC accuracy, finite-buffer deadlines and timing; documentation makes no RTL changes.

## Reproduce and establish a current-source baseline

From repository root, with licensed Vivado on PATH:

```sh
vivado -mode batch -source fpga/vivado/gen_fft_ip.tcl
vivado -mode batch -source fpga/vivado/impl_rx_top.tcl
vivado -mode batch -source fpga/vivado/tx/impl_tx.tcl
```

Scripts already emit `report_utilization -hierarchical` plus routed utilization/timing. Use `impl_rx_top.tcl` for the complete source list; `synth_rx_top.tcl` omits active soft modules. TX script creates its IFFT if XCI absent. Current documentation uses existing reports, and does not rerun expensive synthesis or treat their timestamps as a source-hash match. Vivado executable is not on this session's PATH and logged historical installation path is unavailable.

For a retained checkpoint, Tcl commands (after `open_checkpoint`) can generate explicit baselines:

```tcl
report_utilization -hierarchical -hierarchical_depth 20 -file current_util_hier.txt
report_timing_summary -max_paths 20 -report_unconstrained -file current_timing.txt
report_timing -from [get_clocks clk_bd] -to [get_clocks clk_bd] -max_paths 20 -file bit_timing.txt
report_exceptions -file current_exceptions.txt
report_clock_interaction -file current_clock_interaction.txt
report_cdc -details -file current_cdc.txt
report_bus_skew -file current_bus_skew.txt
report_drc -file current_drc.txt
report_methodology -file current_methodology.txt
```

Choose TX clock names for a TX checkpoint. For RX owner timing, additionally filter `get_cells -hier {u_td/*}` / `{u_fd/*}` / `{u_bd/*}` and call `report_timing -through` those collections; report actual endpoints rather than attributing domain WNS to every block. Use `get_cells -hier {time_domain/*}` etc for TX. To measure new standalone RS at125MHz, `impl_block.tcl -tclargs rs_dec 8.0 rtl/rx/rs_dec.v` (includes common/generated headers); this is a block check and does not replace whole-PHY routing. Save source hashes alongside run reports and retain synthesis **and** route reports separately. A future system top must rerun everything with actual speed grade, clock generators, external transport, I/O and integration timing.
