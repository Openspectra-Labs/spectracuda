// TX bit domain, v1 chain (fpga/sim/golden_ref_v3.py): host payload bytes
// -> crc16 -> RS(255,223) -> block (byte) interleave -> conv_v27 -> pad ->
// interleaver2 (block, per symbol), with a DMRS token after every
// `interval` data symbols (16/32/64, none after the last).
//
// CAPTURE writes the RS-CODED frame into the packet bank as the payload
// arrives: each byte goes to memory, the payload crc16 and the RS encoder
// (systematic LFSR, 32 parity registers). After every 223 message bytes the
// 32 parity bytes are written (in_ready low for 32 clocks); after the last
// payload byte the 2 crc key bytes follow (MSB first), then the shortened
// last block's parity. "Shortened" = implicit leading zeros, which leave a
// zero-state LFSR unchanged, so it is just a block with fewer bytes. clk_bit is 125 MHz. rst is synchronous. Payload CRC/RS
// remain host-side for now. T1 bits[0] is FIRST.
//
// Frame on T1:   TRAIN token (sym 0, n=0)
//                HEADER sym 1..2, 216 one-bit groups each (432 BPSK slots)
//                DATA   sym 3.., 216 groups of bps bits
//
// Header (spectracuda HeaderCodec v3, tables from fpga/gen/emit_header3.py):
// 14 info bytes + crc16 (big-endian) -> conv_v27 with 6-bit zero tail =
// 268 wire bits -> XOR mask -> the 268 select slots of 432, filler in the
// other 164. Coded on the capture side (14 crc clocks + 134 conv clocks)
// while the payload bytes are still arriving, so it costs no TX time.
//
// Two packet banks: the capture side (cfg + bytes + interleaver geometry)
// fills one bank while the emit side encodes the other, so the next frame
// is admitted while the current one is still going out. A frame is only
// emitted once it is completely captured (no RF-visible partial frame).
// The emit side prefetches the next interleaved byte while the current one
// is being encoded, so the encoder runs at one trellis step (2 coded bits)
// per clock and only waits on out_ready when a full group is to be issued.
`timescale 1ns/1ps
module tx_bit_domain #(
    parameter integer MAX_BYTES = 8191,     // payload bytes (16-bit length field)
    parameter H3_MASK_FILE = "rtl/generated/header3_mask.mem",
    parameter H3_SEL_FILE  = "rtl/generated/header3_sel.mem",
    parameter H3_FILL_FILE = "rtl/generated/header3_fill.mem",
    parameter PAYLOAD_FILL_FILE = "rtl/generated/tx/payload_filler.mem"
)(
    input wire clk_bit, rst,
    input wire cfg_valid,
    output wire cfg_ready,
    input wire [15:0] cfg_payload_bits,
    input wire [2:0] cfg_mod,      // header codes: QPSK=1,16QAM=2,64QAM=3
    input wire [1:0] cfg_dmrs,     // header dmrs_period code: 0 off, 1/2/3 = every 16/32/64
    input wire [47:0] cfg_user,    // six user bytes, byte 0 in [47:40]
    input wire [1:0] cfg_fseq,
    input wire in_valid,
    output wire in_ready,
    input wire [7:0] in_byte,
    input wire in_last,
    output reg out_valid,
    input wire out_ready,
    output reg [5:0] out_bits,
    output reg [2:0] out_n,
    output reg [7:0] out_sc, out_sym_idx,
    output reg [2:0] out_stype,
    output reg [1:0] out_fseq,
    output reg out_frame_start, out_frame_end,
    output reg frame_done,
    output reg st_error
);
    // coded bytes per frame <= 36*255 + 197 = 9377 for 8191 payload bytes
    localparam AW=14;
    // capture side
    localparam C_IDLE=0, C_RECV=1, C_SQRT=2, C_COLS=3, C_COUNT=4, C_CRC=5, C_CONV=6,
               C_KEY=7, C_PAR=8, C_SLOTS=9;
    // emit side
    localparam E_IDLE=0, E_TRAIN=1, E_HEADER=2, E_DATA=3, E_DMRS=4, E_FINISH=5;
    `include "gf256.vh"
    `include "rs_params.vh"

    (* ram_style="block" *) reg [7:0] packet [0:(2<<AW)-1];
    reg [0:0] h3_mask [0:267], h3_sel [0:431], h3_fill [0:163];
    // Three modulation-specific 1296-bit sequences, zero-filled beyond bps*216.
    reg [0:0] payload_fill [0:3887];
    initial begin
        $readmemh(H3_MASK_FILE, h3_mask); $readmemh(H3_SEL_FILE, h3_sel);
        $readmemh(H3_FILL_FILE, h3_fill);
        $readmemh(PAYLOAD_FILL_FILE, payload_fill);
    end

    // ---- per-bank frame descriptors (written by capture, read by emit) ----
    reg        dvalid [0:1];
    reg [267:0] d_hwire [0:1];       // coded, unscrambled header; bit k = k-th wire bit
    reg [2:0]  d_bps [0:1];
    reg [1:0]  d_frame [0:1], d_dmrs [0:1];
    reg [13:0] d_units [0:1], d_rows [0:1], d_cols [0:1];
    reg [17:0] d_encoded [0:1];
    reg [7:0]  d_body [0:1];

    // ---- capture side ----
    reg [3:0]  cstate, c_after;      // c_after: where C_PAR returns
    reg        cbank;
    reg [12:0] c_pbytes, received;   // payload bytes expected / received
    reg        last_due;             // received == c_pbytes-1, registered
    reg [13:0] c_units, c_rows, c_cols, col_acc;   // c_units = coded bytes written
    reg [1:0]  c_dmrs;
    reg [7:0]  c_bc;                 // bytes in the current RS block
    reg [4:0]  c_pidx;               // parity byte being written
    reg        c_kidx;               // crc key byte
    reg [31:0] c_pcrc;               // payload crc16 register
    reg [7:0]  rpar [0:31];          // RS parity registers, rpar[0] = next out
    reg [25:0] square;
    reg [17:0] c_encoded, sym_acc;
    reg [7:0]  c_ndmrs;
    reg [2:0]  c_bps;
    reg [7:0]  c_body;
    reg [111:0] c_info;
    reg [31:0] c_crc;
    reg [3:0]  c_byte;
    reg [7:0]  c_step;               // header conv step 0..133
    reg [127:0] c_cbits;             // info || crc16, consumed MSB-first
    reg [5:0]  c_cst;
    reg [267:0] c_wire;
    wire [2:0] request_bps = {cfg_mod[1:0],1'b0};
    // capacity (data + DMRS <= MAX_PAYLOAD_SYMBOLS = 128) is checked once the
    // coded size is known (C_SLOTS); a frame over it is dropped with st_error
    // before anything RF-visible
    wire legal = cfg_payload_bits != 0 && cfg_payload_bits[2:0]==0 &&
        cfg_mod>=1 && cfg_mod<=3;      // 16-bit length field: <= 8191 bytes = MAX_BYTES
    assign cfg_ready = !rst && cstate==C_IDLE && !dvalid[cbank];
    assign in_ready = !rst && cstate==C_RECV;

    // ---- coded-frame byte path: memory + RS LFSR (+ payload crc in C_RECV) ----
    wire        in_ok   = cstate==C_RECV && in_valid && in_last==last_due;
    wire [15:0] c_key   = ~c_pcrc[15:0];
    wire        rs_push = in_ok || cstate==C_KEY;          // message byte into RS
    wire [7:0]  rs_byte = cstate==C_KEY ? (c_kidx ? c_key[7:0] : c_key[15:8]) : in_byte;
    wire        wr_en   = rs_push || cstate==C_PAR;
    wire [7:0]  wr_byte = cstate==C_PAR ? rpar[0] : rs_byte;
    wire [7:0]  rs_fb   = rs_byte ^ rpar[0];
    integer ri;
    always @(posedge clk_bit) begin
        if (rst) for (ri = 0; ri < 32; ri = ri + 1) rpar[ri] <= 8'd0;
        else if (rs_push) begin
            for (ri = 0; ri < 31; ri = ri + 1) rpar[ri] <= rpar[ri+1] ^ gf_mul(rs_fb, rs_gen(ri+1));
            rpar[31] <= gf_mul(rs_fb, rs_gen(32));
        end else if (cstate==C_PAR) begin
            for (ri = 0; ri < 31; ri = ri + 1) rpar[ri] <= rpar[ri+1];
            rpar[31] <= 8'd0;                 // all zero again after 32 shifts
        end
    end

    function [31:0] crc_byte(input [31:0] c_in, input [7:0] d);
        integer i; reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1) c = c[0] ? ((c >> 1) ^ 32'h0000a001) : (c >> 1);
            crc_byte = c;
        end
    endfunction
    wire        c_in_bit = c_step < 128 ? c_cbits[127] : 1'b0;   // 6-bit zero tail
    wire [6:0]  c_reg = {c_cst, c_in_bit};

    // ---- emit side: descriptor in use ----
    reg [2:0]  estate;
    reg        ebank;
    reg [267:0] hwire;
    reg [2:0]  bps;
    reg [1:0]  frame;
    reg [13:0] units, rows, cols;
    reg [1:0]  dmrs;
    reg [17:0] encoded;
    reg [7:0]  body_syms, sc, sym, dsym;   // group in symbol, sym_idx, data symbols sent
    reg [8:0]  hs, hdr_content;            // header slot 0..431, wire bit
    reg [7:0]  hdr_filler;

    // ---- ENCODER: outer-interleaved bytes -> conv_v27 pairs -> symbol buffers ----
    // Starts with the frame (during TRAIN/HEADER), one trellis step per clock,
    // into a ping-pong pair of symbol buffers (pairs of coded bits, symbol
    // order); stalls only when both buffers are full.
    reg        enc_on, nxt_ok, fetching, ebk, byte_q_ok;
    reg [13:0] r, c, address, fetched, byte_count;   // address = r*cols + c
    reg        src_done, coding;           // byte_count==units; produced<encoded
    reg [7:0]  byte_rd, byte_q, esym;
    reg [2:0]  bit_idx;
    reg [5:0]  conv_state;
    reg [17:0] produced;
    reg [11:0] filler_idx;                 // into payload_fill, always even
    reg [9:0]  waddr;                      // pair index within the symbol
    reg        bfull [0:1];
    wire source_bit = src_done ? 1'b0 : byte_q[7-bit_idx];
    wire [6:0] trellis = {conv_state,source_bit};
    wire first_code = ^(trellis & 7'o171);
    wire second_code = ^(trellis & 7'o133);
    wire code0 = coding ? first_code : payload_fill[filler_idx];
    wire code1 = coding ? second_code : payload_fill[{filler_idx[11:1],1'b1}];
    wire [9:0] pairs_m1 = bps==2 ? 10'd215 : (bps==4 ? 10'd431 : 10'd647);
    // a byte boundary needs the prefetched byte unless the payload is done
    wire need_byte = coding && !src_done && bit_idx==7 &&
                     byte_count!=units-1;
    wire enc_step = enc_on && byte_q_ok && !bfull[ebk] && (!need_byte || nxt_ok);
    (* ram_style="distributed" *) reg [1:0] bitbuf [0:2047];   // {bank, pair}
    always @(posedge clk_bit) if (enc_step) bitbuf[{ebk,waddr}] <= {code1,code0};

    // ---- IL2 READER (spectracuda interleaver2 = block, per symbol) ----
    // The symbol's n = 216*bps coded bits were written row-major into an
    // M x N grid (M = 1 + floor(sqrt(n)), N = ceil(n/M)) and are sent
    // column-major, virtual cells dropped: QPSK 21x21 (F 12), 16-QAM 30x29
    // (F 23), 64-QAM 37x36 (F 0), F = valid cells in the last row. Two
    // cells per clock, both from REGISTERED addresses: A = (ic, ir, ij) and
    // B = (bc, brw, bj); each step loads A' = next(B), B' = next(A').
    reg        rbk;
    reg [5:0]  ic, ir, bc, brw;
    reg [10:0] ij, bj;                     // row-major index r*N + c
    reg [2:0]  fill_count;
    reg [5:0]  group;
    wire [5:0] gM = bps==2 ? 6'd21 : (bps==4 ? 6'd30 : 6'd37);
    wire [5:0] gN = bps==2 ? 6'd21 : (bps==4 ? 6'd29 : 6'd36);
    wire [5:0] gF = bps==2 ? 6'd12 : (bps==4 ? 6'd23 : 6'd0);
    function [22:0] next_cell(input [5:0] cc, input [5:0] rr, input [10:0] jj,
                              input [5:0] M, input [5:0] N, input [5:0] F);
        reg [5:0] len;
        begin
            len = (cc < F) ? M : M - 6'd1;
            if (rr + 6'd1 < len) next_cell = {cc, rr + 6'd1, jj + 11'(N)};
            else                 next_cell = {cc + 6'd1, 6'd0, 11'(cc) + 11'd1};
        end
    endfunction
    wire [22:0] cell_n  = next_cell(bc, brw, bj, gM, gN, gF);
    wire [22:0] cell_nb = next_cell(cell_n[22:17], cell_n[16:11], cell_n[10:0], gM, gN, gF);
    wire [1:0] wa = bitbuf[{rbk, ij[10:1]}];
    wire [1:0] wb = bitbuf[{rbk, bj[10:1]}];
    wire bit_a = wa[ij[0]], bit_b = wb[bj[0]];
    reg [5:0] next_group;
    always @* begin
        next_group = group;
        next_group[fill_count] = bit_a;
        next_group[fill_count+3'd1] = bit_b;
    end
    wire advance = !out_valid || out_ready;
    wire emit_group = fill_count+2==bps;
    wire rd_step = estate==E_DATA && bfull[rbk] && (!emit_group || advance);
    wire last_data = dsym==body_syms-1;
    // DMRS after data symbol dsym+1 (1-based) when it is a multiple of the
    // interval and not the last one (trailing DMRS suppressed)
    wire [7:0] dn = dsym + 8'd1;
    wire dmrs_after = dmrs==1 ? dn[3:0]==0 : (dmrs==2 ? dn[4:0]==0 : (dmrs==3 ? dn[5:0]==0 : 1'b0));

    // capture-side memory write
    always @(posedge clk_bit)
        if (wr_en && !rst) packet[{cbank,c_units[AW-1:0]}] <= wr_byte;
    // emit-side memory read (registered: byte_rd valid together with nxt_ok)
    wire fetch = fetching && !nxt_ok && address<units;
    always @(posedge clk_bit)
        if (fetch) byte_rd <= packet[{ebank,address[AW-1:0]}];

    always @(posedge clk_bit) begin
        if (rst) begin
            cstate<=C_IDLE; cbank<=0; estate<=E_IDLE; ebank<=0;
            dvalid[0]<=0; dvalid[1]<=0;
            out_valid<=0; frame_done<=0; st_error<=0;
            out_bits<=0; out_n<=0; out_sc<=0; out_sym_idx<=0;
            out_stype<=0; out_fseq<=0; out_frame_start<=0; out_frame_end<=0;
            received<=0; last_due<=0; c_units<=0; c_rows<=0; c_cols<=0; col_acc<=0; square<=0;
            c_encoded<=0; sym_acc<=0; c_bps<=0; c_body<=0;
            c_info<=0; c_crc<=0; c_byte<=0; c_step<=0; c_cbits<=0; c_cst<=0; c_wire<=0;
            c_after<=C_IDLE; c_pbytes<=0; c_dmrs<=0; c_bc<=0; c_pidx<=0; c_kidx<=0;
            c_pcrc<=0; c_ndmrs<=0; dmrs<=0;
            hwire<=0; hs<=0; bps<=0; frame<=0; units<=0; rows<=0; cols<=0;
            produced<=0; encoded<=0; body_syms<=0; sc<=0; sym<=0; dsym<=0; byte_q<=0;
            hdr_content<=0; hdr_filler<=0; bit_idx<=0; fill_count<=0;
            conv_state<=0; group<=0; filler_idx<=0; byte_count<=0;
            enc_on<=0; byte_q_ok<=0; ebk<=0; esym<=0; waddr<=0; bfull[0]<=0; bfull[1]<=0;
            rbk<=0; ic<=0; ir<=0; ij<=0; bc<=0; brw<=0; bj<=0;
            r<=0; c<=0; address<=0; fetched<=0; nxt_ok<=0; fetching<=0; src_done<=0; coding<=0;
        end else begin
            frame_done<=0;
            if (out_valid && out_ready) out_valid<=0;

            // ================= capture =================
            case (cstate)
            C_IDLE: if (cfg_valid && cfg_ready) begin
                if (!legal) st_error<=1;
                else begin
                    d_frame[cbank]<=cfg_fseq; c_bps<=request_bps; d_bps[cbank]<=request_bps;
                    c_pbytes<=cfg_payload_bits[15:3]; received<=0; last_due<=cfg_payload_bits[15:3]==13'd1; c_units<=0;
                    c_dmrs<=cfg_dmrs; c_bc<=0; c_kidx<=0; c_pcrc<=32'hffffffff;
                    // v3: version 3, length, mod, crc16(4)|fec0 rs_m8(2),
                    // dmrs|fec1 conv_v27(1), c2_len 0, six user bytes
                    c_info<={8'd3,cfg_payload_bits,{5'd0,cfg_mod},{3'd4,5'd2},
                             {1'b0,cfg_dmrs,5'd1},16'd0,cfg_user};
                    c_body<=0; sym_acc<=0;
                    cstate<=C_RECV;
                end
            end
            C_RECV: if (in_valid) begin
                if (!in_ok) begin
                    st_error<=1; cstate<=C_IDLE; // abort before any RF-visible output
                end else begin
                    received<=received+1; last_due<=received+13'd2==c_pbytes; c_units<=c_units+1;
                    c_pcrc<=crc_byte(c_pcrc, in_byte);
                    if (c_bc==222) begin
                        c_bc<=0; c_pidx<=0; cstate<=C_PAR;
                        c_after<=last_due ? C_KEY : C_RECV;
                    end else begin
                        c_bc<=c_bc+1;
                        if (last_due) cstate<=C_KEY;
                    end
                end
            end
            // payload crc16 key, 2 bytes MSB first, through the same RS path
            C_KEY: begin
                c_units<=c_units+1; c_kidx<=1;
                if (c_bc==222) begin
                    c_bc<=0; c_pidx<=0; cstate<=C_PAR;
                    c_after<=c_kidx ? C_SQRT : C_KEY;
                end else begin
                    c_bc<=c_bc+1;
                    if (c_kidx) begin c_pidx<=0; c_after<=C_SQRT; cstate<=C_PAR; end
                end
            end
            // 32 parity bytes of the block just closed
            C_PAR: begin
                c_units<=c_units+1; c_pidx<=c_pidx+1;
                if (c_pidx==31) begin
                    c_bc<=0; cstate<=c_after;
                    if (c_after==C_SQRT) begin c_rows<=1; square<=1; end
                end
            end
            // At exit rows=1+floor(sqrt(units)), exactly the Python rule.
            C_SQRT: if (square<= {12'd0,c_units}) begin
                square<=square+26'(2*c_rows+1); c_rows<=c_rows+1;
            end else begin c_cols<=0; col_acc<=0; cstate<=C_COLS; end
            C_COLS: if (col_acc>=c_units) begin
                c_encoded<=({1'b0,c_units,3'd0}+18'd6)<<1; cstate<=C_COUNT;
            end
                else begin col_acc<=col_acc+c_rows; c_cols<=c_cols+1; end
            C_COUNT: if (sym_acc>=c_encoded) begin
                c_ndmrs<=c_dmrs==0 ? 8'd0 : ((c_body-8'd1) >> ({1'b0,c_dmrs}+3'd3));   // interval 2^(code+3)
                cstate<=C_SLOTS;
            end else begin sym_acc<=sym_acc+18'd216*{15'd0,c_bps}; c_body<=c_body+1; end
            // data + DMRS slots must fit MAX_PAYLOAD_SYMBOLS (Python raises)
            C_SLOTS: if ({1'b0,c_body}+{1'b0,c_ndmrs} > 9'd128) begin
                st_error<=1; cstate<=C_IDLE;           // dropped, nothing sent
            end else begin
                c_crc<=32'hffffffff; c_byte<=0; cstate<=C_CRC;
            end
            // header crc16 over the 14 info bytes, one byte per clock
            C_CRC: if (c_byte==14) begin
                c_cbits<={c_info,~c_crc[15:0]}; c_step<=0; c_cst<=0; cstate<=C_CONV;
            end else begin
                c_crc<=crc_byte(c_crc, c_info[111-8*c_byte -: 8]); c_byte<=c_byte+1;
            end
            // header conv_v27 with tail: 134 steps, 2 wire bits each
            C_CONV: begin
                c_wire[2*c_step]   <= ^(c_reg & 7'o171);
                c_wire[2*c_step+1] <= ^(c_reg & 7'o133);
                c_cst<=c_reg[5:0]; c_cbits<={c_cbits[126:0],1'b0};
                if (c_step==133) begin
                    d_hwire[cbank]<={^(c_reg & 7'o133), ^(c_reg & 7'o171), c_wire[265:0]};
                    d_units[cbank]<=c_units; d_rows[cbank]<=c_rows; d_cols[cbank]<=c_cols;
                    d_encoded[cbank]<=c_encoded; d_body[cbank]<=c_body; d_dmrs[cbank]<=c_dmrs;
                    dvalid[cbank]<=1; cbank<=!cbank; cstate<=C_IDLE;
                end else c_step<=c_step+1;
            end
            default: begin cstate<=C_IDLE; st_error<=1; end
            endcase

            // ================= prefetch =================
            // Column-major walk of the rows x cols grid, skipping virtual
            // cells (address >= units); one cell per clock.
            if (fetching && !nxt_ok) begin
                if (address<units) begin
                    nxt_ok<=1; fetched<=fetched+1;
                    if (fetched==units-1) fetching<=0;
                end
                if (r==rows-1) begin r<=0; address<=c+1; c<=c+1; end
                else begin r<=r+1; address<=address+cols; end
            end

            // ================= encoder =================
            if (enc_on && !byte_q_ok) begin
                // first byte of the frame
                if (nxt_ok) begin byte_q<=byte_rd; nxt_ok<=0; byte_q_ok<=1; end
            end else if (enc_step) begin
                produced<=produced+2; coding<=produced+18'd2<encoded;
                if (coding) begin
                    conv_state<=trellis[5:0];
                    if (!src_done) begin
                        if (bit_idx==7) begin
                            byte_count<=byte_count+1; src_done<=byte_count==units-1; bit_idx<=0;
                            if (need_byte) begin byte_q<=byte_rd; nxt_ok<=0; end
                        end else bit_idx<=bit_idx+1;
                    end
                end else filler_idx<=filler_idx+2;
                if (waddr==pairs_m1) begin
                    waddr<=0; bfull[ebk]<=1; ebk<=!ebk; esym<=esym+1;
                    if (esym==body_syms-1) enc_on<=0;
                end else waddr<=waddr+1;
            end

            // ================= emit =================
            case (estate)
            E_IDLE: if (dvalid[ebank]) begin
                hwire<=d_hwire[ebank]; bps<=d_bps[ebank]; frame<=d_frame[ebank];
                units<=d_units[ebank]; rows<=d_rows[ebank]; cols<=d_cols[ebank];
                encoded<=d_encoded[ebank]; body_syms<=d_body[ebank]; dmrs<=d_dmrs[ebank];
                r<=0; c<=0; address<=0; fetched<=0; nxt_ok<=0; fetching<=1;
                src_done<=0; coding<=1;            // units and encoded are never 0
                enc_on<=1; byte_q_ok<=0; produced<=0; byte_count<=0; bit_idx<=0;
                conv_state<=0; waddr<=0; esym<=0; ebk<=0; rbk<=0;
                bfull[0]<=0; bfull[1]<=0;
                filler_idx<=d_bps[ebank]==2 ? 12'd0 : (d_bps[ebank]==4 ? 12'd1296 : 12'd2592);
                estate<=E_TRAIN;
            end
            E_TRAIN: if (advance) begin
                out_valid<=1; out_bits<=0; out_n<=0; out_sc<=0;
                out_sym_idx<=0; out_stype<=0; out_fseq<=frame;
                out_frame_start<=1; out_frame_end<=0;
                hs<=0; sc<=0; hdr_content<=0; hdr_filler<=0; estate<=E_HEADER;
            end
            E_HEADER: if (advance) begin
                out_valid<=1; out_n<=1; out_sc<=sc; out_sym_idx<=hs<216 ? 8'd1 : 8'd2;
                out_stype<=1; out_fseq<=frame; out_frame_start<=0; out_frame_end<=0;
                if (h3_sel[hs]) begin
                    out_bits<={5'd0,hwire[hdr_content]^h3_mask[hdr_content]};
                    hdr_content<=hdr_content+1;
                end else begin
                    out_bits<={5'd0,h3_fill[hdr_filler]}; hdr_filler<=hdr_filler+1;
                end
                hs<=hs+1;
                if (sc==215) sc<=0; else sc<=sc+1;
                if (hs==431) begin
                    sym<=3; dsym<=0; fill_count<=0; group<=0;
                    ic<=0; ir<=0; ij<=0; bc<=0; brw<=6'd1; bj<=11'(gN);
                    estate<=E_DATA;
                end
            end
            E_DATA: if (rd_step) begin
                group<=next_group;
                {ic, ir, ij} <= cell_n; {bc, brw, bj} <= cell_nb;
                if (emit_group) begin
                    out_valid<=1; out_bits<=next_group; out_n<=bps;
                    out_sc<=sc; out_sym_idx<=sym; out_stype<=3; out_fseq<=frame;
                    out_frame_start<=0;
                    out_frame_end<=sc==215 && last_data;
                    fill_count<=0; group<=0;
                    if (sc==215) begin
                        sc<=0; sym<=sym+1; dsym<=dsym+1;
                        bfull[rbk]<=0; rbk<=!rbk;
                        ic<=0; ir<=0; ij<=0; bc<=0; brw<=6'd1; bj<=11'(gN);
                        if (last_data) estate<=E_FINISH;
                        else if (dmrs_after) estate<=E_DMRS;
                    end else sc<=sc+1;
                end else fill_count<=fill_count+2;
            end
            // DMRS: the training symbol re-sent, one n=0 token like TRAIN
            E_DMRS: if (advance) begin
                out_valid<=1; out_bits<=0; out_n<=0; out_sc<=0;
                out_sym_idx<=sym; out_stype<=4; out_fseq<=frame;
                out_frame_start<=0; out_frame_end<=0;
                sym<=sym+1; estate<=E_DATA;
            end
            E_FINISH: if (advance) begin
                dvalid[ebank]<=0; ebank<=!ebank; frame_done<=1; estate<=E_IDLE;
            end
            default: begin estate<=E_IDLE; st_error<=1; end
            endcase
        end
    end
endmodule
