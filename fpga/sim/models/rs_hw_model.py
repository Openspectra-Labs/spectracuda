"""Integer model of fpga/rtl/rx/rs_dec.v (RS(255,223) decoder, shortened).

    syndromes  S_i = c(alpha^(1+i)), i = 0..31, Horner over the k+32 REAL
               bytes (the shortened leading zeros contribute nothing)
    BM         exactly spectracuda reed_solomon._berlekamp_massey (C, B, L,
               m, b), so L and Lambda match Python on every input
    Chien      j = 0..254: Lambda(alpha^-j) == 0 -> error at full-codeword
               position 254 - j (real index pos - (223 - k))
    Forney     fcr = 1:  e = Omega(X^-1) / Lambda'(X^-1),  X = alpha^j,
               Omega(x) = S(x) Lambda(x) mod x^32
    fail       roots != L  (as Python), or L > 16
Checked here against ReedSolomonCode.decode on random codewords.
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import golden_ref_v3 as g
g.use()
from spectracuda.fec import reed_solomon as R
EXP, LOG = R._EXP, R._LOG
mul, inv, pw = R._gf_mul, R._gf_inv, R._gf_pow


def decode(cw):
    """cw: k+32 bytes -> (k message bytes, ok)."""
    k = len(cw) - 32
    S = []
    for i in range(32):
        a, s = pw(2, 1 + i), 0
        for c in cw:
            s = mul(s, a) ^ int(c)
        S.append(s)
    if not any(S):
        return list(cw[:k]), True
    C = [1] + [0] * 32; B = [1] + [0] * 32; L, m, b = 0, 1, 1
    for n in range(32):
        d = S[n]
        for i in range(1, 33):
            if n - i >= 0:
                d ^= mul(C[i], S[n - i])
        if d == 0:
            m += 1; continue
        coef = mul(d, inv(b))
        T = C[:]
        for i in range(33):
            if i + m <= 32:
                C[i + m] ^= mul(coef, B[i])
        if 2 * L <= n:
            L, B, b, m = n + 1 - L, T, d, 1
        else:
            m += 1
    Om = [0] * 32
    for i in range(32):
        for j in range(i + 1):
            Om[i] ^= mul(S[j], C[i - j])
    out = list(cw); roots = 0
    for j in range(255):
        xi = pw(2, (255 - j) % 255)            # X^-1 = alpha^-j
        lam = 0; dlam = 0; om = 0
        for i in range(33):
            t = mul(C[i], pw(xi, i))
            lam ^= t
            if i % 2 == 1:
                dlam ^= mul(C[i], pw(xi, i - 1))
        if lam:
            continue
        roots += 1
        for i in range(32):
            om ^= mul(Om[i], pw(xi, i))
        e = mul(om, inv(dlam)) if dlam else 0
        pos = 254 - j - (223 - k)
        if 0 <= pos < len(cw):
            out[pos] ^= e
    ok = roots == L and L <= 16
    return out[:k], ok


if __name__ == "__main__":
    rs = R.ReedSolomonCode()
    rng = np.random.default_rng(1)
    bad = 0; n = 0; agree_fail = disagree = 0
    for t in range(3000):
        k = int(rng.choice([223, 223, 1, 2, 50, 143, 197, 222]))
        msg = rng.integers(0, 256, k).astype(np.uint8)
        cw = np.asarray(rs.encode(msg[None]))[0].copy()
        ne = int(rng.choice([0, 1, 2, 8, 15, 16, 17, 20, 40]))
        for p in rng.choice(len(cw), min(ne, len(cw)), replace=False):
            cw[p] ^= int(rng.integers(1, 256))
        try:
            ref = list(np.asarray(rs.decode(cw[None]))[0]); rok = True
        except ValueError:
            ref, rok = None, False
        got, ok = decode(cw)
        n += 1
        if rok and ok:
            bad += got != [int(x) for x in ref]
        elif rok != ok:
            disagree += 1
            if ne <= 16: bad += 1
        else:
            agree_fail += 1
    print(f"{n} codewords: wrong {bad}, both-fail {agree_fail}, accept/reject disagree (only >16 errors allowed) {disagree}")
    raise SystemExit(0 if bad == 0 else 1)
