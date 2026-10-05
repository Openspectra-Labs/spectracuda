// ============================================================
// llr_weight.v -- per-frame thresholds for the soft channel weight (0 DSP)
//
// spectracuda Ofdm soft_llr_metric="thresh_wq" (pipeline/ofdm.py) weights
// each subcarrier's soft values by 2^k,
//     k = -3 + #{ m in -3..0 : 216 * |H[k]|^2 >= sqrt(2) * sH * 2^m }
//     sH = sum of |H|^2 over the TRAINING estimate's 216 data subcarriers
// (|H[k]|^2 / mean rounded to a power of two in [1/8, 2]).
//
// sH WITHOUT A MULTIPLIER: the header symbol is equalized with exactly that
// training estimate, and mmse_eq already outputs |H|^2 beside every item
// (y_hh). So sH is the sum of y_hh over the first header symbol's 216 data
// items. Then, once per frame, ONE serial shift-add constant multiply:
//     th0  = floor(sH * sqrt(2) / 1728)            (1728 = 8 * 216)
//     th_j = th0 << j,   j = 0..3                  (j = m + 3)
// and per data item (in rx_freq_domain) four comparisons:
//     kcnt = #{ j : |H[k]|^2 >= th_j },   k = kcnt - 3
// since 216 h2 >= sqrt(2) sH 2^m  <=>  h2 >= (sqrt(2) sH / 1728) 2^j.
// Flooring th0 moves a boundary by less than one |H|^2 LSB in ~10^6: a
// boundary-only difference from the float reference.
// sqrt(2)/1728 = 56240750 / 2^36 (26-bit constant, relative error 8e-12).
//
// Valid ~30 clocks after the frame's first header symbol, tagged with its
// frame. FD releases a frame's DATA only when w_valid && w_fseq match. The
// next frame's header reaches the equalizer only after this frame's whole
// body has (B1 is in order), so a data item always sees its own frame's
// thresholds when it leaves the equalizer.
// ============================================================
`timescale 1ns / 1ps
module llr_weight #(
    parameter integer HW = 36                // |H|^2 width (Q24), mmse_eq y_hh
)(
    input  wire                clk,
    input  wire                rst,
    input  wire                s_valid,      // first header symbol item, at the equalizer output
    input  wire [HW-1:0]       s_hh,         // its |H|^2
    input  wire                s_last,       // that symbol's last data item
    input  wire [1:0]          s_fseq,
    output wire [39:0]         th0, th1, th2, th3,
    output reg                 w_valid,
    output reg  [1:0]          w_fseq
);
    localparam [25:0] C36 = 26'd56240750;           // sqrt(2) / 1728 in Q36

    reg [44:0] acc, sh;        // running sum / the frame's sH
    reg [25:0] mb;             // constant, shifted out LSB first
    reg [70:0] mp;             // sH * C36
    reg [4:0]  mi;
    reg        run;
    reg [1:0]  fq;
    reg [36:0] t0;             // floor(sH * C36 >> 36) <= 2^45 * 8.2e-4 < 2^35

    assign th0 = {3'd0, t0};
    assign th1 = {2'd0, t0, 1'b0};
    assign th2 = {1'd0, t0, 2'b0};
    assign th3 = {t0, 3'b0};

    always @(posedge clk) begin
        if (rst) begin
            acc <= 45'd0; run <= 1'b0; w_valid <= 1'b0; w_fseq <= 2'd0; t0 <= 37'd0; mi <= 5'd0;
        end else begin
            if (s_valid) acc <= s_last ? 45'd0 : acc + {{(45-HW){1'b0}}, s_hh};
            if (s_valid && s_last) begin
                sh <= acc + {{(45-HW){1'b0}}, s_hh};
                mb <= C36; mp <= 71'd0; mi <= 5'd0; fq <= s_fseq;
                run <= 1'b1; w_valid <= 1'b0;          // this frame's thresholds not ready yet
            end else if (run) begin
                // mp += sH << i for each set bit i of the constant (26 clocks)
                if (mb[0]) mp <= mp + ({26'd0, sh} << mi);
                mb <= mb >> 1; mi <= mi + 1'b1;
                if (mi == 5'd25) run <= 1'b0;
            end else if (!w_valid && mi == 5'd26) begin
                t0 <= 37'(mp >> 36);
                w_valid <= 1'b1; w_fseq <= fq;
            end
        end
    end
endmodule
