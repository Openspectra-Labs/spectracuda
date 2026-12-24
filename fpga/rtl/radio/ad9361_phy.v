// ============================================================
// ad9361_phy.v -- AD9361 / AD9364 LVDS sample interface, 1R1T only
//
// Pin protocol as in LiteX-M2SDR's gateware/ad9361/phy.py (the IQ streamer),
//   Copyright (c) 2024-2026 Enjoy-Digital, SPDX: BSD-2-Clause
// cut down to 1R1T. The chip must be set to dual-port full-duplex LVDS DDR,
// 1R1T: DATA_CLK = 2 x sample rate (80 MHz at 40 MSPS), one sample per two
// clocks:
//            clock 0 (FRAME = 1)      clock 1 (FRAME = 0)
//   rising   I[11:6]                  I[5:0]
//   falling  Q[11:6]                  Q[5:0]
// Clock-to-data phase is set by the delay registers inside the chip (tuned
// by the host software); there is no phase adjustment here.
//
// Everything runs on rfic_clk = DATA_CLK, which only exists once the chip
// has been configured.
// ============================================================
`timescale 1ns / 1ps

module ad9361_phy (
    // ---- pins ----
    input  wire        rx_clk_p,   rx_clk_n,
    input  wire        rx_frame_p, rx_frame_n,
    input  wire [5:0]  rx_data_p,  rx_data_n,
    output wire        tx_clk_p,   tx_clk_n,
    output wire        tx_frame_p, tx_frame_n,
    output wire [5:0]  tx_data_p,  tx_data_n,

    // ---- samples (rfic_clk) ----
    output wire        rfic_clk,
    output reg  [11:0] rx_i,
    output reg  [11:0] rx_q,
    output reg         rx_valid,
    input  wire [11:0] tx_i,       // taken in the clock tx_ready is high
    input  wire [11:0] tx_q,
    output wire        tx_ready
);
    // ---- clock ----
    wire rx_clk_ibuf;
    IBUFDS u_clk_ibuf (.I(rx_clk_p), .IB(rx_clk_n), .O(rx_clk_ibuf));
    BUFG   u_clk_bufg (.I(rx_clk_ibuf), .O(rfic_clk));

    // ---- RX ----
    wire       frame_pin, frame;
    wire [5:0] data_pin, half_i, half_q;
    IBUFDS u_frame_ibuf (.I(rx_frame_p), .IB(rx_frame_n), .O(frame_pin));
    IDDR #(.DDR_CLK_EDGE("SAME_EDGE_PIPELINED")) u_frame_iddr (
        .C(rfic_clk), .CE(1'b1), .S(1'b0), .R(1'b0), .D(frame_pin), .Q1(frame), .Q2());
    genvar g;
    generate for (g = 0; g < 6; g = g + 1) begin : g_rx
        IBUFDS u_ibuf (.I(rx_data_p[g]), .IB(rx_data_n[g]), .O(data_pin[g]));
        IDDR #(.DDR_CLK_EDGE("SAME_EDGE_PIPELINED")) u_iddr (
            .C(rfic_clk), .CE(1'b1), .S(1'b0), .R(1'b0), .D(data_pin[g]),
            .Q1(half_i[g]), .Q2(half_q[g]));
    end endgenerate

    // The frame signal itself marks the two halves, so there is no counter
    // to align: a sample is complete on the low clock after a high one.
    reg       have_msb = 1'b0;
    reg [5:0] msb_i, msb_q;
    initial rx_valid = 1'b0;
    always @(posedge rfic_clk) begin
        have_msb <= frame;
        rx_valid <= have_msb && !frame;
        if (frame) begin msb_i <= half_i; msb_q <= half_q; end
        else begin rx_i <= {msb_i, half_i}; rx_q <= {msb_q, half_q}; end
    end

    // ---- TX ----
    reg        lsb = 1'b0;             // second half of the sample
    reg [11:0] cur_i = 12'd0, cur_q = 12'd0;
    assign tx_ready = lsb;
    always @(posedge rfic_clk) begin
        lsb <= !lsb;
        if (lsb) begin cur_i <= tx_i; cur_q <= tx_q; end
    end
    wire [5:0] out_i = lsb ? cur_i[5:0] : cur_i[11:6];
    wire [5:0] out_q = lsb ? cur_q[5:0] : cur_q[11:6];

    wire       clk_o, frame_o;
    wire [5:0] data_o;
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) u_clk_oddr (
        .C(rfic_clk), .CE(1'b1), .S(1'b0), .R(1'b0), .D1(1'b1), .D2(1'b0), .Q(clk_o));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) u_frame_oddr (
        .C(rfic_clk), .CE(1'b1), .S(1'b0), .R(1'b0), .D1(!lsb), .D2(!lsb), .Q(frame_o));
    OBUFDS u_clk_obuf   (.I(clk_o),   .O(tx_clk_p),   .OB(tx_clk_n));
    OBUFDS u_frame_obuf (.I(frame_o), .O(tx_frame_p), .OB(tx_frame_n));
    generate for (g = 0; g < 6; g = g + 1) begin : g_tx
        ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) u_oddr (
            .C(rfic_clk), .CE(1'b1), .S(1'b0), .R(1'b0),
            .D1(out_i[g]), .D2(out_q[g]), .Q(data_o[g]));
        OBUFDS u_obuf (.I(data_o[g]), .O(tx_data_p[g]), .OB(tx_data_n[g]));
    end endgenerate
endmodule
