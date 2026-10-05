// ============================================================
// rx_bit_domain.v -- RX bit/FEC stage (standalone IP)
//
//   FD -> BIT  LLR groups + metadata, valid/ready      (in_*)
//   C1         per-frame config, published to FD / TD   (cfg_*)
//   O1         deinterleaved bytes + frame end + fseq   (out_*) -> host
//
// Interfaces: fpga/docs/rx_modular_architecture.md section 7. Reed-Solomon,
// payload CRC and the MAC stay on the host (rundown section 2).
//
// Inside, the input is routed by symbol type:
//
//   HEADER -> header_decode_v3 (protected header, serial Viterbi)
//          -> geometry (from the header, H8) -> config publisher -> C1
//   DATA   -> compact coded-bit FIFO -> [il2_deint] -> unpack (skid)
//          -> viterbi_dec_soft -> bit->byte packer -> hold -> deinterleaver
//          -> rs_dec (RS(255,223)) -> crc16 check -> O1 (payload bytes)
//
// GEOMETRY (spectracuda v1 profile: crc16, rs_m8, block bytes, conv_v27):
//   P = payload_len_bits / 8, m = P + 2 (crc key),
//   E = 255 * floor(m / 223) + (m mod 223 ? m mod 223 + 32 : 0) coded bytes,
//   rows = 1 + floor(sqrt(E)), cols = ceil(E / rows), coded bits
//   (8E + 6) * 2, data symbols = ceil(bits / (216 bps)), DMRS = (data - 1)
//   >> (code + 3). All by small loops (no divider), ~400 clocks per header.
//   A header with another crc / fec0 / fec1 code is not this profile: cfg_err.
//   Each valid frame's geometry is queued (u_geo) and taken when the frame's
//   first DATA starts the Viterbi: the next frame's header can be decoded
//   while this frame's data still waits in the coded-bit FIFO.
//
// CONFIG PUBLISHER. cfg_valid (or cfg_err) is driven only once every
// field is FINAL -- the header is decoded and the payload symbol count has
// finished accumulating -- tagged with the fseq of the header it came
// from, and held until the next frame's bundle replaces it.
//
// COMPACT CODED-BIT FIFO (CB): option (a) of the step-4 plan. At C=1 the
// demapper outruns the Viterbi for a whole frame, so a frame's coded bits
// must be held somewhere; here an entry is 9 bits ({first, n code, 6
// bits}), which maps to BRAM's 4K x 9 shape -- a whole frame (CB_DEPTH,
// default MAX_PAYLOAD_SYM x N_DATA) costs what the old coded-bit FIFO
// did. in_ready is low only when CB is full, so FD's B2 stays small. CB
// absorbs BURSTS; it is not a substitute for the sustained-rate contract
// (doc section 9).
//
// A FRAME STARTS ON ITS OWN DATA, NOT ON hdr_done (H4). The Viterbi and
// the deinterleaver are started when the frame's first DATA entry is
// issued -- and only once the previous frame has fully left (its last
// byte out of the deinterleaver). viterbi_dec ignores `start` unless idle,
// so the old design would have dropped a start that arrived mid-flush.
//
// No per-frame reset: rst is power-on only (H1). Per-frame state resets
// on that frame's start event.
// ============================================================
`timescale 1ns / 1ps
`include "ofdm_params.vh"
`include "header3_params.vh"

module rx_bit_domain #(
    parameter integer LLR_W           = 1,
    parameter integer MAX_PAYLOAD_SYM = 128,
    parameter integer CB_DEPTH        = MAX_PAYLOAD_SYM * `N_DATA,
    // 1 = inner frequency de-interleaver (spectracuda interleaver2) before
    // the Viterbi (v3 step 1b on); 0 = off
    parameter integer IL2             = 1
)(
    input  wire                     clk,
    input  wire                     rst,

    // ---- FD -> BIT ----
    input  wire                     in_valid,
    output wire                     in_ready,
    input  wire [6*LLR_W-1:0]       in_llr,
    input  wire [2:0]               in_n,
    input  wire [7:0]               in_sc,
    input  wire [7:0]               in_sym_idx,
    input  wire [2:0]               in_stype,
    input  wire [1:0]               in_fseq,
    input  wire                     in_sym_start,
    input  wire                     in_sym_end,
    input  wire                     in_frame_start,
    input  wire                     in_frame_end,

    // ---- C1: config published from the decoded header ----
    output reg                      cfg_valid,
    output reg                      cfg_err,
    output reg  [1:0]               cfg_fseq,
    output reg  [2:0]               cfg_mod,
    output reg  [7:0]               cfg_body_syms,
    output wire [7:0]               cfg_c2_syms,     // 0 until C2 exists
    output reg  [1:0]               cfg_dmrs_period, // header dmrs_period code
    // header fields for the host (valid with cfg_valid)
    output reg  [15:0]              hdr_payload_len_bits,
    output reg  [7:0]               hdr_mod_scheme,
    output reg  [4:0]               hdr_fec0,
    output reg  [4:0]               hdr_fec1,
    output reg  [2:0]               hdr_crc,
    output reg  [15:0]              hdr_c2_len_bytes,
    output reg  [47:0]              hdr_user,

    // ---- O1: decoded payload bytes to the host (crc key stripped) ----
    output reg                      out_valid,
    output reg  [7:0]               out_byte,
    output reg                      out_last,
    output reg                      out_status,      // one pulse per frame, after out_last
    output reg                      out_crc_ok,      // with out_status
    output reg                      out_rs_ok,       // every codeword decoded
    output reg  [1:0]               out_fseq,
    output wire                     frame_done,      // Viterbi finished (compat)

    // ---- status ----
    output wire                     st_cb_overflow,
    output reg                      st_unit_collision, // byte arrived while one waited
    output reg                      st_seq_err,        // DATA for a frame without valid config
    output reg  [$clog2(CB_DEPTH):0] st_cb_hwm
);
    `include "rx_if.vh"
    localparam integer N_DATA = `N_DATA;

    wire acc     = in_valid && in_ready;
    wire acc_hdr = acc && (in_stype == ST_HEADER);
    wire acc_dat = acc && (in_stype == ST_DATA);

    assign cfg_c2_syms     = 8'd0;      // C2 region: v2

    // =================================================================
    // Header path: header_decode -> config publisher
    // =================================================================
    wire        hd_done, hd_valid;
    wire [7:0]  hd_ver, hd_mod;
    wire [15:0] hd_len;
    wire [3:0]  hd_bps;
    wire [2:0]  hd_crc;
    wire [4:0]  hd_fec0, hd_fec1;
    wire [1:0]  hd_dmrs;
    wire [15:0] hd_c2;
    wire [47:0] hd_user;

    // hard bit = sign of llr[0] (BPSK: n = 1); Python decodes the header
    // hard too (header_modem.demodulate)
    header_decode_v3 u_hdr (
        .clk(clk), .rst(rst),
        .in_bit(in_llr[LLR_W-1]), .in_valid(acc_hdr),
        .in_sof(acc_hdr && in_frame_start),
        .done(hd_done), .fields_valid(hd_valid), .crc_ok(),
        .protocol_version(hd_ver), .payload_len_bits(hd_len),
        .mod_scheme(hd_mod), .bits_per_symbol(hd_bps),
        .crc_code(hd_crc), .fec0_code(hd_fec0), .fec1_code(hd_fec1),
        .dmrs_code(hd_dmrs), .c2_len_bytes(hd_c2), .user_data(hd_user));

    reg  [1:0]  hdr_fseq;      // frame whose header is being decoded
    localparam G_IDLE = 3'd0, G_E = 3'd1, G_SQRT = 3'd2, G_COLS = 3'd3, G_NSYM = 3'd4,
               G_DMRS = 3'd5, G_PUB = 3'd6;
    reg  [2:0]  gst;
    reg         g_ok;
    reg  [13:0] g_rem, g_e, g_rows, g_cols, g_acc;
    reg  [27:0] g_sq;
    reg  [17:0] g_bits;
    reg  [19:0] g_symacc;
    reg  [7:0]  g_nsym, g_ndmrs;
    reg  [12:0] g_p;
    wire [19:0] bits_per_sym = 20'(N_DATA) * 20'(hd_bps);
    wire        profile_ok = hd_crc == 3'd4 && hd_fec0 == 5'd2 && hd_fec1 == 5'd1 &&
                             hd_len != 16'd0 && hd_len[2:0] == 3'd0 &&
                             (hd_bps == 4'd2 || hd_bps == 4'd4 || hd_bps == 4'd6);
    // per-frame datapath geometry, queued for the frame's DATA
    localparam integer GEO_W = 18 + 14 + 14 + 14 + 13;   // bits, E, rows, cols, P
    wire            geo_hv;
    wire [GEO_W-1:0] geo_head;
    wire            geo_pop;
    reg             geo_push;
    sync_fifo_fwft #(.WIDTH(GEO_W), .DEPTH(4)) u_geo (
        .clk(clk), .rst(rst),
        .push(geo_push), .push_data({g_bits, g_e, g_rows, g_cols, g_p}),
        .head_valid(geo_hv), .head_data(geo_head), .pop(geo_pop),
        .level(), .full(), .overflow(), .underflow());

    always @(posedge clk) begin
        if (rst) begin
            hdr_fseq <= 2'd0; gst <= G_IDLE; g_ok <= 1'b0; geo_push <= 1'b0;
            cfg_valid <= 1'b0; cfg_err <= 1'b0; cfg_fseq <= 2'd0;
            cfg_mod <= 3'd0; cfg_body_syms <= 8'd0;
            hdr_payload_len_bits <= 16'd0; hdr_mod_scheme <= 8'd0;
            hdr_fec0 <= 5'd0; hdr_fec1 <= 5'd0; hdr_crc <= 3'd0;
            cfg_dmrs_period <= 2'd0; hdr_c2_len_bytes <= 16'd0; hdr_user <= 48'd0;
        end else begin
            geo_push <= 1'b0;
            if (acc_hdr && in_frame_start) hdr_fseq <= in_fseq;
            case (gst)
            G_IDLE: if (hd_done) begin
                g_ok  <= hd_valid && profile_ok;
                g_p   <= hd_len[15:3];
                g_rem <= {1'b0, hd_len[15:3]} + 14'd2; g_e <= 14'd0;
                gst   <= (hd_valid && profile_ok) ? G_E : G_PUB;
            end
            // E: whole 223-byte blocks, then the (shortened) last one
            G_E: if (g_rem > 14'd223) begin
                g_rem <= g_rem - 14'd223; g_e <= g_e + 14'd255;
            end else begin
                g_e <= g_e + g_rem + 14'd32; g_rows <= 14'd1; g_sq <= 28'd1; gst <= G_SQRT;
            end
            // rows = 1 + floor(sqrt(E)), as the TX and BlockInterleaver
            G_SQRT: if (g_sq <= {14'd0, g_e}) begin
                g_sq <= g_sq + 28'(2*g_rows+1); g_rows <= g_rows + 14'd1;
            end else begin g_cols <= 14'd0; g_acc <= 14'd0; gst <= G_COLS; end
            G_COLS: if (g_acc >= g_e) begin
                g_bits <= ({1'b0, g_e, 3'd0} + 18'd6) << 1;
                g_symacc <= 20'd0; g_nsym <= 8'd0; gst <= G_NSYM;
            end else begin g_acc <= g_acc + g_rows; g_cols <= g_cols + 14'd1; end
            G_NSYM: if (g_symacc >= {2'd0, g_bits}) begin
                g_ndmrs <= (hd_dmrs == 2'd0) ? 8'd0 : ((g_nsym - 8'd1) >> ({1'b0, hd_dmrs} + 3'd3));
                gst <= G_DMRS;
            end else begin g_symacc <= g_symacc + bits_per_sym; g_nsym <= g_nsym + 8'd1; end
            G_DMRS: begin
                if ({1'b0, g_nsym} + {1'b0, g_ndmrs} > 9'd128) g_ok <= 1'b0;   // over MAX_PAYLOAD_SYMBOLS
                gst <= G_PUB;
            end
            G_PUB: begin
                // ---- publish: every field final, one bundle ----
                cfg_fseq  <= hdr_fseq;
                cfg_valid <= g_ok;
                cfg_err   <= !g_ok;
                cfg_mod   <= hd_mod[2:0];
                cfg_body_syms <= g_nsym + g_ndmrs;
                cfg_dmrs_period <= hd_dmrs;
                hdr_payload_len_bits <= hd_len;
                hdr_mod_scheme <= hd_mod;
                hdr_fec0 <= hd_fec0; hdr_fec1 <= hd_fec1; hdr_crc <= hd_crc;
                hdr_c2_len_bytes <= hd_c2; hdr_user <= hd_user;
                geo_push <= g_ok;
                gst <= G_IDLE;
            end
            default: gst <= G_IDLE;
            endcase
        end
    end

    // =================================================================
    // Payload path: compact coded-bit FIFO
    // =================================================================
    // first: this is the frame's first DATA item (derived from the
    // stream: the first DATA after that frame's header started).
    reg  in_seen_data;
    always @(posedge clk) begin
        if (rst) in_seen_data <= 1'b0;
        else if (acc_hdr && in_frame_start) in_seen_data <= 1'b0;
        else if (acc_dat) in_seen_data <= 1'b1;
    end
    wire in_first = acc_dat && !in_seen_data;

    // An entry is the LLR group as delivered, llr[k] at [k*LLR_W +: LLR_W]
    // (k = 0 first in transmission order), plus n coded in 2 bits
    // (n = 2/4/6 -> 1/2/3 = symbol pairs) and the frame-first flag.
    // LLR_W = 1 (hard): 9 bits, the BRAM 4K x 9 shape. LLR_W = 4 (soft):
    // 27 bits. BPSK (header) never reaches this path.
    localparam integer CB_W = 1 + 2 + 6 * LLR_W;
    wire            cb_hv, cb_full;
    wire [CB_W-1:0] cb_head;
    wire            cb_pop;
    wire [$clog2(CB_DEPTH):0] cb_level;

    sync_fifo_fwft #(.WIDTH(CB_W), .DEPTH(CB_DEPTH)) u_cb (
        .clk(clk), .rst(rst),
        .push(acc_dat), .push_data({in_first, in_n[2:1], in_llr}),
        .head_valid(cb_hv), .head_data(cb_head), .pop(cb_pop),
        .level(cb_level), .full(cb_full), .overflow(st_cb_overflow), .underflow());

    // One fseq per frame, pushed with its first DATA item.
    wire       fq_hv;
    wire [1:0] fq_head;
    wire       fq_pop;
    sync_fifo_fwft #(.WIDTH(2), .DEPTH(4)) u_fq (
        .clk(clk), .rst(rst),
        .push(in_first), .push_data(in_fseq),
        .head_valid(fq_hv), .head_data(fq_head), .pop(fq_pop),
        .level(), .full(), .overflow(), .underflow());

    assign in_ready = !cb_full;

    // ---- optional inner de-interleaver between the FIFO and the unpack ----
    // u_*: the entry stream the unpack consumes (a subcarrier per entry
    // without IL2; one de-interleaved pair per entry with it).
    wire            u_hv;
    wire [CB_W-1:0] u_head;
    wire            u_pop;
    generate if (IL2 != 0) begin : g_il2
        il2_deint #(.LLR_W(LLR_W), .N_DATA(N_DATA)) u_il2 (
            .clk(clk), .rst(rst),
            .in_hv(cb_hv), .in_head(cb_head), .in_pop(cb_pop),
            .out_hv(u_hv), .out_head(u_head), .out_pop(u_pop));
    end else begin : g_no_il2
        assign u_hv = cb_hv; assign u_head = cb_head; assign cb_pop = u_pop;
    end endgenerate

    always @(posedge clk) begin
        if (rst) st_cb_hwm <= 0;
        else if (cb_level > st_cb_hwm) st_cb_hwm <= cb_level;
    end

    // =================================================================
    // Unpack into the Viterbi (skid-buffered, as the old bit decoder)
    // =================================================================
    wire       h_first = u_head[CB_W-1];
    wire [1:0] h_half  = u_head[CB_W-2:CB_W-3];    // n / 2: pairs in this entry
    wire [6*LLR_W-1:0] h_llr = u_head[6*LLR_W-1:0];

    reg  [2:0] sub;                        // symbol index within the entry
    reg  [2*LLR_W-1:0] sym_q;           // {l1, l0}, l0 = first bit of the pair
    reg        sym_valid_q;
    reg        busy;                       // a frame is in Viterbi/deinterleaver
    wire       vit_ready;
    wire       b_drains = sym_valid_q ? vit_ready : 1'b1;

    // A frame's first entry may start only when the previous frame is out.
    wire       at_first = h_first && (sub == 3'd0);
    wire       start_ok = !at_first || !busy;

    // PADDING DISCARD. The frame's last OFDM symbol is padded, so it holds
    // coded symbols past cfg_encoded_bits. Once `last` has been pushed the
    // Viterbi accepts nothing more, and those leftovers used to sit in the
    // skid buffer until TD's broadcast frame_start reset flushed them (H1).
    // Now: after the last push, the rest of the frame's entries are popped
    // and dropped -- as Python truncates to the encoded length.
    reg        pushed_all;                 // this frame's `last` has gone in
    wire       drop     = u_hv && pushed_all && !at_first;
    wire       issue    = u_hv && !drop && start_ok && b_drains;
    wire       f_start  = issue && at_first;
    wire       last_sub = (sub == {1'b0, h_half} - 3'd1);
    assign     u_pop    = drop || (issue && last_sub);
    assign     fq_pop   = f_start;

    // pair `sub` of the entry: {llr[2*sub+1], llr[2*sub]}; the decoders take
    // sym[LLR_W-1:0] = the pair's FIRST coded bit
    reg  [2*LLR_W-1:0] sym_now;
    always @* begin
        case (sub[1:0])
            2'd0:    sym_now = h_llr[0*LLR_W +: 2*LLR_W];
            2'd1:    sym_now = h_llr[2*LLR_W +: 2*LLR_W];
            default: sym_now = h_llr[4*LLR_W +: 2*LLR_W];
        endcase
    end

    wire vit_last;
    always @(posedge clk) begin
        if (rst) begin
            sub <= 3'd0; sym_q <= 0; sym_valid_q <= 1'b0; pushed_all <= 1'b0;
        end else begin
            if (drop)       sub <= 3'd0;
            else if (issue) sub <= last_sub ? 3'd0 : sub + 3'd1;
            if (b_drains) begin
                sym_q       <= sym_now;
                // a symbol loaded on the cycle `last` goes in is past the end
                sym_valid_q <= issue && !vit_last;
            end
            if (f_start)       pushed_all <= 1'b0;
            else if (vit_last) pushed_all <= 1'b1;
        end
    end

    wire vit_push = sym_valid_q && vit_ready;
    wire vit_bit, vit_valid, vit_done;

    // `last` on the final coded symbol, or the decoder never flushes its
    // last traceback group. The Viterbi's own counter, reset per frame.
    // this frame's geometry, taken from u_geo when its DATA starts
    reg  [17:0] fr_bits;
    reg  [13:0] fr_e, fr_rows, fr_cols;
    reg  [12:0] fr_p;
    assign geo_pop = f_start && geo_hv;
    always @(posedge clk)
        if (f_start) {fr_bits, fr_e, fr_rows, fr_cols, fr_p} <= geo_head;
    reg  [16:0] push_cnt;
    wire [16:0] n_sym_total = fr_bits[17:1];
    always @(posedge clk) begin
        if (rst || f_start) push_cnt <= 17'd0;
        else if (vit_push)  push_cnt <= push_cnt + 1'b1;
    end
    assign vit_last = vit_push && (push_cnt == n_sym_total - 17'd1);

    // Overlapped decoder: ACS never pauses for traceback, ~0.96 decoded
    // bits/clock. Hard (LLR_W = 1) or soft (LLR_W > 1: signed LLRs,
    // modulo-10 path metrics -- proven, see viterbi_dec_soft.v), same
    // windows and handshake either way.
    generate if (LLR_W == 1) begin : g_hard
        viterbi_dec_ovl u_vit (
            .clk(clk), .rst(rst), .start(f_start),
            .sym(sym_q), .in_valid(vit_push), .in_ready(vit_ready),
            .last(vit_last),
            .out_bit(vit_bit), .out_valid(vit_valid), .frame_done(vit_done));
    end else begin : g_soft
        viterbi_dec_soft #(.SYM_W(LLR_W), .PM_W(10), .NORM(0), .OPT(1)) u_vit (
            .clk(clk), .rst(rst), .start(f_start),
            .sym(sym_q), .in_valid(vit_push), .in_ready(vit_ready),
            .last(vit_last),
            .out_bit(vit_bit), .out_valid(vit_valid), .frame_done(vit_done));
    end endgenerate
    assign frame_done = vit_done;

    // =================================================================
    // Bits -> bytes -> deinterleaver (unit_bits = 8, rs_m8)
    // =================================================================
    reg [7:0] pack;
    reg [3:0] pack_n;
    reg [7:0] di_unit;
    reg       di_pend;             // a byte is waiting for the deinterleaver
    wire      di_ready;

    always @(posedge clk) begin
        if (rst) begin
            pack_n <= 4'd0; di_pend <= 1'b0; st_unit_collision <= 1'b0;
        end else begin
            if (f_start) pack_n <= 4'd0;
            if (di_pend && di_ready) di_pend <= 1'b0;
            if (vit_valid) begin
                pack <= {pack[6:0], vit_bit};
                if (pack_n == 4'd7) begin
                    // Hold until the deinterleaver takes it: its in_ready
                    // drops for one cycle per virtual cell. A byte is made
                    // every >= 8 cycles, so one slot is enough; a new byte
                    // while one still waits is flagged, never dropped silently.
                    if (di_pend && !di_ready) st_unit_collision <= 1'b1;
                    di_unit <= {pack[6:0], vit_bit};
                    di_pend <= 1'b1;
                    pack_n  <= 4'd0;
                end else pack_n <= pack_n + 1'b1;
            end
        end
    end

    // deinterleaver -> small FIFO -> rs_dec. The deinterleaver's output is
    // registered, so it drains only while the FIFO has room for what is
    // already in flight.
    wire [7:0] di_out;
    wire       di_ov, di_ol;
    wire       rq_hv, rq_full;
    wire [7:0] rq_head;
    wire [$clog2(8):0] rq_level;
    wire       rs_rdy;
    deinterleaver #(.UNIT_W(8), .MAX_UNITS(16384), .CNT_W(15)) u_di (
        .clk(clk), .rst(rst),
        .n_units({1'b0, fr_e}), .rows({1'b0, fr_rows}), .cols({1'b0, fr_cols}),
        .start(f_start_q), .in_unit(di_unit), .in_valid(di_pend),
        .in_ready(di_ready), .out_unit(di_out), .out_valid(di_ov),
        .out_last(di_ol), .out_ready(rq_level < 4'd6));
    sync_fifo_fwft #(.WIDTH(8), .DEPTH(8)) u_rq (
        .clk(clk), .rst(rst),
        .push(di_ov), .push_data(di_out),
        .head_valid(rq_hv), .head_data(rq_head), .pop(rq_hv && rs_rdy),
        .level(rq_level), .full(rq_full), .overflow(), .underflow());

    // ---- RS(255,223) ----
    wire       rs_v, rs_cwl, rs_cwok, rs_fl;
    wire [7:0] rs_b;
    rs_dec u_rs (
        .clk(clk), .rst(rst), .start(f_start_q), .e_bytes(fr_e),
        .in_valid(rq_hv), .in_ready(rs_rdy), .in_byte(rq_head),
        .out_valid(rs_v), .out_byte(rs_b), .out_cw_last(rs_cwl), .out_cw_ok(rs_cwok),
        .out_frame_last(rs_fl));

    // ---- crc16 over the P payload bytes, then the 2 key bytes ----
    function [31:0] crc_byte(input [31:0] c_in, input [7:0] d);
        integer i; reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1) c = c[0] ? ((c >> 1) ^ 32'h0000a001) : (c >> 1);
            crc_byte = c;
        end
    endfunction
    reg [13:0] mb;               // message byte index in the frame
    reg [31:0] pcrc;
    reg [7:0]  key_hi;
    reg        all_cw_ok;
    always @(posedge clk) begin
        if (rst) begin
            out_valid <= 1'b0; out_last <= 1'b0; out_status <= 1'b0;
            out_crc_ok <= 1'b0; out_rs_ok <= 1'b0; mb <= 14'd0; pcrc <= 32'hffffffff;
            all_cw_ok <= 1'b1;
        end else begin
            out_valid <= 1'b0; out_last <= 1'b0; out_status <= 1'b0;
            if (rs_v) begin
                if (rs_cwl && !rs_cwok) all_cw_ok <= 1'b0;
                if (mb < {1'b0, fr_p}) begin
                    out_valid <= 1'b1; out_byte <= rs_b;
                    out_last  <= (mb == {1'b0, fr_p} - 14'd1);
                    pcrc <= crc_byte(pcrc, rs_b);
                end else if (mb == {1'b0, fr_p}) key_hi <= rs_b;
                mb <= mb + 14'd1;
                if (rs_fl) begin
                    out_status <= 1'b1;
                    out_crc_ok <= ~pcrc[15:0] == {key_hi, rs_b};
                    out_rs_ok  <= all_cw_ok && !(rs_cwl && !rs_cwok);
                    mb <= 14'd0; pcrc <= 32'hffffffff; all_cw_ok <= 1'b1;
                end
            end
        end
    end

    // The deinterleaver / rs_dec start one clock after f_start, once this
    // frame's geometry (fr_*) has been taken from u_geo.
    reg f_start_q;
    always @(posedge clk) f_start_q <= !rst && f_start;

    // Frame in flight from its start until its status is out (rs_dec and
    // the deinterleaver hold one frame at a time).
    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; out_fseq <= 2'd0; st_seq_err <= 1'b0;
        end else begin
            if (f_start) begin
                busy     <= 1'b1;
                out_fseq <= fq_head;
                if (!fq_hv || !geo_hv) st_seq_err <= 1'b1;
            end else if (out_status) begin
                busy <= 1'b0;
            end
            // DATA must belong to a frame whose config was published valid
            if (acc_dat && in_first && !(cfg_valid && cfg_fseq == in_fseq))
                st_seq_err <= 1'b1;
        end
    end
endmodule
