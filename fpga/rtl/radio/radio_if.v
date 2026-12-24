// ============================================================
// radio_if.v -- AD9361 pins <-> the modem's IQ sample ports
//
//   RX: ad9361_phy -> 16-deep async FIFO -> rx_i/rx_q/rx_valid (clk)
//   TX: tx_ce -> modem -> 16-deep async FIFO -> ad9361_phy
//
// The radio's clock sets the pace of both directions. TX is demand driven:
// tx_ce asks the modem for a sample whenever the FIFO has room, so on
// average exactly one per radio sample. tx_ce is never high on two clocks
// in a row: a sample asked for on clock t is in the FIFO by t+2, so
// "not full" is always up to date when it is tested.
//
// Scaling: 12-bit radio samples are the top 12 bits of the modem's 16-bit
// ones. RX shifts left by 4; TX rounds to nearest and saturates.
//
// arst: hold until DATA_CLK is running (chip configured), then release.
// ============================================================
`timescale 1ns / 1ps

module radio_if (
    input  wire               clk,
    input  wire               arst,

    // ---- modem side (clk) ----
    output wire signed [15:0] rx_i,
    output wire signed [15:0] rx_q,
    output wire               rx_valid,
    output wire               tx_ce,
    input  wire signed [15:0] tx_i,
    input  wire signed [15:0] tx_q,
    input  wire               tx_valid,       // one clock after tx_ce

    // ---- status (clk), sticky until arst ----
    output wire               st_rx_overflow, // a received sample was lost
    output wire               st_tx_underrun, // the radio got a zero instead

    // ---- AD9361 pins ----
    input  wire               rx_clk_p,   rx_clk_n,
    input  wire               rx_frame_p, rx_frame_n,
    input  wire [5:0]         rx_data_p,  rx_data_n,
    output wire               tx_clk_p,   tx_clk_n,
    output wire               tx_frame_p, tx_frame_n,
    output wire [5:0]         tx_data_p,  tx_data_n
);
    wire        rfic_clk, rst, rfic_rst;
    cdc_reset_sync u_rst      (.clk(clk),      .rst_in(arst), .rst_out(rst));
    cdc_reset_sync u_rfic_rst (.clk(rfic_clk), .rst_in(arst), .rst_out(rfic_rst));

    wire [11:0] p_rx_i, p_rx_q, p_tx_i, p_tx_q;
    wire        p_rx_valid, p_tx_ready;
    ad9361_phy u_phy (
        .rx_clk_p(rx_clk_p), .rx_clk_n(rx_clk_n), .rx_frame_p(rx_frame_p), .rx_frame_n(rx_frame_n),
        .rx_data_p(rx_data_p), .rx_data_n(rx_data_n),
        .tx_clk_p(tx_clk_p), .tx_clk_n(tx_clk_n), .tx_frame_p(tx_frame_p), .tx_frame_n(tx_frame_n),
        .tx_data_p(tx_data_p), .tx_data_n(tx_data_n),
        .rfic_clk(rfic_clk), .rx_i(p_rx_i), .rx_q(p_rx_q), .rx_valid(p_rx_valid),
        .tx_i(p_tx_i), .tx_q(p_tx_q), .tx_ready(p_tx_ready));

    // ---- RX ----
    wire        rxf_ready;
    wire [23:0] rxf_data;
    cdc_async_fifo #(.WIDTH(24), .DEPTH(16)) u_rx_fifo (
        .wclk(rfic_clk), .wrst(rfic_rst), .w_valid(p_rx_valid), .w_ready(rxf_ready),
        .w_data({p_rx_i, p_rx_q}),
        .rclk(clk), .rrst(rst), .r_valid(rx_valid), .r_ready(1'b1), .r_data(rxf_data));
    assign rx_i = {rxf_data[23:12], 4'd0};
    assign rx_q = {rxf_data[11:0],  4'd0};

    // ---- TX ----
    function [11:0] to12(input signed [15:0] x);      // round, saturate
        to12 = (x[15:4] == 12'h7ff) ? 12'h7ff : x[15:4] + {11'd0, x[3]};
    endfunction
    wire        txf_ready, txf_valid;
    wire [23:0] txf_data;
    reg         ce_d;
    assign tx_ce = txf_ready && !ce_d && !rst;
    always @(posedge clk) ce_d <= tx_ce;
    cdc_async_fifo #(.WIDTH(24), .DEPTH(16)) u_tx_fifo (
        .wclk(clk), .wrst(rst), .w_valid(tx_valid), .w_ready(txf_ready),
        .w_data({to12(tx_i), to12(tx_q)}),
        .rclk(rfic_clk), .rrst(rfic_rst), .r_valid(txf_valid), .r_ready(p_tx_ready),
        .r_data(txf_data));
    assign {p_tx_i, p_tx_q} = txf_valid ? txf_data : 24'd0;

    // ---- status ----
    reg rx_lost, tx_empty, tx_started;                // rfic_clk
    always @(posedge rfic_clk) begin
        if (rfic_rst) begin
            rx_lost <= 1'b0; tx_empty <= 1'b0; tx_started <= 1'b0;
        end else begin
            if (p_rx_valid && !rxf_ready) rx_lost <= 1'b1;
            if (txf_valid) tx_started <= 1'b1;
            if (p_tx_ready && !txf_valid && tx_started) tx_empty <= 1'b1;
        end
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] lost_s, empty_s;
    always @(posedge clk) begin
        lost_s <= {lost_s[0], rx_lost}; empty_s <= {empty_s[0], tx_empty};
    end
    assign st_rx_overflow = lost_s[1];
    assign st_tx_underrun = empty_s[1];
endmodule
