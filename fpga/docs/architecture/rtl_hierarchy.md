# RTL hierarchy audit

Audited 2026-10-10 at commit `7529dc5d269774026bbc032a929e109243fe85ea`, including the pre-existing working-tree change to `fpga/rtl/rx/frame_sync.v`. This documentation task does not modify RTL. Source hashes and all active instance parameter/port mappings are in [audit_manifest.json](audit_manifest.json). Run `python3 fpga/docs/architecture/generate_architecture.py` to regenerate the inventory and SVGs; the reviewed narrative remains alongside the generated appendices.

## Active build and evidence limits

There is **no board-level integrated top**. The complete current PHY builds are **`rx_top`** (`vivado/impl_rx_top.tcl`, OOC) and **`tx_top`** (`vivado/tx/impl_tx.tcl`, OOC), both targeting `xc7a50tcsg325-1`. Each script synthesizes its own top before placement/routing. They do not instantiate each other. The system design document specifies a board with speed grade -2 and AD9364; the actual measurements use -1. External radio/host shapes in the diagrams denote abstract RTL boundaries, not pin-level RF or PCIe interfaces.

`vivado/synth_rx_top.tcl` is a stale alternative: it sets the same top but omits `demapper_soft.v` and `llr_weight.v`, needed by `LLR_W=4`. Use the implementation script's source list for a complete default build. `synth_any.tcl`, `impl_block.tcl`, `synth_sc_sync.tcl` and `synth_cp_fft.tcl` are block-only measurement entry points, not alternative integrated modems. `sim_fft.tcl` and testbench tops are simulation flows. No active build reads `rtl/vendor/`.

Local Oct 10 routed reports exist; preserved copies are in [evidence/](evidence/). **They are not proof of current source timing/resource closure.** RX report includes `u_td/u_fs/u_mag` (CORDIC), which the dirty `frame_sync.v` removes. It also reports `u_rs/ds_reg` timing endpoints absent from the current shared-multiplier `rs_dec.v`. Some FIFO instances are optimized/absorbed into parents in synthesis. Current source hierarchy and reported synthesized hierarchy must therefore be kept distinct. Vendor internal hierarchy, including parameterized butterfly/PE generate instances, is recorded exhaustively in the preserved hierarchical reports; generated encrypted vendor implementations are treated as opaque library dependencies for port semantics.

The historical documents `rx_modular_architecture.md`, `2026-10-05-hdl-rx-tx-status.md` and TX report notes mix multiple revisions. This audit follows port declarations, instantiated modules and statements, not old comments. RS/CRC/IL2/DMRS are implemented in current RTL. Header decoding is local to FD.

## Reviewed source hierarchy

37 RX and 6 TX instantiated module occurrences: **43 total**, excluding the two roots and vendor internal hierarchy; **33 distinct module types** including roots and two vendor cores. Counts describe current source, not optimized netlist cell counts.

Paths below include generate scopes; defaults are expanded through parent overrides. Source links point to declarations; the port-map appendices give instantiation locations. TD/FD use `rx_top.clk/rst`; BIT uses `rx_top.clk_bd/rst_bd` (reset synchronizer); TX BIT uses `clk_bit/br[1]`, FD/TD `clk_sample/sr[1]`, CDC uses both clocks and `arst`. All leaf arithmetic uses its parent's clock/reset; RX FFT core has **no reset port** in its current XCI configuration.

