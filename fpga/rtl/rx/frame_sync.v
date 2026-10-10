// ============================================================
// frame_sync.v -- frame detection and sample replay
//
// The piece that turns sc_sync's per-candidate P/R stream into "a frame
// starts HERE, and here are its samples from the start".
//
// Models spectracuda's rx_streaming() SEEKING state
// (pipeline/ofdm.py:1395), not the batch rx_process() path: batch mode
// is a plain argmax over a whole captured buffer, which a streaming
// receiver cannot do.
//
// NO DIVIDER AND NO SQUARING. The metric is |P|^2/R^2 and the decisions
// on it are a threshold and an argmax -- both orderings, and ordering
// survives a monotonic map, so
//
//     |P|^2 / R^2 > T      <=>      |P| > sqrt(T) * R
//
// Implemented as |P|^2 > 0.3027 R^2 on the top 25 bits of P and R (fixed
// shift, see the |P|^2 block): 6 DSPs. (History: a full 48-bit squared
// form with a dynamic normaliser cost 31 DSPs and missed timing by 22.8
// ns; a 16-stage magnitude CORDIC then cost 1,644 LUT. The threshold ratio
// is unchanged from the CORDIC version: 1/2 + 1/4 + 1/8 + 1/32 = 0.90625
// over its gain K = 1.6468 is 0.5503, i.e. 0.3028 squared.) Irrelevant: pure noise scores
// <= 0.21 on this metric and real signal >= 0.74 (Ofdm's own
// DEFAULT_SYNC_THRESHOLD note), so the 0.3 decision sits in a wide gap.
//
// TRAILING-EDGE GUARD -- this is load-bearing, not caution.
// ofdm.py:1420 records the measurement: a preamble only PARTIALLY in the
// buffer (k of fft_size samples, k > L) already scores (2(k-L)/k)^2 at
// the last candidate offset -- 0.44 at 3/4 present, 0.73 at 7/8, both
// over the 0.3 threshold -- with a start_index that is (fft_size - k)
// samples EARLY. Early by more than the CP means ISI and a failed
// decode: up to ~30% of alignments lost at chunk=64. A partial preamble
// can never out-score the full one, so a detection is not accepted until
// L further candidates have been seen past the current best. Costs L
// samples of latency, which is free -- the header needs more than that
// anyway.
// ============================================================
`timescale 1ns / 1ps
`include "ofdm_params.vh"

