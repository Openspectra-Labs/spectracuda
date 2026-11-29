# HDL interface specification

Audited current working-tree defaults, 2026-10-10. This specification describes **15 major interface contracts** below; [interface_ledger.md](interface_ledger.md) adds 634 configured top/domain/leaf port rows with exact parent expressions. [rtl_hierarchy.md](rtl_hierarchy.md) supplies every instance's parameters, memories and clock/reset ownership. Source links use line anchors; HDL remains the authority if modified after the hashes in [audit_manifest.json](audit_manifest.json).

## Conventions and rate evidence

PHY boundaries are custom synchronous streams, **not AXI4-Stream**. A transfer requires valid && ready where both exist; otherwise valid alone. A ready input is flow control, not algorithmic feedback. Signed components use two's complement. Control/metadata is unsigned unless specified. A stream with ready must hold all fields while stalled. RX TD/FD and RX status use `rx_top.clk/rst`; BIT output/header/status use `clk_bd/rst_bd`. TX configuration/bytes/BIT status use `clk_bit/br[1]`, FD/TD/sample status use `clk_sample/sr[1]`. Top clock ports are independent clocks, not generated clocks; RX clocks target100/125 MHz, TX125/100 MHz. There is no radio clock domain implemented.

Capacity statements below are cycle-level RTL behavior, **not achieved FPGA throughput**. Local routed reports fail timing; they also predate current RX optimizations. No integrated board timing or pin I/O constraints exist. Saved 2026-10-05 tests establish simulated 40 MSPS with behavioral FFT/IFFT models on that revision: 7/7 TX→RX loopback frames, 49/49 rate cases. They do not prove latest source/vendor-model/continuous-traffic hardware operation. At 100 MHz, 40 MSPS corresponds to alternating 2/3 clock sample spacing and 720 clocks per 288-sample slot. End-to-end latency is data/profile/stall dependent and not measured for the current working tree.

## 1. R0 — external IQ → RX TD

