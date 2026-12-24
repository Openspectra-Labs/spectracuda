// Minimal models of the 7-series IO primitives ad9361_phy uses, for Verilator.
// sim/radio/run_phy_xsim.sh checks ad9361_phy with Xilinx's own unisim models.
`timescale 1ns/1ps
module IBUFDS(input I,IB,output O); assign O=I; endmodule
module OBUFDS(input I,output O,OB); assign O=I; assign OB=!I; endmodule
module BUFG(input I,output O); assign O=I; endmodule
module IDDR #(parameter DDR_CLK_EDGE="SAME_EDGE_PIPELINED")(input C,CE,D,R,S,output reg Q1,Q2);
  reg r=0,f=0; initial begin Q1=0;Q2=0; end
  always @(posedge C) begin r<=D; Q1<=r; Q2<=f; end
  always @(negedge C) f<=D;
endmodule
module ODDR #(parameter DDR_CLK_EDGE="SAME_EDGE")(input C,CE,D1,D2,R,S,output Q);
  reg a=0,b=0; always @(posedge C) begin a<=D1; b<=D2; end
  assign Q=C?a:b;
endmodule
