// gf256.vh -- GF(256) arithmetic, polynomial 0x11D (spectracuda reed_solomon.py).
// Included inside a module body. gf_mul with one constant operand synthesizes
// to an XOR network; with two variable operands it is ~64 AND + XOR tree.
function [7:0] gf_mul(input [7:0] a, input [7:0] b);
    integer i; reg [7:0] p, x;
    begin
        p = 8'd0; x = a;
        for (i = 0; i < 8; i = i + 1) begin
            if (b[i]) p = p ^ x;
            x = x[7] ? ((x << 1) ^ 8'h1d) : (x << 1);
        end
        gf_mul = p;
    end
endfunction
