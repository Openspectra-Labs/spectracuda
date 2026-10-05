`timescale 1ns / 1ps
// Feeds frames from +in=FILE: per frame a line "E" then E coded bytes (hex,
// one per line). Prints every output message byte as "B <byte> <cw_last>
// <cw_ok> <frame_last>". +gap=1 inserts input gaps.
module rs_dec_tb;
    reg clk = 0, rst = 1; always #4 clk = ~clk;
    reg start = 0, v = 0; reg [7:0] b = 0; reg [13:0] e = 0;
    wire rdy, ov, cwl, cwok, fl; wire [7:0] ob;
    rs_dec dut(.clk(clk), .rst(rst), .start(start), .e_bytes(e), .in_valid(v), .in_ready(rdy),
               .in_byte(b), .out_valid(ov), .out_byte(ob), .out_cw_last(cwl), .out_cw_ok(cwok),
               .out_frame_last(fl));
    integer fd, rc, n, i, x, gap = 0, frames = 0, done = 0, cyc = 0;
    reg [1023:0] fn;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (ov) $display("B %0d %0d %0d %0d", ob, cwl, cwok, fl);
        if (ov && fl) done = done + 1;
        if (cyc > 5000000) $fatal(1, "timeout");
    end
    initial begin
        if (!$value$plusargs("in=%s", fn)) $fatal(1, "need +in");
        void'($value$plusargs("gap=%d", gap));
        fd = $fopen(fn, "r"); repeat (4) @(negedge clk); rst = 0; @(negedge clk);
        while ($fscanf(fd, "%d\n", n) == 1) begin
            e = 14'(n); start = 1; @(negedge clk); start = 0;
            for (i = 0; i < n; i = i + 1) begin
                rc = $fscanf(fd, "%h\n", x);
                v = 1; b = 8'(x);
                @(posedge clk); while (!rdy) @(posedge clk);
                #1; v = 0;
                @(negedge clk);
                if (gap != 0 && (i % 7) == 3) repeat (5) @(negedge clk);
            end
            frames = frames + 1;
        end
        wait (done == frames); repeat (5) @(negedge clk);
        $display("TB_DONE %0d cycles %0d", frames, cyc); $finish;
    end
endmodule
