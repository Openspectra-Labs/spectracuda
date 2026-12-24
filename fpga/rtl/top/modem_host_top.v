// ============================================================
// modem_host_top.v -- AD9361 pins + modem + host packets. Wiring only.
//
// The block the LiteX design (soc/spectra_modem.py) places between the
// radio and the PCIe DMA. clk_bit is the host clock as well (125 MHz).
// modem_rst is asynchronous: hold it until DATA_CLK runs, and assert it
// whenever the DMA is restarted.
// ============================================================
`timescale 1ns / 1ps

module modem_host_top (
    input  wire        clk,                    // 100 MHz
    input  wire        clk_bit,                // 125 MHz
    input  wire        modem_rst,

    // ---- DMA streams (clk_bit) ----
    input  wire        s_valid,
    output wire        s_ready,
    input  wire [63:0] s_data,
    output wire        m_valid,
    input  wire        m_ready,
    output wire [63:0] m_data,
    output wire        m_last,

    // ---- status (clk_bit) ----
    output wire [15:0] st_tx_sent,
    output wire [15:0] st_tx_bad,
    output wire [15:0] st_rx_frames,
    output wire [15:0] st_rx_dropped,
    output wire [15:0] st_flags,               // sticky unless noted, see below

    // ---- AD9361 / AD9364 LVDS pins ----
    input  wire        rfic_rx_clk_p,   rfic_rx_clk_n,
    input  wire        rfic_rx_frame_p, rfic_rx_frame_n,
    input  wire [5:0]  rfic_rx_data_p,  rfic_rx_data_n,
    output wire        rfic_tx_clk_p,   rfic_tx_clk_n,
    output wire        rfic_tx_frame_p, rfic_tx_frame_n,
    output wire [5:0]  rfic_tx_data_p,  rfic_tx_data_n
);
    wire rst;
    cdc_reset_sync u_rst (.clk(clk_bit), .rst_in(modem_rst), .rst_out(rst));

    wire        cv, cr, bv, br, bl, hn, ov, os, crc, rs;
    wire [15:0] clen;
    wire [2:0]  cmod;
    wire [1:0]  cdm, cfq, hdm;
    wire [47:0] cus, hus;
    wire [7:0]  bd, ob, hmod;
    host_tx u_htx (
        .clk(clk_bit), .rst(rst), .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data),
        .cfg_valid(cv), .cfg_ready(cr), .cfg_len_bits(clen), .cfg_mod(cmod), .cfg_dmrs(cdm),
        .cfg_user(cus), .cfg_fseq(cfq), .byte_valid(bv), .byte_ready(br), .byte_data(bd),
        .byte_last(bl), .st_sent(st_tx_sent), .st_bad(st_tx_bad));
    host_rx u_hrx (
        .clk(clk_bit), .rst(rst), .hdr_new(hn), .hdr_mod(hmod[2:0]), .hdr_dmrs(hdm), .hdr_user(hus),
        .byte_valid(ov), .byte_data(ob), .status(os), .crc_ok(crc), .rs_ok(rs),
        .m_valid(m_valid), .m_ready(m_ready), .m_data(m_data), .m_last(m_last),
        .st_frames(st_rx_frames), .st_dropped(st_rx_dropped));

    // Flags from clk pass two flops; those of clk_bit just get delayed too.
    //   0 radio RX overflow  1 radio TX underrun
    //   2 TX bit  3 TX freq  4 TX sequence  5 TX underrun  6 TX clipped  7 TX IFFT
    //   8 RX FIFO overflow  9 RX bit-domain error  [15:10] RX frequency domain
    wire [15:0] f;
    wire [1:0]  bderr;
    assign f[9] = |bderr;
    (* ASYNC_REG = "TRUE" *) reg [15:0] f1, f2;
    always @(posedge clk_bit) begin f1 <= f; f2 <= f1; end
    assign st_flags = f2;

    modem_radio_top u_mr (
        .clk(clk), .clk_bit(clk_bit), .arst(modem_rst),
        .rfic_rx_clk_p(rfic_rx_clk_p), .rfic_rx_clk_n(rfic_rx_clk_n),
        .rfic_rx_frame_p(rfic_rx_frame_p), .rfic_rx_frame_n(rfic_rx_frame_n),
        .rfic_rx_data_p(rfic_rx_data_p), .rfic_rx_data_n(rfic_rx_data_n),
        .rfic_tx_clk_p(rfic_tx_clk_p), .rfic_tx_clk_n(rfic_tx_clk_n),
        .rfic_tx_frame_p(rfic_tx_frame_p), .rfic_tx_frame_n(rfic_tx_frame_n),
        .rfic_tx_data_p(rfic_tx_data_p), .rfic_tx_data_n(rfic_tx_data_n),
        .tx_active(), .st_radio_rx_overflow(f[0]), .st_radio_tx_underrun(f[1]),
        .tx_cfg_valid(cv), .tx_cfg_ready(cr), .tx_cfg_len_bits(clen), .tx_cfg_mod(cmod),
        .tx_cfg_dmrs(cdm), .tx_cfg_user(cus), .tx_cfg_fseq(cfq),
        .tx_byte_valid(bv), .tx_byte_ready(br), .tx_byte(bd), .tx_byte_last(bl), .tx_bit_done(),
        .rx_hdr_valid(), .rx_hdr_new(hn), .rx_hdr_len_bits(), .rx_hdr_mod(hmod), .rx_hdr_fec0(),
        .rx_hdr_fec1(), .rx_hdr_crc(), .rx_hdr_dmrs(hdm), .rx_hdr_c2_len(), .rx_hdr_user(hus),
        .rx_byte(ob), .rx_byte_valid(ov), .rx_byte_last(), .rx_status(os),
        .rx_crc_ok(crc), .rx_rs_ok(rs), .rx_frame_done(),
        .st_tx_bit_error(f[2]), .st_tx_freq_error(f[3]), .st_tx_sequence_error(f[4]),
        .st_tx_underrun(f[5]), .st_tx_clipped(f[6]), .st_tx_ifft_error(f[7]), .st_tx_abort_count(),
        .st_rx_overflow(f[8]), .st_rx_fd_err(f[15:10]), .st_rx_b1_hwm(), .st_rx_b2_hwm(),
        .st_rx_bd_err(bderr), .st_rx_cb_hwm());
endmodule
