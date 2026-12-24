// ============================================================
// host_tx.v -- packets from the host DMA (64-bit words) -> modem TX port
//
// Packet, little endian, padded to whole words:
//   word 0  [15:0] magic 0x4D54   [31:16] payload bytes (1..8191)
//           [34:32] mod (1 QPSK, 2 16-QAM, 3 64-QAM)   [41:40] DMRS code
//   word 1  [47:0] user bytes of the frame header
//   word 2+ payload, byte 0 in [7:0]
// Between packets, words without the magic are skipped, so padding is free.
// A header with a bad length or mod is counted and its packet is skipped.
// The modem stores a whole frame before sending it, so the DMA may pause.
// rst must also reset the modem: a packet cut in half cannot be resumed.
// ============================================================
`timescale 1ns / 1ps

module host_tx (
    input  wire        clk,
    input  wire        rst,

    input  wire        s_valid,
    output wire        s_ready,
    input  wire [63:0] s_data,

    output wire        cfg_valid,
    input  wire        cfg_ready,
    output wire [15:0] cfg_len_bits,
    output reg  [2:0]  cfg_mod,
    output reg  [1:0]  cfg_dmrs,
    output reg  [47:0] cfg_user,
    output reg  [1:0]  cfg_fseq,
    output wire        byte_valid,
    input  wire        byte_ready,
    output wire [7:0]  byte_data,
    output wire        byte_last,

    output reg  [15:0] st_sent,        // packets handed to the modem
    output reg  [15:0] st_bad          // packets skipped
);
    localparam [15:0] MAGIC = 16'h4D54;
    localparam S_HDR = 3'd0, S_USER = 3'd1, S_CFG = 3'd2, S_LOAD = 3'd3,
               S_BYTES = 3'd4, S_SKIP = 3'd5;
    reg [2:0]  st;
    reg [12:0] left;                   // payload bytes not yet sent
    reg [12:0] len;
    reg [13:0] skip;                   // words to skip
    reg [63:0] w;
    reg [2:0]  bi;

    assign s_ready      = !rst && (st == S_HDR || st == S_USER || st == S_LOAD || st == S_SKIP);
    assign cfg_valid    = st == S_CFG;
    assign cfg_len_bits = {len, 3'd0};
    assign byte_valid   = st == S_BYTES;
    assign byte_data    = w[7:0];
    assign byte_last    = left == 13'd1;

    wire [15:0] h_len = s_data[31:16];
    wire        h_ok  = h_len != 16'd0 && h_len[15:13] == 3'd0 &&
                        s_data[34:32] >= 3'd1 && s_data[34:32] <= 3'd3;
    always @(posedge clk) begin
        if (rst) begin
            st <= S_HDR; cfg_fseq <= 2'd0; st_sent <= 16'd0; st_bad <= 16'd0;
        end else case (st)
            S_HDR: if (s_valid && s_data[15:0] == MAGIC) begin
                len <= h_len[12:0]; left <= h_len[12:0];
                cfg_mod <= s_data[34:32]; cfg_dmrs <= s_data[41:40];
                skip <= 14'({1'b0, h_len} + 17'd7 >> 3) + 14'd1;       // user + payload
                if (h_ok) st <= S_USER;
                else begin st <= S_SKIP; st_bad <= st_bad + 16'd1; end
            end
            S_USER: if (s_valid) begin cfg_user <= s_data[47:0]; st <= S_CFG; end
            S_CFG:  if (cfg_ready) begin
                cfg_fseq <= cfg_fseq + 2'd1; st_sent <= st_sent + 16'd1; st <= S_LOAD;
            end
            S_LOAD: if (s_valid) begin w <= s_data; bi <= 3'd0; st <= S_BYTES; end
            S_BYTES: if (byte_ready) begin
                w <= w >> 8; bi <= bi + 3'd1; left <= left - 13'd1;
                if (byte_last)        st <= S_HDR;
                else if (bi == 3'd7)  st <= S_LOAD;
            end
            S_SKIP: if (s_valid) begin
                skip <= skip - 14'd1;
                if (skip == 14'd1) st <= S_HDR;
            end
            default: st <= S_HDR;
        endcase
    end
endmodule
