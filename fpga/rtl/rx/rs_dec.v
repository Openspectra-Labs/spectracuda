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
// THREE STAGES, three codeword buffers used round robin, so the stages
// overlap: FILL (bytes in, syndromes on the fly, <= 1 byte/clock), DECODE
// (BM 2 clocks x 32, Omega 32, Chien 255 -> ~350 clocks, corrections
// written into the buffer), OUTPUT (k message bytes, 1/clock, parity
// dropped). in_ready is low only when FILL has no free buffer.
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
    function [7:0] ginv(input [7:0] a); ginv = gf_inv(a); endfunction

    integer i;

    // ================= buffers =================
    reg [7:0] bm0 [0:255];
    reg [7:0] bm1 [0:255];
    reg [7:0] bm2 [0:255];
    reg [1:0] bst [0:2];          // 0 free, 1 filled, 2 decoded
    reg [255:0] bsyn [0:2];       // syndromes of the filled codeword, S_i at [8i +: 8]
    reg [7:0] blen [0:2];         // codeword length (k + 32)
    reg       bok  [0:2];
    reg       blast[0:2];         // last codeword of its frame

    // ================= FILL =================
    reg [1:0]  fb;                // buffer being filled
    reg [7:0]  fcnt, flen;
    reg        fact;              // a codeword is being filled
    reg [13:0] remain;            // coded bytes of the frame not yet filled
    reg [7:0]  fs [0:31];
    assign in_ready = !rst && (remain != 14'd0) && (fact || bst[fb] == 2'd0);
    wire take = in_valid && in_ready;

    // ================= DECODE =================
    localparam D_IDLE = 3'd0, D_BM1 = 3'd1, D_BM2 = 3'd2, D_OM = 3'd3, D_CH = 3'd4;
    reg [2:0]  dst;
    reg [1:0]  db;
    reg [7:0]  ds [0:31];          // syndromes
    reg [7:0]  dc [0:32];          // Lambda (C)
    reg [7:0]  dbs [0:32];         // x^m B
    reg [7:0]  dom [0:31];         // Omega
    reg [7:0]  dd, dbb;            // discrepancy, b
    reg [5:0]  dL, dn, droots;
    reg [7:0]  dj;                 // Chien position
    reg [7:0]  dk;                 // message length k
    reg [7:0]  tl [0:32];          // Chien terms C_i alpha^(-i j)
    reg [7:0]  tw [0:31];          // Omega_i alpha^(-i j)
    reg [7:0]  xj;                 // alpha^j

    // discrepancy d = S_n + sum_{i=1..32, i<=n} C_i S_{n-i}
    reg [7:0] d_now;
    always @* begin
        d_now = ds[dn[4:0]];
        for (i = 1; i <= 32; i = i + 1)
            if (i <= dn) d_now = d_now ^ gf_mul(dc[i], ds[dn[4:0] - i]);
    end
    wire [7:0] bm_coef = gf_mul(dd, ginv(dbb));      // d / b
    // Chien sums at the current j
    reg [7:0] lam_v, dodd_v, om_v;
    always @* begin
        lam_v = 8'd0; dodd_v = 8'd0; om_v = 8'd0;
        for (i = 0; i <= 32; i = i + 1) begin
            lam_v = lam_v ^ tl[i];
            if (i % 2 == 1) dodd_v = dodd_v ^ tl[i];
        end
        for (i = 0; i < 32; i = i + 1) om_v = om_v ^ tw[i];
    end
    wire [7:0] dlam  = gf_mul(dodd_v, xj);             // Lambda'(X^-1) = x Lambda'(x) / x
    wire [7:0] emag  = gf_mul(om_v, ginv(dlam));
    wire [8:0] fpos  = 9'd254 - {1'b0, dj} - (9'd223 - {1'b0, dk});   // real byte index
    wire       hit   = (dst == D_CH) && (lam_v == 8'd0);
    wire       fixit = hit && !fpos[8] && (fpos < {1'b0, blen[db]});
    // Omega coefficient dn[4:0] = sum_{j<=dn} S_j C_{dn-j}
    reg [7:0] om_now;
    always @* begin
        om_now = 8'd0;
        for (i = 0; i < 32; i = i + 1)
            if (i <= dn) om_now = om_now ^ gf_mul(ds[i], dc[dn[4:0] - i]);
    end

    // ================= OUTPUT =================
    reg [1:0] ob;
    reg [7:0] ocnt;
    reg       oact;

    // ---- buffer reads (combinational) ----
    function [7:0] bread(input [1:0] b, input [7:0] a);
        bread = (b == 2'd0) ? bm0[a] : (b == 2'd1) ? bm1[a] : bm2[a];
    endfunction
    wire [7:0] dcur = bread(db, fpos[7:0]);
    // ---- buffer writes: FILL owns fb, DECODE owns db (never the same) ----
    always @(posedge clk) begin
        if (take) begin
            case (fb) 2'd0: bm0[waddr] <= in_byte; 2'd1: bm1[waddr] <= in_byte; default: bm2[waddr] <= in_byte; endcase
        end
        if (fixit) begin
            case (db) 2'd0: bm0[fpos[7:0]] <= dcur ^ emag; 2'd1: bm1[fpos[7:0]] <= dcur ^ emag;
                      default: bm2[fpos[7:0]] <= dcur ^ emag; endcase
        end
    end

    wire [7:0] waddr = fact ? fcnt : 8'd0;        // first byte of a codeword at 0
    reg [255:0] spack;
    always @* for (i = 0; i < 32; i = i + 1) spack[8*i +: 8] = gf_mul(fs[i], apow(i + 1)) ^ in_byte;

    always @(posedge clk) begin
        if (rst) begin
            fb <= 2'd0; fact <= 1'b0; fcnt <= 8'd0; flen <= 8'd0; remain <= 14'd0;
            for (i = 0; i < 3; i = i + 1) begin bst[i] <= 2'd0; bok[i] <= 1'b0; blast[i] <= 1'b0; end
            dst <= D_IDLE; db <= 2'd0; ob <= 2'd0; oact <= 1'b0; ocnt <= 8'd0;
            out_valid <= 1'b0; out_cw_last <= 1'b0; out_cw_ok <= 1'b0; out_frame_last <= 1'b0;
        end else begin
            // -------- FILL --------
            if (start) begin
                remain <= e_bytes; fact <= 1'b0;
            end else if (take) begin
                if (!fact) begin
                    fact <= 1'b1; fcnt <= 8'd1;
                    flen <= (remain >= 14'd255) ? 8'd255 : remain[7:0];
                    for (i = 0; i < 32; i = i + 1) fs[i] <= in_byte;
                end else begin
                    fcnt <= fcnt + 8'd1;
                    for (i = 0; i < 32; i = i + 1) fs[i] <= spack[8*i +: 8];
                end
                remain <= remain - 14'd1;
                // codeword complete
                if ((fact ? fcnt + 8'd1 : 8'd1) == ((fact) ? flen : ((remain >= 14'd255) ? 8'd255 : remain[7:0]))) begin
                    fact <= 1'b0;
                    bst[fb] <= 2'd1;
                    blen[fb] <= fact ? flen : ((remain >= 14'd255) ? 8'd255 : remain[7:0]);
                    blast[fb] <= (remain == 14'd1);
                    bsyn[fb] <= fact ? spack : {32{in_byte}};
                    fb <= (fb == 2'd2) ? 2'd0 : fb + 2'd1;
                end
            end

            // -------- DECODE --------
            case (dst)
            D_IDLE: if (bst[db] == 2'd1) begin
                for (i = 0; i < 32; i = i + 1) ds[i] <= bsyn[db][8*i +: 8];
                for (i = 0; i <= 32; i = i + 1) begin dc[i] <= (i == 0) ? 8'd1 : 8'd0; dbs[i] <= (i == 1) ? 8'd1 : 8'd0; end
                dL <= 6'd0; dn <= 6'd0; dbb <= 8'd1; droots <= 6'd0;
                dk <= blen[db] - 8'd32;
                if (bsyn[db] == 256'd0) begin
                    bok[db] <= 1'b1; bst[db] <= 2'd2; db <= (db == 2'd2) ? 2'd0 : db + 2'd1;
                end else dst <= D_BM1;
            end
            D_BM1: begin dd <= d_now; dst <= D_BM2; end
            D_BM2: begin
                if (dd == 8'd0) begin
                    for (i = 1; i <= 32; i = i + 1) dbs[i] <= dbs[i-1];      // m += 1
                    dbs[0] <= 8'd0;
                end else begin
                    for (i = 0; i <= 32; i = i + 1) dc[i] <= dc[i] ^ gf_mul(bm_coef, dbs[i]);
                    if ({dL, 1'b0} <= {1'b0, dn}) begin
                        dL <= dn + 6'd1 - dL; dbb <= dd;
                        for (i = 1; i <= 32; i = i + 1) dbs[i] <= dc[i-1];   // B = old C, m = 1
                        dbs[0] <= 8'd0;
                    end else begin
                        for (i = 1; i <= 32; i = i + 1) dbs[i] <= dbs[i-1];
                        dbs[0] <= 8'd0;
                    end
                end
                if (dn == 6'd31) begin dn <= 6'd0; dst <= D_OM; end
                else begin dn <= dn + 6'd1; dst <= D_BM1; end
            end
            D_OM: begin
                dom[dn[4:0]] <= om_now;
                if (dn == 6'd31) begin
                    dst <= D_CH; dj <= 8'd0; xj <= 8'd1;
                    for (i = 0; i <= 32; i = i + 1) tl[i] <= dc[i];
                    for (i = 0; i < 31; i = i + 1) tw[i] <= dom[i];
                    tw[31] <= om_now;
                end else dn <= dn + 6'd1;
            end
            D_CH: begin
                if (hit) droots <= droots + 6'd1;
                for (i = 0; i <= 32; i = i + 1) tl[i] <= gf_mul(tl[i], apow(255 - i));
                for (i = 0; i < 32; i = i + 1)  tw[i] <= gf_mul(tw[i], apow(255 - i));
                xj <= gf_mul(xj, 8'd2);
                if (dj == 8'd254) begin
                    bok[db] <= ((droots + (hit ? 6'd1 : 6'd0)) == dL) && (dL <= 6'd16);
                    bst[db] <= 2'd2; db <= (db == 2'd2) ? 2'd0 : db + 2'd1;
                    dst <= D_IDLE;
                end else dj <= dj + 8'd1;
            end
            default: dst <= D_IDLE;
            endcase

            // -------- OUTPUT --------
            out_valid <= 1'b0; out_cw_last <= 1'b0; out_frame_last <= 1'b0;
            if (!oact) begin
                if (bst[ob] == 2'd2) begin oact <= 1'b1; ocnt <= 8'd0; end
            end else begin
                out_valid   <= 1'b1;
                out_byte    <= bread(ob, ocnt);
                out_cw_ok   <= bok[ob];
                if (ocnt == blen[ob] - 8'd33) begin
                    out_cw_last <= 1'b1; out_frame_last <= blast[ob];
                    oact <= 1'b0; bst[ob] <= 2'd0; ob <= (ob == 2'd2) ? 2'd0 : ob + 2'd1;
                end else ocnt <= ocnt + 8'd1;
            end
        end
    end
endmodule
