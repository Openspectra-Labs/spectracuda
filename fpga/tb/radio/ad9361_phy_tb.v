// ad9361_phy with Xilinx's unisim IO models: a counting pattern goes out of
// the TX pins, through the chip model and back into the RX pins. After the
// first match every sample must follow in order, one per two clocks.
`timescale 1ns/1ps
module ad9361_phy_tb;
  wire rcp,rcn,rfp,rfn,tcp,tcn,tfp,tfn,clk,rv,tr; wire [5:0] rdp,rdn,tdp,tdn; wire [11:0] ri,rq;
  reg [11:0] n=0; integer got=0,bad=0,gap=0,lat=0;
  function [11:0] qf(input [11:0] i); qf=(i*12'd1741)^12'h5a3; endfunction
  ad9361_model chip(.noise(0),.rx_clk_p(rcp),.rx_clk_n(rcn),.rx_frame_p(rfp),.rx_frame_n(rfn),.rx_data_p(rdp),.rx_data_n(rdn),
    .tx_clk_p(tcp),.tx_frame_p(tfp),.tx_data_p(tdp));
  ad9361_phy dut(.rx_clk_p(rcp),.rx_clk_n(rcn),.rx_frame_p(rfp),.rx_frame_n(rfn),.rx_data_p(rdp),.rx_data_n(rdn),
    .tx_clk_p(tcp),.tx_clk_n(tcn),.tx_frame_p(tfp),.tx_frame_n(tfn),.tx_data_p(tdp),.tx_data_n(tdn),
    .rfic_clk(clk),.rx_i(ri),.rx_q(rq),.rx_valid(rv),.tx_i(n),.tx_q(qf(n)),.tx_ready(tr));
  reg [11:0] exp=0; reg locked=0;
  always @(posedge clk) begin
    if(tr) n<=n+1;
    gap=gap+1;
    if(rv) begin
      if(!locked) begin if($time>1000&&rq===qf(ri)) begin locked=1; exp=ri+1; lat=int'(n-ri); end end
      else begin
        got=got+1; if(ri!==exp||rq!==qf(ri)||gap!=2) bad=bad+1; exp=exp+1;
      end
      gap=0;
    end
    if(got==10000||$time>400000) begin
      $display("%s: %0d samples, %0d wrong, round trip %0d samples",(got==10000&&bad==0)?"PHY PASS":"PHY FAIL",got,bad,lat); $finish; end
  end
endmodule
