`timescale 1ns/1ps
// modem_top with its TX samples wired back to its RX, 40 MSPS (samples 2 and
// 3 clocks apart, alternating), both directions running at once. Checks every
// received byte, every header and all status flags.
// Frames go back to back by default. Options:
//   +gap=N    at least N clocks from one frame's start to asking for the next
//   +noise=N  add Gaussian-like noise of N LSB rms to each of rx_i / rx_q
//   +kill=K   garble frame K's header on the way to the RX: that frame, and
//             only that one, must be lost
// With RADIO defined the DUT is modem_radio_top and the samples go out of and
// back into its AD9361 pins (tb/radio/ad9361_model.v, its own clock);
// +noise then acts in the chip model, and +kill is not available.
module modem_top_tb;
  reg clk=0, clk_bit=0, arst=1; always #5 clk=~clk; always #4 clk_bit=~clk_bit;
  localparam integer NF=7;
  integer bits[0:NF-1]; integer mods[0:NF-1]; integer dm[0:NF-1];
  initial begin
    bits[0]=64;    mods[0]=1; dm[0]=0;   bits[1]=2000;  mods[1]=2; dm[1]=1;
    bits[2]=16384; mods[2]=3; dm[2]=2;   bits[3]=512;   mods[3]=3; dm[3]=0;
    bits[4]=8;     mods[4]=1; dm[4]=0;   bits[5]=60000; mods[5]=3; dm[5]=3;
    bits[6]=30000; mods[6]=2; dm[6]=1;
  end
  function [7:0] pay(input integer f, input integer n);
    integer x; begin x=(n+1)*32'h9E3779B1 ^ (f+1)*32'h85EBCA6B; x=x^(x>>>15); x=x*32'h2C1B3C6D; pay=x[19:12]; end
  endfunction
  localparam [47:0] USER=48'h0123456789ab;

  reg ce=0; integer cyc=0;
  always @(negedge clk) begin cyc=cyc+1; ce=!arst&&(cyc%5==0||cyc%5==2); end

  reg cv=0,bv=0,bl=0; reg [15:0] len=0; reg [2:0] m=0; reg [1:0] d=0,fq=0; reg [7:0] b=0;
  wire cr,br,txv,act,fs,fe,bdone,hv,ov,ol,ost,crc,rs,fd;
  wire signed [15:0] ti,tq; wire [1:0] tfq,hdm,bderr; wire [15:0] hl,c2,ab,cbh; wire [7:0] hm,ob;
  wire [4:0] f0,f1; wire [2:0] hc; wire [47:0] hu; wire [5:0] e_tx; wire ovf; wire [5:0] fderr; wire [11:0] b1; wire [9:0] b2;
  integer rf=0,rn=0,bad=0,tot=0,fails=0,txdone=0,smp=0,started=0,laststart=0,found=0;
  integer noise=0,kill=-1,k,ni=0,nq=0,fsmp=0; real pw=0;
  initial begin void'($value$plusargs("noise=%d",noise)); void'($value$plusargs("kill=%d",kill)); end
  function integer clip(input integer x); clip=x>32767?32767:(x<-32768?-32768:x); endfunction
  // sum of 12 uniforms: rms = range/sqrt(12)*sqrt(12) = range
  always @(posedge clk) if(txv) begin
    ni=0; nq=0;
    if(noise!=0) for(k=0;k<12;k=k+1) begin ni=ni+$urandom_range(noise,0); nq=nq+$urandom_range(noise,0); end
    ni=ni-6*noise; nq=nq-6*noise;
    if(act) fsmp=fs?1:fsmp+1;
  end
  // header symbols are samples 544..1119 of a frame
  wire garble=(started-1==kill)&&act&&fsmp>=544&&fsmp<1120;
  wire signed [15:0] ri=16'(clip((garble?-int'(tq):int'(ti))+ni)), rq=16'(clip((garble?int'(tq)>>>1:int'(tq))+nq));
`ifdef RADIO
  wire rcp,rcn,rfp,rfn,tcp,tcn,tfp,tfn,rlost,tempty; wire [5:0] rdp,rdn,tdp,tdn;
  assign ti=dut.tx_i,tq=dut.tx_q,txv=dut.tx_valid,fs=dut.u_modem.tx_frame_start,fe=dut.u_modem.tx_frame_end;
  wire rxfound=dut.u_modem.u_rx.frame_start;
  ad9361_model chip(.noise(noise),.rx_clk_p(rcp),.rx_clk_n(rcn),.rx_frame_p(rfp),.rx_frame_n(rfn),.rx_data_p(rdp),.rx_data_n(rdn),
    .tx_clk_p(tcp),.tx_frame_p(tfp),.tx_data_p(tdp));
  // samples between two rx_valid: the modem is specified for >= 2 clocks
  integer since=9; always @(posedge clk) if(!arst) begin
    if(dut.rx_valid) begin if(since<2&&cyc>200) begin fails=fails+1; $display("FAIL rx_valid %0d clock apart",since); end since=1; end
    else since=since+1; end
  modem_radio_top dut(.clk(clk),.clk_bit(clk_bit),.arst(arst),
    .rfic_rx_clk_p(rcp),.rfic_rx_clk_n(rcn),.rfic_rx_frame_p(rfp),.rfic_rx_frame_n(rfn),.rfic_rx_data_p(rdp),.rfic_rx_data_n(rdn),
    .rfic_tx_clk_p(tcp),.rfic_tx_clk_n(tcn),.rfic_tx_frame_p(tfp),.rfic_tx_frame_n(tfn),.rfic_tx_data_p(tdp),.rfic_tx_data_n(tdn),
    .tx_active(act),.st_radio_rx_overflow(rlost),.st_radio_tx_underrun(tempty),
`else
  wire rlost=0,tempty=0,rxfound=dut.u_rx.frame_start;
  modem_top dut(.clk(clk),.clk_bit(clk_bit),.arst(arst),
    .rx_i(ri),.rx_q(rq),.rx_valid(txv),.tx_ce(ce),.tx_i(ti),.tx_q(tq),.tx_valid(txv),
    .tx_active(act),.tx_frame_start(fs),.tx_frame_end(fe),.tx_out_fseq(tfq),
`endif
    .tx_cfg_valid(cv),.tx_cfg_ready(cr),.tx_cfg_len_bits(len),.tx_cfg_mod(m),.tx_cfg_dmrs(d),
    .tx_cfg_user(USER),.tx_cfg_fseq(fq),.tx_byte_valid(bv),.tx_byte_ready(br),.tx_byte(b),.tx_byte_last(bl),
    .tx_bit_done(bdone),
    .rx_hdr_new(), .rx_hdr_valid(hv),.rx_hdr_len_bits(hl),.rx_hdr_mod(hm),.rx_hdr_fec0(f0),.rx_hdr_fec1(f1),.rx_hdr_crc(hc),
    .rx_hdr_dmrs(hdm),.rx_hdr_c2_len(c2),.rx_hdr_user(hu),.rx_byte(ob),.rx_byte_valid(ov),.rx_byte_last(ol),
    .rx_status(ost),.rx_crc_ok(crc),.rx_rs_ok(rs),.rx_frame_done(fd),
    .st_tx_bit_error(e_tx[0]),.st_tx_freq_error(e_tx[1]),.st_tx_sequence_error(e_tx[2]),.st_tx_underrun(e_tx[3]),
    .st_tx_clipped(e_tx[4]),.st_tx_ifft_error(e_tx[5]),.st_tx_abort_count(ab),
    .st_rx_overflow(ovf),.st_rx_fd_err(fderr),.st_rx_b1_hwm(b1),.st_rx_b2_hwm(b2),.st_rx_bd_err(bderr),.st_rx_cb_hwm(cbh));

  always @(posedge clk) begin
    if(txv&&act) smp=smp+1;
    if(txv&&fe) txdone=txdone+1;
    if(txv&&act) pw=pw+real'(ti)*real'(ti)+real'(tq)*real'(tq);
    if(txv&&act&&fs) begin started=started+1; laststart=cyc; end
    if(rxfound) found=found+1;
  end
  always @(posedge clk_bit) if(!arst) begin
    if(rf==kill) rf=rf+1;
    if(ov) begin
      if(rf>=NF||ob!==pay(rf,rn)) bad=bad+1;
      rn=rn+1;
    end
    if(ost) begin
      if(rf<NF) begin
        if(rn!=bits[rf]/8||bad!=0||!crc||!rs) fails=fails+1;
        $display("%s frame %0d: %0d bits mod=%0d dmrs=%0d: %0d/%0d bytes, %0d wrong, crc=%b rs=%b",
          (rn==bits[rf]/8&&bad==0&&crc&&rs)?"PASS":"FAIL",rf,bits[rf],mods[rf],dm[rf],rn,bits[rf]/8,bad,crc,rs);
      end
      rf=rf+1; rn=0; bad=0;
    end
  end
  // every decoded header, in order
  integer hn=0; reg hv0=0; reg [15:0] hl0=0; reg [7:0] hm0=0;
  always @(posedge clk_bit) if(!arst) begin
    hv0<=hv; hl0<=hl; hm0<=hm;
    if(hn==kill) hn=hn+1;
    if(hv&&(!hv0||hl!=hl0||hm!=hm0)) begin
      if(hn>=NF||hl!=bits[hn]||hm!=mods[hn]||hdm!=dm[hn]||hu!=USER) begin
        fails=fails+1; $display("FAIL header %0d: len=%0d mod=%0d dmrs=%0d user=%h",hn,hl,hm,hdm,hu); end
      hn=hn+1;
    end
  end
  integer f,n,gap=0;
  initial begin
    void'($value$plusargs("gap=%d",gap));
    repeat(12) @(negedge clk_bit); arst=0; repeat(8) @(negedge clk_bit);
    for(f=0;f<NF;f=f+1) begin
      while(!cr) @(negedge clk_bit);
      // fseq is 2 bits: keep at most two frames in flight
      while(f-txdone>=2) @(negedge clk_bit);
      while(f>0&&gap>0&&(started<f||cyc-laststart<gap)) @(negedge clk_bit);
      cv=1; len=16'(bits[f]); m=3'(mods[f]); d=2'(dm[f]); fq=2'(f); @(negedge clk_bit); cv=0;
      for(n=0;n<bits[f]/8;n=n+1) begin
        while(!br) @(negedge clk_bit);
        bv=1; b=pay(f,n); bl=(n==bits[f]/8-1); @(negedge clk_bit); bv=0;
      end
      bl=0;
    end
  end
  initial begin
    while(rf<NF && cyc<800000) @(posedge clk);
    repeat(2000) @(posedge clk);
    if({e_tx[5],e_tx[3:0]}!=0||ab!=0||rlost||tempty||ovf||fderr!=0||bderr!=0||rf!=NF||hn!=NF) fails=fails+1;
    if(noise!=0) $display("SNR %0.1f dB",10.0*$ln(pw/smp/(2.0*noise*noise))/$ln(10.0));
    $display("status: radio_lost=%b radio_empty=%b tx_err=%b aborts=%0d rx_ovf=%b fd_err=%b bd_err=%b, FIFO peaks B1=%0d/2048 B2=%0d/512 CB=%0d/4096",rlost,tempty,e_tx,ab,ovf,fderr,bderr,b1,b2,cbh);
    $display("%s: %0d sent, %0d detected, %0d of %0d frames received%s, %0d headers, %0d samples on air, %0d clocks",fails==0?"MODEM PASS":"MODEM FAIL",started,found,kill>=0&&kill<NF?rf-1:rf,NF,kill>=0&&kill<NF?" (one garbled on purpose)":"",kill>=0&&kill<NF?hn-1:hn,smp,cyc);
    $finish;
  end
endmodule
