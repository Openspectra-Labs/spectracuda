// AD9361 sample port in 1R1T LVDS DDR, with its TX looped to its RX.
// Decodes the TX pins only from FB_CLK / TX_FRAME, as the chip does. Its own
// 80.006 MHz DATA_CLK (40.003 MSPS) drifts against the FPGA clocks. Delays of
// a quarter clock stand for the chip's tuned clock/data delays.
// noise: rms on each of I / Q, in LSB of the modem's 16-bit samples.
`timescale 1ns/1ps
module ad9361_model #(parameter real HALF=6.2495)(
  input integer noise,
  output wire rx_clk_p,rx_clk_n,output reg rx_frame_p,output wire rx_frame_n,
  output reg [5:0] rx_data_p,output wire [5:0] rx_data_n,
  input wire tx_clk_p,tx_frame_p,input wire [5:0] tx_data_p);
  reg dclk=0; always #(HALF) dclk=~dclk;
  assign rx_clk_p=dclk,rx_clk_n=~dclk,rx_frame_n=~rx_frame_p,rx_data_n=~rx_data_p;
  initial begin rx_frame_p=0; rx_data_p=0; end
  // TX pins -> sample
  reg [5:0] mi=0,mq=0,li=0; reg f=0; reg signed [11:0] si=0,sq=0;
  always @(posedge tx_clk_p) begin #(HALF/2); f=tx_frame_p; if(f) mi=tx_data_p; else li=tx_data_p; end
  always @(negedge tx_clk_p) begin #(HALF/2); if(f) mq=tx_data_p; else begin si={mi,li}; sq={mq,tx_data_p}; end end
  // sample -> RX pins
  integer k,ni,nq; reg signed [11:0] oi=0,oq=0; reg ph=0;
  function signed [11:0] c12(input integer x); c12=x>2047?12'sd2047:(x<-2048?-12'sd2048:12'(x)); endfunction
  always @(negedge dclk) begin
    #(HALF/2);
    if(!ph) begin
      ni=0; nq=0;
      if(noise!=0) for(k=0;k<12;k=k+1) begin ni=ni+$urandom_range(noise,0); nq=nq+$urandom_range(noise,0); end
      oi=c12(int'(si)+(ni-6*noise)/16); oq=c12(int'(sq)+(nq-6*noise)/16);
    end
    rx_frame_p=!ph; rx_data_p=ph?oi[5:0]:oi[11:6];
    #(HALF); rx_data_p=ph?oq[5:0]:oq[11:6];
    ph=!ph;
  end
endmodule
