// ============================================================
// modem_radio_top.v -- radio_if (AD9361 pins) + modem_top. Wiring only.
//
// The host ports are modem_top's. The AD9361's SPI and its reset / enable /
// txnrx pins are not here: the host's registers drive them, so they come
// with the PCIe or USB step.
// ============================================================
`timescale 1ns / 1ps

module modem_radio_top (
    input  wire               clk,
    input  wire               clk_bit,
    input  wire               arst,

    // ---- AD9361 / AD9364 LVDS pins ----
    input  wire               rfic_rx_clk_p,   rfic_rx_clk_n,
    input  wire               rfic_rx_frame_p, rfic_rx_frame_n,
    input  wire [5:0]         rfic_rx_data_p,  rfic_rx_data_n,
    output wire               rfic_tx_clk_p,   rfic_tx_clk_n,
    output wire               rfic_tx_frame_p, rfic_tx_frame_n,
    output wire [5:0]         rfic_tx_data_p,  rfic_tx_data_n,

    output wire               tx_active,       // clk: high while a frame is sent
    output wire               st_radio_rx_overflow,  // clk, sticky
    output wire               st_radio_tx_underrun,  // clk, sticky

    // ---- host -> TX (clk_bit) ----
    input  wire               tx_cfg_valid,
    output wire               tx_cfg_ready,
    input  wire [15:0]        tx_cfg_len_bits,
    input  wire [2:0]         tx_cfg_mod,
    input  wire [1:0]         tx_cfg_dmrs,
    input  wire [47:0]        tx_cfg_user,
    input  wire [1:0]         tx_cfg_fseq,
    input  wire               tx_byte_valid,
    output wire               tx_byte_ready,
    input  wire [7:0]         tx_byte,
    input  wire               tx_byte_last,
    output wire               tx_bit_done,

    // ---- RX -> host (clk_bit) ----
    output wire               rx_hdr_valid,
    output wire               rx_hdr_new,      // pulse per good header
    output wire [15:0]        rx_hdr_len_bits,
    output wire [7:0]         rx_hdr_mod,
    output wire [4:0]         rx_hdr_fec0,
    output wire [4:0]         rx_hdr_fec1,
    output wire [2:0]         rx_hdr_crc,
    output wire [1:0]         rx_hdr_dmrs,
    output wire [15:0]        rx_hdr_c2_len,
    output wire [47:0]        rx_hdr_user,
    output wire [7:0]         rx_byte,
    output wire               rx_byte_valid,
    output wire               rx_byte_last,
    output wire               rx_status,       // one pulse per frame, with:
    output wire               rx_crc_ok,
    output wire               rx_rs_ok,
    output wire               rx_frame_done,

    // ---- status ----
    output wire               st_tx_bit_error,       // clk_bit
    output wire               st_tx_freq_error,      // clk, and the rest of TX
    output wire               st_tx_sequence_error,
    output wire               st_tx_underrun,
    output wire               st_tx_clipped,
    output wire               st_tx_ifft_error,
    output wire [15:0]        st_tx_abort_count,
    output wire               st_rx_overflow,        // clk_bit
    output wire [5:0]         st_rx_fd_err,          // clk
    output wire [11:0]        st_rx_b1_hwm,          // clk
    output wire [9:0]         st_rx_b2_hwm,          // clk
    output wire [1:0]         st_rx_bd_err,          // clk_bit
    output wire [15:0]        st_rx_cb_hwm           // clk_bit
);
    wire signed [15:0] rx_i, rx_q, tx_i, tx_q;
    wire rx_valid, tx_ce, tx_valid;

    radio_if u_radio (
        .clk(clk), .arst(arst),
        .rx_i(rx_i), .rx_q(rx_q), .rx_valid(rx_valid),
        .tx_ce(tx_ce), .tx_i(tx_i), .tx_q(tx_q), .tx_valid(tx_valid),
        .st_rx_overflow(st_radio_rx_overflow), .st_tx_underrun(st_radio_tx_underrun),
        .rx_clk_p(rfic_rx_clk_p), .rx_clk_n(rfic_rx_clk_n),
        .rx_frame_p(rfic_rx_frame_p), .rx_frame_n(rfic_rx_frame_n),
        .rx_data_p(rfic_rx_data_p), .rx_data_n(rfic_rx_data_n),
        .tx_clk_p(rfic_tx_clk_p), .tx_clk_n(rfic_tx_clk_n),
        .tx_frame_p(rfic_tx_frame_p), .tx_frame_n(rfic_tx_frame_n),
        .tx_data_p(rfic_tx_data_p), .tx_data_n(rfic_tx_data_n));

    modem_top u_modem (
        .clk(clk), .clk_bit(clk_bit), .arst(arst),
        .rx_i(rx_i), .rx_q(rx_q), .rx_valid(rx_valid),
        .tx_ce(tx_ce), .tx_i(tx_i), .tx_q(tx_q), .tx_valid(tx_valid),
        .tx_active(tx_active), .tx_frame_start(), .tx_frame_end(), .tx_out_fseq(),
        .tx_cfg_valid(tx_cfg_valid), .tx_cfg_ready(tx_cfg_ready), .tx_cfg_len_bits(tx_cfg_len_bits),
        .tx_cfg_mod(tx_cfg_mod), .tx_cfg_dmrs(tx_cfg_dmrs), .tx_cfg_user(tx_cfg_user),
        .tx_cfg_fseq(tx_cfg_fseq), .tx_byte_valid(tx_byte_valid), .tx_byte_ready(tx_byte_ready),
        .tx_byte(tx_byte), .tx_byte_last(tx_byte_last), .tx_bit_done(tx_bit_done),
        .rx_hdr_valid(rx_hdr_valid), .rx_hdr_new(rx_hdr_new), .rx_hdr_len_bits(rx_hdr_len_bits), .rx_hdr_mod(rx_hdr_mod),
        .rx_hdr_fec0(rx_hdr_fec0), .rx_hdr_fec1(rx_hdr_fec1), .rx_hdr_crc(rx_hdr_crc),
        .rx_hdr_dmrs(rx_hdr_dmrs), .rx_hdr_c2_len(rx_hdr_c2_len), .rx_hdr_user(rx_hdr_user),
        .rx_byte(rx_byte), .rx_byte_valid(rx_byte_valid), .rx_byte_last(rx_byte_last),
        .rx_status(rx_status), .rx_crc_ok(rx_crc_ok), .rx_rs_ok(rx_rs_ok),
        .rx_frame_done(rx_frame_done), .st_tx_bit_error(st_tx_bit_error), .st_tx_freq_error(st_tx_freq_error),
        .st_tx_sequence_error(st_tx_sequence_error), .st_tx_underrun(st_tx_underrun), .st_tx_clipped(st_tx_clipped),
        .st_tx_ifft_error(st_tx_ifft_error), .st_tx_abort_count(st_tx_abort_count), .st_rx_overflow(st_rx_overflow),
        .st_rx_fd_err(st_rx_fd_err), .st_rx_b1_hwm(st_rx_b1_hwm), .st_rx_b2_hwm(st_rx_b2_hwm),
        .st_rx_bd_err(st_rx_bd_err), .st_rx_cb_hwm(st_rx_cb_hwm));
endmodule
