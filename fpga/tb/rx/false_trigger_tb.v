// false_trigger_tb.v -- a long stream of frames through rx_top.
// Driven by sim/run_false_trigger.py and sim/run_mobility.py. 100 MHz, clocks
// per sample = num/den, default 5/2 = 40 Msps.
// Plusargs: +stim=<hex> +n=<samples> +out=<file> [+num= +den=]. Output lines:
//   D <sample>        detection     U <byte>   payload byte
//   S <crc_ok> <rs_ok>  end of a frame
`timescale 1ns / 1ps

module false_trigger_tb;
    reg clk = 0, clk_bd = 0, rst = 1;
    always #5 clk = ~clk;          // 100 MHz
    always #4 clk_bd = ~clk_bd;    // 125 MHz

    reg signed [15:0] in_i = 0, in_q = 0;
    reg in_valid = 0;
    wire unit_valid, status, crc_ok, rs_ok;
    wire [7:0] unit;

    rx_top dut (
        .clk(clk), .rst(rst), .clk_bd(clk_bd), .in_i(in_i), .in_q(in_q), .in_valid(in_valid),
        .hdr_new(), .hdr_valid(), .payload_len_bits(), .mod_scheme(), .fec0_code(), .fec1_code(),
        .crc_code(), .dmrs_code(), .c2_len_bytes(), .user_data(), .out_unit(unit),
        .out_unit_valid(unit_valid), .frame_done(), .out_unit_last(), .out_status(status),
        .out_crc_ok(crc_ok), .out_rs_ok(rs_ok), .fifo_overflow(),
        .fd_err(), .fd_b1_hwm(), .fd_b2_hwm(), .bd_err(), .bd_cb_hwm());

    reg [31:0] stim [0:1999999];
    string stim_path, out_path;
    integer n, i, f, num = 5, den = 2;

    always @(posedge clk)
        if (!rst && dut.u_td.u_fs.detected) $fwrite(f, "D %0d\n", i);
    always @(posedge clk_bd) if (!rst) begin
        if (unit_valid) $fwrite(f, "U %0d\n", unit);
        if (status)     $fwrite(f, "S %0d %0d\n", crc_ok, rs_ok);
    end

    initial begin
        if (!$value$plusargs("stim=%s", stim_path) || !$value$plusargs("out=%s", out_path) ||
            !$value$plusargs("n=%d", n)) $fatal(1, "need +stim +out +n");
        void'($value$plusargs("num=%d", num)); void'($value$plusargs("den=%d", den));
        $readmemh(stim_path, stim, 0, n - 1);
        f = $fopen(out_path, "w");
        i = 0;
        repeat (8) @(posedge clk);
        rst = 0;
        @(posedge clk);
        for (i = 0; i < n; i = i + 1) begin
            @(negedge clk);
            in_i = stim[i][31:16]; in_q = stim[i][15:0]; in_valid = 1;
            repeat (((i + 1) * num) / den - (i * num) / den - 1) begin
                @(negedge clk);
                in_valid = 0;
            end
        end
        @(negedge clk);
        in_valid = 0;
        repeat (60000) @(posedge clk);
        $fclose(f);
        $finish;
    end
endmodule
