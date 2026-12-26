"""TX RTL -> RX RTL loopback, no Python in the signal path.

Random payload bytes go into tx_top (full chain, simulation IFFT model),
the radiated Q15 samples go unchanged (plus zero guards) into rx_top, and the
bytes rx_top delivers must equal the bytes that went in; the RX-decoded
header must carry the same length and modulation. Python is used only to
drive files, never as the reference.

    python3 run_loopback.py
"""
import sys
sys.dont_write_bytecode = True
from pathlib import Path
import subprocess, uuid, math, json
import numpy as np

HERE = Path(__file__).resolve().parents[2]  # fpga/
RTL = HERE
sys.path.insert(0, str(HERE / "sim"))
import run_frame as rf  # RX sources, guard length, rx_top_tb include convention

CASES = [(64, "qpsk", 0), (2000, "qam16", 16), (16384, "qam64", 32), (512, "qam64", 0),
         (8, "qpsk", 0), (60000, "qam64", 64), (30000, "qam16", 16),
         # exactly 128 body symbols, midambles included
         (3005 * 8, "qpsk", 0), (2848 * 8, "qpsk", 16), (5699 * 8, "qam16", 16),
         (5883 * 8, "qam16", 32), (5991 * 8, "qam16", 64),
         # 64-QAM: longest payload the header length field allows, 123 symbols
         (8191 * 8, "qam64", 16)]
DMRS_CODE = {0: 0, 16: 1, 32: 2, 64: 3}
CODE = {"qpsk": 1, "qam16": 2, "qam64": 3}
USER = "0123456789ab"        # six header user bytes (v3)

build = HERE / "build" / f"loopback_{uuid.uuid4().hex[:12]}"
build.mkdir(parents=True)

# ---- TX simulator, built once ----
tx_src = [str(p.relative_to(HERE)) for p in sorted((HERE / "rtl" / "tx").glob("*.v"))] + \
         ["tb/tx/tx_xfft_256_model.v", "tb/tx/tx_top_tb.v"]
p = subprocess.run(["verilator", "--binary", "--timing", "--top-module", "tx_top_tb",
                    "-Irtl/common", "-Irtl/generated", "--Mdir", str(build / "txobj"), "-o", "tx_top_tb"] + tx_src,
                   cwd=HERE, capture_output=True, text=True)
if p.returncode:
    (build / "tx_compile.log").write_text(p.stdout + p.stderr)
    raise SystemExit(f"TX compile failed {build}")

rx_tb_src = (RTL / rf.SRCS[0]).read_text()
inc = '`include "build/rxtop_tb_params.vh"'
assert inc in rx_tb_src


def one(idx, bits, mod, dm):
    d = build / f"case{idx}"
    d.mkdir()
    payload = np.random.default_rng(1000 + idx).integers(0, 256, bits // 8)
    (d / "input.txt").write_text(f"{bits} {CODE[mod]} {USER} {idx % 4} {len(payload)} {DMRS_CODE[dm]}\n" +
                                 "".join(f"{int(b)}\n" for b in payload))
    r = subprocess.run([str(build / "txobj/tx_top_tb"), f"+input={d/'input.txt'}", f"+dump={d/'tx_iq.txt'}"],
                       cwd=HERE, capture_output=True, text=True, timeout=900)
    (d / "tx.log").write_text(r.stdout + r.stderr)
    if r.returncode or "PASS frames=1" not in r.stdout:
        return False, "TX sim failed"
    iq = np.loadtxt(d / "tx_iq.txt", dtype=np.int64).reshape(-1, 2)
    stim = np.concatenate([np.zeros((rf.GUARD, 2), np.int64), iq, np.zeros((rf.GUARD, 2), np.int64)])
    with open(d / "stim.hex", "w") as f:
        for i, q in stim:
            f.write(f"{((int(i) & 0xFFFF) << 16) | (int(q) & 0xFFFF):08x}\n")
    units = bits // 8
    rows = 1 + math.isqrt(units)
    cols = -(-units // rows)
    params = d / "params.vh"
    params.write_text(
        f'`define RXT_STIM_PATH "{d/"stim.hex"}"\n`define RXT_HDR_PATH "{d/"hdr.txt"}"\n'
        f'`define RXT_UNIT_PATH "{d/"units.txt"}"\n`define RXT_NSAMP {len(stim)}\n'
        f"`define RXT_CPS_NUM 5\n`define RXT_CPS_DEN 2\n`define RXT_BD_HALF_PS 4000\n"   # 40 Msps
        f"`define RXT_DRAIN 600000\n`define RXT_ENC_BITS {(bits + 6) * 2}\n"
        f"`define RXT_DI_UNITS {units}\n`define RXT_DI_ROWS {rows}\n`define RXT_DI_COLS {cols}\n")
    (d / "rx_top_tb.v").write_text(rx_tb_src.replace(inc, f'`include "{params}"'))
    r = subprocess.run(["verilator", "--binary", "--timing", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
                        "-Irtl/generated", "-Irtl", "-Irtl/rx", "-Irtl/common", "-I.", "--top-module", "rx_top_tb", "-o", "rxsim",
                        "--Mdir", str(d / "rxobj"), str(d / "rx_top_tb.v")] + rf.SRCS[1:],
                       cwd=RTL, capture_output=True, text=True)
    if r.returncode:
        (d / "rx_compile.log").write_text(r.stdout + r.stderr)
        return False, "RX compile failed"
    subprocess.run([str(d / "rxobj/rxsim")], cwd=RTL, capture_output=True, text=True, check=True)
    hdr = (d / "hdr.txt").read_text().split()
    user_rx = hdr[7] if len(hdr) >= 8 else None
    hdr = [int(x) for x in hdr[:7]]
    vals, status = [], {}
    for line in (d / "units.txt").read_text().splitlines():
        t = line.split()
        if not t:
            continue
        if t[0] in ("OVF", "FD", "BD", "ST"):
            status[t[0]] = [int(x) for x in t[1:]]
        else:
            vals.append(int(t[0]))
    ok_hdr = len(hdr) >= 2 and hdr[0] == bits and hdr[1] == CODE[mod] and user_rx == USER
    ok_bytes = vals == [int(b) for b in payload]
    ok_stat = status.get("OVF") == [0] and status.get("FD", [1])[0] == 0 and status.get("BD", [1])[0] == 0
    ok = ok_hdr and ok_bytes and ok_stat and status.get("ST") == [1, 1]
    return ok, (f"{len(iq)} samples, hdr={hdr[:2]} bytes {len(vals)}/{len(payload)} "
                f"{'exact' if ok_bytes else 'MISMATCH'} status={status}")


results = {}
for idx, (bits, mod, dm) in enumerate(CASES):
    ok, msg = one(idx, bits, mod, dm)
    results[f"{bits}_{mod}_d{dm}"] = dict(passed=ok, detail=msg)
    print(f"{'PASS' if ok else 'FAIL'} {bits:>6} bits {mod:6s} dmrs={dm:<2} {msg}")
(build / "results.json").write_text(json.dumps(results, indent=2) + "\n")
npass = sum(r["passed"] for r in results.values())
print(f"{npass}/{len(results)} loopback cases passed; {build.relative_to(HERE)}")
raise SystemExit(0 if npass == len(results) else 1)
