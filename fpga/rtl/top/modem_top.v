// ============================================================
// modem_top.v -- the whole OFDM modem: tx_top + rx_top
//
// Wiring only, no algorithm. Two clocks:
//   clk      100 MHz  time + frequency domains, and the IQ sample ports
//   clk_bit  125 MHz  bit domains, and the host byte / config ports
// arst is asynchronous, active high; each side releases it on its own clock.
//
// Radio side (clk): 16-bit signed I/Q. RX takes a sample when rx_valid is
// high and can never pause. TX presents one sample per tx_ce. The AD9361
// interface and its clock-crossing FIFOs are NOT here yet; they attach to
// these ports.
// ============================================================
`timescale 1ns / 1ps

module modem_top (
    input  wire               clk,
    input  wire               clk_bit,
    input  wire               arst,

    // ---- radio side (clk) ----
    input  wire signed [15:0] rx_i,
    input  wire signed [15:0] rx_q,
    input  wire               rx_valid,
    input  wire               tx_ce,
    output wire signed [15:0] tx_i,
    output wire signed [15:0] tx_q,
    output wire               tx_valid,
    output wire               tx_active,       // high while a frame is on air
    output wire               tx_frame_start,
    output wire               tx_frame_end,
    output wire [1:0]         tx_out_fseq,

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
    tx_top u_tx (
        .clk_bit(clk_bit), .clk_sample(clk), .arst(arst), .sample_ce(tx_ce),
        .cfg_valid(tx_cfg_valid), .cfg_ready(tx_cfg_ready),
        .cfg_payload_bits(tx_cfg_len_bits), .cfg_mod(tx_cfg_mod),
        .cfg_dmrs(tx_cfg_dmrs), .cfg_user(tx_cfg_user), .cfg_fseq(tx_cfg_fseq),
        .in_valid(tx_byte_valid), .in_ready(tx_byte_ready),
        .in_byte(tx_byte), .in_last(tx_byte_last),
        .out_valid(tx_valid), .out_i(tx_i), .out_q(tx_q),
        .out_active(tx_active), .out_frame_start(tx_frame_start),
        .out_frame_end(tx_frame_end), .out_fseq(tx_out_fseq),
        .bit_done(tx_bit_done),
        .st_bit_error(st_tx_bit_error), .st_freq_error(st_tx_freq_error),
        .st_sequence_error(st_tx_sequence_error), .st_underrun(st_tx_underrun),
        .st_clipped(st_tx_clipped), .st_ifft_error(st_tx_ifft_error),
        .st_abort_count(st_tx_abort_count));

    // rx_top takes a reset synchronous to clk (it makes its own for clk_bit)
    // It drives thousands of loads: one more register, replicated by synthesis.
    wire rx_rst_s;
    cdc_reset_sync u_rx_rst (.clk(clk), .rst_in(arst), .rst_out(rx_rst_s));
    (* max_fanout = 400 *) reg rx_rst = 1'b1;
    always @(posedge clk) rx_rst <= rx_rst_s;

    rx_top u_rx (
        .clk(clk), .rst(rx_rst), .clk_bd(clk_bit),
        .in_i(rx_i), .in_q(rx_q), .in_valid(rx_valid),
        .hdr_valid(rx_hdr_valid), .hdr_new(rx_hdr_new), .payload_len_bits(rx_hdr_len_bits),
        .mod_scheme(rx_hdr_mod), .fec0_code(rx_hdr_fec0), .fec1_code(rx_hdr_fec1),
        .crc_code(rx_hdr_crc), .dmrs_code(rx_hdr_dmrs),
        .c2_len_bytes(rx_hdr_c2_len), .user_data(rx_hdr_user),
        .out_unit(rx_byte), .out_unit_valid(rx_byte_valid),
        .out_unit_last(rx_byte_last), .out_status(rx_status),
        .out_crc_ok(rx_crc_ok), .out_rs_ok(rx_rs_ok), .frame_done(rx_frame_done),
        .fifo_overflow(st_rx_overflow), .fd_err(st_rx_fd_err),
        .fd_b1_hwm(st_rx_b1_hwm), .fd_b2_hwm(st_rx_b2_hwm),
        .bd_err(st_rx_bd_err), .bd_cb_hwm(st_rx_cb_hwm));
endmodule
