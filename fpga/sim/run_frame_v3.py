"""v3 RX regression: pinned-Python v3 frames -> rx_top RTL -> payload bytes.

Frames come from golden_ref_v3 at the current step (step 1: protected
2-symbol header, interleaver2 none, no DMRS, 4-bit soft "thresh_wq").
Each case: Python generates the frame, optional CFO and AWGN are applied
ONCE, the same samples feed Python's own receiver and the RTL. PASS =
  - RTL header fields equal Python's decoded header (len, mod, dmrs, c2, user)
  - RTL bytes equal the bytes Python's receiver decoded (and the sent
    bytes on a clean channel)
  - 4-bit soft values: >= 99.5% within one level of Python's, same scale
    (at SNR >= 20 dB; reported but not gated below, see one())
  - no FIFO overflow, no FD/BD error flags
  - at C = 2.5 (40 Msps at 100 MHz): B1 high-water <= 2048 - 256 (C < 2.5
    is a stress mode beyond the real rate; B1 must only not overflow)

    .venv/bin/python fpga/sim/run_frame_v3.py            # default matrix
    .venv/bin/python fpga/sim/run_frame_v3.py --quick    # 4 cases
"""
import argparse, math, os, subprocess, sys, uuid, json, shutil
from fractions import Fraction
sys.dont_write_bytecode = True
SIM = os.path.dirname(os.path.abspath(__file__))
HERE = os.path.dirname(SIM)                      # fpga/
sys.path.insert(0, SIM)
import golden_ref_v3 as g
REF = g.use()
import numpy as np
from spectracuda.sim import Channel
from spectracuda.framing.header import MOD_SCHEME_CODES

GUARD = 200
B1_SIZE, B1_MARGIN = 2048, 256
SRCS = ["tb/rx/rx_top_tb.v", "rtl/rx/rx_top.v", "rtl/rx/rx_time_domain.v", "rtl/rx/rx_freq_domain.v",
        "rtl/common/sync_fifo_fwft.v", "rtl/rx/rx_bit_domain.v", "rtl/rx/il2_deint.v",
        "rtl/common/cdc_async_fifo.v", "rtl/common/cdc_bundle.v", "rtl/common/cdc_reset_sync.v",
        "rtl/rx/sc_sync_rtl.v", "rtl/rx/frame_sync.v", "rtl/rx/cfo_estimate.v", "rtl/rx/cfo_correct.v",
        "rtl/rx/cordic_rot.v", "rtl/rx/cordic_vec.v", "rtl/rx/cordic_vec_iter.v", "rtl/rx/cp_fft.v", "rtl/rx/grid_extract.v",
        "rtl/rx/ls_chanest.v", "rtl/rx/mmse_eq.v", "rtl/rx/pilot_cpe.v", "rtl/rx/header_decode_v3.v",
        "rtl/rx/demapper.v", "rtl/rx/demapper_soft.v", "rtl/rx/llr_weight.v",
        "rtl/common/viterbi_dec.v", "rtl/common/viterbi_dec_ovl.v", "rtl/common/viterbi_dec_soft.v",
        "rtl/rx/deinterleaver.v", "rtl/rx/rs_dec.v", "tb/rx/stubs/xfft_256.v"]
FULL_SCALE = (1 << 15) - 1
DMRS_OF_CODE = {v: k for k, v in g.DMRS_CODE.items()}