Producer: external transport **not implemented**. Consumers: `rx_top.u_td.u_sync` and `u_fs`, via `rx_top.u_td`. Source/destination [rx_top.v:77](../../rtl/rx/rx_top.v#L77), [rx_time_domain.v:31](../../rtl/rx/rx_time_domain.v#L31). Clock/reset `clk/rst`, synchronous active-high in TD/FD.

| Signal at rx_top | TD / leaf destination | Direction | Bits | Type / format |
| --- | --- | --- | --- | --- |
| in_i, in_q | in_i, in_q | input | 16 each | signed IQ sample integers; top does not enforce external full-scale/fractional calibration |
| in_valid | in_valid | input | 1 | data enable; no in_ready |
| clk, rst | clk, rst | input | 1 each | clock / global reset |

No backpressure: external transport must supply every acquired sample without loss, with gaps reflecting sample enables. No frame markers on ingress; detector derives them. TD history updates on valid; arithmetic pipeline valid advances on clock. Detection/replay latency is variable, bounded by finite ring residency, not a fixed clock promise. One input complex sample per clock is a structural upper limit; sustained whole-chain 100 MSPS is not supported for large QAM64 frames. There is no AD9361 capture/FIFO CDC or LVDS/CMOS protocol here.

## 2. I1 — RX TD → RX FD (adapter remains)

Producer `rx_top.u_td` (`rx_time_domain`, [ports:47](../../rtl/rx/rx_time_domain.v#L47)); metadata adapter inline in `rx_top` [161](../../rtl/rx/rx_top.v#L161); consumer `rx_top.u_fd` (`rx_freq_domain`, [ports:82](../../rtl/rx/rx_freq_domain.v#L82)), mapping [rx_top:224](../../rtl/rx/rx_top.v#L224). Both `clk/rst`; no CDC.

| Exact top wire / producer output | Consumer port | Direction | Bits | Type / semantics |
| --- | --- | --- | --- | --- |
| fft_re / fft_re | in_re | TD→FD | 32 | signed real, unscaled FFT; 25 significant core bits padded to32 |
| fft_im / fft_im | in_im | TD→FD | 32 | signed imaginary, same format |
| fft_valid / fft_valid | in_valid | TD→FD | 1 | valid; no ready |
| fft_bin / fft_bin | in_bin | TD→FD | 8 | natural bin0..255; start/end implicit0/255 |
| fft_sof / fft_sof | inline adapter a_sof | TD→adapter | 1 | first valid FFT bin; not a separate FD port |
| fft_stype / fft_stype | in_stype = {1'b0,fft_stype} | TD→FD | 2→3 | TRAIN0, HEADER1, BODY2; legacy two-bit TD enum zero-extended |
| i1_sym (inline adapter) | in_sym_idx | adapter→FD | 8 | TRAIN0, HEADER1/2, BODY3 onward; constant over symbol |
| i1_fseq (inline adapter) | in_fseq | adapter→FD | 2 | starts0, wraps modulo4 per TRAIN |
| a_new_frame (inline adapter) | in_frame_start | adapter→FD | 1 | fft_valid && fft_sof && TRAIN |
| frame_start / frame_start | inline td_fseq counter | TD→adapter | 1 | first replayed sample, earlier than FFT training marker |

IQ are separate32-bit ports, not a packed I1 word. In B1, the exact86-bit word is `{in_re,in_im,in_bin,in_sym_idx,in_stype,in_fseq,in_frame_start}`. All256 bins including nulls arrive in increasing natural order. Preamble is never FFT'd. No frame_end on I1: TD may continue BODY up to128 symbols before local header length arrives; FD drops extra body bins. `in_frame_start` is qualified by valid. FD B1 absorbs release delays (H/header/DMRS); no finite buffer guarantees arbitrary upstream bursts. B1 memory2048×86 plus output head; overflow sticky `fd_err[0]` means bins dropped. Latency: vendor FFT + scheduler variable, current hardware measurement unavailable. Capacity: up to1 FFT bin/clk, FD input cannot stall; that does not guarantee indefinite traffic at1 bin/clk.

FFT private input packs `{in_q,in_i}` with real[15:0], imag[31:16]; output real[31:0], imag[63:32]. Core unscaled forward config8'h01. Sample fractional scaling propagates from ingress; FD shifts arithmetic-right3 before truncating CE20/EQ18. EQ/H processing uses12 fractional bits, but end-to-end gain/calibration against current real core is not established by behavioral fixtures.

## 3. C1 — RX FD → TD functional reverse configuration

Producer `rx_top.u_fd`, consumer inline fseq qualification then `rx_top.u_td`; source [rx_freq_domain.v:549](../../rtl/rx/rx_freq_domain.v#L549), mapping [rx_top.v:195](../../rtl/rx/rx_top.v#L195), TD use [rx_time_domain.v:226](../../rtl/rx/rx_time_domain.v#L226). Clock/reset `clk/rst`; data format unsigned held configuration.

| FD output / top wire | Destination | Bits | Semantics |
| --- | --- | --- | --- |
| cfg_valid | td_cfg_valid = cfg_valid && cfg_fseq==td_fseq | 1 | held valid until replaced; qualified to TD's own frame |
| cfg_body_syms | u_td.cfg_body_syms | 8 | data+DMRS OFDM symbols after both headers |
| cfg_fseq | comparator | 2 | identifies decoded frame |
| cfg_err | top local wire; no TD port | 1 | held bad/unsupported profile; FD discards body |

No handshake/acknowledgment; producer publishes stable fields in G_PUB. TD does not read length unless qualified valid; otherwise runs up to MAX_PAYLOAD_SYM. Latency depends on header and geometry loops; source-level decode is about552 clocks after last selected wire-bit collection, plus geometry. No arbitrary consumer backpressure. **This is FD→TD functional control, not BIT→FD.** TD and FFT adapter maintain separate modulo4 frame counters; substitution currently needs equivalent start alignment.

## 4. H0 — FD-local protected header decoder and configuration

Producer `u_fd.u_eq_data`, consumer `u_fd.u_hdec` (`header_decode_v3`). Source [rx_freq_domain.v:495](../../rtl/rx/rx_freq_domain.v#L495), decoder [header_decode_v3.v:45](../../rtl/rx/header_decode_v3.v#L45). Both `clk/rst`. No ready: HEADER items hard-decision as `in_bit=~eqd_re[17]`, `in_valid=eqd_valid && ed_st==ST_HEADER`, `in_sof` when sym1/sc0. Hard BPSK here uses positive real→bit1; payload LLR sign convention differs as explicitly documented in I2.

| Decoder output | Bits | Consumer / effect |
| --- | --- | --- |
| done=hx_done, fields_valid=hx_valid | 1 each | geometry FSM trigger, acceptance gate |
| payload_len_bits=hx_len | 16 | byte-aligned nonzero payload length; derive RS/coded/data/body size |
| mod_scheme=hx_mod, bits_per_symbol=hx_bps | 8,4 | accepted QPSK1/16QAM2/64QAM3; body demapper internal schemes0/1/2 |
| crc_code=hx_crc | 3 | require4 (CRC16) |
| fec0_code=hx_fec0, fec1_code=hx_fec1 | 5 each | require2 (RS m8),1 (conv_v27 rate1/2) |
| dmrs_code=hx_dmrs | 2 | off0 or intervals16/32/64; classifier updates H on DMRS |
| c2_len_bytes=hx_c2 | 16 | forwarded in descriptor; **not processed in geometry/body** |
| user_data=hx_user | 48 | six bytes in wire order; descriptor/host view |
| protocol_version, crc_ok | 8,1 | decoder outputs OPEN at FD instance |

432 BPSK slots select268 coded bits, XOR mask; 134 trellis steps including6 zero-tail bits decode112 info+CRC16. ACS32 states per clock (268 cycles), traceback268, CRC14 bytes plus exit states. This is source-defined approximate latency, not a timing measurement; decoder begins after its last selected bit, not necessarily the432nd slot. No header FIFO module/Viterbi module child: algorithm and decision memories live inline in `header_decode_v3`.

Geometry: m=P+2; E is RS-coded byte count; conv bits=(8E+6)*2; data=ceil(bits/(216*bps)); DMRS=(data−1)>>(code+3) if enabled; body≤128. Local four-entry fseq table stores validity, body count, modulation and DMRS. Headers wait for own H; payload waits for local config/soft reference. Invalid fields/profile cause cfg_err and body drop. Header decoder checks CRC and known field codes but **does not enforce protocol_version==3**. It accepts c2 up to320; FD ignores nonzero C2 rather than rejecting it. These are interoperability hazards requiring an architectural decision, not a documented supported C2 implementation.

## 5. I2 — RX FD → BIT, atomic LLR stream through CDC

Producer `u_fd`; consumer `u_bd`; source [rx_freq_domain.v:114](../../rtl/rx/rx_freq_domain.v#L114), destination [rx_bit_domain.v:63](../../rtl/rx/rx_bit_domain.v#L63), crossing [rx_top.v:265](../../rtl/rx/rx_top.v#L265): `u_i2_cdc` WIDTH52 DEPTH16. Write clock/reset `clk/rst`; read `clk_bd/rst_bd`. Both resets must flush the crossing together.

| FD port / top wire | BIT port / top wire | Bits | Type / format |
| --- | --- | --- | --- |
| out_valid / fd_out_valid | in_valid / bd_in_valid | 1 | valid through FIFO |
| out_ready / fd_out_ready | in_ready / bd_in_ready | 1 | reverse flow control mediated by FIFO, not a direct wire |
| out_llr / fd_out_llr | in_llr / bd_in_llr | 24 | six signed4-bit lanes, lane k at[4k+:4], first transmitted bit lane0 |
| out_n / fd_out_n | in_n / bd_in_n | 3 | valid LLR count2/4/6 for payload |
| out_sc / fd_out_sc | in_sc / bd_in_sc | 8 | data-subcarrier ordinal0..215 |
| out_sym_idx / fd_out_sym_idx | in_sym_idx / bd_in_sym_idx | 8 | original OFDM symbol index; skips DMRS items |
| out_stype / fd_out_stype | in_stype / bd_in_stype | 3 | DATA3 only in default output; no headers or DMRS |
| out_fseq / fd_out_fseq | in_fseq / bd_in_fseq | 2 | modulo4 frame identity |
| out_sym_start / fd_out_sym_start | in_sym_start / bd_in_ss | 1 | sc0 |
| out_sym_end / fd_out_sym_end | in_sym_end / bd_in_se | 1 | sc215 |
| out_frame_start / fd_out_frame_start | in_frame_start / bd_in_fs | 1 | first DATA group at sym3/sc0 |
| out_frame_end / fd_out_frame_end | in_frame_end / bd_in_fe | 1 | final DATA group on last body symbol |

Exact52-bit packing `{llr,n,sc,sym_idx,stype,fseq,sym_start,sym_end,frame_start,frame_end}`. Payload signed LLR range−7..+7; positive means bit0, negative bit1, hard decision MSB. Unused lanes zero. Soft max-log tables quantize EQ18 Q12 input per axis, apply kcnt0..4 (exponent−3..+1), ties-to-even/clamp, negate Python metric. Modulation is carried by n, not a separate I2 mod signal. Runtime modulation/profile is also in the descriptor.

Backpressure supported at B2/CDC/BIT ingress, **bounded globally**: FD arithmetic before B2 cannot stall. B2 memory512+head entries and CDC16 entries absorb stalls; overflow drops groups and sets fd_err[1]. FIFO heads retain fields while stalled. BIT compacts into CB `{first,n[2:1],llr}`27-bit words, removing most metadata; it uses a separate fseq queue and geometry queue. Thus it trusts fixed216-groups-per-symbol/order/n consistency and does not enforce all I2 sidebands. Capacity up to1 subcarrier group/clk on I2; BIT drains one8-bit LLR pair/clk into soft Viterbi when ready (up to2 coded bits/clk, nominal125 M decoded trellis bits/s clock ceiling). Approx0.96 decoded bits/clk is a decoder design claim, not achieved current timing. Soft demapper fixed6-clock latency, queues/CDC/IL2/whole-frame FEC variable.

**Reverse BIT→FD functional dependency is removed.** BIT ready propagates FIFO occupancy and can eventually stall FD output; FIFO read-pointer synchronization also travels backward. Both are flow control/infrastructure. There is no BIT-generated header/config port, cdc_bundle instance or legacy unused config signal connected to FD. Stale comments in FD's file header and BIT/top sections do not describe actual directions.

## 6. HD — RX FD → BIT header descriptor

Producer `u_fd.dsc_*`, consumer `u_bd.dsc_*`, [rx_top.v:278](../../rtl/rx/rx_top.v#L278), [rx_bit_domain.v:150](../../rtl/rx/rx_bit_domain.v#L150). Source/destination files same as I2. `u_dsc_cdc` WIDTH107 DEPTH4, write `clk/rst`, read `clk_bd/rst_bd`. One dsc_valid pulse per decoded header including rejection, with held fields. FIFO read valid/ready (`bd_dsc_valid/bd_dsc_ready`) stalls during BIT geometry calculation. **FD write-ready is OPEN**, so write loss at full is not reported.

| Exact FD / BIT port | Width | Packed field |
| --- | --- | --- |
| dsc_fseq | 2 | [106:105] |
| dsc_ok | 1 | [104], accepted fixed-profile frame |
| dsc_len_bits | 16 | [103:88] |
| dsc_mod | 8 | [87:80] |
| dsc_crc | 3 | [79:77] |
| dsc_fec0 | 5 | [76:72] |
| dsc_fec1 | 5 | [71:67] |
| dsc_dmrs | 2 | [66:65] |
| dsc_c2_len | 16 | [64:49] |
| dsc_user | 48 | [48:1] |
| no RTL field, assigned0 | 1 | [0], padding |
| dsc_valid; BIT dsc_ready | 1 each | separate protocol signals |

Geometry FIFO73×4 stores bits18/E14/rows14/cols14/P13 **without fseq**; descriptor fseq is not used to associate geometry, which relies on descriptor/data frame order. Rejected descriptor has dsc_ok0 and no payload geometry; corresponding FD body is dropped. Capacity1 descriptor accepted when geometry FSM idle; no arbitrary sustained descriptor rate guaranteed. Two pointer synchronizer clocks plus FIFO visibility, then variable geometry latency; no measured fixed HD latency.

## 7. O1 — RX BIT → external packet consumer

Producer `u_bd` through `rx_top`; consumer host/MAC **not instantiated**. [rx_bit_domain.v:407](../../rtl/rx/rx_bit_domain.v#L407), [rx_top.v:99](../../rtl/rx/rx_top.v#L99). Clock/reset `clk_bd/rst_bd` for payload/header/status. No ready or downstream CDC.

| rx_top signal | BIT source | Bits | Type / semantics |
| --- | --- | --- | --- |
| out_unit | out_byte | 8 | decoded payload byte; parity/CRC key removed |
| out_unit_valid | out_valid | 1 | consume this byte |
| out_unit_last | out_last | 1 | final payload byte; qualifies valid |
| out_status | out_status | 1 | frame-result pulse after payload, on final CRC-key byte |
| out_crc_ok, out_rs_ok | same | 1 each | valid with out_status; all codewords ok accumulated |
| frame_done | frame_done | 1 | **Viterbi done**, not complete packet/CRC retirement |
| hdr_valid | hdr_valid | 1 | held most recently accepted descriptor's dsc_ok |
| payload_len_bits, mod_scheme | hdr_payload_len_bits, hdr_mod_scheme | 16,8 | last descriptor fields, not packet-specific handshake |
| fec0_code, fec1_code, crc_code, dmrs_code | hdr_fec0,hdr_fec1,hdr_crc,hdr_dmrs | 5,5,3,2 | last descriptor fields |
| c2_len_bytes, user_data | hdr_c2_len_bytes,hdr_user | 16,48 | last descriptor fields |
| no exported top port | out_fseq | 2 | OPEN at top: packet identity lost at external boundary |

No backpressure: consumer must absorb each byte; RS output can emit1 byte/clk. Bytes arrive before frame CRC/RS status; receiver must buffer/discard on failure. `hdr_valid` may describe a newer frame while previous payload drains; cannot use it as an unambiguous per-packet descriptor. Payload/metadata association and malformed-frame abort completion are not fully specified for external integration. End-to-end latency variable (whole-frame outer deinterleave then RS correction); uncorrectable RS bytes may be emitted and signaled later.

## 8. S0 — RX status outputs

Producer `u_fd` in clk/rst and `u_bd` in clk_bd/rst_bd, via top status wiring [rx_top.v:237](../../rtl/rx/rx_top.v#L237), [310](../../rtl/rx/rx_top.v#L310). Consumer external status registers/debug **not implemented**. No handshake/IRQ; sticky errors clear on global reset. `fd_err[5:0]={cfg_unsupported,hdr_no_train,fseq_collision,seq_err,b2_overflow,b1_overflow}`, widths6; `fd_b1_hwm`12, `fd_b2_hwm`10. `bd_err[1:0]={seq_err,unit_collision}`; `fifo_overflow`1 from CB; `bd_cb_hwm`16 top port zero-extends BIT's13-bit occupancy. HWM units are FIFO words, not bits/samples. Reading these from a host clock requires additional CDC. Throughput/latency: synchronous register view in own domain, no snapshot protocol.

## 9. T0 — external configuration / bytes → TX BIT

Producer external packetizer/MAC **not instantiated**; consumer `tx_top.bit_domain`. Source/destination [tx_top.v:5](../../rtl/tx/tx_top.v#L5), [tx_bit_domain.v:34](../../rtl/tx/tx_bit_domain.v#L34). Clock/reset `clk_bit/br[1]`; synchronous active-high local reset released2 cycles after common arst deassertion.

| Exact port | Direction | Bits | Type / semantics |
| --- | --- | --- | --- |
| cfg_valid, cfg_ready | input,output | 1 each | descriptor accepted when both1; held until ready |
| cfg_payload_bits | input | 16 | nonzero, divisible8; byte count from[15:3], ≤8191 |
| cfg_mod | input | 3 | QPSK1,16QAM2,64QAM3 only |
| cfg_dmrs | input | 2 | off0, intervals16/32/64 codes1/2/3 |
| cfg_user | input | 48 | six wire bytes, byte0[47:40] |
| cfg_fseq | input | 2 | externally assigned frame identity |
| in_valid,in_ready | input,output | 1 each | payload byte acceptance |
| in_byte | input | 8 | payload byte; conv subsequently consumes MSB first |
| in_last | input | 1 | must assert exactly on expected final payload byte |
| bit_done | output | 1 | BIT frame emission complete, **not RF completion** |

Descriptor and byte handshakes are separate. Current capture uses one bank while other emits; cfg_ready waits for a free bank, in_ready low during parity/geometry/header coding. Payload bytes must begin after descriptor accepted. Wrong length/last or unsupported descriptor sets sticky st_bit_error and aborts capture before RF emission. RS parity insertion32 cycles per codeword; frame becomes emit-ready only after capture+CRC/RS+geometry+header coding. Source-level encoder up to1 trellis step/clk; T1 max1 group/clk, but IL2 groups assemble2 bits/clk. No measured latest hardware input-to-IQ latency or continuous rate guarantee.

## 10. T1 — TX BIT → TX FD through CDC

Producer `tx_top.bit_domain`, consumer `tx_top.freq_domain`; [tx_top.v:26](../../rtl/tx/tx_top.v#L26), [tx_bit_domain.v:47](../../rtl/tx/tx_bit_domain.v#L47), [tx_freq_domain.v:7](../../rtl/tx/tx_freq_domain.v#L7). `crossing` tx_stream_cdc WIDTH32 DEPTH32; write `clk_bit`, read `clk_sample`; common arst with2-clock local releases on both sides.

| BIT port → FD port | Bits | Packed bitem/citem | Semantics |
| --- | --- | --- | --- |
| out_bits → in_bits | 6 | [5:0] | bits[0] first; already conv encoded, padded, IL2 permuted |
| out_n → in_n | 3 | [8:6] | HEADER1, DATA2/4/6, TRAIN/DMRS0 token |
| out_sc → in_sc | 8 | [16:9] | ordinal0..215 for data/header;0 for reference token |
| out_sym_idx → in_sym_idx | 8 | [24:17] | TRAIN0, HEADER1/2, DATA3 onward with DMRS gaps |
| out_stype → in_stype | 3 | [27:25] | TRAIN0,HEADER1,DATA3,DMRS4 |
| out_fseq → in_fseq | 2 | [29:28] | frame identity |
| out_frame_start → in_frame_start | 1 | [30] | TRAIN token |
| out_frame_end → in_frame_end | 1 | [31] | last DATA sc215 |
| out_valid(bv) → in_valid(cvalid) | 1 | separate | transfer valid through FIFO |
| out_ready(ready) ← in_ready(cready) | 1 | separate | FIFO-mediated capacity |

Full backpressure supported up through BIT emission/capture banks. Fields stable while stalled. HEADER2×216 BPSK groups are already FEC/CRC/scrambled/filler encoded by BIT. TRAIN/DMRS each single token expands to256 known reference bins in FD. No separate runtime mod port: n selects mapper. No separate symbol markers: sc0/215; metadata invariant within symbol. No symbol pilots on T1. CDC two-flop Gray publication and registered read-head gives variable clock-phase-dependent latency, max1 word/clock after priming; finite32 memory words + read head. Output reset/flush requires common assertion, partial-domain reset unsupported.

## 11. T2 — TX FD → TX TD

Producer `tx_top.freq_domain`, consumer `tx_top.time_domain`; mapping [tx_top.v:36](../../rtl/tx/tx_top.v#L36), ports [tx_freq_domain.v:13](../../rtl/tx/tx_freq_domain.v#L13), [tx_time_domain.v:16](../../rtl/tx/tx_time_domain.v#L16). Both `clk_sample/sr[1]`, no CDC.

| FD port / top wire → TD port | Bits | Type / semantics |
| --- | --- | --- |
| out_re/re → in_re | 16 | signed Q14 real |
| out_im/im → in_im | 16 | signed Q14 imag |
| out_valid/fv → in_valid | 1 | valid |
| out_ready/fr ← in_ready | 1 | full valid/ready backpressure |
| out_bin/bin → in_bin | 8 | natural0..255, start/end implicit |
| out_sym_idx/sym → in_sym_idx | 8 | OFDM symbol index |
| out_stype/st → in_stype | 3 | TRAIN0/HEADER1/DATA3/DMRS4 |
| out_fseq/fq → in_fseq | 2 | frame identity |
| out_frame_start/fs → in_frame_start | 1 | bin0 of TRAIN |
| out_frame_end/fe → in_frame_end | 1 | bin255 of final DATA |
| out_bad/fbad → in_bad | 1 | held across256 bins of malformed symbol |

Complex word in FD mapped/training ROMs and TD banks is **{real16,imag16}**, differing from vendor input AXI packing. Pilot bins[1,33,65,97,159,191,223,255] are +1+j0 (`32'h40000000`) on header/data; null bins zero; data bins from data_bins.mem. TRAIN/DMRS use training grid ROM for all256 bins, not payload pilot/data formula. Full symbol must be captured before FD emits it. Up to1 bin/clk when ready; two mapped symbols overlap capture/emit. TD checks bin order/metadata and aborts bad frames. Latency whole-symbol capture plus bank scheduling; backpressure can propagate to T1. Private IFFT input converts `{real,imag}` bank word to `{imag,real}` vendor bus.

## 12. RF0 — TX TD → external IQ transport

Producer `tx_top.time_domain`; consumer external radio transport **not implemented**. [tx_time_domain.v:20](../../rtl/tx/tx_time_domain.v#L20), [tx_top.v:12](../../rtl/tx/tx_top.v#L12). Clock/reset `clk_sample/sr[1]`.

| Signal | Direction | Bits | Type / semantics |
| --- | --- | --- | --- |
| sample_ce | input | 1 | demand strobe in clk_sample, **not an asynchronous radio clock** |
| out_i,out_q | output | 16 each | signed Q15 IQ; inverse sum net /128, nearest ties away from zero, saturate |
| out_valid | output | 1 | registered sample_ce, valid even idle zeros |
| out_active | output | 1 | frame-active flag |
| out_frame_start | output | 1 | first preamble sample |
| out_frame_end | output | 1 | final symbol sample, or abort zero beat |
| out_fseq | output | 2 | held current RF frame identity |

No output ready. Once frame launched, demand must provide intended sample cadence; arbitrary stalls change real-time waveform even though sequencer pauses when sample_ce0. Start requires first two time banks ready; prefix is256 samples without CP, then288 samples each symbol (32CP+256). Three time banks absorb vendor latency. Underrun at next symbol or bad metadata emits zero/end/active0 and drains remaining frame without reset; st_abort_count increments. Capacity≤1 demanded sample/clk;40 MSPS behavior tested historically, not latest timing-closed hardware. Idle emits valid zeros when demanded. Radio interface conversion12-bit/DDR/lane alignment is outside current HDL.

## 13. S1 — TX status / abort control

Producer `bit_domain` (`st_bit_error`, clk_bit/br[1]) and FD/TD (`st_freq_error,st_sequence_error,st_underrun,st_clipped,st_ifft_error,st_abort_count`, clk_sample/sr[1]); consumer external status bus not instantiated. Source [tx_top.v:14](../../rtl/tx/tx_top.v#L14). Boolean signals1 bit, abort_count16 bits (wraps); sticky errors clear on local global reset. No handshake, IRQ, coherency or CDC export. `out_bad` is per-symbol error control on T2; st_freq_error is sticky diagnostic, not a frame-qualified status token. `bit_done` cannot replace RF frame_end for ownership retirement.

## 14. V0 — private Xilinx FFT/IFFT AXI4-Stream

Producers/consumers: `rx_top.u_td.u_fft`↔`xfft_256`, and `tx_top.time_domain.ifft`↔`tx_xfft_256`. Source [cp_fft.v:144](../../rtl/rx/cp_fft.v#L144), [tx_ifft_engine.v:28](../../rtl/tx/tx_ifft_engine.v#L28); generated destinations `fpga/build/ip/{xfft_256,tx_xfft_256}/` (XCI/stub/synth/simulation). These **are** vendor AXI4-Stream ports; no PHY interface above is relabeled AXI.

| Exact vendor port | Direction at core | Width | Semantics |
| --- | --- | --- | --- |
| aclk | input | 1 | enclosing TD clock |
| aresetn | TX input only | 1 | !rst; RX XCI aresetn disabled / no port |
| s_axis_config_tdata | input | 8 | RX01 forward; TX00 inverse, no scale schedule |
| s_axis_config_tvalid/tready | input/output | 1 each | one accepted startup configuration |
| s_axis_data_tdata | input | 32 | imag16 in[31:16],real16 in[15:0] |
| s_axis_data_tvalid/tready/tlast | input/output/input | 1 each | last on256th transform sample |
| m_axis_data_tdata | output | 64 | padded real32[31:0],imag32[63:32],25 significant bits each |
| m_axis_data_tvalid/tready/tlast | output/input/output | 1 each | natural-order256 beats |
| event_frame_started, event_tlast_unexpected, event_tlast_missing, event_status_channel_halt, event_data_in_channel_halt, event_data_out_channel_halt | output | 1 each | RX OPEN; TX unexpected/missing/out-halt aggregated into st_error, others OPEN |

RX wrapper cannot stall input and latches overflow if !s_tready during FFT body; output ready tied1; u_td drops overflow and last at its wrapper. TX wrapper gates data until config accepted and supports valid/ready both directions; clips only later in TD. Real core latency is not encoded as a constant; RX tag FIFO and TX bank reservation track ordering instead. No reset on RX vendor core means wrapper reset cannot abort its in-flight frames/tags safely without a defined quiescent reset contract. IP capacity up to1 beat/aclk subject to vendor readiness; latest measured latency/signoff unavailable.

## 15. CR0 — top clocks, reset distribution and FIFO infrastructure

Producer external clock/reset circuitry not instantiated. Consumers [rx_top.v:71](../../rtl/rx/rx_top.v#L71) and [tx_top.v:6](../../rtl/tx/tx_top.v#L6). Clocks/reset each1 bit; RX clk target10ns, clk_bd8ns; TX clk_bit8ns,clk_sample10ns. RX rst directly drives TD/FD and write FIFO resets, `cdc_reset_sync u_rst_bd` STAGES3 produces BIT/read reset. TX arst asserts asynchronously to br/sr and crossing reset flops; releases after2 local cycles. No ready/valid for reset; asserted reset invalidates buffered frames. RX requires rst synchronous to clk for datapath but BIT assertion/release is synchronized as described. Clock quality, pin assignments, board reset sequencing and I/O timing remain external requirements.

`sync_fifo_fwft`: push/push_data, head_valid/head_data/pop; all same clk/rst, width/depth per hierarchy table, pop ignored if empty but underflow sticky, push while full drops word and overflow sticky. Memory→head2-cycle initial presentation per module comment; after priming up to1 word/clk. DEPTH memory slots+head register means nominal depth and occupancy limit differ by1. Active FD B2 drives pop=out_ready even if head empty, so underflow can assert internally but is disconnected; do not interpret that as a surfaced protocol violation. CB/geometry/fseq/RS/CPE/FIFO mappings are fully recorded in the ledger.

`cdc_async_fifo`: wclk/wrst/w_valid/w_ready/w_data, rclk/rrst/r_valid/r_ready/r_data, Gray pointers with2-flop synchronization. Pointer round-trip latency conservatively reduces availability. RX r_data is asynchronous LUTRAM read; valid is not masked by reset, w_ready/wpush not reset-gated, and memory writes can occur during reset though pointers reset. Consumers must obey common reset/quiescent startup. TX crossing additionally resets/gates readiness and registers read data. No control bundle CDC remains in RX.

## Internal arithmetic interfaces and review limits

All exact leaf signal names, directions, widths, producer/consumer parent expressions and source locations are in the linked ledger. Arithmetic leaves generally use valid-only pipelines with no backpressure: Schmidl output P/R48 (R sum before halving), accepted CFO P48→CORDIC20→phase16 (signed turns scaled2^16, negative angle with implicit /128 in phase accumulator23), corrected IQ16; grid FFT32→CE20 and H/EQ18 Q12; MMSE y_hh36 Q24 and metadata24 data /18 pilot; CPE EQ18 Q12→EQ18 Q12 and metadata24; soft demapper meta22→B2. H-grid carries last1; main grid meta16. `ls_chanest` consumes TRAIN/DMRS occupied bins in natural occupied order and emits256 H bins; `u_grid_h` converts to data/pilot ordinals. It has no ready, so scheduling must prevent overlapping channel sweeps beyond capacity.

BIT `il2_deint` FWFT head27/pop → head27/pop (one8-bit LLR pair in low lanes, n/2=1); soft Viterbi sym8/valid/ready, start1,last1 → out_bit1/out_valid1/frame_done1, no output ready; byte packer → deinterleaver8/valid/ready plus geometry15×3/start1; deinterleaver → RS ingress FIFO8 with registered drain (`out_ready=rq_level<6`, not AXI stall-hold); RS8/valid/ready + e_bytes14/start → byte8/valid and cw_last/cw_ok/frame_last1 each, no output ready; inline CRC strips key and emits O1. Current RS correction latency is variable, source comments approximate550 clocks per nonzero-syndrome codeword with stage overlap; no latest measurement. Metadata/geometry FIFO overflows are disconnected. These fixed-order assumptions and exported error gaps are analyzed in [modularity_assessment.md](modularity_assessment.md).
