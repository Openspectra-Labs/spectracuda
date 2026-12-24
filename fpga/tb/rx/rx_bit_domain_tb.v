// ============================================================
// rx_bit_domain_tb.v -- standalone test of the bit/FEC stage
//
// Built once (run_bd_stage.py); every scenario is a run with plusargs.
//
//   +i2=FILE    FD->BIT DATA items: fseq sym sc stype n l0..l5 ss se fs fe
//   +o1=FILE    expected output bytes: byte last fseq
//   +c1=FILE    header descriptors FD sends, one per frame in order:
//               fseq ok len mod crc fec0 fec1 dmrs c2_len user(hex)
//   +cps_num= +cps_den=  pacing: a symbol's 216 groups one per C clocks,
//               then the rest of the 288*C symbol period idle
//   +burst=1    groups back to back (worst case for the coded-bit FIFO)
//
// Emulates FD: each frame's descriptor goes first, then its DATA; a frame
// whose descriptor is not ok has its DATA dropped (FD's B1 does that).
// Checks every byte / out_last / out_fseq, the host header fields after
// each descriptor, the status flags, and valid/ready.
// ============================================================
`timescale 1ns / 1ps

module rx_bit_domain_tb;
`ifndef TB_LLR_W
`define TB_LLR_W 1
`endif
    // The i2 fixture carries 4-bit signed LLRs (v3 soft chain, > 0 = bit 0;
    // the old hard fixtures carry 0 / -1). LLR_W = 4 feeds them as they
    // are; LLR_W = 1 feeds their sign.
    localparam integer LLR_W = `TB_LLR_W;
`ifndef TB_IL2
`define TB_IL2 0
`endif
    localparam integer MAXI  = 65536;
    localparam integer MAXO  = 16384;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg         in_valid = 0;
    wire        in_ready;
    reg  [6*LLR_W-1:0] in_llr = 0;
    reg  [2:0]  in_n = 0, in_stype = 0;
    reg  [7:0]  in_sc = 0, in_sym = 0;
    reg  [1:0]  in_fseq = 0;
    reg         in_ss = 0, in_se = 0, in_fs = 0, in_fe = 0;
    reg         dsc_valid = 0;
    wire        dsc_ready;
    reg  [1:0]  d_fseq = 0, d_dmrs = 0;
    reg         d_ok = 0;
    reg  [15:0] d_len = 0, d_c2 = 0;
    reg  [7:0]  d_mod = 0;
    reg  [2:0]  d_crc = 0;
    reg  [4:0]  d_f0 = 0, d_f1 = 0;
    reg  [47:0] d_user = 0;

    wire        h_valid;
    wire [1:0]  h_dmrs;
    wire [15:0] h_len;
    wire [7:0]  h_mod;
    wire [4:0]  h_f0, h_f1;
    wire [2:0]  h_crc;
    wire        out_valid, out_last, frame_done;
    wire [7:0]  out_byte;
    wire [1:0]  out_fseq;
    wire        cb_ovf, unit_col, seq_err;
    wire [15:0] cb_hwm;

    rx_bit_domain #(.LLR_W(LLR_W), .IL2(`TB_IL2)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_llr(in_llr), .in_n(in_n),
        .in_sc(in_sc), .in_sym_idx(in_sym), .in_stype(in_stype), .in_fseq(in_fseq),
        .in_sym_start(in_ss), .in_sym_end(in_se), .in_frame_start(in_fs),
        .in_frame_end(in_fe),
        .dsc_valid(dsc_valid), .dsc_ready(dsc_ready), .dsc_fseq(d_fseq), .dsc_ok(d_ok),
        .dsc_len_bits(d_len), .dsc_mod(d_mod), .dsc_crc(d_crc), .dsc_fec0(d_f0),
        .dsc_fec1(d_f1), .dsc_dmrs(d_dmrs), .dsc_c2_len(d_c2), .dsc_user(d_user),
        .hdr_new(), .hdr_valid(h_valid), .hdr_dmrs(h_dmrs),
        .hdr_payload_len_bits(h_len), .hdr_mod_scheme(h_mod),
        .hdr_fec0(h_f0), .hdr_fec1(h_f1), .hdr_crc(h_crc), .hdr_c2_len_bytes(), .hdr_user(),
        .out_valid(out_valid), .out_byte(out_byte), .out_last(out_last),
        .out_status(), .out_crc_ok(), .out_rs_ok(),
        .out_fseq(out_fseq), .frame_done(frame_done),
        .st_cb_overflow(cb_ovf), .st_unit_collision(unit_col),
        .st_seq_err(seq_err), .st_cb_hwm(cb_hwm));

    // ---------------- files ----------------
    reg [1:0] i_fq [0:MAXI-1]; reg [7:0] i_sym [0:MAXI-1], i_sc [0:MAXI-1];
    reg [2:0] i_st [0:MAXI-1], i_n [0:MAXI-1]; reg [23:0] i_llr [0:MAXI-1];
    reg [3:0] i_mk [0:MAXI-1];
    integer ni = 0;
    reg [7:0] o_b [0:MAXO-1]; reg o_l [0:MAXO-1]; reg [1:0] o_fq [0:MAXO-1];
    integer no = 0;
    integer c_fq[0:15], c_ok[0:15], c_len[0:15], c_md[0:15], c_crc[0:15],
            c_f0[0:15], c_f1[0:15], c_dp[0:15], c_c2[0:15];
    reg [47:0] c_us[0:15];
    integer nc = 0;
    integer cps_num = 1, cps_den = 1, burst = 0, tmp;
    reg [1023:0] fname;

    task load;
        integer fd, r, a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14;
        reg [47:0] us;
        begin
            if (!$value$plusargs("i2=%s", fname)) $fatal(1, "need +i2=");
            fd = $fopen(fname, "r");
            while (!$feof(fd)) begin
                r = $fscanf(fd, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d\n",
                            a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14);
                if (r == 15) begin
                    i_fq[ni] = a0; i_sym[ni] = a1; i_sc[ni] = a2; i_st[ni] = a3; i_n[ni] = a4;
                    i_llr[ni] = {a10[3:0], a9[3:0], a8[3:0], a7[3:0], a6[3:0], a5[3:0]};
                    i_mk[ni] = {a11[0], a12[0], a13[0], a14[0]};
                    ni = ni + 1;
                end
            end
            $fclose(fd);
            if (!$value$plusargs("o1=%s", fname)) $fatal(1, "need +o1=");
            fd = $fopen(fname, "r");
            while (!$feof(fd)) begin
                r = $fscanf(fd, "%d %d %d\n", a0, a1, a2);
                if (r == 3) begin o_b[no] = a0; o_l[no] = a1[0]; o_fq[no] = a2; no = no + 1; end
            end
            $fclose(fd);
            if (!$value$plusargs("c1=%s", fname)) $fatal(1, "need +c1=");
            fd = $fopen(fname, "r");
            while (!$feof(fd)) begin
                r = $fscanf(fd, "%d %d %d %d %d %d %d %d %d %h\n", a0,a1,a2,a3,a4,a5,a6,a7,a8,us);
                if (r == 10) begin
                    c_fq[nc] = a0; c_ok[nc] = a1; c_len[nc] = a2; c_md[nc] = a3; c_crc[nc] = a4;
                    c_f0[nc] = a5; c_f1[nc] = a6; c_dp[nc] = a7; c_c2[nc] = a8; c_us[nc] = us;
                    nc = nc + 1;
                end
            end
            $fclose(fd);
            void'($value$plusargs("cps_num=%d", cps_num));
            void'($value$plusargs("cps_den=%d", cps_den));
            void'($value$plusargs("burst=%d", burst));
            $display("TB: %0d input items, %0d expected bytes, %0d descriptors, C=%0d/%0d burst=%0d",
                     ni, no, nc, cps_num, cps_den, burst);
        end
    endtask

    integer cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    // ---------------- descriptors: sent ahead of each frame, like FD ----------------
    integer ci = 0, cfg_errors = 0;
    task send_desc;
        begin
            @(negedge clk);
            d_fseq = c_fq[ci]; d_ok = c_ok[ci][0]; d_len = c_len[ci]; d_mod = c_md[ci];
            d_crc = c_crc[ci]; d_f0 = c_f0[ci]; d_f1 = c_f1[ci]; d_dmrs = c_dp[ci];
            d_c2 = c_c2[ci]; d_user = c_us[ci];
            dsc_valid = 1;
            while (!dsc_ready) @(negedge clk);
            @(negedge clk); dsc_valid = 0;
            // the host's view of the header follows the descriptor
            if (h_valid != d_ok || h_len != d_len || h_mod != d_mod || h_dmrs != d_dmrs ||
                h_f0 != d_f0 || h_f1 != d_f1 || h_crc != d_crc) begin
                cfg_errors = cfg_errors + 1;
                $display("TB: HEADER FIELDS MISMATCH for descriptor %0d", ci);
            end
            ci = ci + 1;
        end
    endtask

    // ---------------- driver (valid/ready, FD-like DATA gating) ----------------
    function integer clocks_for(input integer n);
        clocks_for = ((n + 1) * cps_num) / cps_den - (n * cps_num) / cps_den;
    endfunction

    integer ii = 0, slot = 0, rdy_low = 0;
    reg     skip_frame = 0;
    task drive;
        integer w;
        begin
            while (ii < ni) begin
                // a frame starts on its first DATA item: its descriptor first
                if (i_mk[ii][1]) begin
                    skip_frame = !c_ok[ci][0];
                    send_desc;
                end
                if (skip_frame) begin ii = ii + 1; end
                else begin
                    @(negedge clk);
                    in_valid = 1; in_fq_set(ii);
                    // in_ready is sampled mid-cycle, where it is stable; the
                    // transfer then happens on the next rising edge.
                    while (!in_ready) begin rdy_low = rdy_low + 1; @(negedge clk); end
                    @(posedge clk);
                    ii = ii + 1;
                    // pacing: groups one per C clocks, then a 72-group gap per symbol
                    if (!burst) begin
                        for (w = 1; w < clocks_for(slot); w = w + 1) begin @(negedge clk); in_valid = 0; end
                        slot = slot + 1;
                        if (i_mk[ii-1][2])
                            for (w = 0; w < 72; w = w + 1) begin
                                repeat (clocks_for(slot)) begin @(negedge clk); in_valid = 0; end
                                slot = slot + 1;
                            end
                    end
                end
            end
            @(negedge clk); in_valid = 0;
        end
    endtask

    task in_fq_set(input integer k);
        begin
            in_fseq = i_fq[k]; in_sym = i_sym[k]; in_sc = i_sc[k]; in_stype = i_st[k];
            in_n = i_n[k];
            begin : mk_llr
                integer b; reg [23:0] v;
                v = i_llr[k];
                for (b = 0; b < 6; b = b + 1)
                    if (LLR_W == 1) in_llr[b] = (b < i_n[k]) ? v[4*b+3] : 1'b0;
                    else            in_llr[b*LLR_W +: LLR_W] = (b < i_n[k]) ? v[4*b +: 4] : 4'd0;
            end
            {in_ss, in_se, in_fs, in_fe} = i_mk[k];
        end
    endtask

    // ---------------- output checker ----------------
    integer oi = 0, errors = 0, extra = 0;
    always @(posedge clk) if (!rst && out_valid) begin
        if (oi >= no) begin
            extra = extra + 1;
        end else begin
            if (out_byte != o_b[oi] || out_last != o_l[oi] || out_fseq != o_fq[oi]) begin
                errors = errors + 1;
                if (errors <= 8)
                    $display("TB: BYTE MISMATCH #%0d at %0d: got %0d last=%0d fq=%0d want %0d last=%0d fq=%0d",
                             errors, oi, out_byte, out_last, out_fseq, o_b[oi], o_l[oi], o_fq[oi]);
            end
            oi = oi + 1;
        end
    end

    // +debug=1: trace the frame-start handshake
    integer dbg = 0;
    initial void'($value$plusargs("debug=%d", dbg));
    always @(posedge clk) if (dbg && !rst) begin
        if (dut.f_start) $display("DBG %0d f_start fq=%0d", cyc, dut.fq_head);
        if (dut.vit_done) $display("DBG %0d vit_done", cyc);
        if (out_valid && out_last) $display("DBG %0d out_last", cyc);
        if (dut.cb_hv && dut.h_first && dut.sub == 0 && dut.busy && (cyc % 50000 == 0))
            $display("DBG %0d first entry waiting: busy=%0d vit_running=%0d", cyc, dut.busy, dut.frame_done);
        if (dut.acc_dat && dut.in_first) $display("DBG %0d first DATA accepted fq=%0d", cyc, in_fseq);
    end

    integer t0;
    initial begin
        load;
        repeat (5) @(posedge clk);
        rst = 0;
        drive;
        t0 = cyc;
        while (ci < nc) send_desc;          // descriptors of frames with no DATA left
        while (oi < no && cyc < t0 + 3000000) @(posedge clk);
        repeat (5000) @(posedge clk);
        $display("TB: bytes %0d/%0d, byte mismatches %0d, extra %0d; descriptors %0d/%0d, header field errors %0d",
                 oi, no, errors, extra, ci, nc, cfg_errors);
        $display("TB: flags cb_overflow=%0d unit_collision=%0d seq_err=%0d; in_ready low %0d clk",
                 cb_ovf, unit_col, seq_err, rdy_low);
        $display("TB: CB high-water %0d of %0d", cb_hwm, 128*216);
        if (oi == no && errors == 0 && extra == 0 && ci == nc && cfg_errors == 0 &&
            !cb_ovf && !unit_col && !seq_err)
            $display("TB_RESULT PASS");
        else
            $display("TB_RESULT FAIL");
        $finish;
    end
endmodule
