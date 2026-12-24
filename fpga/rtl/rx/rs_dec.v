// ============================================================
// rs_dec.v -- RS(255,223) decoder, shortened codewords (spectracuda rs_m8)
//
// Hardware form of fpga/sim/models/rs_hw_model.py, which is checked against
// spectracuda's ReedSolomonCode on random codewords (same corrections, same
// accept/reject):
//
//   syndromes  S_i = c(alpha^(1+i)), i = 0..31, Horner over the real bytes
//   BM         spectracuda's Berlekamp-Massey (C, B, L, b), with B kept
//              pre-shifted (Bs = x^m B) so no barrel shift is needed
//   Omega      S(x) Lambda(x) mod x^32
//   Chien      j = 0..254: Lambda(alpha^-j) == 0 -> error at full-codeword
//              position 254 - j, i.e. real byte 254 - j - (223 - k)
//   Forney     (fcr = 1) e = Omega(X^-1) / Lambda'(X^-1), X = alpha^j
//   ok         roots == L and L <= 16; on failure the bytes go out
//              uncorrected and cw_ok = 0 (Python raises)
//
// A frame of E coded bytes is split into codewords of min(remaining, 255)
// bytes (full 255-byte blocks, then one shortened block of k + 32).
//
// AREA (v2, 2026-10-10). v1 did BM with ~65 GF multipliers in parallel
// (5,387 LUT, -3.2 ns at 125 MHz). v2 shares EIGHT variable multipliers
// between the BM discrepancy, the BM update, the coefficient d/b and
// Omega. Every lane reads a FIXED register index per group: the
// discrepancy uses a window sw[i] = S[n-i] (shifted once per iteration),
// Omega a window cw[j] = C[k-j] (shifted once per coefficient), so there
// are no wide muxes.
//   BM      32 iterations x (2..5 discrepancy + 2 coef + 1..5 update + 1):
//           round n only visits the terms that can be non-zero (i <= n+1)
//   Omega   32 coefficients x 5 clocks
//   -> ~465 clocks per codeword
//
// TIMING (v3, 2026-12-24, 125 MHz at -1). The lane operands are registered
// (qa / qb), so operand select and multiply + sum are separate clocks; the
// all-zero-syndrome test is two registered steps; a codeword's syndromes
// are stored the clock after its last byte.
//
// FOUR STAGES, four codeword buffers used round robin, so the stages
// overlap: FILL (bytes in, syndromes on the fly, <= 1 byte/clock), BM
// (+ Omega), CHIEN (255 positions + Forney, 3-stage pipeline, corrections
// written into the buffer), OUTPUT (k message bytes, 1/clock, parity
// dropped). Throughput ~1 codeword per ~465 clocks; the budget at 40 Msps
// is ~800 (a maximum frame must clear Viterbi + RS within its air time).
// A codeword with all-zero syndromes skips BM and Chien.
// ============================================================
`timescale 1ns / 1ps

module rs_dec (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,          // frame start; e_bytes valid
    input  wire [13:0] e_bytes,        // coded bytes in the frame
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [7:0]  in_byte,
    output reg         out_valid,
    output reg  [7:0]  out_byte,
    output reg         out_cw_last,    // last message byte of a codeword ...
    output reg         out_cw_ok,      // ... and whether that codeword decoded
    output reg         out_frame_last  // last message byte of the frame
);
    `include "gf256.vh"

    function [7:0] apow(input integer p);          // alpha^p, constant-folded
        integer q; reg [7:0] x;
        begin
            x = 8'd1;
            for (q = 0; q < ((p % 255) + 255) % 255; q = q + 1) x = x[7] ? ((x << 1) ^ 8'h1d) : (x << 1);
            apow = x;
        end
    endfunction
    `include "rs_params.vh"                        // gf_inv(), from the pinned reference

    integer i, l;
    function [1:0] nxt(input [1:0] b); nxt = b + 2'd1; endfunction   // 4 buffers, round robin

    // ================= buffers =================
    reg [7:0] bm0 [0:255];
    reg [7:0] bm1 [0:255];
    reg [7:0] bm2 [0:255];
    reg [7:0] bm3 [0:255];
    reg [1:0]   bst  [0:3];       // 0 free, 1 filled, 2 in Chien, 3 decoded
    reg         bskip[0:3];       // decoded without BM / Chien (no errors)
    reg [255:0] bsyn [0:3];       // syndromes, S_i at [8i +: 8]
    reg [7:0]   blen [0:3];       // codeword length (k + 32)
    reg         bok  [0:3];
    reg         blast[0:3];       // last codeword of its frame
    function [7:0] bread(input [1:0] b, input [7:0] a);
        case (b) 2'd0: bread = bm0[a]; 2'd1: bread = bm1[a]; 2'd2: bread = bm2[a]; default: bread = bm3[a]; endcase
    endfunction

    // ================= FILL =================
    reg [1:0]  fb;
    reg [7:0]  fcnt, flen;
    reg        fact;
    reg [13:0] remain;
    reg [7:0]  fs [0:31];
    assign in_ready = !rst && (remain != 14'd0) && (fact || bst[fb] == 2'd0);
    wire       take    = in_valid && in_ready;
    wire [7:0] waddr   = fact ? fcnt : 8'd0;        // first byte of a codeword at 0
    wire [7:0] cur_len = fact ? flen : ((remain >= 14'd255) ? 8'd255 : remain[7:0]);
    wire       cw_end  = take && ((fact ? fcnt + 8'd1 : 8'd1) == cur_len);
    reg [255:0] spack;
    always @* for (i = 0; i < 32; i = i + 1) spack[8*i +: 8] = gf_mul(fs[i], apow(i + 1)) ^ in_byte;
    // fs holds the finished syndromes for one clock after the last byte
    reg        fdone;
    reg [1:0]  fdb;
    reg [255:0] fsv;
    always @* for (i = 0; i < 32; i = i + 1) fsv[8*i +: 8] = fs[i];
    always @(posedge clk) if (fdone) bsyn[fdb] <= fsv;

    // ================= BM + Omega (8 shared multipliers) =================
    localparam A_IDLE = 4'd0, A_DLT = 4'd1, A_COEF = 4'd2, A_UPD = 4'd3, A_FIN = 4'd4,
               A_OM = 4'd5, A_HAND = 4'd6, A_NZ = 4'd7, A_CHK = 4'd8,
               A_DW = 4'd9, A_CW = 4'd10, A_OW = 4'd11;
    reg [3:0]  ast;
    wire [5:0] an1;                // an + 1
    reg [7:0]  nz;                 // nz[g]: any bit set in S[4g .. 4g+3]
    reg [1:0]  ab;                 // buffer in BM
    reg [7:0]  S  [0:31];
    reg [7:0]  C  [0:32];          // Lambda
    reg [7:0]  Co [0:32];          // C before this iteration's update (B <- T)
    reg [7:0]  Bs [0:32];          // x^m B
    reg [7:0]  sw [0:32];          // sw[i] = S[n - i] (0 when n - i < 0)
    reg [7:0]  cw [0:31];          // cw[j] = C[k - j] (0 when k - j < 0)
    reg [7:0]  Om [0:31];
    reg [7:0]  acc, dd, bb, coef;
    reg [5:0]  aL, an;             // L; iteration n / Omega coefficient k
    reg [2:0]  ag;                 // lane group
    reg [7:0]  ak;                 // message length k of the codeword

    // lane operands by phase; lane l of group g always uses index 8g + l
    // (Omega: groups 1..4 use 8(g-1) + l; group 0 shifts the window)
    reg  [7:0] opa [0:7];
    reg  [7:0] opb [0:7];
    always @* begin
        for (l = 0; l < 8; l = l + 1) begin
            opa[l] = 8'd0; opb[l] = 8'd0;
            case (ast)
            A_DLT:  if (8*ag + l <= 32) begin opa[l] = C[8*ag + l]; opb[l] = sw[8*ag + l]; end
            A_UPD:  if (8*ag + l <= 32) begin opa[l] = coef;        opb[l] = Bs[8*ag + l]; end
            A_OM:   if (ag != 3'd0) begin opa[l] = S[8*(ag - 3'd1) + l]; opb[l] = cw[8*(ag - 3'd1) + l]; end
            A_COEF: if (l == 0)     begin opa[l] = dd;          opb[l] = gf_inv(bb);   end
            default: ;
            endcase
        end
    end
    wire [7:0] prod [0:7];
    genvar gl;
    generate for (gl = 0; gl < 8; gl = gl + 1) begin : g_mul
        reg [7:0] qa, qb;
        always @(posedge clk) begin qa <= opa[gl]; qb <= opb[gl]; end
        assign prod[gl] = gf_mul(qa, qb);
    end endgenerate
    assign an1 = an + 6'd1;
    // what the registered operands belong to: products are used one clock
    // after they were selected
    reg [3:0] qst;
    reg [2:0] qg;
    reg [4:0] qn;
    always @(posedge clk) begin
        if (rst) qst <= A_IDLE; else qst <= ast;
        qg <= ag; qn <= an[4:0];
    end
    wire [7:0] psum = prod[0] ^ prod[1] ^ prod[2] ^ prod[3] ^ prod[4] ^ prod[5] ^ prod[6] ^ prod[7];

    // ================= Chien + Forney (pipelined) =================
    reg        cact;               // Chien running
    reg        cdone;              // last position issued, pipeline draining
    reg [1:0]  cb;                 // buffer in Chien
    reg [7:0]  tl [0:32];          // C_i alpha^(-i j)
    reg [7:0]  tw [0:31];          // Omega_i alpha^(-i j)
    reg [7:0]  xj, dj, ck;
    reg [5:0]  cL, roots;
    reg [7:0]  lam_v, dodd_v, om_v;
    always @* begin
        lam_v = 8'd0; dodd_v = 8'd0; om_v = 8'd0;
        for (i = 0; i <= 32; i = i + 1) begin
            lam_v = lam_v ^ tl[i];
            if (i % 2 == 1) dodd_v = dodd_v ^ tl[i];
        end
        for (i = 0; i < 32; i = i + 1) om_v = om_v ^ tw[i];
    end
    reg        p1_v, p1_hit; reg [7:0] p1_dodd, p1_om, p1_xj, p1_j;
    reg        p2_v;         reg [7:0] p2_dlam, p2_om, p2_j;
    reg        p3_v;         reg [7:0] p3_e;  reg [8:0] p3_pos;
    // real byte index of position j: 254 - j - (223 - k)
    wire [8:0] p2_pos = 9'd254 - {1'b0, p2_j} - (9'd223 - {1'b0, ck});
    wire       p3_fix = p3_v && !p3_pos[8] && (p3_pos < {1'b0, blen[cb]});
    wire [7:0] p3_cur = bread(cb, p3_pos[7:0]);

    // ================= OUTPUT =================
    reg [1:0] ob;
    reg [7:0] ocnt;
    reg       oact;

    // ---- buffer writes: FILL owns fb, CHIEN owns cb (never the same) ----
    always @(posedge clk) begin
        if (take)
            case (fb) 2'd0: bm0[waddr] <= in_byte; 2'd1: bm1[waddr] <= in_byte;
                      2'd2: bm2[waddr] <= in_byte; default: bm3[waddr] <= in_byte; endcase
        if (p3_fix)
            case (cb) 2'd0: bm0[p3_pos[7:0]] <= p3_cur ^ p3_e; 2'd1: bm1[p3_pos[7:0]] <= p3_cur ^ p3_e;
                      2'd2: bm2[p3_pos[7:0]] <= p3_cur ^ p3_e; default: bm3[p3_pos[7:0]] <= p3_cur ^ p3_e; endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            fb <= 2'd0; fact <= 1'b0; fcnt <= 8'd0; flen <= 8'd0; remain <= 14'd0;
            for (i = 0; i < 4; i = i + 1) begin
                bst[i] <= 2'd0; bok[i] <= 1'b0; blast[i] <= 1'b0; bskip[i] <= 1'b0;
            end
            fdone <= 1'b0;
            ast <= A_IDLE; ab <= 2'd0; cact <= 1'b0; cdone <= 1'b0; cb <= 2'd0;
            p1_v <= 1'b0; p2_v <= 1'b0; p3_v <= 1'b0;
            ob <= 2'd0; oact <= 1'b0; ocnt <= 8'd0;
            out_valid <= 1'b0; out_cw_last <= 1'b0; out_cw_ok <= 1'b0; out_frame_last <= 1'b0;
        end else begin
            // -------- FILL --------
            fdone <= 1'b0;
            if (fdone) bst[fdb] <= 2'd1;            // with its syndromes
            if (start) begin
                remain <= e_bytes; fact <= 1'b0;
            end else if (take) begin
                if (!fact) begin
                    fact <= 1'b1; fcnt <= 8'd1; flen <= cur_len;
                    for (i = 0; i < 32; i = i + 1) fs[i] <= in_byte;
                end else begin
                    fcnt <= fcnt + 8'd1;
                    for (i = 0; i < 32; i = i + 1) fs[i] <= spack[8*i +: 8];
                end
                remain <= remain - 14'd1;
                if (cw_end) begin
                    fact <= 1'b0;
                    fdone <= 1'b1; fdb <= fb; blen[fb] <= cur_len; blast[fb] <= (remain == 14'd1);
                    fb <= nxt(fb);
                end
            end

            // -------- BM + Omega --------
            case (ast)
            A_IDLE: if (bst[ab] == 2'd1) begin
                for (i = 0; i < 32; i = i + 1) S[i] <= bsyn[ab][8*i +: 8];
                ast <= A_NZ;
            end
            A_NZ: begin
                for (i = 0; i < 8; i = i + 1) nz[i] <= |{S[4*i], S[4*i+1], S[4*i+2], S[4*i+3]};
                ast <= A_CHK;
            end
            A_CHK: begin
                if (nz == 8'd0) begin
                    // no errors: straight to OUTPUT; Chien steps over it
                    bok[ab] <= 1'b1; bskip[ab] <= 1'b1; bst[ab] <= 2'd3; ab <= nxt(ab);
                    ast <= A_IDLE;
                end else begin
                    for (i = 0; i <= 32; i = i + 1) begin
                        C[i]  <= (i == 0) ? 8'd1 : 8'd0;
                        Bs[i] <= (i == 1) ? 8'd1 : 8'd0;
                        sw[i] <= (i == 0) ? S[0] : 8'd0;
                    end
                    aL <= 6'd0; an <= 6'd0; bb <= 8'd1; ag <= 3'd0; acc <= 8'd0;
                    ak <= blen[ab] - 8'd32;
                    ast <= A_DLT;
                end
            end
            // d = sum_i C_i S_{n-i}, 8 terms per clock; C_i = 0 for i > n
            A_DLT: begin
                if (qst == A_DLT) acc <= acc ^ psum;
                if (ag == {1'b0, an[4:3]}) begin ag <= 3'd0; ast <= A_DW; end
                else ag <= ag + 3'd1;
            end
            A_DW: begin dd <= acc ^ psum; ast <= A_COEF; end
            A_COEF: begin                                        // selects dd, 1/b
                for (i = 0; i <= 32; i = i + 1) Co[i] <= C[i];
                acc <= 8'd0;
                ast <= (dd == 8'd0) ? A_FIN : A_CW;
            end
            A_CW: begin coef <= psum; ast <= A_UPD; end          // d / b (lane 0)
            // C_i ^= (d/b) Bs_i (0 for i > n+1), 8 per clock, written one clock later (the
            // last group while in A_FIN, which does not touch C)
            A_UPD: begin
                if (ag == an1[5:3]) begin ag <= 3'd0; ast <= A_FIN; end
                else ag <= ag + 3'd1;
            end
            A_FIN: begin
                if (dd != 8'd0 && {aL, 1'b0} <= {1'b0, an}) begin
                    aL <= an + 6'd1 - aL; bb <= dd;
                    for (i = 1; i <= 32; i = i + 1) Bs[i] <= Co[i-1];    // B = old C, m = 1
                end else
                    for (i = 1; i <= 32; i = i + 1) Bs[i] <= Bs[i-1];    // m += 1
                Bs[0] <= 8'd0;
                // next iteration's window: sw[0] = S[n+1], sw[i] = old sw[i-1]
                for (i = 1; i <= 32; i = i + 1) sw[i] <= sw[i-1];
                sw[0] <= (an == 6'd31) ? 8'd0 : S[an[4:0] + 5'd1];
                if (an == 6'd31) begin
                    an <= 6'd0; ag <= 3'd0; acc <= 8'd0;
                    for (i = 0; i < 32; i = i + 1) cw[i] <= 8'd0;
                    ast <= A_OM;
                end else begin an <= an + 6'd1; ast <= A_DLT; end
            end
            // Omega_k = sum_{j<=k} S_j C_{k-j}: group 0 shifts the window to
            // cw[j] = C[k-j], groups 1..4 add 8 products each
            A_OM: begin
                if (ag == 3'd0) begin
                    for (i = 1; i < 32; i = i + 1) cw[i] <= cw[i-1];
                    cw[0] <= C[an[4:0]];
                    ag <= 3'd1;
                end else if (ag == 3'd4) begin
                    ag <= 3'd0;
                    if (an == 6'd31) ast <= A_OW;
                    else an <= an + 6'd1;
                end else ag <= ag + 3'd1;
            end
            A_OW: ast <= A_HAND;                     // last sum lands
            // hand over to Chien, in buffer order
            A_HAND: if (!cact && cb == ab) begin
                for (i = 0; i <= 32; i = i + 1) tl[i] <= C[i];
                for (i = 0; i < 32; i = i + 1)  tw[i] <= Om[i];
                cL <= aL; ck <= ak; roots <= 6'd0; xj <= 8'd1; dj <= 8'd0;
                cact <= 1'b1; cdone <= 1'b0;
                bst[ab] <= 2'd2; ab <= nxt(ab); ast <= A_IDLE;
            end
            default: ast <= A_IDLE;
            endcase
            if (qst == A_UPD)
                for (i = 0; i <= 32; i = i + 1)
                    if ((i >> 3) == qg) C[i] <= C[i] ^ prod[i & 7];
            if (qst == A_OM) begin
                if (qg == 3'd1)      acc <= psum;
                else if (qg != 3'd4) acc <= acc ^ psum;
                if (qg == 3'd4)      Om[qn] <= acc ^ psum;
            end

            // -------- CHIEN + Forney --------
            // error-free buffers skipped BM: Chien's pointer steps over them
            if (!cact && bskip[cb]) begin
                bskip[cb] <= 1'b0; cb <= nxt(cb);
            end
            // stage 1: sums at position dj, advance the terms
            p1_v <= 1'b0;
            if (cact && !cdone) begin
                p1_v <= 1'b1; p1_hit <= (lam_v == 8'd0);
                p1_dodd <= dodd_v; p1_om <= om_v; p1_xj <= xj; p1_j <= dj;
                for (i = 0; i <= 32; i = i + 1) tl[i] <= gf_mul(tl[i], apow(255 - i));
                for (i = 0; i < 32; i = i + 1)  tw[i] <= gf_mul(tw[i], apow(255 - i));
                xj <= gf_mul(xj, 8'd2);
                if (dj == 8'd254) cdone <= 1'b1; else dj <= dj + 8'd1;
            end
            // stage 2: Lambda'(X^-1) = (x Lambda'(x)) / x at x = alpha^-j
            p2_v <= p1_v && p1_hit;
            if (p1_v && p1_hit) roots <= roots + 6'd1;
            p2_dlam <= gf_mul(p1_dodd, p1_xj); p2_om <= p1_om; p2_j <= p1_j;
            // stage 3: e = Omega / Lambda'; the write is p3_fix (above)
            p3_v <= p2_v; p3_e <= gf_mul(p2_om, gf_inv(p2_dlam)); p3_pos <= p2_pos;
            if (cact && cdone && !p1_v && !p2_v && !p3_v) begin
                bok[cb] <= (roots == cL) && (cL <= 6'd16);
                bst[cb] <= 2'd3; cb <= nxt(cb); cact <= 1'b0;
            end

            // -------- OUTPUT --------
            out_valid <= 1'b0; out_cw_last <= 1'b0; out_frame_last <= 1'b0;
            if (!oact) begin
                if (bst[ob] == 2'd3) begin oact <= 1'b1; ocnt <= 8'd0; end
            end else begin
                out_valid   <= 1'b1;
                out_byte    <= bread(ob, ocnt);
                out_cw_ok   <= bok[ob];
                if (ocnt == blen[ob] - 8'd33) begin
                    out_cw_last <= 1'b1; out_frame_last <= blast[ob];
                    oact <= 1'b0; bst[ob] <= 2'd0; ob <= nxt(ob);
                end else ocnt <= ocnt + 8'd1;
            end
        end
    end
endmodule
