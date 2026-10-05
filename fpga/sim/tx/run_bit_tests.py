"""Pinned Python -> standalone TX BIT exact checks; writes only below fpga/build."""
import sys
sys.dont_write_bytecode = True
from pathlib import Path
import hashlib
import json
import subprocess
import uuid
import numpy as np

HERE = Path(__file__).resolve().parents[2]  # fpga/
sys.path.insert(0, str(HERE / "sim"))
import golden_ref_v3 as g  # v3 profile at step 1 (protected header, IL2 none, no DMRS)
head = g.use()

reference = HERE / "rtl" / "generated" / "tx"
reference.mkdir(exist_ok=True)
def mem(name, values):
    (reference/name).write_text("".join(f"{int(x):x}\n" for x in values))
# header3_* ROMs come from fpga/gen/emit_header3.py (same pinned reference)
fill=[]
for bps in (2,4,6):
    o=g.ofdm({2:"qpsk",4:"qam16",6:"qam64"}[bps])
    fill.extend(int(x) for x in o._payload_filler_bits[:216*bps])
    fill.extend([0]*(1296-216*bps))
mem("payload_filler.mem",fill)
build=HERE/"build"/uuid.uuid4().hex[:12]
build.mkdir(parents=True)
cmd=["verilator","--binary","--timing","--top-module","tx_bit_domain_tb",
     "--Mdir",str(build/"obj"),"-o","tx_bit_tb", "-Irtl/common","-Irtl/generated","tb/tx/tx_bit_domain_tb.v","rtl/tx/tx_bit_domain.v"]
p=subprocess.run(cmd,cwd=HERE,capture_output=True,text=True)
(build/"compile.log").write_text(p.stdout+p.stderr)
if p.returncode: raise SystemExit(f"Build failed: {build/'compile.log'}")
results=[]
from spectracuda.framing import dmrs as D
CASES=[(L,m,dm) for i,(L,m) in enumerate([(L,m) for L in (8,16,64,512,2000,16384)
                                          for m in ("qpsk","qam16","qam64")])
       for dm in [(0,16,32,64)[i%4]]]
CASES+=[(60000,"qam64",16),(60000,"qam64",64),(30000,"qam16",32),(1784,"qpsk",16),(1800,"qpsk",0)]
for length,mod,dm in CASES:
        code,bps={"qpsk":(1,2),"qam16":(2,4),"qam64":(3,6)}[mod]
        ofdm=g.ofdm(mod,dm)
        codec=ofdm.header_codec
        pos=np.asarray(ofdm._header_positions_flat).astype(int).ravel()
        fpos=np.asarray(ofdm._header_filler_positions).astype(int).ravel()
        raw=np.random.default_rng(length+code).integers(0,2,size=(1,length),dtype=np.uint8)
        payload=np.packbits(raw[0])
        encoded=np.asarray(ofdm.packetizer.encode(raw))[0]
        padding=(-len(encoded))%(216*bps)
        padded=np.concatenate([encoded,ofdm._payload_filler_bits[:padding]])
        padded=np.asarray(ofdm._apply_interleaver2(padded[None,:],encode=True,block=216*bps))[0]  # IL2
        user=bytes.fromhex("0123456789ab");fq=code%4
        content=codec.encode_bits(length,mod,"rs_m8",user,"crc16","conv_v27",dm,0)
        hdr=np.empty(432,dtype=np.uint8);hdr[pos]=content
        hdr[fpos]=ofdm._header_filler_bits
        records=[[fq,0,0,0,0,0,1,0]]
        for k,bit in enumerate(hdr): records.append([fq,1,1+k//216,k%216,1,int(bit),0,0])
        ndata=len(padded)//(216*bps); sym=3; k=0
        for slot in D.dmrs_slot_map(ndata,dm):
            if slot==D.DMRS_SLOT:
                records.append([fq,4,sym,0,0,0,0,0])
            else:
                for sc in range(216):
                    bits=sum(int(x)<<j for j,x in enumerate(padded[k*bps:(k+1)*bps]))
                    records.append([fq,3,sym,sc,bps,bits,0,int(k==len(padded)//bps-1)]); k+=1
            sym+=1
        fixture=build/f"{length}_{mod}_d{dm}.txt"
        fixture.write_text(f"{length} {code} {user.hex()} {fq} {len(payload)} {g.DMRS_CODE[dm]}\n"+
                           "".join(f"{int(x)}\n" for x in payload)+
                           "".join(" ".join(map(str,r))+"\n" for r in records))
        for stall in (0,1):
            p=subprocess.run([str(build/"obj/tx_bit_tb"),f"+case={fixture}",f"+stall={stall}"],
                             cwd=HERE,capture_output=True,text=True,timeout=60)
            log=build/f"{length}_{mod}_d{dm}_stall{stall}.log";log.write_text(p.stdout+p.stderr)
            ok=p.returncode==0 and "PASS items=" in p.stdout
            results.append(dict(bits=length,mod=mod,stall=stall,passed=ok,log=str(log.relative_to(HERE))))
            print(f"{'PASS' if ok else 'FAIL'} {length} {mod} dmrs={dm} stall={stall}")
manifest=dict(python_ref=head,rtl_sha256={str(p.relative_to(HERE)):hashlib.sha256(p.read_bytes()).hexdigest()
    for p in [HERE/"rtl/tx/tx_bit_domain.v",HERE/"tb/tx/tx_bit_domain_tb.v"]},results=results)
(build/"results.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(f"{sum(r['passed'] for r in results)}/{len(results)} passed; {build.relative_to(HERE)}/results.json")
raise SystemExit(0 if all(r['passed'] for r in results) else 1)
