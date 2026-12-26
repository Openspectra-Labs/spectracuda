"""Long frames, midambles, noise and Doppler: rx_top vs Python rx_process.

  length    every modulation x midamble setting at 100, 113 and 128 symbols
            (64-QAM: the longest the 16-bit header length allows), 30 dB, 40 Msps;
            and frames just over 128 symbols, which must be refused
  noise     longest frames at 300 km/h (direct path only), SNR down to failure
  echo      longest frames at 300 km/h plus an echo with its own Doppler

300 km/h at 5.8 GHz is 1611 Hz. Echo Doppler difference: 1611 Hz for a
stationary reflector to the side, 3222 Hz for one straight behind. Same
quantized samples go to both receivers. SNR is relative to the direct path.

PASS = the RTL loses no more frames than Python, less 2 of 20 (length: none).
Whether the link itself works is the printed count, not PASS / FAIL.

    python run_mobility.py [--part length noise echo] [--jobs N] [--frames 20]
"""
import argparse, json, os, shutil, subprocess, sys, uuid
from concurrent.futures import ProcessPoolExecutor
for v in ("NUMBA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS"):
    os.environ.setdefault(v, "1")
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import golden_ref_v3 as golden_ref
golden_ref.use()
from spectracuda.sim import Channel
from run_frame import SRCS, HERE, BUILD

BPS = {"qpsk": 2, "qam16": 4, "qam64": 6}
RMS, GAP, F_LOS = 0.08, 600, 1611.0


