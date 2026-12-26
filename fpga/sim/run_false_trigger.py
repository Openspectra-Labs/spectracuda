"""Frames plus a steady tone / DC offset / noise: rx_top vs Python rx_streaming.

A steady tone and a DC offset repeat, so Schmidl-Cox takes them for a
preamble. False triggers are expected; losing real frames to them is not.
Every case streams many QPSK frames with random gaps through both receivers.

PASS: the RTL decodes at least as many frames as Python, less the case's slack
(fixed point vs float at marginal SNR; 0 for strong frames).

    python run_false_trigger.py            # ~1 minute
"""
import argparse, os, shutil, subprocess, sys, uuid
from concurrent.futures import ProcessPoolExecutor
for v in ("NUMBA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS"):
    os.environ.setdefault(v, "1")
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import golden_ref_v3 as golden_ref
golden_ref.use()
from run_frame import SRCS, HERE, BUILD

BITS, FRAMES, RMS = 1000, 60, 0.08
# name, interferer, level over the noise (dB), frame SNR (dB), gap range, slack
CASES = [("clean 20 dB", None, 0, 20, (400, 3500), 0),
         ("noise 10 dB", None, 0, 10, (400, 3500), 0),
         ("back to back", None, 0, 20, (0, 20), 0),
         ("back to back + tone", "tone", 3, 20, (0, 20), 0)]
CASES += [(f"{k} {lev:+d} dB", k, lev, 20, (400, 3500), 0)
          for k in ("dc", "tone", "two") for lev in (-1, 0, 3, 10)]


def signal(kind, lev, snr, gaps, seed=7):
    rng = np.random.default_rng(seed)
    ofdm = golden_ref.ofdm("qpsk")
    parts, payloads = [np.zeros(3000, complex)], []
    for _ in range(FRAMES):
        b = rng.integers(0, 2, (1, BITS)).astype("uint8")
        t = np.asarray(ofdm.generate_frame(b))[0]
        parts += [t * RMS / np.sqrt(np.mean(abs(t) ** 2)), np.zeros(int(rng.integers(*gaps)), complex)]
        payloads.append(np.packbits(b[0]).tobytes())
    x = np.concatenate(parts + [np.zeros(3000, complex)])
    t = np.arange(len(x))
    x = x * np.exp(2j * np.pi * 0.1 * t / 256)          # CFO 0.1 subcarrier
    noise = RMS * 10 ** (-snr / 20)
    a = noise * 10 ** (lev / 20)
    if kind == "dc":
        x = x + a * np.exp(0.6j)
    elif kind == "tone":
        x = x + a * np.exp(2j * np.pi * 20.3 * t / 256)
    elif kind == "two":
        x = x + a / np.sqrt(2) * (np.exp(2j * np.pi * 20.3 * t / 256) + np.exp(-2j * np.pi * 51.8 * t / 256))
    x = x + noise / np.sqrt(2) * (rng.normal(size=len(x)) + 1j * rng.normal(size=len(x)))
    q = lambda v: np.clip(np.round(v * 32767), -32768, 32767).astype(int)
    return ofdm, q(x.real), q(x.imag), payloads


def run_case(case, exe, tmp):
    name, kind, lev, snr, gaps, slack = case
    ofdm, i, q, payloads = signal(kind, lev, snr, gaps)
    base = os.path.join(tmp, name.replace(" ", "_"))
    with open(base + ".hex", "w") as f:
        f.writelines(f"{((a & 0xFFFF) << 16) | (b & 0xFFFF):08x}\n" for a, b in zip(i, q))
    # cwd = fpga/: the RTL loads its tables by relative path
    subprocess.run([exe, f"+stim={base}.hex", f"+out={base}.out", f"+n={len(i)}"],
                   cwd=HERE, check=True, capture_output=True)
    index = {p: k for k, p in enumerate(payloads)}
    det, rtl, cur = 0, set(), []
    for w in map(str.split, open(base + ".out")):
        if w[0] == "D":
            det += 1
        elif w[0] == "U":
            cur.append(int(w[1]))
        else:
            if w[1] == "1" and bytes(cur) in index:
                rtl.add(index[bytes(cur)])
            cur = []
    y, py = (i + 1j * q) / 32768, set()
    ofdm.reset_stream()
    for k in range(0, len(y), 288):
        r = ofdm.rx_streaming(y[k:k + 288])
        if r and r["bits"] is not None:
            b = np.packbits(np.asarray(r["bits"]).ravel()[:BITS].astype("uint8")).tobytes()
            if b in index:
                py.add(index[b])
    return name, len(rtl), len(py), det, len(rtl) >= len(py) - slack and len(py) > 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--jobs", type=int, default=6)
    a = ap.parse_args()
    tmp = os.path.join(BUILD, f"false_trigger_{uuid.uuid4().hex[:8]}")
    os.makedirs(tmp)
    r = subprocess.run(["verilator", "--binary", "--timing", "-O3", "-j", "4", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                        "-Irtl/generated", "-Irtl", "-Irtl/rx", "-Irtl/common", "-I.", "--top-module",
                        "false_trigger_tb", "-o", "sim", "--Mdir", tmp + "/v", "tb/rx/false_trigger_tb.v"] + SRCS[1:],
                       cwd=HERE, capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stdout + r.stderr + "\nverilator build failed")
    fail = 0
    with ProcessPoolExecutor(a.jobs) as ex:
        for name, rtl, py, det, ok in ex.map(run_case, CASES, [tmp + "/v/sim"] * len(CASES), [tmp] * len(CASES)):
            fail += not ok
            print(f"{'PASS' if ok else 'FAIL'}  {name:20s} RTL {rtl}/{FRAMES}  Python {py}/{FRAMES}  RTL triggers {det}", flush=True)
    print(f"FAILURES: {fail} of {len(CASES)}")
    if not fail:
        shutil.rmtree(tmp)
    sys.exit(bool(fail))


if __name__ == "__main__":
    main()
