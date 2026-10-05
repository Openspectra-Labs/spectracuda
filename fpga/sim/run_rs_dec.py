"""rs_dec.v vs spectracuda ReedSolomonCode (pinned v3): frames of RS(255,223)
codewords (full + shortened last), 0..40 symbol errors each. Every output
message byte and every codeword's ok flag must equal Python (decode, or
ValueError = not ok), at full input rate and with gaps.

    .venv/bin/python fpga/sim/run_rs_dec.py
"""
import os, sys, subprocess, uuid
SIM = os.path.dirname(os.path.abspath(__file__)); FPGA = os.path.dirname(SIM)
sys.path.insert(0, SIM)
import golden_ref_v3 as g
g.use()
import numpy as np
from spectracuda.fec.reed_solomon import ReedSolomonCode
rs = ReedSolomonCode(); rng = np.random.default_rng(7)
frames, expect = [], []
for f in range(40):
    m = int(rng.integers(1, 3000))                       # message bytes in the frame (crc incl.)
    full, r = divmod(m, 223)
    ks = [223] * full + ([r] if r else [])
    coded, exp = [], []
    for k in ks:
        msg = rng.integers(0, 256, k).astype(np.uint8)
        cw = np.asarray(rs.encode(msg[None]))[0].copy()
        ne = int(rng.choice([0, 0, 1, 3, 8, 16, 17, 25, 40]))
        for p in rng.choice(len(cw), min(ne, len(cw)), replace=False):
            cw[p] ^= int(rng.integers(1, 256))
        try:
            dec = [int(x) for x in np.asarray(rs.decode(cw[None]))[0]]; ok = 1
        except ValueError:
            dec, ok = None, 0
        coded += [int(x) for x in cw]; exp.append((k, dec, ok))
    frames.append(coded); expect.append(exp)
build = os.path.join(FPGA, "build", f"rsdec_{uuid.uuid4().hex[:8]}"); os.makedirs(build)
with open(os.path.join(build, "in.txt"), "w") as fh:
    for c in frames:
        fh.write(f"{len(c)}\n" + "".join(f"{x:02x}\n" for x in c))
p = subprocess.run(["verilator", "--binary", "--timing", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                    "-Irtl/common", "-Irtl/generated", "--top-module", "rs_dec_tb", "--Mdir", os.path.join(build, "obj"),
                    "-o", "tb", "tb/rx/rs_dec_tb.v", "rtl/rx/rs_dec.v"], cwd=FPGA, capture_output=True, text=True)
if p.returncode:
    print(p.stdout[-3000:], p.stderr[-3000:]); raise SystemExit("compile failed")
allok = True
summary = []
for gap in (0, 1):
    r = subprocess.run([os.path.join(build, "obj", "tb"), f"+in={build}/in.txt", f"+gap={gap}"],
                       cwd=FPGA, capture_output=True, text=True, timeout=900)
    outs = [list(map(int, l.split()[1:])) for l in r.stdout.splitlines() if l.startswith("B ")]
    k = 0; bad = 0; ncw = 0; nfail = 0
    for exp in expect:
        for j, (klen, dec, ok) in enumerate(exp):
            seg = outs[k:k + klen]; k += klen; ncw += 1; nfail += (ok == 0)
            if len(seg) != klen: bad += 1; continue
            last = seg[-1]
            good = last[1] == 1 and last[2] == ok and last[3] == (j == len(exp) - 1)
            if ok: good = good and [s[0] for s in seg] == dec
            if not good and bad < 8:
                nd = sum(a != b for a, b in zip([s[0] for s in seg], dec)) if ok else None
                print(f"  MISMATCH gap={gap} cw {ncw-1} k={klen} py_ok={ok} rtl_ok={last[2]} "
                      f"cw_last={last[1]} frame_last={last[3]} byte_diffs={nd}")
            bad += not good
    tail = [l for l in r.stdout.splitlines() if "TB_DONE" in l]
    print(f"gap={gap}: {ncw} codewords ({nfail} uncorrectable in Python), {bad} wrong, "
          f"{len(outs)} bytes out vs {sum(e[0] for x in expect for e in x)}; {tail[0] if tail else r.stdout[-300:]}")
    allok &= bad == 0 and k == len(outs)
    summary.append(dict(gap=gap, codewords=ncw, uncorrectable_in_python=nfail, wrong=bad,
                        bytes_out=len(outs), done=tail[0] if tail else None))
import json
json.dump(dict(python_ref=g.REF_COMMIT, passed=bool(allok), runs=summary), open(os.path.join(build, "results.json"), "w"), indent=1)
print(f"results: {os.path.relpath(build, FPGA)}/results.json")
raise SystemExit(0 if allok else 1)
