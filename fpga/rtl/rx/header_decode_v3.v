// ============================================================
// header_decode_v3.v -- protected frame header, serial Viterbi (option B)
//
// Port of spectracuda HeaderCodec.decode_bits at the pinned v3 reference
// (fpga/sim/golden_ref_v3.py; tables from fpga/gen/emit_header3.py):
//
//   432 header slots (2 BPSK symbols) --select--> 268 wire bits
//   wire ^ mask --> conv_v27 hard Viterbi, 134 steps, zero tail --> 128 bits
//   128 = 112 info bits || crc16 (big-endian); crc16 = liquid crc (32-bit
//   reflected register, poly 0xA001, init all-ones, complemented)
//   byte 0 version | 1-2 payload_len_bits | 3 mod_scheme | 4 crc(3)|fec0(5)
//   byte 5 rsvd(1)|dmrs_period(2)|fec1(5) | 6-7 c2_len_bytes | 8-13 user
//
// fields_valid = crc ok AND every code known AND c2_len_bytes <= C2_MAX_BYTES
// (decode_bits raises on any of these).
//
// WHY A PRIVATE, SERIAL DECODER: header decode -> C1 publication must not
// wait behind the payload Viterbi's backlog (up to ~46 us measured, more
// than B1's 5 symbols at 40 Msps), and a full-rate decoder costs ~4,300
// LUT for 134 steps per frame. This one does 8 states per clock:
//   ACS        134 steps x 8 clocks          ~1,080 clocks
//   traceback  134 steps x 2 clocks          ~270
//   crc + parse                              ~20
// ~11 us at 125 MHz, ~1.5 OFDM symbols of B1 at 40 Msps.
//
// TRELLIS (as viterbi_dec.v / spectracuda viterbi.py): reg = (state<<1)|b,
// next = reg & 63, out1 = parity(reg & 0o171) FIRST, out2 = parity(reg &
// 0o133). New state ns comes from pa = ns>>1 (reg_a = ns) or pb = pa + 32
// (reg_b = ns | 64, whose outputs are reg_a's inverted): bm_b = 2 - bm_a.
// 8-bit modulo path metrics, compared by the sign of the difference; state
// 0 starts at 0, all others at 60; ties pick pa -- all as viterbi_dec.v.
//
// STORAGE.
//   Path metrics: 16 words x 64 bits (2 banks, one per step parity, x 8
//   groups of 8 states, state 8k+i at bits [8i +: 8] of word k). Group g
//   of a step reads old states 4g..4g+3 (half g[0] of word g>>1) and
//   32+4g..32+4g+3 (half g[0] of word 4+(g>>1)): two reads per clock ->
//   two LUT-RAM copies, written together. No 64-to-8 read mux.
//   Decisions: 134 steps x 64 bits = 8,576 bits in one RAMB18, word
//   address {step, group} (8 bits per ACS clock, one write per clock).
//   Traceback reads {step, state[5:3]} and takes bit state[2:0]; the
//   BRAM read takes a clock and the next address needs that bit, so
//   2 clocks per step.
// ============================================================
`timescale 1ns / 1ps
`include "header3_params.vh"

