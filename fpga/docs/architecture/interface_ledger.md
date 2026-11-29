# Source interface ledger

Generated supplemental ledger; the semantic contracts are in [hdl_interface_spec.md](hdl_interface_spec.md).

## Complete module port and connection ledger

Every top/domain/leaf port below uses the configured instance widths. `input` means parent expression → instance; `output` means instance → parent expression. Clock/reset ports explicitly specify local ownership. This ledger includes infrastructure connections and intentionally open outputs. Domain-level semantic contracts precede it.

### rx_top

Declaration [rtl/rx/rx_top.v:63](../../rtl/rx/rx_top.v#L63); external RTL boundary.

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | external top port |
| rst | input | 1 | unsigned / bit vector | clock/reset | external top port |
| clk_bd | input | 1 | unsigned / bit vector | data | external top port |
| in_i | input | 16 | signed | data | external top port |
| in_q | input | 16 | signed | data | external top port |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | external top port |
| hdr_valid | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| payload_len_bits | output | 16 | unsigned / bit vector | data | external top port |
| mod_scheme | output | 8 | unsigned / bit vector | handshake/control/status | external top port |
| fec0_code | output | 5 | unsigned / bit vector | data | external top port |
| fec1_code | output | 5 | unsigned / bit vector | data | external top port |
| crc_code | output | 3 | unsigned / bit vector | data | external top port |
| dmrs_code | output | 2 | unsigned / bit vector | data | external top port |
| c2_len_bytes | output | 16 | unsigned / bit vector | data | external top port |
| user_data | output | 48 | unsigned / bit vector | data | external top port |
| out_unit | output | 8 | unsigned / bit vector | data | external top port |
| out_unit_valid | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_unit_last | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_status | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_crc_ok | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_rs_ok | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| frame_done | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| fifo_overflow | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| fd_err | output | 6 | unsigned / bit vector | handshake/control/status | external top port |
| fd_b1_hwm | output | 12 | unsigned / bit vector | handshake/control/status | external top port |
| fd_b2_hwm | output | 10 | unsigned / bit vector | handshake/control/status | external top port |
| bd_err | output | 2 | unsigned / bit vector | handshake/control/status | external top port |
| bd_cb_hwm | output | 16 | unsigned / bit vector | handshake/control/status | external top port |

### rx_top/u_td

Declaration [rtl/rx/rx_time_domain.v:25](../../rtl/rx/rx_time_domain.v#L25); mapping [rtl/rx/rx_top.v:157](../../rtl/rx/rx_top.v#L157).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_i | input | 16 | signed | data | in_i |
| in_q | input | 16 | signed | data | in_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| cfg_body_valid | input | 1 | unsigned / bit vector | handshake/control/status | td_cfg_valid |
| cfg_body_syms | input | 8 | unsigned / bit vector | handshake/control/status | cfg_body_syms |
| frame_start | output | 1 | unsigned / bit vector | handshake/control/status | frame_start |
| fft_re | output | 32 | signed | data | fft_re |
| fft_im | output | 32 | signed | data | fft_im |
| fft_valid | output | 1 | unsigned / bit vector | handshake/control/status | fft_valid |
| fft_sof | output | 1 | unsigned / bit vector | data | fft_sof |
| fft_stype | output | 2 | unsigned / bit vector | handshake/control/status | fft_stype |
| fft_bin | output | 8 | unsigned / bit vector | handshake/control/status | fft_bin |

### rx_top/u_td/u_sync

Declaration [rtl/rx/sc_sync_rtl.v:60](../../rtl/rx/sc_sync_rtl.v#L60); mapping [rtl/rx/rx_time_domain.v:75](../../rtl/rx/rx_time_domain.v#L75).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_i | input | 16 | signed | data | in_i |
| in_q | input | 16 | signed | data | in_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| p_re | output | 48 | signed | data | p_re |
| p_im | output | 48 | signed | data | p_im |
| r_sum | output | 48 | signed | data | r_sum |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | sc_valid |

### rx_top/u_td/u_fs

Declaration [rtl/rx/frame_sync.v:48](../../rtl/rx/frame_sync.v#L48); mapping [rtl/rx/rx_time_domain.v:86](../../rtl/rx/rx_time_domain.v#L86).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_i | input | 16 | signed | data | in_i |
| in_q | input | 16 | signed | data | in_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| p_re | input | 48 | signed | data | p_re |
| p_im | input | 48 | signed | data | p_im |
| r_sum | input | 48 | signed | data | r_sum |
| sc_valid | input | 1 | unsigned / bit vector | handshake/control/status | sc_valid |
| out_i | output | 16 | signed | data | fs_i |
| out_q | output | 16 | signed | data | fs_q |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | fs_valid |
| frame_start | output | 1 | unsigned / bit vector | handshake/control/status | fs_start |
| detected | output | 1 | unsigned / bit vector | data | fs_detected |
| start_index | output | 12 | unsigned / bit vector | handshake/control/status | fs_index |
| det_p_re | output | 48 | signed | data | det_p_re |
| det_p_im | output | 48 | signed | data | det_p_im |
| cfo_loaded | input | 1 | unsigned / bit vector | data | cfo_loaded |

### rx_top/u_td/u_cfo_est

Declaration [rtl/rx/cfo_estimate.v:47](../../rtl/rx/cfo_estimate.v#L47); mapping [rtl/rx/rx_time_domain.v:117](../../rtl/rx/rx_time_domain.v#L117).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| p_re | input | 48 | signed | data | det_p_re |
| p_im | input | 48 | signed | data | det_p_im |
| p_valid | input | 1 | unsigned / bit vector | handshake/control/status | fs_detected |
| angle_turns | output | 16 | signed | data | cfo_angle |
| d_phase | output | 16 | signed | data | cfo_dphase |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | cfo_angle_valid |

### rx_top/u_td/u_cfo_est/atan_inst

Declaration [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35); mapping [rtl/rx/cfo_estimate.v:148](../../rtl/rx/cfo_estimate.v#L148).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_x | input | 20 | signed | data | cx |
| in_y | input | 20 | signed | data | cy |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | cv |
| out_angle | output | 16 | signed | data | angle_turns |
| out_mag | output | 22 | signed | data | OPEN |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_valid |

### rx_top/u_td/u_cfo_cor

Declaration [rtl/rx/cfo_correct.v:38](../../rtl/rx/cfo_correct.v#L38); mapping [rtl/rx/rx_time_domain.v:154](../../rtl/rx/rx_time_domain.v#L154).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| d_phase | input | 16 | signed | data | cfo_dphase |
| d_phase_valid | input | 1 | unsigned / bit vector | handshake/control/status | cfo_loaded |
| in_i | input | 16 | signed | data | fsq_i |
| in_q | input | 16 | signed | data | fsq_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | fsq_valid |
| out_i | output | 16 | signed | data | cor_i |
| out_q | output | 16 | signed | data | cor_q |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | cor_valid |

### rx_top/u_td/u_cfo_cor/rot_inst

Declaration [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39); mapping [rtl/rx/cfo_correct.v:86](../../rtl/rx/cfo_correct.v#L86).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_x | input | 16 | signed | data | in_i |
| in_y | input | 16 | signed | data | in_q |
| in_z | input | 16 | signed | data | phase |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| out_x | output | 16 | signed | data | out_i |
| out_y | output | 16 | signed | data | out_q |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_valid |

### rx_top/u_td/u_fft

Declaration [rtl/rx/cp_fft.v:41](../../rtl/rx/cp_fft.v#L41); mapping [rtl/rx/rx_time_domain.v:225](../../rtl/rx/rx_time_domain.v#L225).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_i | input | 16 | signed | data | cor_i |
| in_q | input | 16 | signed | data | cor_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | cor_valid && in_symbol |
| sof | input | 1 | unsigned / bit vector | data | slot_sof && in_symbol |
| in_stype | input | 2 | unsigned / bit vector | handshake/control/status | slot_stype |
| out_re | output | 32 | signed | data | fft_re |
| out_im | output | 32 | signed | data | fft_im |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | fft_valid |
| out_last | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| out_sof | output | 1 | unsigned / bit vector | data | fft_sof |
| out_bin | output | 8 | unsigned / bit vector | handshake/control/status | fft_bin |
| out_stype | output | 2 | unsigned / bit vector | handshake/control/status | fft_stype |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_fd

Declaration [rtl/rx/rx_freq_domain.v:72](../../rtl/rx/rx_freq_domain.v#L72); mapping [rtl/rx/rx_top.v:225](../../rtl/rx/rx_top.v#L225).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | fft_valid |
| in_re | input | 32 | signed | data | fft_re |
| in_im | input | 32 | signed | data | fft_im |
| in_bin | input | 8 | unsigned / bit vector | handshake/control/status | fft_bin |
| in_sym_idx | input | 8 | unsigned / bit vector | handshake/control/status | i1_sym |
| in_stype | input | 3 | unsigned / bit vector | handshake/control/status | {1'b0, fft_stype} |
| in_fseq | input | 2 | unsigned / bit vector | handshake/control/status | i1_fseq |
| in_frame_start | input | 1 | unsigned / bit vector | handshake/control/status | a_new_frame |
| cfg_valid | output | 1 | unsigned / bit vector | handshake/control/status | cfg_valid |
| cfg_err | output | 1 | unsigned / bit vector | handshake/control/status | cfg_err |
| cfg_fseq | output | 2 | unsigned / bit vector | handshake/control/status | cfg_fseq |
| cfg_body_syms | output | 8 | unsigned / bit vector | handshake/control/status | cfg_body_syms |
| dsc_valid | output | 1 | unsigned / bit vector | handshake/control/status | fd_dsc_valid |
| dsc_fseq | output | 2 | unsigned / bit vector | handshake/control/status | fd_dsc[106:105] |
| dsc_ok | output | 1 | unsigned / bit vector | handshake/control/status | fd_dsc[104] |
| dsc_len_bits | output | 16 | unsigned / bit vector | handshake/control/status | fd_dsc[103:88] |
| dsc_mod | output | 8 | unsigned / bit vector | handshake/control/status | fd_dsc[87:80] |
| dsc_crc | output | 3 | unsigned / bit vector | handshake/control/status | fd_dsc[79:77] |
| dsc_fec0 | output | 5 | unsigned / bit vector | handshake/control/status | fd_dsc[76:72] |
| dsc_fec1 | output | 5 | unsigned / bit vector | handshake/control/status | fd_dsc[71:67] |
| dsc_dmrs | output | 2 | unsigned / bit vector | handshake/control/status | fd_dsc[66:65] |
| dsc_c2_len | output | 16 | unsigned / bit vector | handshake/control/status | fd_dsc[64:49] |
| dsc_user | output | 48 | unsigned / bit vector | handshake/control/status | fd_dsc[48:1] |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_valid |
| out_ready | input | 1 | unsigned / bit vector | handshake/control/status | fd_out_ready |
| out_llr | output | 24 | unsigned / bit vector | data | fd_out_llr |
| out_n | output | 3 | unsigned / bit vector | data | fd_out_n |
| out_sc | output | 8 | unsigned / bit vector | handshake/control/status | fd_out_sc |
| out_sym_idx | output | 8 | unsigned / bit vector | handshake/control/status | fd_out_sym_idx |
| out_stype | output | 3 | unsigned / bit vector | handshake/control/status | fd_out_stype |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | fd_out_fseq |
| out_sym_start | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_sym_start |
| out_sym_end | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_sym_end |
| out_frame_start | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_frame_start |
| out_frame_end | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_frame_end |
| st_b1_overflow | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[0] |
| st_b2_overflow | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[1] |
| st_seq_err | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[2] |
| st_cfg_unsupported | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[5] |
| st_fseq_collision | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[3] |
| st_hdr_no_train | output | 1 | unsigned / bit vector | handshake/control/status | fd_err[4] |
| st_b1_level | output | 12 | unsigned / bit vector | handshake/control/status | OPEN |
| st_b1_hwm | output | 12 | unsigned / bit vector | handshake/control/status | fd_b1_hwm |
| st_b2_hwm | output | 10 | unsigned / bit vector | handshake/control/status | fd_b2_hwm |

### rx_top/u_fd/u_b1

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:206](../../rtl/rx/rx_freq_domain.v#L206).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| push_data | input | 86 | unsigned / bit vector | handshake/control/status | {in_re, in_im, in_bin, in_sym_idx, in_stype, in_fseq, in_frame_start} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | b1_hv |
| head_data | output | 86 | unsigned / bit vector | data | b1_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | b1_pop |
| level | output | 12 | unsigned / bit vector | handshake/control/status | st_b1_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | b1_full |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | st_b1_overflow |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_fd/u_grid

Declaration [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35); mapping [rtl/rx/rx_freq_domain.v:283](../../rtl/rx/rx_freq_domain.v#L283).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_re | input | 32 | signed | data | h1_re |
| in_im | input | 32 | signed | data | h1_im |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | s_valid |
| in_bin | input | 8 | unsigned / bit vector | handshake/control/status | h1_bin |
| in_meta | input | 16 | unsigned / bit vector | data | {h1_sym, s_stype, h1_fq, s_dm, s_lastb} |
| data_re | output | 32 | signed | data | gd_re |
| data_im | output | 32 | signed | data | gd_im |
| data_valid | output | 1 | unsigned / bit vector | handshake/control/status | gd_valid |
| pilot_re | output | 32 | signed | data | gp_re |
| pilot_im | output | 32 | signed | data | gp_im |
| pilot_valid | output | 1 | unsigned / bit vector | handshake/control/status | gp_valid |
| out_sc | output | 8 | unsigned / bit vector | handshake/control/status | g_sc |
| out_meta | output | 16 | unsigned / bit vector | data | g_meta |
| sym_done | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_fd/u_ce

Declaration [rtl/rx/ls_chanest.v:41](../../rtl/rx/ls_chanest.v#L41); mapping [rtl/rx/rx_freq_domain.v:319](../../rtl/rx/rx_freq_domain.v#L319).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| pilot_re | input | 20 | signed | data | ce_sh_re[CE_IN_W-1:0] |
| pilot_im | input | 20 | signed | data | ce_sh_im[CE_IN_W-1:0] |
| pilot_valid | input | 1 | unsigned / bit vector | handshake/control/status | ce_in |
| h_re | output | 18 | signed | data | ch_re |
| h_im | output | 18 | signed | data | ch_im |
| h_valid | output | 1 | unsigned / bit vector | handshake/control/status | ch_valid |
| h_last | output | 1 | unsigned / bit vector | handshake/control/status | ch_last |
| h_bin | output | 8 | unsigned / bit vector | handshake/control/status | ch_bin |

### rx_top/u_fd/u_grid_h

Declaration [rtl/rx/grid_extract.v:35](../../rtl/rx/grid_extract.v#L35); mapping [rtl/rx/rx_freq_domain.v:331](../../rtl/rx/rx_freq_domain.v#L331).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_re | input | 18 | signed | data | ch_re |
| in_im | input | 18 | signed | data | ch_im |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | ch_valid |
| in_bin | input | 8 | unsigned / bit vector | handshake/control/status | ch_bin |
| in_meta | input | 1 | unsigned / bit vector | data | ch_last |
| data_re | output | 18 | signed | data | hd_re |
| data_im | output | 18 | signed | data | hd_im |
| data_valid | output | 1 | unsigned / bit vector | handshake/control/status | hd_valid |
| pilot_re | output | 18 | signed | data | hp_re |
| pilot_im | output | 18 | signed | data | hp_im |
| pilot_valid | output | 1 | unsigned / bit vector | handshake/control/status | hp_valid |
| out_sc | output | 8 | unsigned / bit vector | handshake/control/status | h_sc |
| out_meta | output | 1 | unsigned / bit vector | data | h_last_q |
| sym_done | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_fd/u_eq_data

Declaration [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44); mapping [rtl/rx/rx_freq_domain.v:393](../../rtl/rx/rx_freq_domain.v#L393).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| rx_re | input | 18 | signed | data | eqd_sh_re[EQ_W-1:0] |
| rx_im | input | 18 | signed | data | eqd_sh_im[EQ_W-1:0] |
| h_re | input | 18 | signed | data | hs_d_re[g_sc] |
| h_im | input | 18 | signed | data | hs_d_im[g_sc] |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | gd_valid && (g_st == ST_HEADER \|\| g_st == ST_DATA) |
| in_meta | input | 24 | unsigned / bit vector | data | {g_sym, g_st, g_fq, g_sc, g_dm, g_lastb} |
| y_re | output | 18 | signed | data | eqd_re |
| y_im | output | 18 | signed | data | eqd_im |
| y_valid | output | 1 | unsigned / bit vector | handshake/control/status | eqd_valid |
| y_meta | output | 24 | unsigned / bit vector | data | eqd_meta |
| y_hh | output | 36 | unsigned / bit vector | data | ed_hh |

### rx_top/u_fd/u_eq_pilot

Declaration [rtl/rx/mmse_eq.v:44](../../rtl/rx/mmse_eq.v#L44); mapping [rtl/rx/rx_freq_domain.v:402](../../rtl/rx/rx_freq_domain.v#L402).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| rx_re | input | 18 | signed | data | eqp_sh_re[EQ_W-1:0] |
| rx_im | input | 18 | signed | data | eqp_sh_im[EQ_W-1:0] |
| h_re | input | 18 | signed | data | hs_p_re[g_sc[2:0]] |
| h_im | input | 18 | signed | data | hs_p_im[g_sc[2:0]] |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | gp_valid && (g_st == ST_DATA) |
| in_meta | input | 18 | unsigned / bit vector | data | {g_sym, g_fq, g_sc} |
| y_re | output | 18 | signed | data | eqp_re |
| y_im | output | 18 | signed | data | eqp_im |
| y_valid | output | 1 | unsigned / bit vector | handshake/control/status | eqp_valid |
| y_meta | output | 18 | unsigned / bit vector | data | eqp_meta |
| y_hh | output | 36 | unsigned / bit vector | data | OPEN |

### rx_top/u_fd/u_cpe

Declaration [rtl/rx/pilot_cpe.v:50](../../rtl/rx/pilot_cpe.v#L50); mapping [rtl/rx/rx_freq_domain.v:445](../../rtl/rx/rx_freq_domain.v#L445).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| data_re | input | 18 | signed | data | eqd_re |
| data_im | input | 18 | signed | data | eqd_im |
| data_valid | input | 1 | unsigned / bit vector | handshake/control/status | cpe_dv |
| pilot_re | input | 18 | signed | data | eqp_re |
| pilot_im | input | 18 | signed | data | eqp_im |
| pilot_valid | input | 1 | unsigned / bit vector | handshake/control/status | eqp_valid |
| sym_done | input | 1 | unsigned / bit vector | handshake/control/status | cpe_sym_done |
| out_re | output | 18 | signed | data | cpe_re |
| out_im | output | 18 | signed | data | cpe_im |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | cpe_ov |
| cpe_angle | output | 16 | signed | data | OPEN |
| cpe_valid | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_fd/u_cpe/u_vec

Declaration [rtl/rx/cordic_vec.v:35](../../rtl/rx/cordic_vec.v#L35); mapping [rtl/rx/pilot_cpe.v:134](../../rtl/rx/pilot_cpe.v#L134).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_x | input | 22 | signed | data | lat_re |
| in_y | input | 22 | signed | data | lat_im |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | vec_valid |
| out_angle | output | 16 | signed | data | vec_angle |
| out_mag | output | 24 | signed | data | vec_mag |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | vec_done |

### rx_top/u_fd/u_cpe/u_rot

Declaration [rtl/rx/cordic_rot.v:39](../../rtl/rx/cordic_rot.v#L39); mapping [rtl/rx/pilot_cpe.v:159](../../rtl/rx/pilot_cpe.v#L159).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_x | input | 18 | signed | data | rot_x_d |
| in_y | input | 18 | signed | data | rot_y_d |
| in_z | input | 16 | signed | data | -cpe_angle |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | rot_valid_d |
| out_x | output | 18 | signed | data | out_re |
| out_y | output | 18 | signed | data | out_im |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_valid |

### rx_top/u_fd/u_cpe_meta

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:462](../../rtl/rx/rx_freq_domain.v#L462).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | cpe_dv |
| push_data | input | 24 | unsigned / bit vector | handshake/control/status | {ed_kcnt, ed_sym, ed_fq, ed_sc, ed_dm, ed_lastb} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | cm_hv |
| head_data | output | 24 | unsigned / bit vector | data | cm_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | cpe_ov |
| level | output | 10 | unsigned / bit vector | handshake/control/status | cm_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | cm_ovf |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | cm_unf |

### rx_top/u_fd/u_hdec

Declaration [rtl/rx/header_decode_v3.v:47](../../rtl/rx/header_decode_v3.v#L47); mapping [rtl/rx/rx_freq_domain.v:495](../../rtl/rx/rx_freq_domain.v#L495).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_bit | input | 1 | unsigned / bit vector | data | ~eqd_re[EQ_W-1] |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | hdr_item |
| in_sof | input | 1 | unsigned / bit vector | data | hdr_item && ed_sym == 8'(N_TRAIN) && ed_sc == 8'd0 |
| done | output | 1 | unsigned / bit vector | handshake/control/status | hx_done |
| fields_valid | output | 1 | unsigned / bit vector | handshake/control/status | hx_valid |
| crc_ok | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| protocol_version | output | 8 | unsigned / bit vector | data | OPEN |
| payload_len_bits | output | 16 | unsigned / bit vector | data | hx_len |
| mod_scheme | output | 8 | unsigned / bit vector | handshake/control/status | hx_mod |
| bits_per_symbol | output | 4 | unsigned / bit vector | handshake/control/status | hx_bps |
| crc_code | output | 3 | unsigned / bit vector | data | hx_crc |
| fec0_code | output | 5 | unsigned / bit vector | data | hx_fec0 |
| fec1_code | output | 5 | unsigned / bit vector | data | hx_fec1 |
| dmrs_code | output | 2 | unsigned / bit vector | data | hx_dmrs |
| c2_len_bytes | output | 16 | unsigned / bit vector | data | hx_c2 |
| user_data | output | 48 | unsigned / bit vector | data | hx_user |

### rx_top/u_fd/u_llr_weight

Declaration [rtl/rx/llr_weight.v:30](../../rtl/rx/llr_weight.v#L30); mapping [rtl/rx/rx_freq_domain.v:591](../../rtl/rx/rx_freq_domain.v#L591).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| s_valid | input | 1 | unsigned / bit vector | handshake/control/status | eqd_valid && ed_st == ST_HEADER && ed_sym == 8'(N_TRAIN) |
| s_hh | input | 36 | unsigned / bit vector | data | ed_hh |
| s_last | input | 1 | unsigned / bit vector | handshake/control/status | ed_sc == SC_DLAST |
| s_fseq | input | 2 | unsigned / bit vector | handshake/control/status | ed_fq |
| th0 | output | 40 | unsigned / bit vector | data | w_th0 |
| th1 | output | 40 | unsigned / bit vector | data | w_th1 |
| th2 | output | 40 | unsigned / bit vector | data | w_th2 |
| th3 | output | 40 | unsigned / bit vector | data | w_th3 |
| w_valid | output | 1 | unsigned / bit vector | handshake/control/status | w_valid |
| w_fseq | output | 2 | unsigned / bit vector | handshake/control/status | w_fseq |

### rx_top/u_fd/g_soft_dm.u_dm

Declaration [rtl/rx/demapper_soft.v:32](../../rtl/rx/demapper_soft.v#L32); mapping [rtl/rx/rx_freq_domain.v:612](../../rtl/rx/rx_freq_domain.v#L612).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| y_re | input | 18 | signed | data | cpe_re |
| y_im | input | 18 | signed | data | cpe_im |
| kcnt | input | 3 | unsigned / bit vector | data | cpe_ov ? cm_kcnt : 3'd3 |
| mod_scheme | input | 2 | unsigned / bit vector | handshake/control/status | cm_dm |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | dm_in_v |
| in_meta | input | 22 | unsigned / bit vector | data | {cm_sym, ST_DATA, cm_fq, cm_sc, cm_lastb} |
| llr | output | 24 | unsigned / bit vector | data | dm_llr |
| n_bits | output | 4 | unsigned / bit vector | data | dm_n |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | dm_v |
| out_meta | output | 22 | unsigned / bit vector | data | dm_meta |

### rx_top/u_fd/u_b2

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_freq_domain.v:660](../../rtl/rx/rx_freq_domain.v#L660).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | dm_v |
| push_data | input | 52 | unsigned / bit vector | handshake/control/status | {o_llr, dm_n[2:0], o_sc, o_sym, o_st, o_fq,                     o_sym_start, o_sym_end, o_frame_start, o_frame_end} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_valid |
| head_data | output | 52 | unsigned / bit vector | data | b2_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | out_ready |
| level | output | 10 | unsigned / bit vector | handshake/control/status | b2_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | st_b2_overflow |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_rst_bd

Declaration [rtl/common/cdc_reset_sync.v:11](../../rtl/common/cdc_reset_sync.v#L11); mapping [rtl/rx/rx_top.v:255](../../rtl/rx/rx_top.v#L255).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk_bd |
| rst_in | input | 1 | unsigned / bit vector | clock/reset | rst |
| rst_out | output | 1 | unsigned / bit vector | clock/reset | rst_bd |

### rx_top/u_i2_cdc

Declaration [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25); mapping [rtl/rx/rx_top.v:265](../../rtl/rx/rx_top.v#L265).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| wclk | input | 1 | unsigned / bit vector | clock/reset | clk |
| wrst | input | 1 | unsigned / bit vector | clock/reset | rst |
| w_valid | input | 1 | unsigned / bit vector | handshake/control/status | fd_out_valid |
| w_ready | output | 1 | unsigned / bit vector | handshake/control/status | fd_out_ready |
| w_data | input | 52 | unsigned / bit vector | data | {fd_out_llr, fd_out_n, fd_out_sc, fd_out_sym_idx, fd_out_stype,                  fd_out_fseq, fd_out_sym_start, fd_out_sym_end,                  fd_out_frame_start, fd_out_frame_end} |
| rclk | input | 1 | unsigned / bit vector | clock/reset | clk_bd |
| rrst | input | 1 | unsigned / bit vector | clock/reset | rst_bd |
| r_valid | output | 1 | unsigned / bit vector | handshake/control/status | bd_in_valid |
| r_ready | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_ready |
| r_data | output | 52 | unsigned / bit vector | data | {bd_in_llr, bd_in_n, bd_in_sc, bd_in_sym_idx, bd_in_stype,                  bd_in_fseq, bd_in_ss, bd_in_se, bd_in_fs, bd_in_fe} |

### rx_top/u_dsc_cdc

Declaration [rtl/common/cdc_async_fifo.v:25](../../rtl/common/cdc_async_fifo.v#L25); mapping [rtl/rx/rx_top.v:278](../../rtl/rx/rx_top.v#L278).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| wclk | input | 1 | unsigned / bit vector | clock/reset | clk |
| wrst | input | 1 | unsigned / bit vector | clock/reset | rst |
| w_valid | input | 1 | unsigned / bit vector | handshake/control/status | fd_dsc_valid |
| w_ready | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| w_data | input | 107 | unsigned / bit vector | data | fd_dsc |
| rclk | input | 1 | unsigned / bit vector | clock/reset | clk_bd |
| rrst | input | 1 | unsigned / bit vector | clock/reset | rst_bd |
| r_valid | output | 1 | unsigned / bit vector | handshake/control/status | bd_dsc_valid |
| r_ready | input | 1 | unsigned / bit vector | handshake/control/status | bd_dsc_ready |
| r_data | output | 107 | unsigned / bit vector | data | bd_dsc |

### rx_top/u_bd

Declaration [rtl/rx/rx_bit_domain.v:49](../../rtl/rx/rx_bit_domain.v#L49); mapping [rtl/rx/rx_top.v:291](../../rtl/rx/rx_top.v#L291).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk_bd |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst_bd |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_valid |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | bd_in_ready |
| in_llr | input | 24 | unsigned / bit vector | data | bd_in_llr |
| in_n | input | 3 | unsigned / bit vector | data | bd_in_n |
| in_sc | input | 8 | unsigned / bit vector | handshake/control/status | bd_in_sc |
| in_sym_idx | input | 8 | unsigned / bit vector | handshake/control/status | bd_in_sym_idx |
| in_stype | input | 3 | unsigned / bit vector | handshake/control/status | bd_in_stype |
| in_fseq | input | 2 | unsigned / bit vector | handshake/control/status | bd_in_fseq |
| in_sym_start | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_ss |
| in_sym_end | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_se |
| in_frame_start | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_fs |
| in_frame_end | input | 1 | unsigned / bit vector | handshake/control/status | bd_in_fe |
| dsc_valid | input | 1 | unsigned / bit vector | handshake/control/status | bd_dsc_valid |
| dsc_ready | output | 1 | unsigned / bit vector | handshake/control/status | bd_dsc_ready |
| dsc_fseq | input | 2 | unsigned / bit vector | handshake/control/status | bd_dsc[106:105] |
| dsc_ok | input | 1 | unsigned / bit vector | handshake/control/status | bd_dsc[104] |
| dsc_len_bits | input | 16 | unsigned / bit vector | handshake/control/status | bd_dsc[103:88] |
| dsc_mod | input | 8 | unsigned / bit vector | handshake/control/status | bd_dsc[87:80] |
| dsc_crc | input | 3 | unsigned / bit vector | handshake/control/status | bd_dsc[79:77] |
| dsc_fec0 | input | 5 | unsigned / bit vector | handshake/control/status | bd_dsc[76:72] |
| dsc_fec1 | input | 5 | unsigned / bit vector | handshake/control/status | bd_dsc[71:67] |
| dsc_dmrs | input | 2 | unsigned / bit vector | handshake/control/status | bd_dsc[66:65] |
| dsc_c2_len | input | 16 | unsigned / bit vector | handshake/control/status | bd_dsc[64:49] |
| dsc_user | input | 48 | unsigned / bit vector | handshake/control/status | bd_dsc[48:1] |
| hdr_valid | output | 1 | unsigned / bit vector | handshake/control/status | hdr_valid |
| hdr_dmrs | output | 2 | unsigned / bit vector | handshake/control/status | dmrs_code |
| hdr_payload_len_bits | output | 16 | unsigned / bit vector | handshake/control/status | payload_len_bits |
| hdr_mod_scheme | output | 8 | unsigned / bit vector | handshake/control/status | mod_scheme |
| hdr_fec0 | output | 5 | unsigned / bit vector | handshake/control/status | fec0_code |
| hdr_fec1 | output | 5 | unsigned / bit vector | handshake/control/status | fec1_code |
| hdr_crc | output | 3 | unsigned / bit vector | handshake/control/status | crc_code |
| hdr_c2_len_bytes | output | 16 | unsigned / bit vector | handshake/control/status | c2_len_bytes |
| hdr_user | output | 48 | unsigned / bit vector | handshake/control/status | user_data |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_unit_valid |
| out_byte | output | 8 | unsigned / bit vector | data | out_unit |
| out_last | output | 1 | unsigned / bit vector | handshake/control/status | out_unit_last |
| out_status | output | 1 | unsigned / bit vector | handshake/control/status | out_status |
| out_crc_ok | output | 1 | unsigned / bit vector | handshake/control/status | out_crc_ok |
| out_rs_ok | output | 1 | unsigned / bit vector | handshake/control/status | out_rs_ok |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | OPEN |
| frame_done | output | 1 | unsigned / bit vector | handshake/control/status | frame_done |
| st_cb_overflow | output | 1 | unsigned / bit vector | handshake/control/status | fifo_overflow |
| st_unit_collision | output | 1 | unsigned / bit vector | data | bd_err[0] |
| st_seq_err | output | 1 | unsigned / bit vector | handshake/control/status | bd_err[1] |
| st_cb_hwm | output | 13 | unsigned / bit vector | handshake/control/status | bd_cb_hwm |

### rx_top/u_bd/u_geo

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:136](../../rtl/rx/rx_bit_domain.v#L136).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | geo_push |
| push_data | input | 73 | unsigned / bit vector | handshake/control/status | {g_bits, g_e, g_rows, g_cols, g_p} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | geo_hv |
| head_data | output | 73 | unsigned / bit vector | data | geo_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | geo_pop |
| level | output | 3 | unsigned / bit vector | handshake/control/status | OPEN |
| full | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_bd/u_cb

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:199](../../rtl/rx/rx_bit_domain.v#L199).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | acc_dat |
| push_data | input | 27 | unsigned / bit vector | handshake/control/status | {in_first, in_n[2:1], in_llr} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | cb_hv |
| head_data | output | 27 | unsigned / bit vector | data | cb_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | cb_pop |
| level | output | 13 | unsigned / bit vector | handshake/control/status | cb_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | cb_full |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | st_cb_overflow |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_bd/u_fq

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:209](../../rtl/rx/rx_bit_domain.v#L209).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | in_first |
| push_data | input | 2 | unsigned / bit vector | handshake/control/status | in_fseq |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | fq_hv |
| head_data | output | 2 | unsigned / bit vector | data | fq_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | fq_pop |
| level | output | 3 | unsigned / bit vector | handshake/control/status | OPEN |
| full | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_bd/g_il2.u_il2

Declaration [rtl/rx/il2_deint.v:33](../../rtl/rx/il2_deint.v#L33); mapping [rtl/rx/rx_bit_domain.v:224](../../rtl/rx/rx_bit_domain.v#L224).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| in_hv | input | 1 | unsigned / bit vector | data | cb_hv |
| in_head | input | 27 | unsigned / bit vector | data | cb_head |
| in_pop | output | 1 | unsigned / bit vector | handshake/control/status | cb_pop |
| out_hv | output | 1 | unsigned / bit vector | data | u_hv |
| out_head | output | 27 | unsigned / bit vector | data | u_head |
| out_pop | input | 1 | unsigned / bit vector | handshake/control/status | u_pop |

### rx_top/u_bd/g_il2.u_il2/u_of

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/il2_deint.v:123](../../rtl/rx/il2_deint.v#L123).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | s2_v |
| push_data | input | 27 | unsigned / bit vector | handshake/control/status | {s2_first, 2'd1, {(GW - 2*LLR_W){1'b0}}, ll1, ll0} |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | of_hv |
| head_data | output | 27 | unsigned / bit vector | data | of_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | of_hv && out_pop |
| level | output | 4 | unsigned / bit vector | handshake/control/status | of_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_bd/g_soft.u_vit

Declaration [rtl/common/viterbi_dec_soft.v:52](../../rtl/common/viterbi_dec_soft.v#L52); mapping [rtl/rx/rx_bit_domain.v:329](../../rtl/rx/rx_bit_domain.v#L329).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| start | input | 1 | unsigned / bit vector | handshake/control/status | f_start |
| sym | input | 8 | unsigned / bit vector | handshake/control/status | sym_q |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | vit_push |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | vit_ready |
| last | input | 1 | unsigned / bit vector | handshake/control/status | vit_last |
| out_bit | output | 1 | unsigned / bit vector | data | vit_bit |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | vit_valid |
| frame_done | output | 1 | unsigned / bit vector | handshake/control/status | vit_done |

### rx_top/u_bd/u_di

Declaration [rtl/rx/deinterleaver.v:37](../../rtl/rx/deinterleaver.v#L37); mapping [rtl/rx/rx_bit_domain.v:377](../../rtl/rx/rx_bit_domain.v#L377).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| n_units | input | 15 | unsigned / bit vector | data | {1'b0, fr_e} |
| rows | input | 15 | unsigned / bit vector | data | {1'b0, fr_rows} |
| cols | input | 15 | unsigned / bit vector | data | {1'b0, fr_cols} |
| start | input | 1 | unsigned / bit vector | handshake/control/status | f_start_q |
| in_unit | input | 8 | unsigned / bit vector | data | di_unit |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | di_pend |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | di_ready |
| out_unit | output | 8 | unsigned / bit vector | data | di_out |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | di_ov |
| out_last | output | 1 | unsigned / bit vector | handshake/control/status | di_ol |
| out_ready | input | 1 | unsigned / bit vector | handshake/control/status | rq_level < 4'd6 |

### rx_top/u_bd/u_rq

Declaration [rtl/common/sync_fifo_fwft.v:23](../../rtl/common/sync_fifo_fwft.v#L23); mapping [rtl/rx/rx_bit_domain.v:383](../../rtl/rx/rx_bit_domain.v#L383).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| push | input | 1 | unsigned / bit vector | handshake/control/status | di_ov |
| push_data | input | 8 | unsigned / bit vector | handshake/control/status | di_out |
| head_valid | output | 1 | unsigned / bit vector | handshake/control/status | rq_hv |
| head_data | output | 8 | unsigned / bit vector | data | rq_head |
| pop | input | 1 | unsigned / bit vector | handshake/control/status | rq_hv && rs_rdy |
| level | output | 4 | unsigned / bit vector | handshake/control/status | rq_level |
| full | output | 1 | unsigned / bit vector | handshake/control/status | rq_full |
| overflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |
| underflow | output | 1 | unsigned / bit vector | handshake/control/status | OPEN |

### rx_top/u_bd/u_rs

Declaration [rtl/rx/rs_dec.v:42](../../rtl/rx/rs_dec.v#L42); mapping [rtl/rx/rx_bit_domain.v:392](../../rtl/rx/rx_bit_domain.v#L392).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| start | input | 1 | unsigned / bit vector | handshake/control/status | f_start_q |
| e_bytes | input | 14 | unsigned / bit vector | data | fr_e |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | rq_hv |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | rs_rdy |
| in_byte | input | 8 | unsigned / bit vector | data | rq_head |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | rs_v |
| out_byte | output | 8 | unsigned / bit vector | data | rs_b |
| out_cw_last | output | 1 | unsigned / bit vector | handshake/control/status | rs_cwl |
| out_cw_ok | output | 1 | unsigned / bit vector | handshake/control/status | rs_cwok |
| out_frame_last | output | 1 | unsigned / bit vector | handshake/control/status | rs_fl |

### tx_top

Declaration [rtl/tx/tx_top.v:4](../../rtl/tx/tx_top.v#L4); external RTL boundary.

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk_bit | input | 1 | unsigned / bit vector | clock/reset | external top port |
| clk_sample | input | 1 | unsigned / bit vector | clock/reset | external top port |
| arst | input | 1 | unsigned / bit vector | clock/reset | external top port |
| sample_ce | input | 1 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_valid | input | 1 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_ready | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_payload_bits | input | 16 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_mod | input | 3 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_dmrs | input | 2 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_user | input | 48 | unsigned / bit vector | handshake/control/status | external top port |
| cfg_fseq | input | 2 | unsigned / bit vector | handshake/control/status | external top port |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | external top port |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| in_byte | input | 8 | unsigned / bit vector | data | external top port |
| in_last | input | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_i | output | 16 | signed | data | external top port |
| out_q | output | 16 | signed | data | external top port |
| out_active | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_frame_start | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_frame_end | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | external top port |
| bit_done | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_bit_error | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_freq_error | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_sequence_error | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_underrun | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_clipped | output | 1 | unsigned / bit vector | data | external top port |
| st_ifft_error | output | 1 | unsigned / bit vector | handshake/control/status | external top port |
| st_abort_count | output | 16 | unsigned / bit vector | data | external top port |

### tx_top/bit_domain

Declaration [rtl/tx/tx_bit_domain.v:33](../../rtl/tx/tx_bit_domain.v#L33); mapping [rtl/tx/tx_top.v:21](../../rtl/tx/tx_top.v#L21).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk_bit | input | 1 | unsigned / bit vector | clock/reset | clk_bit |
| rst | input | 1 | unsigned / bit vector | clock/reset | br[1] |
| cfg_valid | input | 1 | unsigned / bit vector | handshake/control/status | cfg_valid |
| cfg_ready | output | 1 | unsigned / bit vector | handshake/control/status | cfg_ready |
| cfg_payload_bits | input | 16 | unsigned / bit vector | handshake/control/status | cfg_payload_bits |
| cfg_mod | input | 3 | unsigned / bit vector | handshake/control/status | cfg_mod |
| cfg_dmrs | input | 2 | unsigned / bit vector | handshake/control/status | cfg_dmrs |
| cfg_user | input | 48 | unsigned / bit vector | handshake/control/status | cfg_user |
| cfg_fseq | input | 2 | unsigned / bit vector | handshake/control/status | cfg_fseq |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | in_valid |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | in_ready |
| in_byte | input | 8 | unsigned / bit vector | data | in_byte |
| in_last | input | 1 | unsigned / bit vector | handshake/control/status | in_last |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | bv |
| out_ready | input | 1 | unsigned / bit vector | handshake/control/status | ready |
| out_bits | output | 6 | unsigned / bit vector | data | bitem[5:0] |
| out_n | output | 3 | unsigned / bit vector | data | bitem[8:6] |
| out_sc | output | 8 | unsigned / bit vector | handshake/control/status | bitem[16:9] |
| out_sym_idx | output | 8 | unsigned / bit vector | handshake/control/status | bitem[24:17] |
| out_stype | output | 3 | unsigned / bit vector | handshake/control/status | bitem[27:25] |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | bitem[29:28] |
| out_frame_start | output | 1 | unsigned / bit vector | handshake/control/status | bitem[30] |
| out_frame_end | output | 1 | unsigned / bit vector | handshake/control/status | bitem[31] |
| frame_done | output | 1 | unsigned / bit vector | handshake/control/status | bit_done |
| st_error | output | 1 | unsigned / bit vector | handshake/control/status | st_bit_error |

### tx_top/crossing

Declaration [rtl/tx/tx_stream_cdc.v:8](../../rtl/tx/tx_stream_cdc.v#L8); mapping [rtl/tx/tx_top.v:29](../../rtl/tx/tx_top.v#L29).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| wclk | input | 1 | unsigned / bit vector | clock/reset | clk_bit |
| rclk | input | 1 | unsigned / bit vector | clock/reset | clk_sample |
| arst | input | 1 | unsigned / bit vector | clock/reset | arst |
| w_valid | input | 1 | unsigned / bit vector | handshake/control/status | bv |
| w_ready | output | 1 | unsigned / bit vector | handshake/control/status | ready |
| w_data | input | 32 | unsigned / bit vector | data | bitem |
| r_valid | output | 1 | unsigned / bit vector | handshake/control/status | cvalid |
| r_ready | input | 1 | unsigned / bit vector | handshake/control/status | cready |
| r_data | output | 32 | unsigned / bit vector | data | citem |

### tx_top/freq_domain

Declaration [rtl/tx/tx_freq_domain.v:5](../../rtl/tx/tx_freq_domain.v#L5); mapping [rtl/tx/tx_top.v:33](../../rtl/tx/tx_top.v#L33).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk_sample |
| rst | input | 1 | unsigned / bit vector | clock/reset | sr[1] |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | cvalid |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | cready |
| in_bits | input | 6 | unsigned / bit vector | data | citem[5:0] |
| in_n | input | 3 | unsigned / bit vector | data | citem[8:6] |
| in_sc | input | 8 | unsigned / bit vector | handshake/control/status | citem[16:9] |
| in_sym_idx | input | 8 | unsigned / bit vector | handshake/control/status | citem[24:17] |
| in_stype | input | 3 | unsigned / bit vector | handshake/control/status | citem[27:25] |
| in_fseq | input | 2 | unsigned / bit vector | handshake/control/status | citem[29:28] |
| in_frame_start | input | 1 | unsigned / bit vector | handshake/control/status | citem[30] |
| in_frame_end | input | 1 | unsigned / bit vector | handshake/control/status | citem[31] |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | fv |
| out_ready | input | 1 | unsigned / bit vector | handshake/control/status | fr |
| out_re | output | 16 | signed | data | re |
| out_im | output | 16 | signed | data | im |
| out_bin | output | 8 | unsigned / bit vector | handshake/control/status | bin |
| out_sym_idx | output | 8 | unsigned / bit vector | handshake/control/status | sym |
| out_stype | output | 3 | unsigned / bit vector | handshake/control/status | st |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | fq |
| out_frame_start | output | 1 | unsigned / bit vector | handshake/control/status | fs |
| out_frame_end | output | 1 | unsigned / bit vector | handshake/control/status | fe |
| out_bad | output | 1 | unsigned / bit vector | data | fbad |
| st_error | output | 1 | unsigned / bit vector | handshake/control/status | st_freq_error |

### tx_top/time_domain

Declaration [rtl/tx/tx_time_domain.v:13](../../rtl/tx/tx_time_domain.v#L13); mapping [rtl/tx/tx_top.v:38](../../rtl/tx/tx_top.v#L38).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk_sample |
| rst | input | 1 | unsigned / bit vector | clock/reset | sr[1] |
| sample_ce | input | 1 | unsigned / bit vector | handshake/control/status | sample_ce |
| in_valid | input | 1 | unsigned / bit vector | handshake/control/status | fv |
| in_ready | output | 1 | unsigned / bit vector | handshake/control/status | fr |
| in_re | input | 16 | signed | data | re |
| in_im | input | 16 | signed | data | im |
| in_bin | input | 8 | unsigned / bit vector | handshake/control/status | bin |
| in_sym_idx | input | 8 | unsigned / bit vector | handshake/control/status | sym |
| in_stype | input | 3 | unsigned / bit vector | handshake/control/status | st |
| in_fseq | input | 2 | unsigned / bit vector | handshake/control/status | fq |
| in_frame_start | input | 1 | unsigned / bit vector | handshake/control/status | fs |
| in_frame_end | input | 1 | unsigned / bit vector | handshake/control/status | fe |
| in_bad | input | 1 | unsigned / bit vector | data | fbad |
| out_valid | output | 1 | unsigned / bit vector | handshake/control/status | out_valid |
| out_i | output | 16 | signed | data | out_i |
| out_q | output | 16 | signed | data | out_q |
| out_active | output | 1 | unsigned / bit vector | handshake/control/status | out_active |
| out_frame_start | output | 1 | unsigned / bit vector | handshake/control/status | out_frame_start |
| out_frame_end | output | 1 | unsigned / bit vector | handshake/control/status | out_frame_end |
| out_fseq | output | 2 | unsigned / bit vector | handshake/control/status | out_fseq |
| st_sequence_error | output | 1 | unsigned / bit vector | handshake/control/status | st_sequence_error |
| st_underrun | output | 1 | unsigned / bit vector | handshake/control/status | st_underrun |
| st_clipped | output | 1 | unsigned / bit vector | data | st_clipped |
| st_abort_count | output | 16 | unsigned / bit vector | data | st_abort_count |
| st_ifft_error | output | 1 | unsigned / bit vector | handshake/control/status | st_ifft_error |

### tx_top/time_domain/ifft

Declaration [rtl/tx/tx_ifft_engine.v:4](../../rtl/tx/tx_ifft_engine.v#L4); mapping [rtl/tx/tx_time_domain.v:62](../../rtl/tx/tx_time_domain.v#L62).

| Exact port | Direction | Bits | Representation | Class | Parent connection / external signal |
| --- | --- | --- | --- | --- | --- |
| clk | input | 1 | unsigned / bit vector | clock/reset | clk |
| rst | input | 1 | unsigned / bit vector | clock/reset | rst |
| s_valid | input | 1 | unsigned / bit vector | handshake/control/status | svalid |
| s_ready | output | 1 | unsigned / bit vector | handshake/control/status | sready |
| s_re | input | 16 | signed | data | sample_input[31:16] |
| s_im | input | 16 | signed | data | sample_input[15:0] |
| s_last | input | 1 | unsigned / bit vector | handshake/control/status | feed_count==256 |
| m_valid | output | 1 | unsigned / bit vector | handshake/control/status | mvalid |
| m_ready | input | 1 | unsigned / bit vector | handshake/control/status | mready |
| m_re | output | 25 | signed | data | mre |
| m_im | output | 25 | signed | data | mim |
| m_last | output | 1 | unsigned / bit vector | handshake/control/status | mlast |
| st_error | output | 1 | unsigned / bit vector | handshake/control/status | st_ifft_error |

