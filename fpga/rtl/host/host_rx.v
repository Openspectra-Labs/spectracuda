// ============================================================
// host_rx.v -- modem RX port -> packets for the host DMA (64-bit words)
//
// Packet, little endian (fields where host_tx has them):
//   word 0  [15:0] magic 0x4D52   [31:16] payload bytes   [34:32] mod
//           [41:40] DMRS code   [44] CRC ok   [45] RS ok   [63:48] sequence
//   word 1  [47:0] user bytes of the frame header
//   word 2+ payload, then zeros up to a multiple of 64 words (512 bytes)
// m_last marks the packet's last word. The padding is needed: LitePCIe's
// DMA writer waits for a full PCIe payload (at most 512 bytes) of data.
//
// The modem cannot be paused, so a frame is written to a 16 KB buffer and
// becomes visible only when its status is in. If it does not fit, the whole
// frame is dropped: the host sees a gap in the sequence number, never a
// broken packet. Frames with a bad CRC are delivered, marked as such.
//
// hdr_new arrives ahead of the frame's bytes, possibly during the previous
// frame's: headers wait in a FIFO. The three clocks of header writing after
// `status` are free: the next frame's first byte is hundreds away (RS).
// ============================================================
`timescale 1ns / 1ps

module host_rx #(
    parameter integer AW = 11                  // 2048 x 64 bits = 4 BRAM
)(
    input  wire        clk,
    input  wire        rst,

    input  wire        hdr_new,
    input  wire [2:0]  hdr_mod,
    input  wire [1:0]  hdr_dmrs,
    input  wire [47:0] hdr_user,
    input  wire        byte_valid,
    input  wire [7:0]  byte_data,
    input  wire        status,
    input  wire        crc_ok,
    input  wire        rs_ok,

    output wire        m_valid,
    input  wire        m_ready,
    output wire [63:0] m_data,
    output wire        m_last,

    output reg  [15:0] st_frames,              // frames decoded = next sequence
    output reg  [15:0] st_dropped              // of these, lost to a full buffer
);
    localparam [15:0] MAGIC = 16'h4D52;
    (* ram_style = "block" *) reg [63:0] mem [0:(1<<AW)-1];

    localparam W_RUN = 2'd0, W_FLUSH = 2'd1, W_H0 = 2'd2, W_H1 = 2'd3;
    reg  [1:0]    ws;

    wire        hf_v;
    wire [52:0] hf;
    sync_fifo_fwft #(.WIDTH(53), .DEPTH(8)) u_hdr (
        .clk(clk), .rst(rst), .push(hdr_new), .push_data({hdr_mod, hdr_dmrs, hdr_user}),
        .head_valid(hf_v), .head_data(hf), .pop(ws == W_H1 && hf_v),
        .level(), .full(), .overflow(), .underflow());

    // ---- write side ----
    reg  [AW:0]   base, wa;                    // frame start, next payload word
    reg  [AW:0]   rd;                          // oldest word still in use
    reg  [63:0]   acc;
    reg  [12:0]   cnt;                         // payload bytes
    reg           drop, crc_q, rs_q;
    wire          full = (wa - rd) >= (AW+1)'(1 << AW);
    wire          word_done = ws == W_RUN && byte_valid && cnt[2:0] == 3'd7;
    wire          flush     = ws == W_FLUSH && cnt[2:0] != 3'd0;
    wire [AW:0]   end_a     = wa;              // one past the payload
    reg           we;
    reg  [AW-1:0] waddr;
    reg  [63:0]   wdata;
    always @(posedge clk) begin
        we <= 1'b0;
        if (rst) begin
            ws <= W_RUN; base <= 0; wa <= 2; cnt <= 13'd0; acc <= 64'd0; drop <= 1'b0;
            st_frames <= 16'd0; st_dropped <= 16'd0;
        end else begin
            if (byte_valid && ws == W_RUN) begin
                acc <= (cnt[2:0] == 3'd0) ? {56'd0, byte_data}
                                          : acc | ({56'd0, byte_data} << {cnt[2:0], 3'd0});
                cnt <= cnt + 13'd1;
            end
            if (word_done || flush) begin
                if (full) drop <= 1'b1;
                else begin we <= !drop; wa <= wa + 1'b1; end
                waddr <= wa[AW-1:0];
                wdata <= flush ? acc : acc | ({56'd0, byte_data} << 56);
            end
            case (ws)
            W_RUN:   if (status) begin crc_q <= crc_ok; rs_q <= rs_ok; ws <= W_FLUSH; end
            W_FLUSH: ws <= W_H0;
            W_H0: begin
                we <= !drop; waddr <= base[AW-1:0];
                wdata <= {st_frames, 2'd0, rs_q, crc_q, 2'd0, hf[49:48], 5'd0, hf[52:50], 3'd0, cnt, MAGIC};
                ws <= W_H1;
            end
            default: begin
                we <= !drop; waddr <= base[AW-1:0] + 1'b1; wdata <= {16'd0, hf[47:0]};
                st_frames <= st_frames + 16'd1;
                if (drop) begin st_dropped <= st_dropped + 16'd1; wa <= base + 2'd2; end
                else      begin base <= end_a; wa <= end_a + 2'd2; end
                cnt <= 13'd0; drop <= 1'b0; ws <= W_RUN;
            end
            endcase
        end
    end
    always @(posedge clk) if (we) mem[waddr] <= wdata;
    // the last write lands one clock after `base` moves
    reg [AW:0] seen;
    always @(posedge clk) seen <= rst ? {(AW+1){1'b0}} : base;

    // ---- read side: one word per two clocks, 500 MB/s ----
    localparam R_READ = 2'd0, R_OUT = 2'd1, R_PAD = 2'd2;
    reg  [1:0]  rs;
    reg  [63:0] q;
    reg         first;
    reg  [10:0] left;                          // words left after this one
    reg  [5:0]  pos;                           // word index modulo 64
    wire [13:0] h_words = {1'b0, q[28:16]} + 14'd7;
    wire [10:0] left_now = first ? h_words[13:3] + 11'd1 : left;
    assign m_valid = rs == R_OUT || rs == R_PAD;
    assign m_data  = rs == R_PAD ? 64'd0 : q;
    assign m_last  = pos == 6'd63 && (rs == R_PAD || left_now == 11'd0);
    always @(posedge clk) q <= (rs == R_READ) ? mem[rd[AW-1:0]] : q;
    always @(posedge clk) begin
        if (rst) begin rs <= R_READ; rd <= 0; first <= 1'b1; pos <= 6'd0; end
        else case (rs)
            R_READ: if (rd != seen) rs <= R_OUT;
            R_OUT: if (m_ready) begin
                rd <= rd + 1'b1; pos <= pos + 6'd1; left <= left_now - 11'd1; first <= 1'b0;
                if (left_now != 11'd0) rs <= R_READ;
                else begin first <= 1'b1; rs <= (pos == 6'd63) ? R_READ : R_PAD; end
            end
            default: if (m_ready) begin
                pos <= pos + 6'd1;
                if (pos == 6'd63) rs <= R_READ;
            end
        endcase
    end
endmodule