module header_decode_v3 (
    input  wire        clk,
    input  wire        rst,
    input  wire        in_bit,      // hard decision of a header slot
    input  wire        in_valid,
    input  wire        in_sof,      // first slot of a header
    output reg         done,        // fields below are valid this cycle and after
    output reg         fields_valid,
    output reg         crc_ok,
    output reg  [7:0]  protocol_version,
    output reg  [15:0] payload_len_bits,
    output reg  [7:0]  mod_scheme,
    output reg  [3:0]  bits_per_symbol,
    output reg  [2:0]  crc_code,
    output reg  [4:0]  fec0_code,
    output reg  [4:0]  fec1_code,
    output reg  [1:0]  dmrs_code,
    output reg  [15:0] c2_len_bytes,
    output reg  [47:0] user_data
);
    localparam integer N_WIRE  = `HDR3_WIRE_BITS;      // 268
    localparam integer N_SLOTS = `HDR3_SLOTS;          // 432
    localparam integer N_STEP  = N_WIRE / 2;           // 134
    localparam integer N_DEC   = N_STEP;               // decoded incl. 6 tail
    localparam integer SLOT_W  = $clog2(N_SLOTS);

    reg [0:0] mask [0:N_WIRE-1];
    reg [0:0] sel  [0:N_SLOTS-1];
    initial begin
        $readmemh(`HDR3_MASK_MEM, mask);
        $readmemh(`HDR3_SEL_MEM, sel);
    end
    // bits per symbol per mod_scheme code (bpsk0 qpsk1 qam16_2 qam64_3 qam256_4)
    function [3:0] bps_of(input [7:0] m);
        case (m)
            8'd0: bps_of = 4'd1;  8'd1: bps_of = 4'd2;  8'd2: bps_of = 4'd4;
            8'd3: bps_of = 4'd6;  8'd4: bps_of = 4'd8;  default: bps_of = 4'd0;
        endcase
    endfunction

    localparam S_COLLECT = 3'd0, S_ACS = 3'd1, S_TB = 3'd2, S_CRC = 3'd3, S_OUT = 3'd4;
    reg [2:0]        state;
    reg [N_WIRE-1:0] wb;           // descrambled wire bits; ACS consumes wb[1:0], then >> 2
    reg [8:0]        cnt;          // wire bits collected
    reg [SLOT_W-1:0] slot;
    reg [7:0]        t;            // trellis step
    reg [2:0]        g;            // group of 8 new states within the step
    reg              p;            // path-metric bank holding the OLD metrics

    // ================= path metrics: two LUT-RAM copies =================
    (* ram_style = "distributed" *) reg [63:0] pm_a [0:15];   // read port 1: low-half sources
    (* ram_style = "distributed" *) reg [63:0] pm_b [0:15];   // read port 2: high-half sources
    wire [63:0] wlo = pm_a[{p, 1'b0, g[2:1]}];
    wire [63:0] whi = pm_b[{p, 1'b1, g[2:1]}];
    // old metrics of states 4g..4g+3 and 32+4g..32+4g+3 (step 0: initial values)
    function [7:0] init_pm(input [5:0] s); init_pm = (s == 6'd0) ? 8'd0 : 8'd60; endfunction
    reg  [7:0] olda [0:3], oldb [0:3];
    integer q;
    always @* begin
        for (q = 0; q < 4; q = q + 1) begin
            olda[q] = (t == 8'd0) ? init_pm(6'(4*g + q))      : wlo[(g[0]*4 + q)*8 +: 8];
            oldb[q] = (t == 8'd0) ? init_pm(6'(32 + 4*g + q)) : whi[(g[0]*4 + q)*8 +: 8];
        end
    end
    // ACS for the 8 new states ns = 8g + j
    function par7(input [6:0] x); par7 = ^x; endfunction
    reg [63:0] new_w;
    reg [7:0]  dec8;
    integer j;
    always @* begin : acs
        reg [5:0] ns; reg [1:0] bma, bmb; reg [7:0] ca, cb;
        for (j = 0; j < 8; j = j + 1) begin
            ns  = {g, 3'(j)};
            bma = {1'b0, wb[0] ^ par7({1'b0, ns} & 7'o171)} + {1'b0, wb[1] ^ par7({1'b0, ns} & 7'o133)};
            bmb = 2'd2 - bma;
            ca  = olda[j >> 1] + {6'd0, bma};
            cb  = oldb[j >> 1] + {6'd0, bmb};
            if ($signed(cb - ca) < 0) begin new_w[8*j +: 8] = cb; dec8[j] = 1'b1; end
            else                      begin new_w[8*j +: 8] = ca; dec8[j] = 1'b0; end
        end
    end
    always @(posedge clk)
        if (state == S_ACS) begin
            pm_a[{~p, g}] <= new_w;
            pm_b[{~p, g}] <= new_w;
        end

    // ================= decisions: one RAMB18, {step, group} x 8 bits =================
    (* ram_style = "block" *) reg [7:0] decram [0:2047];
    reg  [5:0] ts;                 // traceback state
    reg        tph;                // traceback phase: 0 issue read, 1 use data
    reg  [7:0] rd_q;
    always @(posedge clk) begin
        if (state == S_ACS) decram[{t, g}] <= dec8;
        rd_q <= decram[{t, ts[5:3]}];
    end

    // ================= decoded bits, crc, fields =================
    reg [N_DEC-1:0] dbits;         // after traceback: dbits[N_DEC-1] = step 0's bit
    reg [31:0]      crc;
    reg [3:0]       cbyte;
    function [31:0] crc_byte(input [31:0] c_in, input [7:0] d);
        integer i; reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1) c = c[0] ? ((c >> 1) ^ 32'h0000a001) : (c >> 1);
            crc_byte = c;
        end
    endfunction
    function [7:0] dbyte(input integer k);       // k-th decoded byte, MSB first
        dbyte = dbits[N_DEC-1-8*k -: 8];
    endfunction
    wire [7:0]  b3 = dbyte(3), b4 = dbyte(4), b5 = dbyte(5);
    wire [31:0] MOD_VALID = `HDR3_MOD_VALID;
    wire [7:0]  CRC_VALID = `HDR3_CRC_VALID;
    wire [31:0] FEC_VALID = `HDR3_FEC_VALID;
    wire mod_ok   = (b3 <= `HDR3_MOD_CODE_MAX) && MOD_VALID[b3[4:0]];
    wire c2_ok    = {dbyte(6), dbyte(7)} <= `HDR3_C2_MAX_BYTES;
    wire codes_ok = mod_ok && CRC_VALID[b4[7:5]] && FEC_VALID[b4[4:0]] && FEC_VALID[b5[4:0]] && c2_ok;
    wire [15:0] key = {dbyte(14), dbyte(15)};

    always @(posedge clk) begin
        if (rst) begin
            state <= S_COLLECT; cnt <= 9'd0; slot <= 0; done <= 1'b0;
            fields_valid <= 1'b0; crc_ok <= 1'b0; t <= 8'd0; g <= 3'd0; p <= 1'b0;
        end else begin
            done <= 1'b0;
            if (in_valid && in_sof) begin
                // a new header always restarts (a truncated previous one is dropped)
                state <= S_COLLECT; slot <= SLOT_W'(1);
                if (sel[0]) begin wb[0] <= in_bit ^ mask[0]; cnt <= 9'd1; end
                else cnt <= 9'd0;
            end else case (state)
            S_COLLECT: if (in_valid) begin
                slot <= slot + 1'b1;
                if (sel[slot] && cnt < N_WIRE) begin
                    wb[cnt] <= in_bit ^ mask[cnt];
                    cnt <= cnt + 1'b1;
                    if (cnt == N_WIRE - 1) begin
                        state <= S_ACS; t <= 8'd0; g <= 3'd0; p <= 1'b0;
                    end
                end
            end
            S_ACS: begin
                // one group of 8 states per clock; 8 clocks per trellis step
                if (g == 3'd7) begin
                    g <= 3'd0; p <= ~p; wb <= wb >> 2;
                    if (t == 8'(N_STEP - 1)) begin
                        state <= S_TB; ts <= 6'd0; tph <= 1'b0;   // zero tail: end in state 0
                    end else t <= t + 1'b1;
                end else g <= g + 1'b1;
            end
            S_TB: begin
                // t counts down; phase 0 presents {t, ts[5:3]}, phase 1 uses the word
                tph <= ~tph;
                if (tph) begin
                    dbits <= {ts[0], dbits[N_DEC-1:1]};                  // input bit of step t
                    ts    <= rd_q[ts[2:0]] ? {1'b1, ts[5:1]} : {1'b0, ts[5:1]};   // pb : pa
                    if (t == 8'd0) begin
                        state <= S_CRC; crc <= 32'hffffffff; cbyte <= 4'd0;
                    end else t <= t - 1'b1;
                end
            end
            S_CRC: if (cbyte == 4'd14) state <= S_OUT;
                else begin crc <= crc_byte(crc, dbyte(cbyte)); cbyte <= cbyte + 1'b1; end
            S_OUT: begin
                done             <= 1'b1;
                crc_ok           <= (~crc[15:0]) == key;
                fields_valid     <= ((~crc[15:0]) == key) && codes_ok;
                protocol_version <= dbyte(0);
                payload_len_bits <= {dbyte(1), dbyte(2)};
                mod_scheme       <= b3;
                bits_per_symbol  <= mod_ok ? bps_of(b3) : 4'd0;
                crc_code         <= b4[7:5];
                fec0_code        <= b4[4:0];
                fec1_code        <= b5[4:0];
                dmrs_code        <= b5[6:5];
                c2_len_bytes     <= {dbyte(6), dbyte(7)};
                user_data        <= {dbyte(8), dbyte(9), dbyte(10), dbyte(11), dbyte(12), dbyte(13)};
                state            <= S_COLLECT; cnt <= 9'd0;
            end
            default: state <= S_COLLECT;
            endcase
        end
    end
endmodule
