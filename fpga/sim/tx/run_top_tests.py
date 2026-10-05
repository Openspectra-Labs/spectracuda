"""Full TX chain (v3 profile, step 1) with simulation-only inverse DFT; not
vendor IFFT signoff. Expected samples come from Python's OWN frequency grids
(Ofdm.mod.process is wrapped to record its inputs during generate_frame), so
the two protected-header symbols are exactly what Python sends. Python's own
receiver must then recover every payload from the RTL samples."""
import sys
sys.dont_write_bytecode=True
from pathlib import Path
import subprocess,json,uuid,hashlib
import numpy as np
HERE=Path(__file__).resolve().parents[2]  # fpga/
sys.path.insert(0,str(HERE/"sim"))
import golden_ref_v3 as g
commit=g.use()
reference=HERE/"rtl"/"generated"/"tx"
if not (reference/"mapper.mem").exists():raise SystemExit("run_bit_tests.py and run_freq_tests.py first")
base=g.ofdm("qpsk")
def quant(x,scale):
    return np.clip(np.rint(np.asarray(x)*scale),-32768,32767).astype(np.int64)
pre=quant(np.real(base._preamble_time),32768)+1j*quant(np.imag(base._preamble_time),32768)
(reference/"preamble.mem").write_text("".join(f"{((int(x.real)&65535)<<16)|(int(x.imag)&65535):08x}\n" for x in pre))
build=HERE/"build"/uuid.uuid4().hex[:12];build.mkdir(parents=True)
inputs=[];expected=[];frames=[]
cases=[(8,"qam64",0),(64,"qpsk",16),(2000,"qam16",16),(16384,"qam64",16),
       (512,"qpsk",0),(16,"qam64",32),(30000,"qam16",32),(60000,"qam64",64)]
def frame_grids(o,raw,user):
    """Python's IFFT inputs for one frame, in transmission order."""
    seen=[];real=o.mod.process
    def spy(freq):
        seen.append(np.asarray(freq).reshape(-1,256).copy());return real(freq)
    o.mod.process=spy
    try:o.generate_frame(raw,user_data=user)
    finally:o.mod.process=real
    assert len(seen)==4  # train, header 1, header 2, data block
    from spectracuda.framing import dmrs as D
    order=[seen[0][0],seen[1][0],seen[2][0]];data=seen[3];k=0
    for slot in D.dmrs_slot_map(len(data),o.dmrs_interval):   # DMRS = training grid
        if slot==D.DMRS_SLOT: order.append(seen[0][0])
        else: order.append(data[k]);k+=1
    return order
for frame,(length,mod,dm) in enumerate(cases):
    ofdm=g.ofdm(mod,dm)
    code={"qpsk":1,"qam16":2,"qam64":3}[mod]
    user=bytes(np.random.default_rng(frame).integers(0,256,6).tolist())
    raw=np.random.default_rng(length+frame).integers(0,2,size=(1,length),dtype=np.uint8)
    payload=np.packbits(raw[0]);inputs.append(f"{length} {code} {user.hex()} {frame%4} {len(payload)} {g.DMRS_CODE[dm]}\n")
    inputs.extend(f"{int(x)}\n" for x in payload)
    frames.append((ofdm,raw))
    grids=frame_grids(ofdm,raw,user)
    wave=[pre]
    for grid in grids:
        fixed=quant(grid.real,16384)+1j*quant(grid.imag,16384)
        # Floating model rounds the unscaled inverse sum, then TD rounds /128.
        z=np.fft.ifft(fixed)*256
        def round_away(x):return np.sign(x)*np.floor(np.abs(x)+0.5)
        re=np.clip(round_away(round_away(z.real)/128),-32768,32767)
        im=np.clip(round_away(round_away(z.imag)/128),-32768,32767)
        time=re+1j*im;wave.append(np.concatenate([time[-32:],time]))
    wave=np.concatenate(wave)
    for i,z in enumerate(wave):expected.append([int(z.real),int(z.imag),frame%4,int(i==0),int(i==len(wave)-1)])
(build/"input.txt").write_text("".join(inputs))
(build/"expected.txt").write_text("".join(" ".join(map(str,r))+"\n" for r in expected))
sources=[str(p.relative_to(HERE)) for p in sorted((HERE/"rtl"/"tx").glob("*.v"))]+["tb/tx/tx_xfft_256_model.v","tb/tx/tx_top_tb.v"]
p=subprocess.run(["verilator","--binary","--timing","--top-module","tx_top_tb",
                  "-Irtl/common","-Irtl/generated","--Mdir",str(build/"obj"),"-o","tx_top_tb"]+sources,cwd=HERE,capture_output=True,text=True)
(build/"compile.log").write_text(p.stdout+p.stderr)
if p.returncode:raise SystemExit(f"compile failure {build}")
runs={}
for name,extra in (("normal",[f"+dump={build/'rtl_iq.txt'}"]),("underrun_frame2",["+abort_frame=2"]),("bad_symbol_frame3",["+bad_frame=3"])):
    p=subprocess.run([str(build/"obj/tx_top_tb"),f"+input={build/'input.txt'}",f"+expected={build/'expected.txt'}"]+extra,
                     cwd=HERE,capture_output=True,text=True,timeout=900)
    (build/f"simulation_{name}.log").write_text(p.stdout+p.stderr)
    runs[name]=p.returncode==0 and "PASS frames=" in p.stdout
    print(name,"PASS" if runs[name] else "FAIL",(p.stdout.strip().splitlines() or [""])[-1])
# Python's own receiver on the RTL samples
py_rx={}
if runs["normal"]:
    iqs=np.loadtxt(build/"rtl_iq.txt",dtype=np.int64).reshape(-1,2)
    starts=[i for i,r in enumerate(expected) if r[3]]+[len(expected)]
    for frame,(o,raw) in enumerate(frames):
        x=iqs[starts[frame]:starts[frame+1]];x=(x[:,0]+1j*x[:,1])/32768.0
        r=o.rx_process(np.concatenate([np.zeros(200),x,np.zeros(200)])[None,:].astype(np.complex64))
        py_rx[str(cases[frame])]=bool(r.get("frame_found")) and np.array_equal(
            np.asarray(r["bits"]).ravel()[:raw.shape[1]],raw.ravel())
        print(f"python RX on RTL frame {frame} {cases[frame]}:","payload exact" if py_rx[str(cases[frame])] else "FAIL")
ok=all(runs.values()) and bool(py_rx) and all(py_rx.values())
(build/"results.json").write_text(json.dumps(dict(python_ref=commit,passed=ok,runs=runs,python_rx=py_rx,
    oracle="floating inverse DFT, quantized input; NOT vendor bit-accurate model",
    cases=cases,rtl_sha256={s:hashlib.sha256((HERE/s).read_bytes()).hexdigest() for s in sources}),indent=2)+"\n")
print(f"results: {build.relative_to(HERE)}/results.json")
raise SystemExit(0 if ok else 1)