| Instance path / parent | Module purpose | Source | Configured parameters |
| --- | --- | --- | --- |
| rx_top | Standalone RX assembly; I1 adapter; stream and descriptor CDC; header/status export | [rtl/rx/rx_top.v:63](../../rtl/rx/rx_top.v#L63) | SAMPLE_W=16, ACC_W=48, FFT_W=32, CE_IN_W=20, EQ_W=18, ANGLE_W=16, BUF_W=12, MAX_PAYLOAD_SYM=128, SHIFT_FFT_TO_CE=3, SHIFT_FFT_TO_EQ=3 |
| rx_top/u_td | Detection, replay, CFO correction, frame-phase FSM, CP removal and FFT | [rtl/rx/rx_time_domain.v:25](../../rtl/rx/rx_time_domain.v#L25) | SAMPLE_W=16, ACC_W=48, FFT_W=32, ANGLE_W=16, BUF_W=12, MAX_PAYLOAD_SYM=128 |
| rx_top/u_td/u_sync | Schmidl–Cox sliding P and R sums; lag-128 sample history | [rtl/rx/sc_sync_rtl.v:60](../../rtl/rx/sc_sync_rtl.v#L60) | SAMPLE_W=16, LAG=128, ACC_W=48 |
| rx_top/u_td/u_fs | Peak/threshold detection and IQ ring replay; current magnitude uses inline squared DSP arithmetic | [rtl/rx/frame_sync.v:48](../../rtl/rx/frame_sync.v#L48) | SAMPLE_W=16, ACC_W=48, BUF_W=12, FRAME_LEN=37984, THRESH_NUM=3, THRESH_DEN=10, SC_LATENCY=4, STAGES=16 |
| rx_top/u_td/u_cfo_est | Normalize accepted P and estimate negative phase angle | [rtl/rx/cfo_estimate.v:47](../../rtl/rx/cfo_estimate.v#L47) | ACC_W=48, DATA_W=20, ANGLE_W=16, STAGES=16, LOG2_LAG=7 |
| rx_top/u_td/u_cfo_est/atan_inst | 16-stage vectoring: angle and optional magnitude | [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35) | DATA_W=20, ANGLE_W=16, STAGES=16 |
| rx_top/u_td/u_cfo_cor | 23-bit phase accumulator and complex rotation | [rtl/rx/cfo_correct.v:38](../../rtl/rx/cfo_correct.v#L38) | SAMPLE_W=16, ANGLE_W=16, STAGES=16, LOG2_LAG=7 |
| rx_top/u_td/u_cfo_cor/rot_inst | 16-stage complex rotation, gain compensation | [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39) | DATA_W=16, ANGLE_W=16, STAGES=16 |
| rx_top/u_td/u_fft | 32-sample CP removal, FFT wrapper and symbol-tag queue | [rtl/rx/cp_fft.v:41](../../rtl/rx/cp_fft.v#L41) | SAMPLE_W=16, FFT_SIZE=256, CP_LEN=32, OUT_W=32 |
| rx_top/u_td/u_fft/fft_inst | Xilinx FFT v9.1, 256 points, unscaled forward, natural order | [build/ip/xfft_256/xfft_256_stub.v:1](../../build/ip/xfft_256/xfft_256_stub.v#L1) | none |
| rx_top/u_fd | B1 scheduler, local header/config, TRAIN/DMRS channel updates, equalization/CPE/soft demap and B2 | [rtl/rx/rx_freq_domain.v:72](../../rtl/rx/rx_freq_domain.v#L72) | FFT_W=32, CE_IN_W=20, EQ_W=18, ANGLE_W=16, SHIFT_FFT_TO_CE=3, SHIFT_FFT_TO_EQ=3, LLR_W=4, BODY_BUF_SYMS=8, B2_DEPTH=512 |
| rx_top/u_fd/u_b1 | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=86, DEPTH=2048 |
| rx_top/u_fd/u_grid | ROM-based data/pilot/null split and ordinal metadata | [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35) | DATA_W=32, META_W=16 |
| rx_top/u_fd/u_ce | 224 occupied training/DMRS bins → LS estimate and 256-bin sweep | [rtl/rx/ls_chanest.v:41](../../rtl/rx/ls_chanest.v#L41) | IN_W=20, H_W=18, N_PILOT=224, N_FFT=256, SLOT_W=8 |
| rx_top/u_fd/u_grid_h | ROM-based data/pilot/null split and ordinal metadata | [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35) | DATA_W=18, META_W=1 |
| rx_top/u_fd/u_eq_data | MMSE complex equalizer, reciprocal ROM, metadata pipeline | [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44) | W=18, ACC_W=40, PRD_W=60, META_W=24 |
| rx_top/u_fd/u_eq_pilot | MMSE complex equalizer, reciprocal ROM, metadata pipeline | [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44) | W=18, ACC_W=40, PRD_W=60, META_W=18 |
| rx_top/u_fd/u_cpe | Pilot common phase estimate and ping-pong symbol rotation | [rtl/rx/pilot_cpe.v:50](../../rtl/rx/pilot_cpe.v#L50) | DATA_W=18, ANGLE_W=16, STAGES=16 |
| rx_top/u_fd/u_cpe/u_vec | 16-stage vectoring: angle and optional magnitude | [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35) | DATA_W=22, ANGLE_W=16, STAGES=16 |
| rx_top/u_fd/u_cpe/u_rot | 16-stage complex rotation, gain compensation | [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39) | DATA_W=18, ANGLE_W=16, STAGES=16 |
| rx_top/u_fd/u_cpe_meta | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=24, DEPTH=512 |
| rx_top/u_fd/u_hdec | Protected two-symbol BPSK header: selection, descramble, serial hard Viterbi, CRC16, parse | [rtl/rx/header_decode_v3.v:47](../../rtl/rx/header_decode_v3.v#L47) | none |
| rx_top/u_fd/u_llr_weight | Training reference thresholds for power-of-two soft metric weighting | [rtl/rx/llr_weight.v:30](../../rtl/rx/llr_weight.v#L30) | HW=36 |
| rx_top/u_fd/g_soft_dm.u_dm | Table max-log metric, quantization and signed 4-bit LLRs | [rtl/rx/demapper_soft.v:32](../../rtl/rx/demapper_soft.v#L32) | W=18, META_W=22 |
| rx_top/u_fd/u_b2 | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=52, DEPTH=512 |
| rx_top/u_rst_bd | Asynchronous assertion, 3-clock local synchronous reset release | [rtl/common/cdc_reset_sync.v:11](../../rtl/common/cdc_reset_sync.v#L11) | STAGES=3 |
| rx_top/u_i2_cdc | Gray-pointer dual-clock atomic bundle FIFO | [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25) | WIDTH=52, DEPTH=16 |
| rx_top/u_dsc_cdc | Gray-pointer dual-clock atomic bundle FIFO | [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25) | WIDTH=107, DEPTH=4 |
| rx_top/u_bd | Descriptor geometry, coded LLR buffering, FEC, payload CRC stripping and status | [rtl/rx/rx_bit_domain.v:49](../../rtl/rx/rx_bit_domain.v#L49) | LLR_W=4, MAX_PAYLOAD_SYM=128, CB_DEPTH=4096, IL2=1 |
| rx_top/u_bd/u_geo | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=73, DEPTH=4 |
| rx_top/u_bd/u_cb | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=27, DEPTH=4096 |
| rx_top/u_bd/u_fq | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=2, DEPTH=4 |
| rx_top/u_bd/g_il2.u_il2 | Per-symbol inner bit deinterleave; 2 symbol banks and pair output FIFO | [rtl/rx/il2_deint.v:33](../../rtl/rx/il2_deint.v#L33) | LLR_W=4, N_DATA=216 |
| rx_top/u_bd/g_il2.u_il2/u_of | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=27, DEPTH=8 |
| rx_top/u_bd/g_soft.u_vit | K=7 rate-1/2 overlapped soft Viterbi, two traceback engines | [rtl/common/viterbi_dec_soft.v:52](../../rtl/common/viterbi_dec_soft.v#L52) | TB_DISCARD=42, TB_GROUP=42, RAM_AW=8, SYM_W=4, PM_W=10, NORM=0, OPT=1 |
| rx_top/u_bd/u_di | Whole-frame byte matrix inverse permutation | [rtl/rx/deinterleaver.v:37](../../rtl/rx/deinterleaver.v#L37) | UNIT_W=8, MAX_UNITS=16384, CNT_W=15 |
| rx_top/u_bd/u_rq | Single-clock memory with registered output head; overflow/underflow flags | [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23) | WIDTH=8, DEPTH=8 |
| rx_top/u_bd/u_rs | RS(255,223), shortened blocks; syndrome/BM/Omega/Chien/Forney; current four-buffer, eight shared multiplier version | [rtl/rx/rs_dec.v:42](../../rtl/rx/rs_dec.v#L42) | none |
| tx_top | Standalone TX assembly with two local reset pipelines and atomic stream CDC | [rtl/tx/tx_top.v:4](../../rtl/tx/tx_top.v#L4) | none |
| tx_top/bit_domain | Inline payload CRC/RS, byte interleave, convolutional encoding, padding/IL2, protected header and DMRS token schedule | [rtl/tx/tx_bit_domain.v:33](../../rtl/tx/tx_bit_domain.v#L33) | MAX_BYTES=8191, H3_MASK_FILE="rtl/generated/header3_mask.mem", H3_SEL_FILE="rtl/generated/header3_sel.mem", H3_FILL_FILE="rtl/generated/header3_fill.mem", PAYLOAD_FILL_FILE="rtl/generated/tx/payload_filler.mem" |
| tx_top/crossing | 32×32 asynchronous FIFO with registered read head and local reset release | [rtl/tx/tx_stream_cdc.v:8](../../rtl/tx/tx_stream_cdc.v#L8) | WIDTH=32 |
| tx_top/freq_domain | Mapper ROM, two mapped-bin banks, pilots/null/training/DMRS grids | [rtl/tx/tx_freq_domain.v:5](../../rtl/tx/tx_freq_domain.v#L5) | MAP_FILE="rtl/generated/tx/mapper.mem", GRID_FILE="rtl/generated/tx/grid_type.mem", BIN_FILE="rtl/generated/tx/data_bins.mem", TRAIN_FILE="rtl/generated/tx/training.mem" |
| tx_top/time_domain | Two frequency banks, IFFT, rounding/clamp, three time banks, preamble/CP serialization and abort recovery | [rtl/tx/tx_time_domain.v:13](../../rtl/tx/tx_time_domain.v#L13) | PREAMBLE_FILE="rtl/generated/tx/preamble.mem" |
| tx_top/time_domain/ifft | Vendor AXI stream wrapper and inverse configuration | [rtl/tx/tx_ifft_engine.v:4](../../rtl/tx/tx_ifft_engine.v#L4) | none |
| tx_top/time_domain/ifft/core | Xilinx FFT v9.1, unscaled inverse, natural order, active-low reset | [build/ip/tx_xfft_256/tx_xfft_256_stub.v:1](../../build/ip/tx_xfft_256/tx_xfft_256_stub.v#L1) | none |

## Generate and feature selection

`rx_top` fixes `LLR_W=4`, `CB_DEPTH=4096`, `IL2=1`; FD elaborates `g_soft_dm.u_dm`, BIT `g_soft.u_vit` and `g_il2.u_il2`. The hard demapper and hard overlapped Viterbi generate arms are inactive. `g_llr[0..5].g_s` packs the six soft lanes (assignments, no module instances). Viterbi's trellis/minimum-tree/traceback generate and loop bodies describe replicated arithmetic/storage, not further RTL modules. CORDIC stage arrays represent 16 pipeline stages. No puncturing or depuncturing is instantiated. Payload profile is fixed to CRC16 + RS m8 + convolutional v27 rate 1/2. All TX CRC/RS/conv/interleave/header functions are **inline RTL in `tx_bit_domain`**, not separate IP modules.

Top RX parameters: IQ16, ACC48, FFT32, CE20, EQ18, ANGLE16, BUF_W12, 128 body symbols, FFT→CE/EQ arithmetic shifts 3. FFT size 256, CP32, 1 training + 2 header symbols, 216 data + 8 pilots + 32 nulls. Changing top width parameters does not regenerate the fixed-width vendor core or ROM tables; these are not general-purpose arbitrary-width switches.

## Memory and FIFO inventory

The following table lists declared arrays, including pipeline/register arrays and configuration tables. These are **logical storage declarations**, not inferred BRAM claims; physical counts come only from reports. Scalars/head/skid registers are described in the domain notes. `sync_fifo_fwft` has DEPTH memory words **plus one registered head**: `full` counts stored memory only, while `level` includes the head, so effective occupancy can reach DEPTH+1. Comments calling this exactly DEPTH entries are imprecise.

| Storage path | Word bits | Declared words / dimensions | Source |
| --- | --- | --- | --- |
| rx_top/u_td/u_sync.buf_i | 16 | 257 | [rtl/rx/sc_sync_rtl.v:83](../../rtl/rx/sc_sync_rtl.v#L83) |
| rx_top/u_td/u_sync.buf_q | 16 | 257 | [rtl/rx/sc_sync_rtl.v:84](../../rtl/rx/sc_sync_rtl.v#L84) |
| rx_top/u_td/u_fs.buf_i | 16 | 4096 | [rtl/rx/frame_sync.v:102](../../rtl/rx/frame_sync.v#L102) |
| rx_top/u_td/u_fs.buf_q | 16 | 4096 | [rtl/rx/frame_sync.v:103](../../rtl/rx/frame_sync.v#L103) |
| rx_top/u_td/u_fs.idx_pipe | 12 | 3 | [rtl/rx/frame_sync.v:160](../../rtl/rx/frame_sync.v#L160) |
| rx_top/u_td/u_fs.pre_pipe | 48 | 3 | [rtl/rx/frame_sync.v:161](../../rtl/rx/frame_sync.v#L161) |
| rx_top/u_td/u_fs.pim_pipe | 48 | 3 | [rtl/rx/frame_sync.v:162](../../rtl/rx/frame_sync.v#L162) |
| rx_top/u_td/u_fs.wr_d | 12 | 4 | [rtl/rx/frame_sync.v:173](../../rtl/rx/frame_sync.v#L173) |
| rx_top/u_td/u_cfo_est/atan_inst.atan_lut | 16 | 16 | [rtl/rx/cordic_vec.v:59](../../rtl/rx/cordic_vec.v#L59) |
| rx_top/u_td/u_cfo_est/atan_inst.x | 22 | 17 | [rtl/rx/cordic_vec.v:64](../../rtl/rx/cordic_vec.v#L64) |
| rx_top/u_td/u_cfo_est/atan_inst.y | 22 | 17 | [rtl/rx/cordic_vec.v:65](../../rtl/rx/cordic_vec.v#L65) |
| rx_top/u_td/u_cfo_est/atan_inst.z | 16 | 17 | [rtl/rx/cordic_vec.v:66](../../rtl/rx/cordic_vec.v#L66) |
| rx_top/u_td/u_cfo_est/atan_inst.v | 1 | 17 | [rtl/rx/cordic_vec.v:67](../../rtl/rx/cordic_vec.v#L67) |
| rx_top/u_td/u_cfo_cor/rot_inst.atan_lut | 16 | 16 | [rtl/rx/cordic_rot.v:63](../../rtl/rx/cordic_rot.v#L63) |
| rx_top/u_td/u_cfo_cor/rot_inst.x | 20 | 17 | [rtl/rx/cordic_rot.v:68](../../rtl/rx/cordic_rot.v#L68) |
| rx_top/u_td/u_cfo_cor/rot_inst.y | 20 | 17 | [rtl/rx/cordic_rot.v:69](../../rtl/rx/cordic_rot.v#L69) |
| rx_top/u_td/u_cfo_cor/rot_inst.z | 16 | 17 | [rtl/rx/cordic_rot.v:70](../../rtl/rx/cordic_rot.v#L70) |
| rx_top/u_td/u_cfo_cor/rot_inst.v | 1 | 17 | [rtl/rx/cordic_rot.v:71](../../rtl/rx/cordic_rot.v#L71) |
| rx_top/u_td/u_fft.tag_mem | 2 | 4 | [rtl/rx/cp_fft.v:172](../../rtl/rx/cp_fft.v#L172) |
| rx_top/u_fd.t_ok | 1 | 4 | [rtl/rx/rx_freq_domain.v:163](../../rtl/rx/rx_freq_domain.v#L163) |
| rx_top/u_fd.t_bad | 1 | 4 | [rtl/rx/rx_freq_domain.v:164](../../rtl/rx/rx_freq_domain.v#L164) |
| rx_top/u_fd.t_hdr | 1 | 4 | [rtl/rx/rx_freq_domain.v:165](../../rtl/rx/rx_freq_domain.v#L165) |
| rx_top/u_fd.t_body | 8 | 4 | [rtl/rx/rx_freq_domain.v:166](../../rtl/rx/rx_freq_domain.v#L166) |
| rx_top/u_fd.t_dm | 2 | 4 | [rtl/rx/rx_freq_domain.v:167](../../rtl/rx/rx_freq_domain.v#L167) |
| rx_top/u_fd.t_dmrs | 2 | 4 | [rtl/rx/rx_freq_domain.v:168](../../rtl/rx/rx_freq_domain.v#L168) |
| rx_top/u_fd.hs_d_re | 18 | 216 | [rtl/rx/rx_freq_domain.v:340](../../rtl/rx/rx_freq_domain.v#L340) |
| rx_top/u_fd.hs_d_im | 18 | 216 | [rtl/rx/rx_freq_domain.v:341](../../rtl/rx/rx_freq_domain.v#L341) |
| rx_top/u_fd.hs_p_re | 18 | 8 | [rtl/rx/rx_freq_domain.v:342](../../rtl/rx/rx_freq_domain.v#L342) |
| rx_top/u_fd.hs_p_im | 18 | 8 | [rtl/rx/rx_freq_domain.v:343](../../rtl/rx/rx_freq_domain.v#L343) |
| rx_top/u_fd.b1_cnt | 12 | 4 | [rtl/rx/rx_freq_domain.v:690](../../rtl/rx/rx_freq_domain.v#L690) |
| rx_top/u_fd.fe_acc | 1 | 4 | [rtl/rx/rx_freq_domain.v:691](../../rtl/rx/rx_freq_domain.v#L691) |
| rx_top/u_fd.he_acc | 1 | 4 | [rtl/rx/rx_freq_domain.v:692](../../rtl/rx/rx_freq_domain.v#L692) |
| rx_top/u_fd/u_b1.mem | 86 | 2048 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_fd/u_grid.sctype | 2 | 256 | [rtl/rx/grid_extract.v:72](../../rtl/rx/grid_extract.v#L72) |
| rx_top/u_fd/u_grid.scord | 8 | 256 | [rtl/rx/grid_extract.v:73](../../rtl/rx/grid_extract.v#L73) |
| rx_top/u_fd/u_ce.interp_rom | 32 | 256 | [rtl/rx/ls_chanest.v:71](../../rtl/rx/ls_chanest.v#L71) |
| rx_top/u_fd/u_ce.recip_rom | 32 | 224 | [rtl/rx/ls_chanest.v:72](../../rtl/rx/ls_chanest.v#L72) |
| rx_top/u_fd/u_ce.hp_re | 18 | 224 | [rtl/rx/ls_chanest.v:79](../../rtl/rx/ls_chanest.v#L79) |
| rx_top/u_fd/u_ce.hp_im | 18 | 224 | [rtl/rx/ls_chanest.v:80](../../rtl/rx/ls_chanest.v#L80) |
| rx_top/u_fd/u_grid_h.sctype | 2 | 256 | [rtl/rx/grid_extract.v:72](../../rtl/rx/grid_extract.v#L72) |
| rx_top/u_fd/u_grid_h.scord | 8 | 256 | [rtl/rx/grid_extract.v:73](../../rtl/rx/grid_extract.v#L73) |
| rx_top/u_fd/u_eq_data.recip_rom | 16 | 256 | [rtl/rx/mmse_eq.v:79](../../rtl/rx/mmse_eq.v#L79) |
| rx_top/u_fd/u_eq_pilot.recip_rom | 16 | 256 | [rtl/rx/mmse_eq.v:79](../../rtl/rx/mmse_eq.v#L79) |
| rx_top/u_fd/u_cpe.buf_re | 18 | 432 | [rtl/rx/pilot_cpe.v:83](../../rtl/rx/pilot_cpe.v#L83) |
| rx_top/u_fd/u_cpe.buf_im | 18 | 432 | [rtl/rx/pilot_cpe.v:84](../../rtl/rx/pilot_cpe.v#L84) |
| rx_top/u_fd/u_cpe/u_vec.atan_lut | 16 | 16 | [rtl/rx/cordic_vec.v:59](../../rtl/rx/cordic_vec.v#L59) |
| rx_top/u_fd/u_cpe/u_vec.x | 24 | 17 | [rtl/rx/cordic_vec.v:64](../../rtl/rx/cordic_vec.v#L64) |
| rx_top/u_fd/u_cpe/u_vec.y | 24 | 17 | [rtl/rx/cordic_vec.v:65](../../rtl/rx/cordic_vec.v#L65) |
| rx_top/u_fd/u_cpe/u_vec.z | 16 | 17 | [rtl/rx/cordic_vec.v:66](../../rtl/rx/cordic_vec.v#L66) |
| rx_top/u_fd/u_cpe/u_vec.v | 1 | 17 | [rtl/rx/cordic_vec.v:67](../../rtl/rx/cordic_vec.v#L67) |
| rx_top/u_fd/u_cpe/u_rot.atan_lut | 16 | 16 | [rtl/rx/cordic_rot.v:63](../../rtl/rx/cordic_rot.v#L63) |
| rx_top/u_fd/u_cpe/u_rot.x | 22 | 17 | [rtl/rx/cordic_rot.v:68](../../rtl/rx/cordic_rot.v#L68) |
| rx_top/u_fd/u_cpe/u_rot.y | 22 | 17 | [rtl/rx/cordic_rot.v:69](../../rtl/rx/cordic_rot.v#L69) |
| rx_top/u_fd/u_cpe/u_rot.z | 16 | 17 | [rtl/rx/cordic_rot.v:70](../../rtl/rx/cordic_rot.v#L70) |
| rx_top/u_fd/u_cpe/u_rot.v | 1 | 17 | [rtl/rx/cordic_rot.v:71](../../rtl/rx/cordic_rot.v#L71) |
| rx_top/u_fd/u_cpe_meta.mem | 24 | 512 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_fd/u_hdec.pm0 | 6 | 64 | [rtl/rx/header_decode_v3.v:103](../../rtl/rx/header_decode_v3.v#L103) |
| rx_top/u_fd/u_hdec.pm1 | 6 | 64 | [rtl/rx/header_decode_v3.v:104](../../rtl/rx/header_decode_v3.v#L104) |
| rx_top/u_fd/u_hdec.decram | 32 | 512 | [rtl/rx/header_decode_v3.v:136](../../rtl/rx/header_decode_v3.v#L136) |
| rx_top/u_fd/g_soft_dm.u_dm.rom | 36 | 2048 | [rtl/rx/demapper_soft.v:50](../../rtl/rx/demapper_soft.v#L50) |
| rx_top/u_fd/u_b2.mem | 52 | 512 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_i2_cdc.mem | 52 | 16 | [rtl/common/cdc_async_fifo.v:43](../../rtl/common/cdc_async_fifo.v#L43) |
| rx_top/u_dsc_cdc.mem | 107 | 4 | [rtl/common/cdc_async_fifo.v:43](../../rtl/common/cdc_async_fifo.v#L43) |
| rx_top/u_bd/u_geo.mem | 73 | 4 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_bd/u_cb.mem | 27 | 4096 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_bd/u_fq.mem | 2 | 4 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_bd/g_il2.u_il2.buf0 | 24 | 216 | [rtl/rx/il2_deint.v:51](../../rtl/rx/il2_deint.v#L51) |
| rx_top/u_bd/g_il2.u_il2.buf1 | 24 | 216 | [rtl/rx/il2_deint.v:52](../../rtl/rx/il2_deint.v#L52) |
| rx_top/u_bd/g_il2.u_il2.full | 1 | 2 | [rtl/rx/il2_deint.v:53](../../rtl/rx/il2_deint.v#L53) |
| rx_top/u_bd/g_il2.u_il2.bh | 2 | 2 | [rtl/rx/il2_deint.v:54](../../rtl/rx/il2_deint.v#L54) |
| rx_top/u_bd/g_il2.u_il2.bfst | 1 | 2 | [rtl/rx/il2_deint.v:55](../../rtl/rx/il2_deint.v#L55) |
| rx_top/u_bd/g_il2.u_il2/u_of.mem | 27 | 8 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_bd/g_soft.u_vit.pm | 10 | 64 | [rtl/common/viterbi_dec_soft.v:105](../../rtl/common/viterbi_dec_soft.v#L105) |
| rx_top/u_bd/g_soft.u_vit.pm_n | 10 | 64 | [rtl/common/viterbi_dec_soft.v:106](../../rtl/common/viterbi_dec_soft.v#L106) |
| rx_top/u_bd/g_soft.u_vit.rv | 11 | 4 | [rtl/common/viterbi_dec_soft.v:115](../../rtl/common/viterbi_dec_soft.v#L115) |
| rx_top/u_bd/g_soft.u_vit.rd | 11 | 4 | [rtl/common/viterbi_dec_soft.v:116](../../rtl/common/viterbi_dec_soft.v#L116) |
| rx_top/u_bd/g_soft.u_vit.sram0 | 64 | 256 | [rtl/common/viterbi_dec_soft.v:151](../../rtl/common/viterbi_dec_soft.v#L151) |
| rx_top/u_bd/g_soft.u_vit.sram1 | 64 | 256 | [rtl/common/viterbi_dec_soft.v:152](../../rtl/common/viterbi_dec_soft.v#L152) |
| rx_top/u_bd/g_soft.u_vit.snap | 10 | 64 | [rtl/common/viterbi_dec_soft.v:197](../../rtl/common/viterbi_dec_soft.v#L197) |
| rx_top/u_bd/g_soft.u_vit.t1 | 16 | 16 | [rtl/common/viterbi_dec_soft.v:209](../../rtl/common/viterbi_dec_soft.v#L209) |
| rx_top/u_bd/g_soft.u_vit.t2 | 16 | 4 | [rtl/common/viterbi_dec_soft.v:210](../../rtl/common/viterbi_dec_soft.v#L210) |
| rx_top/u_bd/g_soft.u_vit.e_st | 2 | 2 | [rtl/common/viterbi_dec_soft.v:243](../../rtl/common/viterbi_dec_soft.v#L243) |
| rx_top/u_bd/g_soft.u_vit.e_ptr | 8 | 2 | [rtl/common/viterbi_dec_soft.v:248](../../rtl/common/viterbi_dec_soft.v#L248) |
| rx_top/u_bd/g_soft.u_vit.e_ts | 6 | 2 | [rtl/common/viterbi_dec_soft.v:249](../../rtl/common/viterbi_dec_soft.v#L249) |
| rx_top/u_bd/g_soft.u_vit.e_cnt | 9 | 2 | [rtl/common/viterbi_dec_soft.v:250](../../rtl/common/viterbi_dec_soft.v#L250) |
| rx_top/u_bd/g_soft.u_vit.e_ndis | 9 | 2 | [rtl/common/viterbi_dec_soft.v:251](../../rtl/common/viterbi_dec_soft.v#L251) |
| rx_top/u_bd/g_soft.u_vit.e_nemt | 9 | 2 | [rtl/common/viterbi_dec_soft.v:252](../../rtl/common/viterbi_dec_soft.v#L252) |
| rx_top/u_bd/g_soft.u_vit.e_fl | 1 | 2 | [rtl/common/viterbi_dec_soft.v:253](../../rtl/common/viterbi_dec_soft.v#L253) |
| rx_top/u_bd/g_soft.u_vit.e_lifo | 84 | 2 | [rtl/common/viterbi_dec_soft.v:254](../../rtl/common/viterbi_dec_soft.v#L254) |
| rx_top/u_bd/g_soft.u_vit.o_v | 1 | 2 | [rtl/common/viterbi_dec_soft.v:257](../../rtl/common/viterbi_dec_soft.v#L257) |
| rx_top/u_bd/g_soft.u_vit.o_fl | 1 | 2 | [rtl/common/viterbi_dec_soft.v:258](../../rtl/common/viterbi_dec_soft.v#L258) |
| rx_top/u_bd/g_soft.u_vit.o_n | 9 | 2 | [rtl/common/viterbi_dec_soft.v:259](../../rtl/common/viterbi_dec_soft.v#L259) |
| rx_top/u_bd/g_soft.u_vit.o_bits | 84 | 2 | [rtl/common/viterbi_dec_soft.v:260](../../rtl/common/viterbi_dec_soft.v#L260) |
| rx_top/u_bd/u_di.mem | 8 | 16384 | [rtl/rx/deinterleaver.v:63](../../rtl/rx/deinterleaver.v#L63) |
| rx_top/u_bd/u_rq.mem | 8 | 8 | [rtl/common/sync_fifo_fwft.v:46](../../rtl/common/sync_fifo_fwft.v#L46) |
| rx_top/u_bd/u_rs.bm0 | 8 | 256 | [rtl/rx/rs_dec.v:72](../../rtl/rx/rs_dec.v#L72) |
| rx_top/u_bd/u_rs.bm1 | 8 | 256 | [rtl/rx/rs_dec.v:73](../../rtl/rx/rs_dec.v#L73) |
| rx_top/u_bd/u_rs.bm2 | 8 | 256 | [rtl/rx/rs_dec.v:74](../../rtl/rx/rs_dec.v#L74) |
| rx_top/u_bd/u_rs.bm3 | 8 | 256 | [rtl/rx/rs_dec.v:75](../../rtl/rx/rs_dec.v#L75) |
| rx_top/u_bd/u_rs.bst | 2 | 4 | [rtl/rx/rs_dec.v:76](../../rtl/rx/rs_dec.v#L76) |
| rx_top/u_bd/u_rs.bskip | 1 | 4 | [rtl/rx/rs_dec.v:77](../../rtl/rx/rs_dec.v#L77) |
| rx_top/u_bd/u_rs.bsyn | 256 | 4 | [rtl/rx/rs_dec.v:78](../../rtl/rx/rs_dec.v#L78) |
| rx_top/u_bd/u_rs.blen | 8 | 4 | [rtl/rx/rs_dec.v:79](../../rtl/rx/rs_dec.v#L79) |
| rx_top/u_bd/u_rs.bok | 1 | 4 | [rtl/rx/rs_dec.v:80](../../rtl/rx/rs_dec.v#L80) |
| rx_top/u_bd/u_rs.blast | 1 | 4 | [rtl/rx/rs_dec.v:81](../../rtl/rx/rs_dec.v#L81) |
| rx_top/u_bd/u_rs.fs | 8 | 32 | [rtl/rx/rs_dec.v:91](../../rtl/rx/rs_dec.v#L91) |
| rx_top/u_bd/u_rs.S | 8 | 32 | [rtl/rx/rs_dec.v:105](../../rtl/rx/rs_dec.v#L105) |
| rx_top/u_bd/u_rs.C | 8 | 33 | [rtl/rx/rs_dec.v:106](../../rtl/rx/rs_dec.v#L106) |
| rx_top/u_bd/u_rs.Co | 8 | 33 | [rtl/rx/rs_dec.v:107](../../rtl/rx/rs_dec.v#L107) |
| rx_top/u_bd/u_rs.Bs | 8 | 33 | [rtl/rx/rs_dec.v:108](../../rtl/rx/rs_dec.v#L108) |
| rx_top/u_bd/u_rs.sw | 8 | 33 | [rtl/rx/rs_dec.v:109](../../rtl/rx/rs_dec.v#L109) |
| rx_top/u_bd/u_rs.cw | 8 | 32 | [rtl/rx/rs_dec.v:110](../../rtl/rx/rs_dec.v#L110) |
| rx_top/u_bd/u_rs.Om | 8 | 32 | [rtl/rx/rs_dec.v:111](../../rtl/rx/rs_dec.v#L111) |
| rx_top/u_bd/u_rs.opa | 8 | 8 | [rtl/rx/rs_dec.v:119](../../rtl/rx/rs_dec.v#L119) |
| rx_top/u_bd/u_rs.opb | 8 | 8 | [rtl/rx/rs_dec.v:120](../../rtl/rx/rs_dec.v#L120) |
| rx_top/u_bd/u_rs.tl | 8 | 33 | [rtl/rx/rs_dec.v:144](../../rtl/rx/rs_dec.v#L144) |
| rx_top/u_bd/u_rs.tw | 8 | 32 | [rtl/rx/rs_dec.v:145](../../rtl/rx/rs_dec.v#L145) |
| tx_top/bit_domain.packet | 8 | 32768 | [rtl/tx/tx_bit_domain.v:73](../../rtl/tx/tx_bit_domain.v#L73) |
| tx_top/bit_domain.payload_fill | 1 | 3888 | [rtl/tx/tx_bit_domain.v:76](../../rtl/tx/tx_bit_domain.v#L76) |
| tx_top/bit_domain.dvalid | 1 | 2 | [rtl/tx/tx_bit_domain.v:84](../../rtl/tx/tx_bit_domain.v#L84) |
| tx_top/bit_domain.d_hwire | 268 | 2 | [rtl/tx/tx_bit_domain.v:85](../../rtl/tx/tx_bit_domain.v#L85) |
| tx_top/bit_domain.d_bps | 3 | 2 | [rtl/tx/tx_bit_domain.v:86](../../rtl/tx/tx_bit_domain.v#L86) |
| tx_top/bit_domain.d_encoded | 18 | 2 | [rtl/tx/tx_bit_domain.v:89](../../rtl/tx/tx_bit_domain.v#L89) |
| tx_top/bit_domain.d_body | 8 | 2 | [rtl/tx/tx_bit_domain.v:90](../../rtl/tx/tx_bit_domain.v#L90) |
| tx_top/bit_domain.rpar | 8 | 32 | [rtl/tx/tx_bit_domain.v:102](../../rtl/tx/tx_bit_domain.v#L102) |
| tx_top/bit_domain.bfull | 1 | 2 | [rtl/tx/tx_bit_domain.v:180](../../rtl/tx/tx_bit_domain.v#L180) |
| tx_top/bit_domain.bitbuf | 2 | 2048 | [rtl/tx/tx_bit_domain.v:194](../../rtl/tx/tx_bit_domain.v#L194) |
| tx_top/crossing.mem | 32 | 0:DEPTH-1 | [rtl/tx/tx_stream_cdc.v:21](../../rtl/tx/tx_stream_cdc.v#L21) |
| tx_top/freq_domain.mapper | 32 | 256 | [rtl/tx/tx_freq_domain.v:26](../../rtl/tx/tx_freq_domain.v#L26) |
| tx_top/freq_domain.kind | 2 | 256 | [rtl/tx/tx_freq_domain.v:27](../../rtl/tx/tx_freq_domain.v#L27) |
| tx_top/freq_domain.data_bin | 8 | 216 | [rtl/tx/tx_freq_domain.v:28](../../rtl/tx/tx_freq_domain.v#L28) |
| tx_top/freq_domain.training | 32 | 256 | [rtl/tx/tx_freq_domain.v:29](../../rtl/tx/tx_freq_domain.v#L29) |
| tx_top/freq_domain.mapped | 32 | 512 | [rtl/tx/tx_freq_domain.v:30](../../rtl/tx/tx_freq_domain.v#L30) |
| tx_top/freq_domain.sym | 8 | 2 | [rtl/tx/tx_freq_domain.v:38](../../rtl/tx/tx_freq_domain.v#L38) |
| tx_top/freq_domain.stype | 3 | 2 | [rtl/tx/tx_freq_domain.v:38](../../rtl/tx/tx_freq_domain.v#L38) |
| tx_top/freq_domain.fq | 2 | 2 | [rtl/tx/tx_freq_domain.v:38](../../rtl/tx/tx_freq_domain.v#L38) |
| tx_top/freq_domain.nbits | 3 | 2 | [rtl/tx/tx_freq_domain.v:40](../../rtl/tx/tx_freq_domain.v#L40) |
| tx_top/time_domain.freqmem | 32 | 512 | [rtl/tx/tx_time_domain.v:26](../../rtl/tx/tx_time_domain.v#L26) |
| tx_top/time_domain.timemem | 32 | 768 | [rtl/tx/tx_time_domain.v:27](../../rtl/tx/tx_time_domain.v#L27) |
| tx_top/time_domain.preamble | 32 | 256 | [rtl/tx/tx_time_domain.v:28](../../rtl/tx/tx_time_domain.v#L28) |
| tx_top/time_domain.fst | 3 | 2 | [rtl/tx/tx_time_domain.v:37](../../rtl/tx/tx_time_domain.v#L37) |

## Domain implementation notes

RX TD: `sc_sync_rtl` retains 257 IQ history samples; four-cycle valid pipeline after S0b. `frame_sync` ring holds 4096 complex IQ16 samples, replays only written samples, and waits for accepted-candidate CFO load. Current inline magnitude pipeline has three registered stages, saturated signed 25-bit P/R inputs, three squares and 51-bit comparison. It has no `u_mag` instance. `FRAME_LEN=256+(1+2+128)*288=37984` is the maximum replay count, not ring depth. `THRESH_NUM/DEN` remain parameters but the current squared threshold is hardwired shifts approximating 0.3027×(R/2)^2. `SC_LATENCY=4`, STAGES16 remains legacy in the current magnitude implementation. `fsq_*` registers replay before CORDIC rotation. The TD phase FSM skips the no-CP preamble, tags TRAIN/HEADER/BODY, strips CP and emits natural bins. CP/FFT tag queue is four 2-bit entries without explicit full/empty checks; its overflow output is disconnected at the wrapper.

RX FD: B1 86×2048 memory + head, B2 52×512 + head, CPE metadata24×512 + head. H store is single-bank complex EQ18, 216 data and 8 pilot ordinals. Training and DMRS use the same 224-bin LS path, then `u_grid_h` writes the H stores. Header waits for its frame's completed H. Body waits for local valid profile/geometry and soft weight; data after DMRS waits for refreshed H. Separate data and pilot equalizers preserve streaming. CPE buffers two 216-item symbols; header bypasses CPE/demapper and enters local `u_hdec` directly as hard BPSK signs. `u_hdec` has two 64×6 metric register banks and 512×32 decision RAM (only 268 decision words used), 32 ACS states/clock. Soft demapper ROM2048×36, channel thresholds40×4. Profile/config tables have four fseq entries.

RX BIT: geometry73×4, CB27×4096, fseq2×4, RS ingress8×8 FIFOs, all with registered heads. IL2 has two 216×24 LLR banks and output27×8 FIFO. Unpack/skid produces one signed LLR pair8 per cycle. Viterbi uses PM10, NORM0, OPT1, TB_DISCARD42, TB_GROUP42, RAM_AW8 (two 256×64 survivor memories). Byte packer holds one pending byte. Outer deinterleaver8×16384 buffers the whole coded frame. Current RS uses **four** 256-byte codeword buffers (bm0..bm3), syndrome and polynomial register arrays, eight shared variable GF multipliers for BM/Omega, pipelined Chien/Forney; zero syndromes skip correction. CRC16 is inline in BIT; bytes are released before final validity status.

TX: packet8×32768 consists of two 16384-byte banks; payload max8191 bytes subject to ≤128 data+DMRS symbols (MAX_BYTES is declared but not an explicit legality comparator). CRC key bytes go through the same RS LFSR. Byte interleave happens on packet read before conv encoding. `bitbuf`2048×2 contains two 1024-pair banks; pad precedes per-symbol IL2. Header is constructed after capture/geometry in the actual FSM (old comments about concurrent header encoding are stale). Crossing32×32 LUTRAM + read register. FD mapped512×32 holds two symbols; mapper256×32, grid256×2, data-bin216×8, training256×32 ROMs. TD frequency512×32 and time768×32 (three banks), preamble256×32. Inverse output25-bit components are registered, rounded with net divide128 (IFFT /256 and Q14→Q15), saturated to IQ16. CP serializes samples224..255 then0..255; underrun/bad-symbol cuts frame and drains remaining symbols.

## Xilinx IP and CDC

Only active vendor IP: `xfft_256` in RX `cp_fft.fft_inst` and `tx_xfft_256` in TX `tx_ifft_engine.core`. Both XCI files select xfft9.1, 256-point pipelined streaming, fixed16 input/phase factors, unscaled, truncation, natural order, nonrealtime. RX forward config8'h01, no core reset; TX inverse8'h00 and `aresetn(!rst)`. Vendor AXI interfaces are private to these wrappers. Custom PHY interfaces are not AXI4-Stream.

RX `u_i2_cdc`: WIDTH52 DEPTH16; `u_dsc_cdc`: WIDTH107 DEPTH4; Gray pointers synchronize through two flops. Descriptor write-ready is disconnected; sustained frame/descriptor capacity is assumed, no overflow flag. RX reset synchronizer STAGES3; no `cdc_bundle` instance remains. RX XDC uses asynchronous clock groups and then broad max delays: verify exception precedence, because asynchronous grouping masks interclock timing and the report has no interclock rows. No RX Gray bus-skew constraint is present. TX Gray pointers have source-period max-delay and bus-skew constraints, memory→read-register max-delay applied post-synth; TX common `arst` releases through two local flops. Board clock-generation and RF-clock CDC are absent; top clocks are supplied externally.

## Not active in default builds

| Repository module | Classification | Source |
| --- | --- | --- |
| cdc_bundle | Legacy control CDC; no BIT→FD config crossing | [rtl/common/cdc_bundle.v:25](../../rtl/common/cdc_bundle.v#L25) |
| viterbi_dec | Legacy non-overlapped payload decoder / standalone tests | [rtl/common/viterbi_dec.v:91](../../rtl/common/viterbi_dec.v#L91) |
| viterbi_dec_ovl | Inactive LLR_W=1 BIT generate alternative | [rtl/common/viterbi_dec_ovl.v:38](../../rtl/common/viterbi_dec_ovl.v#L38) |
| crc_gen | Standalone CRC unit; active header/payload CRC are inline | [rtl/rx/crc_gen.v:28](../../rtl/rx/crc_gen.v#L28) |
| demapper | Inactive LLR_W=1 FD generate alternative | [rtl/rx/demapper.v:45](../../rtl/rx/demapper.v#L45) |
| header_decode | Legacy unprotected header format / standalone tests | [rtl/rx/header_decode.v:39](../../rtl/rx/header_decode.v#L39) |
| complex_mult | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/complex_mult.v:1](../../rtl/vendor/complex_mult.v#L1) |
| complex_to_mag | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/complex_to_mag.v:1](../../rtl/vendor/complex_to_mag.v#L1) |
| complex_to_mag_sq | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/complex_to_mag_sq.v:1](../../rtl/vendor/complex_to_mag_sq.v#L1) |
| fifo_sample_delay | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/fifo_sample_delay.v:5](../../rtl/vendor/fifo_sample_delay.v#L5) |
| mv_avg | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/mv_avg.v:3](../../rtl/vendor/mv_avg.v#L3) |
| mv_avg_dual_ch | Legacy imported arithmetic/FIFO helper; not read by PHY build scripts | [rtl/vendor/mv_avg_dual_ch.v:3](../../rtl/vendor/mv_avg_dual_ch.v#L3) |

All modules in `fpga/tb/rx/` and `fpga/tb/tx/` are simulation-only (including debug/capture wrappers); `tb/rx/stubs/xfft_256.v` and `tb/tx/tx_xfft_256_model.v` replace vendor cores only in simulation. `gen_viterbi_ip.tcl` generates experimental vendor Viterbi IP that is not instantiated by the current chain. No PCIe endpoint/DMA, AD9361 LVDS/CMOS interface, MAC, RISC-V, SPI, CSR bus, interrupt controller, clock wizard/MMCM, USB or HyperRAM integration exists in the active hierarchy. See the separate planned region in the top diagram.

## Complete instantiated port mappings

Exact mappings for every current-source instance follow. Empty mapping means intentionally unconnected. Expressions are copied from the parent RTL. Synthesis may remove unused ports/storage; this is source hierarchy evidence.

### rx_top/u_td

Declaration [rtl/rx/rx_time_domain.v:25](../../rtl/rx/rx_time_domain.v#L25); mapping [rtl/rx/rx_top.v:157](../../rtl/rx/rx_top.v#L157).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_i | input | 16 | in_i |
| in_q | input | 16 | in_q |
| in_valid | input | 1 | in_valid |
| cfg_body_valid | input | 1 | td_cfg_valid |
| cfg_body_syms | input | 8 | cfg_body_syms |
| frame_start | output | 1 | frame_start |
| fft_re | output | 32 | fft_re |
| fft_im | output | 32 | fft_im |
| fft_valid | output | 1 | fft_valid |
| fft_sof | output | 1 | fft_sof |
| fft_stype | output | 2 | fft_stype |
| fft_bin | output | 8 | fft_bin |

### rx_top/u_td/u_sync

Declaration [rtl/rx/sc_sync_rtl.v:60](../../rtl/rx/sc_sync_rtl.v#L60); mapping [rtl/rx/rx_time_domain.v:75](../../rtl/rx/rx_time_domain.v#L75).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_i | input | 16 | in_i |
| in_q | input | 16 | in_q |
| in_valid | input | 1 | in_valid |
| p_re | output | 48 | p_re |
| p_im | output | 48 | p_im |
| r_sum | output | 48 | r_sum |
| out_valid | output | 1 | sc_valid |

### rx_top/u_td/u_fs

Declaration [rtl/rx/frame_sync.v:48](../../rtl/rx/frame_sync.v#L48); mapping [rtl/rx/rx_time_domain.v:86](../../rtl/rx/rx_time_domain.v#L86).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_i | input | 16 | in_i |
| in_q | input | 16 | in_q |
| in_valid | input | 1 | in_valid |
| p_re | input | 48 | p_re |
| p_im | input | 48 | p_im |
| r_sum | input | 48 | r_sum |
| sc_valid | input | 1 | sc_valid |
| out_i | output | 16 | fs_i |
| out_q | output | 16 | fs_q |
| out_valid | output | 1 | fs_valid |
| frame_start | output | 1 | fs_start |
| detected | output | 1 | fs_detected |
| start_index | output | 12 | fs_index |
| det_p_re | output | 48 | det_p_re |
| det_p_im | output | 48 | det_p_im |
| cfo_loaded | input | 1 | cfo_loaded |

### rx_top/u_td/u_cfo_est

Declaration [rtl/rx/cfo_estimate.v:47](../../rtl/rx/cfo_estimate.v#L47); mapping [rtl/rx/rx_time_domain.v:117](../../rtl/rx/rx_time_domain.v#L117).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| p_re | input | 48 | det_p_re |
| p_im | input | 48 | det_p_im |
| p_valid | input | 1 | fs_detected |
| angle_turns | output | 16 | cfo_angle |
| d_phase | output | 16 | cfo_dphase |
| out_valid | output | 1 | cfo_angle_valid |

### rx_top/u_td/u_cfo_est/atan_inst

Declaration [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35); mapping [rtl/rx/cfo_estimate.v:148](../../rtl/rx/cfo_estimate.v#L148).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_x | input | 20 | cx |
| in_y | input | 20 | cy |
| in_valid | input | 1 | cv |
| out_angle | output | 16 | angle_turns |
| out_mag | output | 22 | OPEN |
| out_valid | output | 1 | out_valid |

### rx_top/u_td/u_cfo_cor

Declaration [rtl/rx/cfo_correct.v:38](../../rtl/rx/cfo_correct.v#L38); mapping [rtl/rx/rx_time_domain.v:154](../../rtl/rx/rx_time_domain.v#L154).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| d_phase | input | 16 | cfo_dphase |
| d_phase_valid | input | 1 | cfo_loaded |
| in_i | input | 16 | fsq_i |
| in_q | input | 16 | fsq_q |
| in_valid | input | 1 | fsq_valid |
| out_i | output | 16 | cor_i |
| out_q | output | 16 | cor_q |
| out_valid | output | 1 | cor_valid |

### rx_top/u_td/u_cfo_cor/rot_inst

Declaration [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39); mapping [rtl/rx/cfo_correct.v:86](../../rtl/rx/cfo_correct.v#L86).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_x | input | 16 | in_i |
| in_y | input | 16 | in_q |
| in_z | input | 16 | phase |
| in_valid | input | 1 | in_valid |
| out_x | output | 16 | out_i |
| out_y | output | 16 | out_q |
| out_valid | output | 1 | out_valid |

### rx_top/u_td/u_fft

Declaration [rtl/rx/cp_fft.v:41](../../rtl/rx/cp_fft.v#L41); mapping [rtl/rx/rx_time_domain.v:225](../../rtl/rx/rx_time_domain.v#L225).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_i | input | 16 | cor_i |
| in_q | input | 16 | cor_q |
| in_valid | input | 1 | cor_valid && in_symbol |
| sof | input | 1 | slot_sof && in_symbol |
| in_stype | input | 2 | slot_stype |
| out_re | output | 32 | fft_re |
| out_im | output | 32 | fft_im |
| out_valid | output | 1 | fft_valid |
| out_last | output | 1 | OPEN |
| out_sof | output | 1 | fft_sof |
| out_bin | output | 8 | fft_bin |
| out_stype | output | 2 | fft_stype |
| overflow | output | 1 | OPEN |

### rx_top/u_td/u_fft/fft_inst

Vendor leaf, instantiated in [rtl/rx/cp_fft.v:135](../../rtl/rx/cp_fft.v#L135).

| Core port | Parent expression |
| --- | --- |
| aclk | clk |
| s_axis_config_tdata | 8'h01 |
| s_axis_config_tvalid | config_tvalid |
| s_axis_config_tready | config_tready |
| s_axis_data_tdata | s_tdata |
| s_axis_data_tvalid | in_body |
| s_axis_data_tready | s_tready |
| s_axis_data_tlast | in_islast |
| m_axis_data_tdata | m_tdata |
| m_axis_data_tvalid | m_tvalid |
| m_axis_data_tready | 1'b1 |
| m_axis_data_tlast | m_tlast |
| event_frame_started |  |
| event_tlast_unexpected |  |
| event_tlast_missing |  |
| event_status_channel_halt |  |
| event_data_in_channel_halt |  |
| event_data_out_channel_halt |  |

### rx_top/u_fd

Declaration [rtl/rx/rx_freq_domain.v:72](../../rtl/rx/rx_freq_domain.v#L72); mapping [rtl/rx/rx_top.v:225](../../rtl/rx/rx_top.v#L225).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_valid | input | 1 | fft_valid |
| in_re | input | 32 | fft_re |
| in_im | input | 32 | fft_im |
| in_bin | input | 8 | fft_bin |
| in_sym_idx | input | 8 | i1_sym |
| in_stype | input | 3 | {1'b0, fft_stype} |
| in_fseq | input | 2 | i1_fseq |
| in_frame_start | input | 1 | a_new_frame |
| cfg_valid | output | 1 | cfg_valid |
| cfg_err | output | 1 | cfg_err |
| cfg_fseq | output | 2 | cfg_fseq |
| cfg_body_syms | output | 8 | cfg_body_syms |
| dsc_valid | output | 1 | fd_dsc_valid |
| dsc_fseq | output | 2 | fd_dsc[106:105] |
| dsc_ok | output | 1 | fd_dsc[104] |
| dsc_len_bits | output | 16 | fd_dsc[103:88] |
| dsc_mod | output | 8 | fd_dsc[87:80] |
| dsc_crc | output | 3 | fd_dsc[79:77] |
| dsc_fec0 | output | 5 | fd_dsc[76:72] |
| dsc_fec1 | output | 5 | fd_dsc[71:67] |
| dsc_dmrs | output | 2 | fd_dsc[66:65] |
| dsc_c2_len | output | 16 | fd_dsc[64:49] |
| dsc_user | output | 48 | fd_dsc[48:1] |
| out_valid | output | 1 | fd_out_valid |
| out_ready | input | 1 | fd_out_ready |
| out_llr | output | 24 | fd_out_llr |
| out_n | output | 3 | fd_out_n |
| out_sc | output | 8 | fd_out_sc |
| out_sym_idx | output | 8 | fd_out_sym_idx |
| out_stype | output | 3 | fd_out_stype |
| out_fseq | output | 2 | fd_out_fseq |
| out_sym_start | output | 1 | fd_out_sym_start |
| out_sym_end | output | 1 | fd_out_sym_end |
| out_frame_start | output | 1 | fd_out_frame_start |
| out_frame_end | output | 1 | fd_out_frame_end |
| st_b1_overflow | output | 1 | fd_err[0] |
| st_b2_overflow | output | 1 | fd_err[1] |
| st_seq_err | output | 1 | fd_err[2] |
| st_cfg_unsupported | output | 1 | fd_err[5] |
| st_fseq_collision | output | 1 | fd_err[3] |
| st_hdr_no_train | output | 1 | fd_err[4] |
| st_b1_level | output | 12 | OPEN |
| st_b1_hwm | output | 12 | fd_b1_hwm |
| st_b2_hwm | output | 10 | fd_b2_hwm |

### rx_top/u_fd/u_b1

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:206](../../rtl/rx/rx_freq_domain.v#L206).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | in_valid |
| push_data | input | 86 | {in_re, in_im, in_bin, in_sym_idx, in_stype, in_fseq, in_frame_start} |
| head_valid | output | 1 | b1_hv |
| head_data | output | 86 | b1_head |
| pop | input | 1 | b1_pop |
| level | output | 12 | st_b1_level |
| full | output | 1 | b1_full |
| overflow | output | 1 | st_b1_overflow |
| underflow | output | 1 | OPEN |

### rx_top/u_fd/u_grid

Declaration [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35); mapping [rtl/rx/rx_freq_domain.v:283](../../rtl/rx/rx_freq_domain.v#L283).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_re | input | 32 | h1_re |
| in_im | input | 32 | h1_im |
| in_valid | input | 1 | s_valid |
| in_bin | input | 8 | h1_bin |
| in_meta | input | 16 | {h1_sym, s_stype, h1_fq, s_dm, s_lastb} |
| data_re | output | 32 | gd_re |
| data_im | output | 32 | gd_im |
| data_valid | output | 1 | gd_valid |
| pilot_re | output | 32 | gp_re |
| pilot_im | output | 32 | gp_im |
| pilot_valid | output | 1 | gp_valid |
| out_sc | output | 8 | g_sc |
| out_meta | output | 16 | g_meta |
| sym_done | output | 1 | OPEN |

### rx_top/u_fd/u_ce

Declaration [rtl/rx/ls_chanest.v:41](../../rtl/rx/ls_chanest.v#L41); mapping [rtl/rx/rx_freq_domain.v:319](../../rtl/rx/rx_freq_domain.v#L319).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| pilot_re | input | 20 | ce_sh_re[CE_IN_W-1:0] |
| pilot_im | input | 20 | ce_sh_im[CE_IN_W-1:0] |
| pilot_valid | input | 1 | ce_in |
| h_re | output | 18 | ch_re |
| h_im | output | 18 | ch_im |
| h_valid | output | 1 | ch_valid |
| h_last | output | 1 | ch_last |
| h_bin | output | 8 | ch_bin |

### rx_top/u_fd/u_grid_h

Declaration [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35); mapping [rtl/rx/rx_freq_domain.v:331](../../rtl/rx/rx_freq_domain.v#L331).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_re | input | 18 | ch_re |
| in_im | input | 18 | ch_im |
| in_valid | input | 1 | ch_valid |
| in_bin | input | 8 | ch_bin |
| in_meta | input | 1 | ch_last |
| data_re | output | 18 | hd_re |
| data_im | output | 18 | hd_im |
| data_valid | output | 1 | hd_valid |
| pilot_re | output | 18 | hp_re |
| pilot_im | output | 18 | hp_im |
| pilot_valid | output | 1 | hp_valid |
| out_sc | output | 8 | h_sc |
| out_meta | output | 1 | h_last_q |
| sym_done | output | 1 | OPEN |

### rx_top/u_fd/u_eq_data

Declaration [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44); mapping [rtl/rx/rx_freq_domain.v:393](../../rtl/rx/rx_freq_domain.v#L393).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| rx_re | input | 18 | eqd_sh_re[EQ_W-1:0] |
| rx_im | input | 18 | eqd_sh_im[EQ_W-1:0] |
| h_re | input | 18 | hs_d_re[g_sc] |
| h_im | input | 18 | hs_d_im[g_sc] |
| in_valid | input | 1 | gd_valid && (g_st == ST_HEADER \|\| g_st == ST_DATA) |
| in_meta | input | 24 | {g_sym, g_st, g_fq, g_sc, g_dm, g_lastb} |
| y_re | output | 18 | eqd_re |
| y_im | output | 18 | eqd_im |
| y_valid | output | 1 | eqd_valid |
| y_meta | output | 24 | eqd_meta |
| y_hh | output | 36 | ed_hh |

### rx_top/u_fd/u_eq_pilot

Declaration [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44); mapping [rtl/rx/rx_freq_domain.v:402](../../rtl/rx/rx_freq_domain.v#L402).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| rx_re | input | 18 | eqp_sh_re[EQ_W-1:0] |
| rx_im | input | 18 | eqp_sh_im[EQ_W-1:0] |
| h_re | input | 18 | hs_p_re[g_sc[2:0]] |
| h_im | input | 18 | hs_p_im[g_sc[2:0]] |
| in_valid | input | 1 | gp_valid && (g_st == ST_DATA) |
| in_meta | input | 18 | {g_sym, g_fq, g_sc} |
| y_re | output | 18 | eqp_re |
| y_im | output | 18 | eqp_im |
| y_valid | output | 1 | eqp_valid |
| y_meta | output | 18 | eqp_meta |
| y_hh | output | 36 | OPEN |

### rx_top/u_fd/u_cpe

Declaration [rtl/rx/pilot_cpe.v:50](../../rtl/rx/pilot_cpe.v#L50); mapping [rtl/rx/rx_freq_domain.v:445](../../rtl/rx/rx_freq_domain.v#L445).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| data_re | input | 18 | eqd_re |
| data_im | input | 18 | eqd_im |
| data_valid | input | 1 | cpe_dv |
| pilot_re | input | 18 | eqp_re |
| pilot_im | input | 18 | eqp_im |
| pilot_valid | input | 1 | eqp_valid |
| sym_done | input | 1 | cpe_sym_done |
| out_re | output | 18 | cpe_re |
| out_im | output | 18 | cpe_im |
| out_valid | output | 1 | cpe_ov |
| cpe_angle | output | 16 | OPEN |
| cpe_valid | output | 1 | OPEN |

### rx_top/u_fd/u_cpe/u_vec

Declaration [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35); mapping [rtl/rx/pilot_cpe.v:134](../../rtl/rx/pilot_cpe.v#L134).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_x | input | 22 | lat_re |
| in_y | input | 22 | lat_im |
| in_valid | input | 1 | vec_valid |
| out_angle | output | 16 | vec_angle |
| out_mag | output | 24 | vec_mag |
| out_valid | output | 1 | vec_done |

### rx_top/u_fd/u_cpe/u_rot

Declaration [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39); mapping [rtl/rx/pilot_cpe.v:159](../../rtl/rx/pilot_cpe.v#L159).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_x | input | 18 | rot_x_d |
| in_y | input | 18 | rot_y_d |
| in_z | input | 16 | -cpe_angle |
| in_valid | input | 1 | rot_valid_d |
| out_x | output | 18 | out_re |
| out_y | output | 18 | out_im |
| out_valid | output | 1 | out_valid |

### rx_top/u_fd/u_cpe_meta

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:462](../../rtl/rx/rx_freq_domain.v#L462).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | cpe_dv |
| push_data | input | 24 | {ed_kcnt, ed_sym, ed_fq, ed_sc, ed_dm, ed_lastb} |
| head_valid | output | 1 | cm_hv |
| head_data | output | 24 | cm_head |
| pop | input | 1 | cpe_ov |
| level | output | 10 | cm_level |
| full | output | 1 | OPEN |
| overflow | output | 1 | cm_ovf |
| underflow | output | 1 | cm_unf |

### rx_top/u_fd/u_hdec

Declaration [rtl/rx/header_decode_v3.v:47](../../rtl/rx/header_decode_v3.v#L47); mapping [rtl/rx/rx_freq_domain.v:495](../../rtl/rx/rx_freq_domain.v#L495).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_bit | input | 1 | ~eqd_re[EQ_W-1] |
| in_valid | input | 1 | hdr_item |
| in_sof | input | 1 | hdr_item && ed_sym == 8'(N_TRAIN) && ed_sc == 8'd0 |
| done | output | 1 | hx_done |
| fields_valid | output | 1 | hx_valid |
| crc_ok | output | 1 | OPEN |
| protocol_version | output | 8 | OPEN |
| payload_len_bits | output | 16 | hx_len |
| mod_scheme | output | 8 | hx_mod |
| bits_per_symbol | output | 4 | hx_bps |
| crc_code | output | 3 | hx_crc |
| fec0_code | output | 5 | hx_fec0 |
| fec1_code | output | 5 | hx_fec1 |
| dmrs_code | output | 2 | hx_dmrs |
| c2_len_bytes | output | 16 | hx_c2 |
| user_data | output | 48 | hx_user |

### rx_top/u_fd/u_llr_weight

Declaration [rtl/rx/llr_weight.v:30](../../rtl/rx/llr_weight.v#L30); mapping [rtl/rx/rx_freq_domain.v:591](../../rtl/rx/rx_freq_domain.v#L591).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| s_valid | input | 1 | eqd_valid && ed_st == ST_HEADER && ed_sym == 8'(N_TRAIN) |
| s_hh | input | 36 | ed_hh |
| s_last | input | 1 | ed_sc == SC_DLAST |
| s_fseq | input | 2 | ed_fq |
| th0 | output | 40 | w_th0 |
| th1 | output | 40 | w_th1 |
| th2 | output | 40 | w_th2 |
| th3 | output | 40 | w_th3 |
| w_valid | output | 1 | w_valid |
| w_fseq | output | 2 | w_fseq |

### rx_top/u_fd/g_soft_dm.u_dm

Declaration [rtl/rx/demapper_soft.v:32](../../rtl/rx/demapper_soft.v#L32); mapping [rtl/rx/rx_freq_domain.v:612](../../rtl/rx/rx_freq_domain.v#L612).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| y_re | input | 18 | cpe_re |
| y_im | input | 18 | cpe_im |
| kcnt | input | 3 | cpe_ov ? cm_kcnt : 3'd3 |
| mod_scheme | input | 2 | cm_dm |
| in_valid | input | 1 | dm_in_v |
| in_meta | input | 22 | {cm_sym, ST_DATA, cm_fq, cm_sc, cm_lastb} |
| llr | output | 24 | dm_llr |
| n_bits | output | 4 | dm_n |
| out_valid | output | 1 | dm_v |
| out_meta | output | 22 | dm_meta |

### rx_top/u_fd/u_b2

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:660](../../rtl/rx/rx_freq_domain.v#L660).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | dm_v |
| push_data | input | 52 | {o_llr, dm_n[2:0], o_sc, o_sym, o_st, o_fq,                     o_sym_start, o_sym_end, o_frame_start, o_frame_end} |
| head_valid | output | 1 | out_valid |
| head_data | output | 52 | b2_head |
| pop | input | 1 | out_ready |
| level | output | 10 | b2_level |
| full | output | 1 | OPEN |
| overflow | output | 1 | st_b2_overflow |
| underflow | output | 1 | OPEN |

### rx_top/u_rst_bd

Declaration [rtl/common/cdc_reset_sync.v:11](../../rtl/common/cdc_reset_sync.v#L11); mapping [rtl/rx/rx_top.v:255](../../rtl/rx/rx_top.v#L255).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk_bd |
| rst_in | input | 1 | rst |
| rst_out | output | 1 | rst_bd |

### rx_top/u_i2_cdc

Declaration [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25); mapping [rtl/rx/rx_top.v:265](../../rtl/rx/rx_top.v#L265).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| wclk | input | 1 | clk |
| wrst | input | 1 | rst |
| w_valid | input | 1 | fd_out_valid |
| w_ready | output | 1 | fd_out_ready |
| w_data | input | 52 | {fd_out_llr, fd_out_n, fd_out_sc, fd_out_sym_idx, fd_out_stype,                  fd_out_fseq, fd_out_sym_start, fd_out_sym_end,                  fd_out_frame_start, fd_out_frame_end} |
| rclk | input | 1 | clk_bd |
| rrst | input | 1 | rst_bd |
| r_valid | output | 1 | bd_in_valid |
| r_ready | input | 1 | bd_in_ready |
| r_data | output | 52 | {bd_in_llr, bd_in_n, bd_in_sc, bd_in_sym_idx, bd_in_stype,                  bd_in_fseq, bd_in_ss, bd_in_se, bd_in_fs, bd_in_fe} |

### rx_top/u_dsc_cdc

Declaration [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25); mapping [rtl/rx/rx_top.v:278](../../rtl/rx/rx_top.v#L278).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| wclk | input | 1 | clk |
| wrst | input | 1 | rst |
| w_valid | input | 1 | fd_dsc_valid |
| w_ready | output | 1 | OPEN |
| w_data | input | 107 | fd_dsc |
| rclk | input | 1 | clk_bd |
| rrst | input | 1 | rst_bd |
| r_valid | output | 1 | bd_dsc_valid |
| r_ready | input | 1 | bd_dsc_ready |
| r_data | output | 107 | bd_dsc |

### rx_top/u_bd

Declaration [rtl/rx/rx_bit_domain.v:49](../../rtl/rx/rx_bit_domain.v#L49); mapping [rtl/rx/rx_top.v:291](../../rtl/rx/rx_top.v#L291).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk_bd |
| rst | input | 1 | rst_bd |
| in_valid | input | 1 | bd_in_valid |
| in_ready | output | 1 | bd_in_ready |
| in_llr | input | 24 | bd_in_llr |
| in_n | input | 3 | bd_in_n |
| in_sc | input | 8 | bd_in_sc |
| in_sym_idx | input | 8 | bd_in_sym_idx |
| in_stype | input | 3 | bd_in_stype |
| in_fseq | input | 2 | bd_in_fseq |
| in_sym_start | input | 1 | bd_in_ss |
| in_sym_end | input | 1 | bd_in_se |
| in_frame_start | input | 1 | bd_in_fs |
| in_frame_end | input | 1 | bd_in_fe |
| dsc_valid | input | 1 | bd_dsc_valid |
| dsc_ready | output | 1 | bd_dsc_ready |
| dsc_fseq | input | 2 | bd_dsc[106:105] |
| dsc_ok | input | 1 | bd_dsc[104] |
| dsc_len_bits | input | 16 | bd_dsc[103:88] |
| dsc_mod | input | 8 | bd_dsc[87:80] |
| dsc_crc | input | 3 | bd_dsc[79:77] |
| dsc_fec0 | input | 5 | bd_dsc[76:72] |
| dsc_fec1 | input | 5 | bd_dsc[71:67] |
| dsc_dmrs | input | 2 | bd_dsc[66:65] |
| dsc_c2_len | input | 16 | bd_dsc[64:49] |
| dsc_user | input | 48 | bd_dsc[48:1] |
| hdr_valid | output | 1 | hdr_valid |
| hdr_dmrs | output | 2 | dmrs_code |
| hdr_payload_len_bits | output | 16 | payload_len_bits |
| hdr_mod_scheme | output | 8 | mod_scheme |
| hdr_fec0 | output | 5 | fec0_code |
| hdr_fec1 | output | 5 | fec1_code |
| hdr_crc | output | 3 | crc_code |
| hdr_c2_len_bytes | output | 16 | c2_len_bytes |
| hdr_user | output | 48 | user_data |
| out_valid | output | 1 | out_unit_valid |
| out_byte | output | 8 | out_unit |
| out_last | output | 1 | out_unit_last |
| out_status | output | 1 | out_status |
| out_crc_ok | output | 1 | out_crc_ok |
| out_rs_ok | output | 1 | out_rs_ok |
| out_fseq | output | 2 | OPEN |
| frame_done | output | 1 | frame_done |
| st_cb_overflow | output | 1 | fifo_overflow |
| st_unit_collision | output | 1 | bd_err[0] |
| st_seq_err | output | 1 | bd_err[1] |
| st_cb_hwm | output | 13 | bd_cb_hwm |

### rx_top/u_bd/u_geo

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:136](../../rtl/rx/rx_bit_domain.v#L136).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | geo_push |
| push_data | input | 73 | {g_bits, g_e, g_rows, g_cols, g_p} |
| head_valid | output | 1 | geo_hv |
| head_data | output | 73 | geo_head |
| pop | input | 1 | geo_pop |
| level | output | 3 | OPEN |
| full | output | 1 | OPEN |
| overflow | output | 1 | OPEN |
| underflow | output | 1 | OPEN |

### rx_top/u_bd/u_cb

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:199](../../rtl/rx/rx_bit_domain.v#L199).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | acc_dat |
| push_data | input | 27 | {in_first, in_n[2:1], in_llr} |
| head_valid | output | 1 | cb_hv |
| head_data | output | 27 | cb_head |
| pop | input | 1 | cb_pop |
| level | output | 13 | cb_level |
| full | output | 1 | cb_full |
| overflow | output | 1 | st_cb_overflow |
| underflow | output | 1 | OPEN |

### rx_top/u_bd/u_fq

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:209](../../rtl/rx/rx_bit_domain.v#L209).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | in_first |
| push_data | input | 2 | in_fseq |
| head_valid | output | 1 | fq_hv |
| head_data | output | 2 | fq_head |
| pop | input | 1 | fq_pop |
| level | output | 3 | OPEN |
| full | output | 1 | OPEN |
| overflow | output | 1 | OPEN |
| underflow | output | 1 | OPEN |

### rx_top/u_bd/g_il2.u_il2

Declaration [rtl/rx/il2_deint.v:33](../../rtl/rx/il2_deint.v#L33); mapping [rtl/rx/rx_bit_domain.v:224](../../rtl/rx/rx_bit_domain.v#L224).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| in_hv | input | 1 | cb_hv |
| in_head | input | 27 | cb_head |
| in_pop | output | 1 | cb_pop |
| out_hv | output | 1 | u_hv |
| out_head | output | 27 | u_head |
| out_pop | input | 1 | u_pop |

### rx_top/u_bd/g_il2.u_il2/u_of

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/il2_deint.v:123](../../rtl/rx/il2_deint.v#L123).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | s2_v |
| push_data | input | 27 | {s2_first, 2'd1, {(GW - 2*LLR_W){1'b0}}, ll1, ll0} |
| head_valid | output | 1 | of_hv |
| head_data | output | 27 | of_head |
| pop | input | 1 | of_hv && out_pop |
| level | output | 4 | of_level |
| full | output | 1 | OPEN |
| overflow | output | 1 | OPEN |
| underflow | output | 1 | OPEN |

### rx_top/u_bd/g_soft.u_vit

Declaration [rtl/common/viterbi_dec_soft.v:52](../../rtl/common/viterbi_dec_soft.v#L52); mapping [rtl/rx/rx_bit_domain.v:329](../../rtl/rx/rx_bit_domain.v#L329).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| start | input | 1 | f_start |
| sym | input | 8 | sym_q |
| in_valid | input | 1 | vit_push |
| in_ready | output | 1 | vit_ready |
| last | input | 1 | vit_last |
| out_bit | output | 1 | vit_bit |
| out_valid | output | 1 | vit_valid |
| frame_done | output | 1 | vit_done |

### rx_top/u_bd/u_di

Declaration [rtl/rx/deinterleaver.v:37](../../rtl/rx/deinterleaver.v#L37); mapping [rtl/rx/rx_bit_domain.v:377](../../rtl/rx/rx_bit_domain.v#L377).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| n_units | input | 15 | {1'b0, fr_e} |
| rows | input | 15 | {1'b0, fr_rows} |
| cols | input | 15 | {1'b0, fr_cols} |
| start | input | 1 | f_start_q |
| in_unit | input | 8 | di_unit |
| in_valid | input | 1 | di_pend |
| in_ready | output | 1 | di_ready |
| out_unit | output | 8 | di_out |
| out_valid | output | 1 | di_ov |
| out_last | output | 1 | di_ol |
| out_ready | input | 1 | rq_level < 4'd6 |

### rx_top/u_bd/u_rq

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:383](../../rtl/rx/rx_bit_domain.v#L383).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| push | input | 1 | di_ov |
| push_data | input | 8 | di_out |
| head_valid | output | 1 | rq_hv |
| head_data | output | 8 | rq_head |
| pop | input | 1 | rq_hv && rs_rdy |
| level | output | 4 | rq_level |
| full | output | 1 | rq_full |
| overflow | output | 1 | OPEN |
| underflow | output | 1 | OPEN |

### rx_top/u_bd/u_rs

Declaration [rtl/rx/rs_dec.v:42](../../rtl/rx/rs_dec.v#L42); mapping [rtl/rx/rx_bit_domain.v:392](../../rtl/rx/rx_bit_domain.v#L392).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| start | input | 1 | f_start_q |
| e_bytes | input | 14 | fr_e |
| in_valid | input | 1 | rq_hv |
| in_ready | output | 1 | rs_rdy |
| in_byte | input | 8 | rq_head |
| out_valid | output | 1 | rs_v |
| out_byte | output | 8 | rs_b |
| out_cw_last | output | 1 | rs_cwl |
| out_cw_ok | output | 1 | rs_cwok |
| out_frame_last | output | 1 | rs_fl |

### tx_top/bit_domain

Declaration [rtl/tx/tx_bit_domain.v:33](../../rtl/tx/tx_bit_domain.v#L33); mapping [rtl/tx/tx_top.v:21](../../rtl/tx/tx_top.v#L21).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk_bit | input | 1 | clk_bit |
| rst | input | 1 | br[1] |
| cfg_valid | input | 1 | cfg_valid |
| cfg_ready | output | 1 | cfg_ready |
| cfg_payload_bits | input | 16 | cfg_payload_bits |
| cfg_mod | input | 3 | cfg_mod |
| cfg_dmrs | input | 2 | cfg_dmrs |
| cfg_user | input | 48 | cfg_user |
| cfg_fseq | input | 2 | cfg_fseq |
| in_valid | input | 1 | in_valid |
| in_ready | output | 1 | in_ready |
| in_byte | input | 8 | in_byte |
| in_last | input | 1 | in_last |
| out_valid | output | 1 | bv |
| out_ready | input | 1 | ready |
| out_bits | output | 6 | bitem[5:0] |
| out_n | output | 3 | bitem[8:6] |
| out_sc | output | 8 | bitem[16:9] |
| out_sym_idx | output | 8 | bitem[24:17] |
| out_stype | output | 3 | bitem[27:25] |
| out_fseq | output | 2 | bitem[29:28] |
| out_frame_start | output | 1 | bitem[30] |
| out_frame_end | output | 1 | bitem[31] |
| frame_done | output | 1 | bit_done |
| st_error | output | 1 | st_bit_error |

### tx_top/crossing

Declaration [rtl/tx/tx_stream_cdc.v:8](../../rtl/tx/tx_stream_cdc.v#L8); mapping [rtl/tx/tx_top.v:29](../../rtl/tx/tx_top.v#L29).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| wclk | input | 1 | clk_bit |
| rclk | input | 1 | clk_sample |
| arst | input | 1 | arst |
| w_valid | input | 1 | bv |
| w_ready | output | 1 | ready |
| w_data | input | 32 | bitem |
| r_valid | output | 1 | cvalid |
| r_ready | input | 1 | cready |
| r_data | output | 32 | citem |

### tx_top/freq_domain

Declaration [rtl/tx/tx_freq_domain.v:5](../../rtl/tx/tx_freq_domain.v#L5); mapping [rtl/tx/tx_top.v:33](../../rtl/tx/tx_top.v#L33).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk_sample |
| rst | input | 1 | sr[1] |
| in_valid | input | 1 | cvalid |
| in_ready | output | 1 | cready |
| in_bits | input | 6 | citem[5:0] |
| in_n | input | 3 | citem[8:6] |
| in_sc | input | 8 | citem[16:9] |
| in_sym_idx | input | 8 | citem[24:17] |
| in_stype | input | 3 | citem[27:25] |
| in_fseq | input | 2 | citem[29:28] |
| in_frame_start | input | 1 | citem[30] |
| in_frame_end | input | 1 | citem[31] |
| out_valid | output | 1 | fv |
| out_ready | input | 1 | fr |
| out_re | output | 16 | re |
| out_im | output | 16 | im |
| out_bin | output | 8 | bin |
| out_sym_idx | output | 8 | sym |
| out_stype | output | 3 | st |
| out_fseq | output | 2 | fq |
| out_frame_start | output | 1 | fs |
| out_frame_end | output | 1 | fe |
| out_bad | output | 1 | fbad |
| st_error | output | 1 | st_freq_error |

### tx_top/time_domain

Declaration [rtl/tx/tx_time_domain.v:13](../../rtl/tx/tx_time_domain.v#L13); mapping [rtl/tx/tx_top.v:38](../../rtl/tx/tx_top.v#L38).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk_sample |
| rst | input | 1 | sr[1] |
| sample_ce | input | 1 | sample_ce |
| in_valid | input | 1 | fv |
| in_ready | output | 1 | fr |
| in_re | input | 16 | re |
| in_im | input | 16 | im |
| in_bin | input | 8 | bin |
| in_sym_idx | input | 8 | sym |
| in_stype | input | 3 | st |
| in_fseq | input | 2 | fq |
| in_frame_start | input | 1 | fs |
| in_frame_end | input | 1 | fe |
| in_bad | input | 1 | fbad |
| out_valid | output | 1 | out_valid |
| out_i | output | 16 | out_i |
| out_q | output | 16 | out_q |
| out_active | output | 1 | out_active |
| out_frame_start | output | 1 | out_frame_start |
| out_frame_end | output | 1 | out_frame_end |
| out_fseq | output | 2 | out_fseq |
| st_sequence_error | output | 1 | st_sequence_error |
| st_underrun | output | 1 | st_underrun |
| st_clipped | output | 1 | st_clipped |
| st_abort_count | output | 16 | st_abort_count |
| st_ifft_error | output | 1 | st_ifft_error |

### tx_top/time_domain/ifft

Declaration [rtl/tx/tx_ifft_engine.v:4](../../rtl/tx/tx_ifft_engine.v#L4); mapping [rtl/tx/tx_time_domain.v:62](../../rtl/tx/tx_time_domain.v#L62).

| Exact port | Direction | Bits | Parent connection |
| --- | --- | --- | --- |
| clk | input | 1 | clk |
| rst | input | 1 | rst |
| s_valid | input | 1 | svalid |
| s_ready | output | 1 | sready |
| s_re | input | 16 | sample_input[31:16] |
| s_im | input | 16 | sample_input[15:0] |
| s_last | input | 1 | feed_count==256 |
| m_valid | output | 1 | mvalid |
| m_ready | input | 1 | mready |
| m_re | output | 25 | mre |
| m_im | output | 25 | mim |
| m_last | output | 1 | mlast |
| st_error | output | 1 | st_ifft_error |

### tx_top/time_domain/ifft/core

Vendor leaf, instantiated in [rtl/tx/tx_ifft_engine.v:26](../../rtl/tx/tx_ifft_engine.v#L26).

| Core port | Parent expression |
| --- | --- |
| aclk | clk |
| aresetn | !rst |
| s_axis_config_tdata | 8'h00 |
| s_axis_config_tvalid | !configured&&!rst |
| s_axis_config_tready | config_ready |
| s_axis_data_tdata | {s_im,s_re} |
| s_axis_data_tvalid | s_valid&&configured&&!rst |
| s_axis_data_tready | core_ready |
| s_axis_data_tlast | s_last |
| m_axis_data_tdata | data |
| m_axis_data_tvalid | m_valid |
| m_axis_data_tready | m_ready |
| m_axis_data_tlast | m_last |
| event_frame_started |  |
| event_tlast_unexpected | unexpected |
| event_tlast_missing | missing |
| event_status_channel_halt |  |
| event_data_in_channel_halt |  |
| event_data_out_channel_halt | halt |

