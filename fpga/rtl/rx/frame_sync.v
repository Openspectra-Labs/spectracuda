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
// Working in MAGNITUDE rather than magnitude-squared is what makes this
// block small. The squared form needed three 48x48 multiplies, a 96-bit
// dynamic normaliser (leading-one search + barrel shift, because |P|^2
// swings with signal level) and two cross-multiplies -- 31 DSPs and a
// 33 ns path, WNS -22.8 ns. openofdm does exactly this instead
// (sync_short.v:254): a pipelined magnitude, then a threshold built from
// SHIFTS of the energy, compared register-to-register.
//
// sqrt(0.3) = 0.54772, and the CORDIC returns K*|P| with
// K = 1.6468, so the constant folds to K*sqrt(T) = 0.9020, which is
//     1/2 + 1/4 + 1/8 + 1/32 = 0.90625
// three shifts and three adds, 0.5% high. Irrelevant: pure noise scores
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
    parameter integer FRAME_LEN = 1984,  // longest frame, in samples
    parameter integer HEAD_SLOTS = 3,    // training + header symbols before the body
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
    parameter integer STAGES     = 16   // cordic_vec depth for |P|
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
    input  wire                        cfo_loaded,

    // This frame's header result (C1): body length in OFDM symbols (data +
    // DMRS), or a bad header. The replay stops there. Tie to 0 to always
    // replay FRAME_LEN samples.
    input  wire                        cfg_valid,
    input  wire                        cfg_err,
    input  wire [7:0]                  cfg_body_syms
);
    localparam integer HEAD_LEN = `FFT_SIZE + HEAD_SLOTS * `SLOT_LEN;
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

    // ---- magnitude of P, and the energy it is judged against --------
    localparam integer VEC_LAT = STAGES + 1;   // 1 load cycle + STAGES stages

    wire signed [ACC_W+1:0] mag;
    wire                    mag_valid;

    cordic_vec #(.DATA_W(ACC_W), .ANGLE_W(16), .STAGES(STAGES)) u_mag (
        .clk(clk), .rst(rst),
        .in_x(p_re), .in_y(p_im), .in_valid(sc_valid),
        .out_angle(), .out_mag(mag), .out_valid(mag_valid));

    // R and the candidate index have to arrive with the magnitude, so
    // they ride a delay line of the same depth. cordic_vec's pipeline
    // advances EVERY CLOCK (its valid bit just rides along), so this line
    // must too. It used to advance only on sc_valid: identical when a
    // sample arrives every clock, misaligned by the gaps otherwise.
    wire signed [ACC_W-1:0] r_half = r_sum >>> 1;
    reg  signed [ACC_W-1:0] r_pipe   [0:VEC_LAT-1];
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
                r_pipe[k]   <= {ACC_W{1'b0}};
                idx_pipe[k] <= {BUF_W{1'b0}};
                pre_pipe[k] <= {ACC_W{1'b0}};
                pim_pipe[k] <= {ACC_W{1'b0}};
            end
        end else begin
            r_pipe[0]   <= r_half;
            idx_pipe[0] <= cand_idx_now;
            pre_pipe[0] <= p_re;
            pim_pipe[0] <= p_im;
            for (k = 1; k < VEC_LAT; k = k + 1) begin
                r_pipe[k]   <= r_pipe[k-1];
                idx_pipe[k] <= idx_pipe[k-1];
                pre_pipe[k] <= pre_pipe[k-1];
                pim_pipe[k] <= pim_pipe[k-1];
            end
        end
    end

    wire signed [ACC_W-1:0] r_now   = r_pipe[VEC_LAT-1];
    wire        [BUF_W-1:0] cand_idx = idx_pipe[VEC_LAT-1];
    wire signed [ACC_W-1:0] cand_pre = pre_pipe[VEC_LAT-1];
    wire signed [ACC_W-1:0] cand_pim = pim_pipe[VEC_LAT-1];

    // K*sqrt(0.3)*R as shifts: 1/2 + 1/4 + 1/8 + 1/32.
    //
    // EVERY SHIFT IS PARENTHESISED. Verilog binds binary + TIGHTER than
    // >>>, so `r >>> 1 + r >>> 2` parses as `r >>> (1 + r) >>> ...` --
    // a shift by an enormous amount, i.e. zero. That bug survived the
    // functional test: with the threshold stuck at zero every candidate
    // passed, and the argmax on |P| still picked the right peak. It only
    // showed up as unexplained timing loss.
    //
    // REGISTERED, like openofdm's prod_thres (sync_short.v:254), so the
    // compare below is register-to-register instead of dragging three
    // 50-bit adds into the same path as the CORDIC output.
    wire signed [ACC_W+1:0] r_ext = {{2{r_now[ACC_W-1]}}, r_now};
    wire signed [ACC_W+1:0] thresh_c = (r_ext >>> 1) + (r_ext >>> 2)
                                     + (r_ext >>> 3) + (r_ext >>> 5);

    reg  signed [ACC_W+1:0] thresh, mag_q;
    reg                     mag_valid_q;
    reg         [BUF_W-1:0] cand_idx_q;
    reg  signed [ACC_W-1:0] cand_pre_q, cand_pim_q;

    always @(posedge clk) begin
        if (rst) begin
            thresh      <= {(ACC_W+2){1'b0}};
            mag_q       <= {(ACC_W+2){1'b0}};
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
    reg signed [ACC_W+1:0] best_mag;
    wire better = mag_q > best_mag;

    // ---- PEAK SEARCH: runs all the time, also during a replay -----------
    // The next preamble can arrive before the current frame's replay is over
    // (frames may follow each other with no gap), so the search never stops.
    // A confirmed peak waits in `pend` until the replay side takes it, or
    // until a stronger one replaces it; its
    // samples are still in the ring.
    //
    // Same rule as Python's rx_streaming(), which cuts its buffer at the
    // frame's end: once a frame's length is known, candidates before its end
    // are ignored (`skip`). After a bad header there is no length, so
    // whatever has been found since the detection counts: a false detection
    // must not hide a real frame.
    localparam [1:0] S_SEEK = 2'd0, S_WAIT_CFO = 2'd1, S_REPLAY = 2'd2, S_DRAIN = 2'd3;
    reg [1:0] state;

    reg [BUF_W-1:0] best_idx;
    reg signed [ACC_W-1:0] best_pre, best_pim;
    reg             have_best, pend;
    reg [15:0]      since_best;     // candidates seen since the current best
    reg [15:0]      pos;            // last candidate, relative to the frame start
    reg             skip;
    wire            take = (state == S_SEEK) && pend;

    // frame length in samples, once this frame's header has been decoded
    reg             len_seen, len_new;
    reg [15:0]      flen;
    // The next frame may be found a few samples early (start-index jitter):
    // open the search half a lag before the end. A partial preamble cannot
    // win there, see the trailing-edge guard above.
    wire [15:0]     skip_end = flen - 16'(LAG/2);

    always @(posedge clk) begin
        if (rst) begin
            best_mag   <= {(ACC_W+2){1'b0}};
            best_idx   <= {BUF_W{1'b0}};
            best_pre   <= {ACC_W{1'b0}};
            best_pim   <= {ACC_W{1'b0}};
            have_best  <= 1'b0;
            pend       <= 1'b0;
            since_best <= 16'd0;
            pos        <= 16'd0;
            skip       <= 1'b0;
        end else begin
            if (take)             pos <= since_best + 16'(mag_valid_q);
            else if (mag_valid_q) pos <= pos + 1'b1;

            if (len_new && pos < skip_end)    skip <= 1'b1;
            else if (skip && pos >= skip_end) skip <= 1'b0;

            if (take || skip) begin
                have_best  <= 1'b0;
                pend       <= 1'b0;
                best_mag   <= {(ACC_W+2){1'b0}};
                since_best <= 16'd0;
            end else if (mag_valid_q) begin
                // A stronger peak also replaces one already waiting in `pend`.
                // With a steady tone or DC offset, false peaks keep `pend`
                // occupied; holding on to them made the search ignore real
                // preambles (test: sim/run_false_trigger.py).
                if (over_thresh && (!have_best || better)) begin
                    pend       <= 1'b0;
                    best_mag   <= mag_q;
                    best_idx   <= cand_idx_q;
                    best_pre   <= cand_pre_q;
                    best_pim   <= cand_pim_q;
                    have_best  <= 1'b1;
                    since_best <= 16'd0;
                end else if (have_best) begin
                    since_best <= since_best + 1'b1;
                    // Trailing-edge guard: L further candidates with
                    // nothing better means the peak is real and whole.
                    if (since_best == 16'(LAG-1)) pend <= 1'b1;
                end
            end
        end
    end

    // ---- REPLAY ----------------------------------------------------------
    reg [BUF_W-1:0] rd;
    reg [15:0]      replay_cnt;
    reg [8:0]       seg_left;       // samples left in this segment, minus 1
    reg [7:0]       slot_no;        // 0 preamble, then OFDM symbols from 1
    reg [4:0]       drain;

    wire       in_body  = (slot_no > 8'(HEAD_SLOTS));
    wire [7:0] body_no  = slot_no - 8'(HEAD_SLOTS);      // 1 = first body symbol
    // Same decision, on the same symbol boundary, as the phase sequencer in
    // rx_time_domain. If the length comes late it only stops a symbol later.
    wire       body_end = in_body && (cfg_err || (cfg_valid && body_no >= cfg_body_syms));

    always @(posedge clk) begin
        if (rst) begin
            state       <= S_SEEK;
            det_p_re    <= {ACC_W{1'b0}};
            det_p_im    <= {ACC_W{1'b0}};
            rd          <= {BUF_W{1'b0}};
            replay_cnt  <= 16'd0;
            seg_left    <= 9'd0;
            slot_no     <= 8'd0;
            drain       <= 5'd0;
            len_seen    <= 1'b0;
            len_new     <= 1'b0;
            flen        <= 16'd0;
            out_valid   <= 1'b0;
            frame_start <= 1'b0;
            detected    <= 1'b0;
            start_index <= {BUF_W{1'b0}};
        end else begin
            out_valid   <= 1'b0;
            frame_start <= 1'b0;
            detected    <= 1'b0;
            len_new     <= 1'b0;

            // The config inputs belong to this frame only from its body on
            // (before that they can still show the previous frame).
            if (state == S_REPLAY && in_body && cfg_valid && !len_seen) begin
                len_seen <= 1'b1;
                len_new  <= 1'b1;
                flen     <= 16'(HEAD_LEN) + 16'(cfg_body_syms) * 16'(`SLOT_LEN);
            end

            case (state)
            S_SEEK: if (pend) begin
                detected    <= 1'b1;
                start_index <= best_idx;
                det_p_re    <= best_pre;
                det_p_im    <= best_pim;
                rd          <= best_idx;
                replay_cnt  <= 16'd0;
                seg_left    <= 9'(`FFT_SIZE - 1);
                slot_no     <= 8'd0;
                len_seen    <= 1'b0;
                state       <= S_WAIT_CFO;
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
                replay_cnt  <= replay_cnt + 1'b1;
                if (seg_left == 9'd0) begin
                    seg_left <= 9'(`SLOT_LEN - 1);
                    slot_no  <= slot_no + 1'b1;
                end else seg_left <= seg_left - 1'b1;
                // The frame's real end; FRAME_LEN (the longest frame) is only
                // the limit if no header result ever comes.
                if ((seg_left == 9'd0 && body_end) ||
                    replay_cnt == 16'(FRAME_LEN-1)) begin
                    drain <= 5'd31;
                    state <= S_DRAIN;
                end
            end

            // Let the last samples leave cfo_correct (~18 clocks) before a
            // waiting frame reloads the CFO and restarts the phase sequencer.
            S_DRAIN: begin
                drain <= drain - 1'b1;
                if (drain == 5'd0) state <= S_SEEK;
            end
            endcase
        end
    end
endmodule
