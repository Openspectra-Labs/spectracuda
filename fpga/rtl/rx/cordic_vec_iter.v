// ============================================================
// cordic_vec_iter.v -- vectoring CORDIC, ONE stage reused STAGES times
//
// Same arithmetic as cordic_vec.v, stage for stage (fold into the right
// half plane, then y -> 0 with arithmetic shifts by i and the same atan
// table), so angle and magnitude are bit-identical to it. For a caller
// that needs one vector at a time: pilot_cpe asks once per OFDM symbol, so
// a 16-stage pipeline (~967 LUT) sat idle almost all the time.
//
// Latency is the same as cordic_vec: in_valid -> out_valid = STAGES + 1
// clocks. out_angle / out_mag are valid with out_valid (and held after).
// in_valid while busy is ignored -- the caller must not do that (pilot_cpe
// waits for out_valid before the next symbol's vector).
// ============================================================
`timescale 1ns / 1ps
`include "generated/cordic_table.vh"

module cordic_vec_iter #(
    parameter integer DATA_W  = 20,
    parameter integer ANGLE_W = 16,
    parameter integer STAGES  = 16
)(
    input  wire                      clk,
    input  wire                      rst,
    input  wire signed [DATA_W-1:0]  in_x,
    input  wire signed [DATA_W-1:0]  in_y,
    input  wire                      in_valid,
    output wire signed [ANGLE_W-1:0] out_angle,
    output wire signed [DATA_W+1:0]  out_mag,     // K * |v|, K ~= 1.6468
    output reg                       out_valid
);
    localparam integer W = DATA_W + 2;            // as cordic_vec

    reg signed [ANGLE_W-1:0] atan_lut [0:STAGES-1];
    initial begin
        `CORDIC_ATAN_INIT
    end

    reg signed [W-1:0]       x, y;
    reg signed [ANGLE_W-1:0] z;
    reg [$clog2(STAGES+1)-1:0] i;
    reg                      busy, fin;

    /* verilator lint_off WIDTHEXPAND */
    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; fin <= 1'b0; out_valid <= 1'b0; i <= 0;
            x <= {W{1'b0}}; y <= {W{1'b0}}; z <= {ANGLE_W{1'b0}};
        end else begin
            out_valid <= fin;            // one clock after the last stage: same latency as cordic_vec
            fin <= 1'b0;
            if (!busy) begin
                if (in_valid) begin
                    // stage 0: fold into the right half plane
                    if (in_x >= 0) begin
                        x <= in_x;  y <= in_y;  z <= {ANGLE_W{1'b0}};
                    end else begin
                        x <= -in_x; y <= -in_y; z <= {1'b1, {(ANGLE_W-1){1'b0}}};
                    end
                    i <= 0; busy <= 1'b1;
                end
            end else begin
                // stage i: drive y to zero, accumulate the angle
                if (y >= 0) begin
                    x <= x + (y >>> i);
                    y <= y - (x >>> i);
                    z <= z + atan_lut[i];
                end else begin
                    x <= x - (y >>> i);
                    y <= y + (x >>> i);
                    z <= z - atan_lut[i];
                end
                if (i == STAGES - 1) begin busy <= 1'b0; fin <= 1'b1; end
                else i <= i + 1'b1;
            end
        end
    end
    /* verilator lint_on WIDTHEXPAND */

    assign out_angle = z;
    assign out_mag   = x;
endmodule