module frame_sync #(
    parameter integer SAMPLE_W = 16,
    parameter integer ACC_W    = 48,
    parameter integer BUF_W    = 12,   // ring buffer depth = 2**BUF_W samples
    parameter integer FRAME_LEN = 1984,
    // Threshold as a ratio, default 0.3 = 3/10 (DEFAULT_SYNC_THRESHOLD).
    parameter integer THRESH_NUM = 3,
    parameter integer THRESH_DEN = 10,
    // sc_sync_rtl is a 4-stage pipeline (s0 fetch / s0b re-register /
    // s1 multiply / s2 accumulate), so its out_valid for candidate d lands
    // 4 cycles after the sample that completes d. (3 before s0b was added
    // for 100 MHz timing.) Without this the replay starts
    // 3 samples late -- measured, not assumed: it showed up as a
    // start_index of 203 against Python's 200.
    parameter integer SC_LATENCY = 4,
    parameter integer STAGES     = 16   // unused (was the |P| CORDIC depth)
)(
    input  wire                        clk,
    input  wire                        rst,

    // Raw sample stream (same stream sc_sync is fed).
    input  wire signed [SAMPLE_W-1:0]  in_i,
    input  wire signed [SAMPLE_W-1:0]  in_q,
    input  wire                        in_valid,

    // sc_sync's per-candidate output. Candidate d corresponds to the
    // sample written 2*LAG cycles earlier.
    input  wire signed [ACC_W-1:0]     p_re,
    input  wire signed [ACC_W-1:0]     p_im,
    input  wire signed [ACC_W-1:0]     r_sum,
    input  wire                        sc_valid,

    output reg  signed [SAMPLE_W-1:0]  out_i,
    output reg  signed [SAMPLE_W-1:0]  out_q,
    output reg                         out_valid,
    output reg                         frame_start,   // with the first sample
    output reg                         detected,      // pulses on acceptance
    output reg  [BUF_W-1:0]            start_index,
    // P of the ACCEPTED candidate (start_index), valid with `detected`.
    // This is the P Python's CFO estimate uses (cfo/_numba_schmidl_cox.py:
    // _estimate_row at d = start_index) -- not whatever sc_sync happens
    // to be emitting on the clock detection is declared, which depended
    // on the input rate.
    output reg  signed [ACC_W-1:0]     det_p_re,
    output reg  signed [ACC_W-1:0]     det_p_im,
    // Pulse: this frame's CFO correction is loaded. Replay waits for it,
    // so the correction's phase origin is the frame's first sample at
    // any input rate.
    input  wire                        cfo_loaded
);
    localparam integer LAG   = `SC_LAG;          // fft_size/2
    localparam integer DEPTH = 1 << BUF_W;

    // ---- sample ring ----------------------------------------------------
    reg signed [SAMPLE_W-1:0] buf_i [0:DEPTH-1];
    reg signed [SAMPLE_W-1:0] buf_q [0:DEPTH-1];
    reg [BUF_W-1:0] wr;

    always @(posedge clk) begin
        if (rst) wr <= {BUF_W{1'b0}};
        else if (in_valid) begin
            buf_i[wr] <= in_i;
            buf_q[wr] <= in_q;
            wr        <= wr + 1'b1;
        end
    end

    // ---- |P|^2, and the energy it is judged against ----------------
    // Was a 16-stage vectoring CORDIC for |P| (1,644 LUT). Python's rule is
    // argmax(|P|^2 / R^2); argmax |P|^2 picks the same candidate as argmax
    // |P|, so squares on DSPs do it exactly, no CORDIC rounding.
    // FIXED SHIFT, NO NORMALISER: |P| <= 128 * 2^15 * 2^15 * sqrt(2) <
    // 2^37.5 (R likewise), so >> 14 always fits 25 bits signed (it never
    // saturates, even at full scale), and a signal 30 dB below full scale
    // still has ~13 significant bits -- plenty for picking the peak. (An
    // earlier squared version normalised dynamically: 31 DSPs, -22.8 ns.)
    // 6 DSPs, three registered stages.
    localparam integer VEC_LAT = 3;
    localparam integer SQ_SH   = 14;
    localparam integer MW      = 51;           // |P|^2 / threshold width
    function signed [24:0] sat25(input signed [ACC_W-1:0] x);
        reg signed [ACC_W-1:0] y;
        begin
            y = x >>> SQ_SH;
            if (y > 25'sd16777215)       sat25 = 25'sd16777215;
            else if (y < -25'sd16777215) sat25 = -25'sd16777215;
            else                         sat25 = y[24:0];
        end
    endfunction
    reg signed [24:0] s0_pr, s0_pi, s0_rh;
    reg               s0_v, s1_v, s2_v;
    reg        [49:0] s1_pp, s1_ii, s1_rr;
    reg        [MW-1:0] s2_mag, s2_thr;
    always @(posedge clk) begin
        if (rst) begin
            s0_v <= 1'b0; s1_v <= 1'b0; s2_v <= 1'b0;
        end else begin
            s0_v <= sc_valid; s1_v <= s0_v; s2_v <= s1_v;
        end
        s0_pr <= sat25(p_re); s0_pi <= sat25(p_im); s0_rh <= sat25(r_sum >>> 1);
        s1_pp <= s0_pr * s0_pr; s1_ii <= s0_pi * s0_pi; s1_rr <= s0_rh * s0_rh;
        s2_mag <= {1'b0, s1_pp} + {1'b0, s1_ii};
        // (K sqrt(0.3))^2 / K^2 as before, squared: 0.3027 R^2
        //   = 1/4 + 1/32 + 1/64 + 1/256 + 1/512
        s2_thr <= {1'b0, s1_rr >> 2} + {1'b0, s1_rr >> 5} + {1'b0, s1_rr >> 6}
                + {1'b0, s1_rr >> 8} + {1'b0, s1_rr >> 9};
    end
    wire [MW-1:0] mag       = s2_mag;
    wire          mag_valid = s2_v;

    // The candidate index and P have to arrive with |P|^2, so they ride a
    // delay line of the same depth. The squares pipeline advances EVERY
    // CLOCK (its valid bit just rides along), so this line must too. It used to advance only on sc_valid: identical when a
    // sample arrives every clock, misaligned by the gaps otherwise.
    reg         [BUF_W-1:0] idx_pipe [0:VEC_LAT-1];
    reg  signed [ACC_W-1:0] pre_pipe [0:VEC_LAT-1];
    reg  signed [ACC_W-1:0] pim_pipe [0:VEC_LAT-1];

    // Candidate d's first sample sits 2*LAG writes back from where `wr`
    // stood when sc_sync took the sample in.
    //
    // RATE-INDEPENDENT. sc_sync's pipeline is SC_LATENCY *clocks* deep
    // and runs every clock. The old form, `wr - (2*LAG + SC_LATENCY)`,
    // subtracted those clocks as if they were samples -- true only when
    // a sample arrives every clock. Delaying `wr` itself by SC_LATENCY
    // clocks gives the pointer as it was when the sample entered, at any
    // input rate, and is the identical value at 1 sample/clock.
    reg [BUF_W-1:0] wr_d [0:SC_LATENCY-1];
    integer j;
    always @(posedge clk) begin
        if (rst) begin
            for (j = 0; j < SC_LATENCY; j = j + 1) wr_d[j] <= {BUF_W{1'b0}};
        end else begin
            wr_d[0] <= wr;
            for (j = 1; j < SC_LATENCY; j = j + 1) wr_d[j] <= wr_d[j-1];
        end
    end
    wire [BUF_W-1:0] cand_idx_now = wr_d[SC_LATENCY-1] - BUF_W'(2*LAG);

    integer k;
    always @(posedge clk) begin
        if (rst) begin
            for (k = 0; k < VEC_LAT; k = k + 1) begin
                idx_pipe[k] <= {BUF_W{1'b0}};
                pre_pipe[k] <= {ACC_W{1'b0}};
                pim_pipe[k] <= {ACC_W{1'b0}};
            end
        end else begin
            idx_pipe[0] <= cand_idx_now;
            pre_pipe[0] <= p_re;
            pim_pipe[0] <= p_im;
            for (k = 1; k < VEC_LAT; k = k + 1) begin
                idx_pipe[k] <= idx_pipe[k-1];
                pre_pipe[k] <= pre_pipe[k-1];
                pim_pipe[k] <= pim_pipe[k-1];
            end
        end
    end

    wire        [BUF_W-1:0] cand_idx = idx_pipe[VEC_LAT-1];
    wire signed [ACC_W-1:0] cand_pre = pre_pipe[VEC_LAT-1];
    wire signed [ACC_W-1:0] cand_pim = pim_pipe[VEC_LAT-1];

    // Threshold |P|^2 > 0.3027 R^2 (from the |P|^2 pipeline above): the
    // same ratio the CORDIC version used (|P| > 0.5503 R once its gain K is
    // taken out). REGISTERED, like openofdm's prod_thres (sync_short.v:254),
    // so the compare below is register-to-register.
    wire [MW-1:0] thresh_c = s2_thr;

    reg  [MW-1:0] thresh, mag_q;
    reg                     mag_valid_q;
    reg         [BUF_W-1:0] cand_idx_q;
    reg  signed [ACC_W-1:0] cand_pre_q, cand_pim_q;

    always @(posedge clk) begin
        if (rst) begin
            thresh      <= {MW{1'b0}};
            mag_q       <= {MW{1'b0}};
            mag_valid_q <= 1'b0;
            cand_idx_q  <= {BUF_W{1'b0}};
            cand_pre_q  <= {ACC_W{1'b0}};
            cand_pim_q  <= {ACC_W{1'b0}};
        end else begin
            thresh      <= thresh_c;
            mag_q       <= mag;
            mag_valid_q <= mag_valid;
            cand_idx_q  <= cand_idx;
            cand_pre_q  <= cand_pre;
            cand_pim_q  <= cand_pim;
        end
    end

    wire over_thresh = mag_valid_q && (mag_q > thresh);

    // Argmax on |P| alone. R is the received energy over a 2L window and
    // is essentially flat across the preamble, so argmax(|P|/R) and
    // argmax(|P|) pick the same candidate there -- VALIDATED against
    // Python's start_index on the real frames rather than assumed. It
    // removes the last two multiplies.
    wire better = mag_q > best_mag;

    // ---- SEEKING / REPLAY ------------------------------------------------
    localparam [1:0] S_SEEK = 2'd0, S_WAIT_CFO = 2'd1, S_REPLAY = 2'd2;
    reg [1:0] state;

    reg        [MW-1:0]    best_mag;
    reg [BUF_W-1:0] best_idx;
    reg signed [ACC_W-1:0] best_pre, best_pim;
    reg             have_best;
    reg [BUF_W-1:0] since_best;     // candidates seen since the current best
    reg [BUF_W-1:0] rd;
    reg [15:0]      replay_cnt;

    always @(posedge clk) begin
        if (rst) begin
            state       <= S_SEEK;
            best_mag    <= {MW{1'b0}};
            best_idx    <= {BUF_W{1'b0}};
            best_pre    <= {ACC_W{1'b0}};
            best_pim    <= {ACC_W{1'b0}};
            det_p_re    <= {ACC_W{1'b0}};
            det_p_im    <= {ACC_W{1'b0}};
            have_best   <= 1'b0;
            since_best  <= {BUF_W{1'b0}};
            rd          <= {BUF_W{1'b0}};
            replay_cnt  <= 16'd0;
            out_valid   <= 1'b0;
            frame_start <= 1'b0;
            detected    <= 1'b0;
            start_index <= {BUF_W{1'b0}};
        end else begin
            out_valid   <= 1'b0;
            frame_start <= 1'b0;
            detected    <= 1'b0;

            case (state)
            S_SEEK: begin
                if (mag_valid_q) begin
                    if (over_thresh && (!have_best || better)) begin
                        best_mag   <= mag_q;
                        best_idx   <= cand_idx_q;
                        best_pre   <= cand_pre_q;
                        best_pim   <= cand_pim_q;
                        have_best  <= 1'b1;
                        since_best <= {BUF_W{1'b0}};
                    end else if (have_best) begin
                        since_best <= since_best + 1'b1;
                        // Trailing-edge guard: L further candidates with
                        // nothing better means the peak is real and whole.
                        if (since_best == BUF_W'(LAG-1)) begin
                            detected    <= 1'b1;
                            start_index <= best_idx;
                            det_p_re    <= best_pre;
                            det_p_im    <= best_pim;
                            rd          <= best_idx;
                            replay_cnt  <= 16'd0;
                            state       <= S_WAIT_CFO;
                        end
                    end
                end
            end

            // Hold the replay until this frame's CFO correction is loaded,
            // so cfo_correct's phase origin is the frame's first sample.
            // ~20 clocks; the ring keeps filling meanwhile.
            S_WAIT_CFO: if (cfo_loaded) state <= S_REPLAY;

            // Replay a sample only once it has been WRITTEN (rd != wr).
            // With a sample every clock the reader trails the writer by
            // the detection delay and this is always true, so nothing
            // changes. At any slower input rate the reader catches up and
            // then follows the writer one sample at a time -- previously
            // it ran on at one per clock and replayed empty slots.
            S_REPLAY: if (rd != wr) begin
                out_i       <= buf_i[rd];
                out_q       <= buf_q[rd];
                out_valid   <= 1'b1;
                frame_start <= (replay_cnt == 16'd0);
                rd          <= rd + 1'b1;
                if (replay_cnt == 16'(FRAME_LEN-1)) begin
                    have_best  <= 1'b0;
                    best_mag   <= {MW{1'b0}};
                    since_best <= {BUF_W{1'b0}};
                    state      <= S_SEEK;
                end else begin
                    replay_cnt <= replay_cnt + 1'b1;
                end
            end
            default: state <= S_SEEK;
            endcase
        end
    end
endmodule
