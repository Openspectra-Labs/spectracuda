"""header_decode_v3.v vs the pinned HeaderCodec.decode_bits (golden_ref_v3).

Every case is a full 432-slot header (wire bits at the header positions,
filler elsewhere). Python decode_bits is the oracle: where it returns
fields the RTL must report fields_valid=1 with identical fields; where it
raises, the RTL must report fields_valid=0. Cases:
  clean          random fields, every mod / dmrs / c2 length
  3 errors       scattered wire-bit errors (correctable)
  60 errors      heavy corruption (crc must fail)
  bad code       good crc but an unknown mod/crc/fec code or c2 > max

    .venv/bin/python fpga/sim/run_header_v3.py
"""
import os, sys, subprocess, uuid
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
FPGA = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import golden_ref_v3 as g
g.use()
import numpy as np
from spectracuda.framing.header import MOD_SCHEME_CODES, CRC_SCHEME_CODES, FEC_SCHEME_CODES

o = g.ofdm("qam16")
codec = o.header_codec
pos = np.asarray(o._header_positions_flat).astype(int).ravel()
fpos = np.asarray(o._header_filler_positions).astype(int).ravel()
BPS = {"bpsk": 1, "qpsk": 2, "qam16": 4, "qam64": 6, "qam256": 8}
DM = {0: 0, 16: 1, 32: 2, 64: 3}
rng = np.random.default_rng(11)


def wire_from_bytes(hb):
    info = np.unpackbits(np.frombuffer(bytes(hb), dtype=np.uint8))
    return np.asarray(codec.packetizer.encode(info[None, :]))[0] ^ codec._scramble_mask


cases = []   # (kind, wire bits)
for t in range(80):
    kind = ["clean", "clean", "3 errors", "60 errors", "bad code"][t % 5]
    if kind == "bad code":
        hb = bytearray(rng.integers(0, 256, 14).tolist()); hb[0] = 3
        hb[3] = 1; hb[4] = (4 << 5) | 0; hb[5] = 1; hb[6] = 0; hb[7] = 10
        which = (t // 5) % 5
        if which == 0: hb[3] = int(rng.choice([5, 6, 7, 200]))           # mod
        if which == 1: hb[4] = (0 << 5) | 0                                # crc code 0
        if which == 2: hb[4] = (4 << 5) | int(rng.integers(15, 32))       # fec0
        if which == 3: hb[5] = int(rng.integers(15, 32))                   # fec1
        if which == 4: hb[6], hb[7] = 1, 65                                # c2 = 321
        w = wire_from_bytes(hb)
    else:
        mod = ["qpsk", "qam16", "qam64", "bpsk", "qam256"][t % 5 if t % 7 else 0]
        w = np.asarray(codec.encode_bits(
            int(rng.integers(0, 65536)), mod, str(rng.choice(["none", "conv_v27", "rs_m8"])),
            bytes(rng.integers(0, 256, 6).tolist()), str(rng.choice(["none", "crc16", "crc32"])),
            "conv_v27", int(rng.choice([0, 16, 32, 64])), int(rng.integers(0, 321)))).astype(int)
        nerr = {"clean": 0, "3 errors": 3, "60 errors": 60}[kind]
        for k in rng.choice(len(w), nerr, replace=False):
            w[k] ^= 1
    cases.append((kind, np.asarray(w).astype(int)))


def oracle(w):
    try:
        d = codec.decode_bits(w)
    except ValueError:
        return None
    return d


build = os.path.join(FPGA, "build", f"hdr3_{uuid.uuid4().hex[:8]}"); os.makedirs(build)
with open(os.path.join(build, "in.txt"), "w") as f:
    for _, w in cases:
        flat = np.zeros(432, int); flat[pos] = w; flat[fpos] = o._header_filler_bits
        f.write("".join(map(str, flat)) + "\n")
p = subprocess.run(["verilator", "--binary", "--timing", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                    "-Irtl/generated", "--top-module", "header_decode_v3_tb", "--Mdir",
                    os.path.join(build, "obj"), "-o", "tb", "tb/rx/header_decode_v3_tb.v",
                    "rtl/rx/header_decode_v3.v"], cwd=FPGA, capture_output=True, text=True)
if p.returncode:
    print(p.stdout[-3000:], p.stderr[-3000:]); raise SystemExit("compile failed")
r = subprocess.run([os.path.join(build, "obj", "tb"), f"+in={build}/in.txt"], cwd=FPGA,
                   capture_output=True, text=True, timeout=600)
got = [l.split()[1:] for l in r.stdout.splitlines() if l.startswith("HDR")]
bad, lat, tally = 0, [], {}
for (kind, w), f in zip(cases, got):
    fv, cok, ver, ln, mod, bps, crc, f0, f1, dm, c2, user, _, L = f
    lat.append(int(L))
    d = oracle(w)
    if d is None:
        ok = fv == "0"
    else:
        exp = ("1", "1", d["protocol_version"], d["payload_len_bits"], MOD_SCHEME_CODES[d["mod_scheme"]],
               BPS[d["mod_scheme"]], CRC_SCHEME_CODES[d["crc"]], FEC_SCHEME_CODES[d["fec0"]],
               FEC_SCHEME_CODES[d["fec1"]], DM[d["dmrs_interval"]], d["c2_len_bytes"], d["user_data"].hex())
        ok = (fv, cok, int(ver), int(ln), int(mod), int(bps), int(crc), int(f0), int(f1), int(dm),
              int(c2), user) == exp
        if not ok: print("  expected", exp)
    a = tally.setdefault(kind, [0, 0, 0]); a[0] += 1; a[1] += ok; a[2] += (d is not None)
    bad += not ok
    if not ok: print("MISMATCH", kind, f)
for k, (n, okn, acc) in tally.items():
    print(f"  {k:10s} {okn}/{n} match Python ({acc} accepted by Python)")
print(f"{len(got)}/{len(cases)} decoded, {bad} wrong; latency last slot -> done "
      f"{min(lat) if lat else '-'}..{max(lat) if lat else '-'} clocks")
if len(got) != len(cases): print(r.stdout[-2000:], r.stderr[-2000:])
raise SystemExit(0 if bad == 0 and len(got) == len(cases) else 1)
