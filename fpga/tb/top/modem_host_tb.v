`timescale 1ns/1ps
// modem_host_top: packets in on the DMA stream, over the AD9361 pins
// (looped by the chip model) and back out as packets, 40 MSPS.
//   phase 1: 10 good packets back to back with junk words, zero padding and
//            two bad headers between them; the RX side pauses at random
//   phase 2: the RX side stops for 300,000 clocks while 12 frames of 2,000
//            bytes arrive: whole frames must drop, the rest must be perfect
module modem_host_tb;
  reg clk=0, cb=0, rst=1; always #5 clk=~clk; always #4 cb=~cb;
  localparam integer N1=10,N2=12,NP=N1+N2;
  integer len[0:NP-1],md[0:NP-1],dm[0:NP-1],i;
  initial begin
    len[0]=1;md[0]=1;dm[0]=0; len[1]=8;md[1]=1;dm[1]=0; len[2]=8;md[2]=1;dm[2]=0; len[3]=250;md[3]=2;dm[3]=1;
    len[4]=7500;md[4]=3;dm[4]=3; len[5]=496;md[5]=3;dm[5]=0; len[6]=497;md[6]=3;dm[6]=0; len[7]=8191;md[7]=3;dm[7]=0;
    len[8]=3750;md[8]=2;dm[8]=1; len[9]=1500;md[9]=1;dm[9]=2;
    for(i=N1;i<NP;i=i+1) begin len[i]=2000;md[i]=3;dm[i]=0; end
  end
  function [7:0] pay(input integer f, input integer n);
    integer x; begin x=(n+1)*32'h9E3779B1 ^ (f+1)*32'h85EBCA6B; x=x^(x>>>15); x=x*32'h2C1B3C6D; pay=x[19:12]; end
  endfunction
  function [47:0] usr(input integer f); usr=48'h0123456789ab^{16'(f*257),32'(f*32'h9E3779B1)}; endfunction
  reg sv=0,mr=0; reg [63:0] sd=0; wire sr,mv,ml; wire [63:0] m; wire [15:0] sent,bad,frames,dropped,flags;
  wire rcp,rcn,rfp,rfn,tcp,tcn,tfp,tfn; wire [5:0] rdp,rdn,tdp,tdn;
  ad9361_model chip(.noise(0),.rx_clk_p(rcp),.rx_clk_n(rcn),.rx_frame_p(rfp),.rx_frame_n(rfn),.rx_data_p(rdp),.rx_data_n(rdn),
    .tx_clk_p(tcp),.tx_frame_p(tfp),.tx_data_p(tdp));
  modem_host_top dut(.clk(clk),.clk_bit(cb),.modem_rst(rst),.s_valid(sv),.s_ready(sr),.s_data(sd),
    .m_valid(mv),.m_ready(mr),.m_data(m),.m_last(ml),.st_tx_sent(sent),.st_tx_bad(bad),.st_rx_frames(frames),
    .st_rx_dropped(dropped),.st_flags(flags),
    .rfic_rx_clk_p(rcp),.rfic_rx_clk_n(rcn),.rfic_rx_frame_p(rfp),.rfic_rx_frame_n(rfn),.rfic_rx_data_p(rdp),.rfic_rx_data_n(rdn),
    .rfic_tx_clk_p(tcp),.rfic_tx_clk_n(tcn),.rfic_tx_frame_p(tfp),.rfic_tx_frame_n(tfn),.rfic_tx_data_p(tdp),.rfic_tx_data_n(tdn));
  // ---- host -> modem ----
  task word(input [63:0] d); begin
    sv=1; sd=d; @(negedge cb); while(!took) @(negedge cb); sv=0;
    if($urandom_range(7,0)==0) repeat($urandom_range(5,1)) @(negedge cb); end endtask
  reg took=0; always @(posedge cb) took<=sv&&sr;
  integer p,k,b; reg [63:0] w; reg txd=0;
  initial begin
    repeat(20) @(negedge cb); rst=0; repeat(50) @(negedge cb);
    for(p=0;p<NP;p=p+1) begin
      if(p==N1) while(got<N1) @(negedge cb);
      if(p==3) begin word(64'hdeadbeef_00000000); repeat(9) word(0); end
      // bad mod, then too long: each followed by words that look like headers
      if(p==4) begin word({22'd0,2'd0,5'd0,3'd4,16'd24,16'h4D54}); repeat(4) word({29'd0,3'd1,16'd8,16'h4D54}); end
      if(p==5) begin word({29'd0,3'd1,16'd8192,16'h4D54}); repeat(1025) word({29'd0,3'd1,16'd8,16'h4D54}); end
      word({22'd0,2'(dm[p]),5'd0,3'(md[p]),16'(len[p]),16'h4D54}); word({16'hffff,usr(p)});
      for(k=0;k<len[p];k=k+8) begin
        for(b=0;b<8;b=b+1) w[8*b+:8]=k+b<len[p]?pay(p,k+b):8'hEE; word(w); end
    end
    txd=1;
  end
  // ---- modem -> host ----
  integer got=0,wi=0,f=0,fails=0,cyc=0,lost=0,pk=0,t2=0,seqn=0; reg [15:0] L; reg ok;
  always @(negedge cb) begin
    cyc=cyc+1;
    if(got>=N1&&frames>=N1&&t2==0) t2=cyc;
    // 12 frames of 2,000 bytes take ~345,000 clocks and the buffer holds 8
    mr=(t2!=0&&cyc-t2<300000)?1'b0:($urandom_range(3,0)!=0);
  end
  reg pv=0,pr=0; reg [64:0] pd=0;
  always @(posedge cb) if(!rst) begin
    if(pv&&!pr&&(!mv||{ml,m}!==pd)) begin fails=fails+1; $display("FAIL output changed while stalled"); end
    pv<=mv; pr<=mr; pd<={ml,m};
    if(mv&&mr) begin
      if(wi==0) begin
        ok=1; f=m[63:48]; if(f<seqn||f>=NP) begin ok=0; f=0; end lost=lost+(f-seqn); seqn=f+1; L=m[31:16];
        if(m[47:0]!=={2'd0,2'b11,2'd0,2'(dm[f]),5'd0,3'(md[f]),16'(len[f]),16'h4D52}) ok=0;
      end else if(wi==1) begin if(m!=={16'd0,usr(f)}) ok=0; end
      else for(i=0;i<8;i=i+1) if(m[8*i+:8]!==((wi-2)*8+i<L?pay(f,(wi-2)*8+i):8'd0)) ok=0;
      if(ml!==(wi%64==63&&(wi-1)*8>=L)) ok=0;
      wi=wi+1;
      if(ml) begin
        $display("%s packet %0d: %0d bytes, %0d words",ok?"PASS":"FAIL",f,L,wi);
        if(!ok) fails=fails+1; wi=0; got=got+1; pk=pk+1; end
    end
  end
  initial begin
    while(cyc<1300000&&!(txd&&frames==NP&&cyc-t2>300000)) @(posedge cb);
    repeat(9000) @(posedge cb);
    if(sent!=NP||bad!=2||frames!=NP||dropped!=lost+(NP-seqn)||got+dropped!=NP||dropped==0||flags!=0||wi!=0) fails=fails+1;
    $display("%s: sent=%0d bad=%0d frames=%0d dropped=%0d delivered=%0d flags=%b clocks=%0d",fails==0?"HOST PASS":"HOST FAIL",sent,bad,frames,dropped,got,flags,cyc);
    $finish;
  end
endmodule