def body(nbytes, mod, iv):
    """(data symbols, midambles) of a frame"""
    n = -(-(golden_ref.coded_bytes(nbytes * 8) * 8 + 6) * 2 // (216 * BPS[mod]))
    return n, (n - 1) // iv if iv else 0


def longest(mod, iv, total):
    """Largest payload whose body is at most `total` symbols"""
    return next(b for b in range(8191, 0, -1) if sum(body(b, mod, iv)) <= total)


def run_case(c, exe, tmp):
    mod, iv, fs = c["mod"], c["iv"], c["fs"]
    ofdm, rng = golden_ref.ofdm(mod, iv), np.random.default_rng(c["seed"])
    nbytes = c.get("nbytes") or longest(mod, iv, c["total"])
    sigma = RMS * 10 ** (-c["snr"] / 20)
    parts, pay, pos, p = [np.zeros(GAP)], [], [], GAP
    for k in range(c["frames"]):
        over = c.get("over") and k % 2 == 1
        b = rng.integers(0, 2, (1, (nbytes + 60 if over else nbytes) * 8)).astype("uint8")
        if over:
            ofdm.MAX_PAYLOAD_SYMBOLS = 256
        t = np.asarray(ofdm.generate_frame(b))
        ofdm.MAX_PAYLOAD_SYMBOLS = 128
        t = np.concatenate([t * RMS / np.sqrt(np.mean(abs(t) ** 2)), np.zeros((1, GAP))], axis=1)
        paths = [dict(amplitude=1.0, delay_ns=0, doppler_hz=c["f_los"], phase_rad=rng.uniform(0, 2 * np.pi))]
        if c["echo"]:
            paths.append(dict(amplitude=c["echo"], delay_ns=c["delay_ns"], doppler_hz=c["f_los"] - c["df"],
                              phase_rad=rng.uniform(0, 2 * np.pi)))
        taps, dop, _ = Channel.paths_to_taps(paths, fs)
        y = np.asarray(Channel(multipath_taps=taps, tap_doppler_hz=dop, sample_rate_hz=fs).process(t))[0]
        parts.append(y); pay.append(np.packbits(b[0]).tobytes()); pos.append((p, len(y))); p += len(y)
    x = np.concatenate(parts + [np.zeros(3000)])
    x = x + sigma / np.sqrt(2) * (rng.normal(size=len(x)) + 1j * rng.normal(size=len(x)))
    q = lambda v: np.clip(np.round(v * 32767), -32768, 32767).astype(int)
    i, q_ = q(x.real), q(x.imag)
    base = os.path.join(tmp, f"case{c['id']}")
    with open(base + ".hex", "w") as f:
        f.writelines(f"{((a & 0xFFFF) << 16) | (b & 0xFFFF):08x}\n" for a, b in zip(i, q_))
    num, den = (5, 2) if fs == 40e6 else (int(100e6 / fs), 1)
    subprocess.run([exe, f"+stim={base}.hex", f"+out={base}.out", f"+n={len(i)}", f"+num={num}", f"+den={den}"],
                   cwd=HERE, check=True, capture_output=True)
    index, rtl, cur, extra = {b: k for k, b in enumerate(pay)}, set(), [], 0
    for w in map(str.split, open(base + ".out")):
        if w[0] == "U":
            cur.append(int(w[1]))
        elif w[0] == "S":
            if w[1] == "1":
                if bytes(cur) in index:
                    rtl.add(index[bytes(cur)])
                else:
                    extra += 1      # CRC good but not a payload we sent
            cur = []
    os.remove(base + ".hex")
    y, py = (i + 1j * q_) / 32768, set()
    for k, (s, n) in enumerate(pos):
        try:
            r = ofdm.rx_process(y[None, s - 300:s + n])
            if r["frame_found"] and r["bits"] is not None and np.asarray(r["crc_valid"]).ravel()[0]:
                got = np.packbits(np.asarray(r["bits"]).ravel()[:len(pay[k]) * 8].astype("uint8")).tobytes()
                if got == pay[k]:
                    py.add(k)
        except (ValueError, NotImplementedError):
            pass
    n, d = body(nbytes, mod, iv)
    want = c["frames"] - c["frames"] // 2 if c.get("over") else None
    if want is not None:
        ok = len(rtl) == want == len(py) and all(k % 2 == 0 for k in rtl)
    elif c["part"] == "length":
        ok = len(rtl) == len(py) == c["frames"]
    else:
        ok = len(rtl) >= len(py) - max(1, c["frames"] // 10)
    return dict(c, nbytes=nbytes, data=n, midambles=d, rtl=len(rtl), py=len(py), ok=bool(ok and not extra))


def cases(parts, frames):
    out = []
    def add(part, mod, iv, fs=40e6, **k):
        c = dict(part=part, mod=mod, iv=iv, fs=fs, total=128, snr=30.0, f_los=0.0, echo=0.0, delay_ns=100,
                 df=0.0, frames=frames, seed=11)
        c.update(k); out.append(c)
    if "length" in parts:
        for mod in BPS:
            for iv in (0, 16, 32, 64):
                for total in (100, 113, 128):
                    add("length", mod, iv, total=total, frames=4)
        for iv in (0, 16, 32, 64):
            add("length", "qpsk", iv, frames=6, over=True)
    if "noise" in parts:
        for mod, snrs in (("qpsk", (4, 6, 8)), ("qam16", (10, 12, 14)), ("qam64", (16, 18, 20))):
            for iv in (16, 32):
                for fs in (20e6, 40e6):
                    for snr in snrs:
                        add("noise", mod, iv, fs, snr=float(snr), f_los=F_LOS)
    if "echo" in parts:
        for mod, snr in (("qpsk", 15.0), ("qam16", 22.0), ("qam64", 30.0)):
            for fs in (20e6, 40e6):
                for iv in (0, 16, 32, 64):
                    for df in (0.0, 300.0, F_LOS, 2 * F_LOS):
                        if iv == 0 and df not in (0.0, F_LOS):
                            continue
                        add("echo", mod, iv, fs, snr=snr, f_los=F_LOS, echo=0.2, df=df)
    for k, c in enumerate(out):
        c["id"] = k
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--part", nargs="+", default=["length", "noise", "echo"])
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--frames", type=int, default=20)
    a = ap.parse_args()
    tmp = os.path.join(BUILD, f"mobility_{uuid.uuid4().hex[:8]}")
    os.makedirs(tmp)
    r = subprocess.run(["verilator", "--binary", "--timing", "-O3", "-j", "4", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                        "-Irtl/generated", "-Irtl", "-Irtl/rx", "-Irtl/common", "-I.", "--top-module",
                        "false_trigger_tb", "-o", "sim", "--Mdir", tmp + "/v", "tb/rx/false_trigger_tb.v"] + SRCS[1:],
                       cwd=HERE, capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stdout + r.stderr + "\nverilator build failed")
    cs, res = cases(a.part, a.frames), []
    with ProcessPoolExecutor(a.jobs) as ex:
        for d in ex.map(run_case, cs, [tmp + "/v/sim"] * len(cs), [tmp] * len(cs)):
            res.append(d)
            print(f"{'PASS' if d['ok'] else 'FAIL'} {d['part']:6s} {d['mod']:5s} mid={d['iv']:<2} {d['fs']/1e6:.0f}Msps "
                  f"{d['nbytes']}B sym={d['data']}+{d['midambles']} snr={d['snr']:.0f} los={d['f_los']:.0f}Hz "
                  f"echo={d['echo']} diff={d['df']:.0f}Hz{' +oversize' if d.get('over') else ''} | "
                  f"RTL {d['rtl']}/{d['frames']} Python {d['py']}/{d['frames']}", flush=True)
    json.dump(res, open(os.path.join(tmp, "results.json"), "w"), indent=1)
    fail = sum(not d["ok"] for d in res)
    print(f"FAILURES: {fail} of {len(res)}   {tmp}/results.json")
    shutil.rmtree(tmp + "/v")
    sys.exit(bool(fail))


if __name__ == "__main__":
    main()