def build_and_run(case_dir, rx, bits, cps, bd_mhz, capture):
    stim = os.path.join(case_dir, "stim.hex")
    with open(stim, "w") as f:
        for z in rx:
            i = int(np.clip(round(float(np.real(z)) * FULL_SCALE), -32768, 32767))
            q = int(np.clip(round(float(np.imag(z)) * FULL_SCALE), -32768, 32767))
            f.write(f"{((i & 0xFFFF) << 16) | (q & 0xFFFF):08x}\n")
    units = bits // 8
    rows = 1 + math.isqrt(units); cols = -(-units // rows)
    c = Fraction(cps).limit_denominator(16)
    params = os.path.join(case_dir, "params.vh")
    os.makedirs(capture, exist_ok=True)
    with open(params, "w") as f:
        f.write(f'`define RXT_STIM_PATH "{stim}"\n`define RXT_HDR_PATH "{case_dir}/hdr.txt"\n'
                f'`define RXT_UNIT_PATH "{case_dir}/units.txt"\n`define RXT_NSAMP {len(rx)}\n'
                f"`define RXT_CPS_NUM {c.numerator}\n`define RXT_CPS_DEN {c.denominator}\n"
                f"`define RXT_BD_HALF_PS {int(round(500000.0 / bd_mhz))}\n`define RXT_DRAIN 400000\n"
                f"`define RXT_ENC_BITS {(bits + 6) * 2}\n`define RXT_DI_UNITS {units}\n"
                f"`define RXT_DI_ROWS {rows}\n`define RXT_DI_COLS {cols}\n"
                f'`define RXT_CAPTURE_DIR "{os.path.abspath(capture)}"\n')
    json.dump(dict(cfg_encoded_bits=(bits + 6) * 2, cfg_di_units=units, cfg_di_rows=rows,
                   cfg_di_cols=cols, cps=cps, python_ref=REF), open(os.path.join(capture, "meta.json"), "w"))
    shutil.copy(stim, os.path.join(capture, "stim.hex"))
    src = open(os.path.join(HERE, SRCS[0])).read()
    inc = '`include "build/rxtop_tb_params.vh"'
    assert inc in src
    tb = os.path.join(case_dir, "rx_top_tb.v")
    open(tb, "w").write(src.replace(inc, f'`include "{params}"'))
    r = subprocess.run(["verilator", "--binary", "--timing", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                        "-Irtl/generated", "-Irtl", "-Irtl/rx", "-Irtl/common", "-I.",
                        "--top-module", "rx_top_tb", "-o", "rxsim", "--Mdir", os.path.join(case_dir, "obj"),
                        tb] + SRCS[1:], cwd=HERE, capture_output=True, text=True)
    if r.returncode:
        open(os.path.join(case_dir, "compile.log"), "w").write(r.stdout + r.stderr)
        return None
    sim = subprocess.run([os.path.join(case_dir, "obj", "rxsim")], cwd=HERE, capture_output=True,
                         text=True, timeout=3600)
    open(os.path.join(case_dir, "sim.log"), "w").write(sim.stdout + sim.stderr)
    hdr = open(os.path.join(case_dir, "hdr.txt")).read().split()
    vals, status = [], {}
    for line in open(os.path.join(case_dir, "units.txt")):
        t = line.split()
        if not t:
            continue
        if t[0] in ("OVF", "FD", "BD", "ST"):
            status[t[0]] = [int(x) for x in t[1:]]
        else:
            vals.append(int(t[0]))
    return hdr, vals, status


def one(idx, bits, mod, dmrs=0, cfo=0.0, snr=None, cps=1.0, bd_mhz=125.0, root=None):
    o = g.ofdm(mod, dmrs)
    rng = np.random.default_rng(1000 + idx)
    raw = rng.integers(0, 2, size=(1, bits)).astype("uint8")
    user = bytes(rng.integers(0, 256, 6).tolist())
    tx = np.asarray(o.generate_frame(raw, user_data=user))
    pad = np.zeros((1, GUARD), dtype=tx.dtype)
    rx = np.concatenate([pad, tx, pad], axis=-1)
    if cfo or snr is not None:
        rx = np.asarray(Channel(snr_db=snr, cfo=cfo if cfo else None,
                                cfo_fft_size=256 if cfo else None, seed=idx).process(rx))
    # Python's 4-bit soft values from demodulate_soft_tableq (bytes
    # 128 + 127*q/7 -> q in -7..7, > 0 means bit 1)
    from spectracuda.modem import Modem
    grabbed = []
    real_soft = Modem.demodulate_soft_tableq
    def spy(self, *a, **k):
        out = real_soft(self, *a, **k); grabbed.append(np.asarray(out)); return out
    Modem.demodulate_soft_tableq = spy
    try:
        res = o.rx_process(rx)
    finally:
        Modem.demodulate_soft_tableq = real_soft
    py_q = np.rint((grabbed[-1].astype(np.int64) - 128) * 7 / 127).astype(np.int64) if grabbed else None
    py_bytes = None
    if res.get("frame_found"):
        py_bytes = [int(x) for x in np.packbits(np.asarray(res["bits"]).ravel()[:bits].astype(np.uint8))]
    d = os.path.join(root, f"case{idx}")
    os.makedirs(d)
    cap_dir = os.path.join(d, "cap")
    out = build_and_run(d, rx[0], bits, cps, bd_mhz, cap_dir)
    if out is None:
        return False, "compile failed"
    hdr, vals, status = out
    open(os.path.join(cap_dir, "o1.txt"), "w").write("".join(f"{v}\n" for v in vals))
    sent = [int(x) for x in np.packbits(raw[0])]
    # header: RTL fields vs what was sent (= Python's decode on a found frame)
    # len, mod, crc16 (4), fec0 rs_m8 (2), fec1 conv_v27 (1), dmrs, c2, user
    want_hdr = [str(bits), str(MOD_SCHEME_CODES[mod]), "4", "2", "1", str(g.DMRS_CODE[dmrs]), "0", user.hex()]
    got_hdr = hdr[:8]
    ok_hdr = got_hdr == want_hdr
    ok_py = py_bytes is not None and vals == py_bytes
    ok_sent = vals == sent
    ok_stat = status.get("OVF") == [0] and status.get("FD", [1])[0] == 0 and status.get("BD", [1])[0] == 0
    # frame status: crc16 ok and every RS codeword decoded, as Python's
    py_crc = bool(np.asarray(res.get("crc_valid", [False])).ravel()[0]) if res.get("frame_found") else False
    st = status.get("ST", [0, 0])
    ok_st = st == [int(py_crc), 1] if py_crc else st[0] == 0 or st[1] == 0
    b1 = status.get("FD", [0, -1])[1]
    ok_b1 = cps != 2.5 or b1 <= B1_SIZE - B1_MARGIN   # budget is set at 40 Msps (C = 2.5)
    llr_msg, ok_llr = "llr: no python soft values", False
    if py_q is not None:
        rtl = []
        for line in open(os.path.join(cap_dir, "i2.txt")):
            t = [int(x) for x in line.split()]
            if t[3] == 3:                                   # DATA items, (sym, sc) order
                rtl.extend(-v for v in t[5:5 + t[4]])       # -> Python's sign convention
        rtl = np.array(rtl, dtype=np.int64)
        pyv = py_q.reshape(-1)
        n = min(len(rtl), len(pyv))
        diff = np.abs(rtl[:n] - pyv[:n])
        # Acceptance, not identity: Python's front end is floating point,
        # the RTL's fixed point, so a value near a table step can land one
        # level away under noise. Bytes must equal Python's soft decode (ok_py).
        same = float(np.mean(diff == 0)) if n else 0.0
        near = float(np.mean(diff <= 1)) if n else 0.0
        unsat = (np.abs(pyv[:n]) > 0) & (np.abs(pyv[:n]) < 7)
        ratio = float(np.mean(np.abs(rtl[:n][unsat])) / np.mean(np.abs(pyv[:n][unsat]))) if unsat.any() else 1.0
        # Gated only at SNR >= 20 dB (or clean). Below that the RTL's FFT
        # window can sit a few samples from Python's (measured: 2 samples at
        # 12-15 dB, 5 at 6 dB; Python's own estimate also moves, 197 vs 200
        # at 6 dB). Both lie inside the 32-sample CP, so both are valid, but
        # each bin then sees a different noise sample: the per-subcarrier
        # |H|^2, hence k = 2^-3..2^1, differs and soft values move by
        # factors of 2. That is a sync-front-end difference, not the soft
        # path; there the bytes == Python check is what gates.
        ok_llr = n == len(pyv) == len(rtl) and (
            (snr is not None and snr < 20.0) or (near >= 0.995 and abs(ratio - 1.0) <= 0.05))
        llr_msg = (f"llr {n}/{len(pyv)} identical {100*same:.2f}% within1 {100*near:.3f}% "
                   f"scale {ratio:.3f}")
    # Bit domain exact GIVEN ITS INPUTS: Python's interleaver2 decode + soft
    # Viterbi + outer deinterleave on the RTL's own FD soft values must give
    # the RTL's bytes, at every SNR. Isolates IL2 / Viterbi / deinterleaver
    # from the front end.
    ok_bd = False
    if py_q is not None:
        bps = {"qpsk": 2, "qam16": 4, "qam64": 6}[mod]
        q = []
        for line in open(os.path.join(cap_dir, "i2.txt")):
            t = [int(x) for x in line.split()]
            if t[3] == 3:
                q.extend(t[5:5 + t[4]])
        soft = np.clip(np.rint(128 - 127 * np.array(q) / 7), 0, 255).astype(np.uint8)[None, :]
        soft = np.asarray(o._apply_interleaver2(soft, encode=False, block=216 * bps))
        enc = (g.coded_bytes(bits) * 8 + 6) * 2
        try:
            dec = np.asarray(o.packetizer.decode(np.zeros((1, enc), np.uint8), soft=soft[:, :enc])["bits"]).ravel()[:bits]
            ok_bd = [int(x) for x in np.packbits(dec.astype(np.uint8))] == vals
        except ValueError:          # an RS codeword Python cannot decode: RTL must flag it
            ok_bd = status.get("ST", [1, 1])[1] == 0
    clean = not cfo and snr is None
    # bytes == Python gated at SNR >= 20 dB, for the same front-end reason
    # as the soft values (one()'s ok_llr comment): below that a 2-5 sample
    # FFT-window difference changes the soft values and so can change bytes.
    low = snr is not None and snr < 20.0
    ok = (ok_hdr and ok_bd and (ok_py or low) and ok_stat and ok_llr and ok_b1
          and (ok_st or low) and (ok_sent or not clean))
    nerr = sum(a != b for a, b in zip(vals, sent)) + abs(len(vals) - len(sent))
    if ok:
        shutil.rmtree(os.path.join(d, "obj"), ignore_errors=True)
    return ok, (f"hdr={'ok' if ok_hdr else got_hdr} bytes {len(vals)}/{len(sent)} "
                f"vs_python={'=' if ok_py else '!='} bd_exact={ok_bd} crc/rs={st} {llr_msg} vs_sent_err={nerr} "
                f"B1hwm={b1}{'' if ok_b1 else ' OVER'} status={status}")


DEFAULT = [  # bits, mod, dmrs, cfo, snr, cps
    (64, "qpsk", 0, 0.0, None, 1.0),
    (2000, "qam16", 16, 0.0, None, 1.0),
    (16384, "qam64", 16, 0.0, None, 1.0),
    (8000, "qpsk", 32, 0.0, None, 1.0),
    (24000, "qam16", 64, 0.0, None, 2.5),
    (16384, "qam64", 16, 0.003, 30.0, 1.0),
    (8000, "qam16", 16, -0.002, 25.0, 2.5),
    (4000, "qpsk", 16, 0.001, 15.0, 10.0),
    (30000, "qam64", 32, 0.0, 35.0, 2.5),
    (512, "qam64", 0, 0.0, None, 5.0),
    (8000, "qam16", 16, 0.0, 12.0, 1.0),
    (8000, "qpsk", 16, 0.001, 6.0, 2.5),
    (16384, "qam64", 16, 0.0, 20.0, 20.0),
    (60000, "qam64", 64, 0.0, None, 2.5),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--quick", action="store_true")
    ap.add_argument("--jobs", type=int, default=5)
    a = ap.parse_args()
    cases = DEFAULT[:4] if a.quick else DEFAULT
    root = os.path.join(HERE, "build", f"frame_v3_{os.getpid()}_{uuid.uuid4().hex[:6]}")
    os.makedirs(root)
    from concurrent.futures import ProcessPoolExecutor
    with ProcessPoolExecutor(a.jobs) as ex:
        futs = [ex.submit(one, i, c[0], c[1], c[2], cfo=c[3], snr=c[4], cps=c[5], root=root)
                for i, c in enumerate(cases)]
        res = [f.result() for f in futs]
    npass = 0
    for c, (ok, msg) in zip(cases, res):
        npass += ok
        print(f"{'PASS' if ok else 'FAIL'} {c[0]:>6} {c[1]:6s} dmrs={c[2]:<2} cfo={c[3]:<6} snr={c[4]} C={c[5]}: {msg}")
    json.dump(dict(ref=REF, cases=[list(map(str, c)) for c in cases], passed=[r[0] for r in res],
                   detail=[r[1] for r in res]),
              open(os.path.join(root, "results.json"), "w"), indent=1)
    print(f"{npass}/{len(cases)} v3 RX cases passed; {os.path.relpath(root, HERE)}")
    raise SystemExit(0 if npass == len(cases) else 1)


if __name__ == "__main__":
    main()
