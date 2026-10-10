"""Standalone tests of rx_freq_domain against the fixtures/frames/ reference dumps.

Builds tb/rx/rx_freq_domain_tb.v ONCE, then runs every scenario as a separate
simulation with plusargs. Input is each case's i1.txt (what TD fed FD); the
expected output is its i2.txt (DATA only: the header is decoded inside FD)
plus the frame/symbol markers, and every header descriptor FD emits is
checked against the fixture's c1.txt. The fixtures themselves are bit-exact
against Python (capture_golden.sh).

    python run_fd_stage.py            # all scenarios
    python run_fd_stage.py --quick    # normal mode only, C=1 and C=10

Scenarios (fpga/docs/rx_modular_architecture.md section 10):
  normal     one frame
  stall      + random out_ready stalls
  err        second header symbol negated: the header must fail (descriptor
             ok = 0), the BODY is dropped and B1 drains to empty
  twoframes  two different frames back to back (each uses its own header)
  wrap5      five frames, fseq 0,1,2,3,0: a LEGAL wrap -- no collision flag
  collision  NEGATIVE: two consecutive frames both fseq 0, back to back with
             the output stalled so the first is still resident --
             st_fseq_collision must fire
  notrain    NEGATIVE: a frame without its training symbol -- the header can
             never get its H; st_hdr_no_train must fire
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import uuid

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # fpga/
GOLD = os.path.join(HERE, "fixtures/frames")
N_DATA = 216
SRCS = ["tb/rx/rx_freq_domain_tb.v", "rtl/rx/rx_freq_domain.v", "rtl/common/sync_fifo_fwft.v",
        "rtl/rx/grid_extract.v", "rtl/rx/ls_chanest.v", "rtl/rx/mmse_eq.v", "rtl/rx/pilot_cpe.v",
        "rtl/rx/demapper.v", "rtl/rx/demapper_soft.v", "rtl/rx/llr_weight.v", "rtl/rx/cordic_rot.v", "rtl/rx/cordic_vec.v", "rtl/rx/cordic_vec_iter.v",
        "rtl/rx/header_decode_v3.v"]


def read_rows(path):
    with open(path) as f:
        return [list(map(int, l.split())) for l in f if l.strip()]


def read_c1(path):
    with open(path) as f:
        return {k: int(v) for k, v in (l.split() for l in f if l.strip())}


def frame(case, fseq):
    """(stim rows, expected rows, c1) for one golden case, re-tagged with fseq."""
    d = os.path.join(GOLD, case)
    stim = [[fseq] + r[1:] for r in read_rows(os.path.join(d, "i1.txt"))]
    i2 = [[fseq] + r[1:] for r in read_rows(os.path.join(d, "i2.txt"))]
    last_data = max((i for i, r in enumerate(i2) if r[3] == 3), default=-1)
    exp = []
    for i, r in enumerate(i2):
        _, sym, sc, st = r[0], r[1], r[2], r[3]
        ss, se = int(sc == 0), int(sc == N_DATA - 1)
        fs = int(st == 3 and sym == 3 and sc == 0)           # first DATA group
        fe = int(i == last_data)
        exp.append(r + [ss, se, fs, fe])
    return stim, exp, read_c1(os.path.join(d, "c1.txt"))


def hdr_line(fseq, c1, ok=1):
    """expected descriptor: fseq ok body_syms len_bits mod dmrs"""
    return [fseq, ok, c1["cfg_body_syms"], c1["cfg_payload_len_bits"], c1["cfg_mod"],
            c1.get("cfg_dmrs_period", 0)]


def write(path, rows):
    with open(path, "w") as f:
        f.write("".join(" ".join(map(str, r)) + "\n" for r in rows))


def build(bdir):
    cmd = ["verilator", "--binary", "--timing", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
           "-Irtl/generated", "-Irtl", "-Irtl/rx", "-Irtl/common", "-I.", "--top-module", "rx_freq_domain_tb",
           "-o", "fd_tb", "--Mdir", bdir] + SRCS
    r = subprocess.run(cmd, cwd=HERE, capture_output=True, text=True)
    if r.returncode:
        sys.stderr.write(r.stdout + r.stderr)
        raise SystemExit("verilator build failed")
    return os.path.join(bdir, "fd_tb")


def run(binary, wdir, name, stim, exp, cfg, cps, stall, gap=64, expect=0):
    sp, ep, cp = (os.path.join(wdir, f"{name}.{x}") for x in ("stim", "exp", "cfg"))
    write(sp, stim); write(ep, exp); write(cp, cfg)
    num, den = (5, 2) if cps == 2.5 else (int(cps), 1)
    r = subprocess.run([binary, f"+stim={sp}", f"+exp={ep}", f"+cfg={cp}",
                        f"+cps_num={num}", f"+cps_den={den}", f"+stall={stall}",
                        f"+gap={gap}", f"+expect={expect}"], cwd=HERE, capture_output=True, text=True)
    out = r.stdout + r.stderr
    ok = "TB_RESULT PASS" in out
    info = [l[4:] for l in out.splitlines() if l.startswith("TB: ") and
            ("high-water" in l or "MISMATCH" in l or "STABILITY" in l or "latency" in l or
             "EXTRA" in l or "flags" in l or "outputs" in l)]
    return ok, info, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--quick", action="store_true")
    ap.add_argument("--keep", action="store_true")
    a = ap.parse_args()

    wdir = os.path.join(HERE, "build", f"fd_stage_{os.getpid()}_{uuid.uuid4().hex[:8]}")
    os.makedirs(wdir)
    binary = build(os.path.join(wdir, "vsim"))
    cases = sorted(d for d in os.listdir(GOLD) if d.startswith("f"))

    tests = []
    for case in cases:
        rates = [1, 10] if a.quick else [1, 2.5, 10]
        for c in rates:
            tests.append((case, c, "normal"))
        if a.quick:
            continue
        for c in (1, 10):
            for mode in ("stall", "err"):
                tests.append((case, c, mode))
    if not a.quick:
        for pair in (("f64_qpsk", "f2000_qam64"), ("f2000_qam64_cfo0p3", "f512_qam16")):
            for c in (1, 10):
                tests.append((pair, c, "twoframes"))
        for c in (1, 10):
            tests.append(("f64_qpsk", c, "wrap5"))
            tests.append(("f64_qpsk", c, "collision"))
            tests.append(("f64_qpsk", c, "notrain"))

    fails = 0
    worst_b1 = worst_b2 = 0
    for case, c, mode in tests:
        stall = {1: 20, 2.5: 30, 10: 50}[c] if mode in ("stall", "twoframes", "wrap5") else 0
        # collision: the first frame must still be in FD when the second (same
        # fseq) arrives -- back to back, output mostly stalled. (FD now decodes
        # the header itself in ~6 us, so without that a short first frame has
        # already retired at slow input rates and there is nothing to detect.)
        gap = 0 if mode == "collision" else 64
        if mode == "collision":
            stall = 90
        expect = {"collision": 1, "notrain": 2}.get(mode, 0)
        if mode == "wrap5":
            stim, exp, cfg = [], [], []
            for i, fq in enumerate((0, 1, 2, 3, 0)):
                s_, e_, c_ = frame(case, fq)
                stim += s_; exp += e_
                cfg.append(hdr_line(fq, c_))
            name = f"{case}x5"
        elif mode == "collision":
            s0, e0, c0 = frame(case, 0)
            s1, e1, c1_ = frame("f2000_qam64", 0)
            stim, exp = s0 + s1, e0 + e1
            cfg = [hdr_line(0, c0)]
            name = f"{case}+f2000_qam64 same-fseq"
        elif mode == "notrain":
            stim, exp, c1 = frame(case, 0)
            stim = [r for r in stim if r[1] != 0]          # drop the training symbol
            cfg = [hdr_line(0, c1)]
            name = f"{case} no-training"
        elif mode == "twoframes":
            s0, e0, c0 = frame(case[0], 0)
            s1, e1, c1 = frame(case[1], 1)
            stim, exp = s0 + s1, e0 + e1
            cfg = [hdr_line(0, c0), hdr_line(1, c1)]
            name = f"{case[0]}+{case[1]}"
        else:
            stim, exp, c1 = frame(case, 0)
            name = case
            if mode in ("normal", "stall"):
                cfg = [hdr_line(0, c1)]
            elif mode == "err":
                # negate the second header symbol: half the header bits flip
                stim = [r[:4] + [-r[4], -r[5]] if (r[3] == 1 and r[1] == 2) else r for r in stim]
                cfg = [hdr_line(0, c1, ok=0)]
                exp = []                                      # body dropped
        tag = f"{name} C={c} {mode}" + (f" stall={stall}%" if stall else "")
        ok, info, out = run(binary, wdir, f"t{len(tag)}_{abs(hash(tag))}", stim, exp, cfg,
                            c, stall, gap=gap, expect=expect)
        hw = next((i for i in info if "high-water" in i), "")
        if expect:
            hw = next((l[4:] for l in out.splitlines() if "negative test" in l), "")
        else:
            import re
            m = re.search(r"B1 high-water (\d+).*B2 high-water (\d+)", hw)
            if m:
                worst_b1 = max(worst_b1, int(m.group(1)))
                worst_b2 = max(worst_b2, int(m.group(2)))
        print(f"{'PASS' if ok else 'FAIL'}  {tag:60s} {hw}")
        lat = next((i for i in info if "latency" in i), "")
        if lat and mode == "normal":
            print(f"        {lat}")
        if not ok:
            fails += 1
            for i in info:
                print(f"        {i}")
    print(f"\n{len(tests) - fails}/{len(tests)} passed")
    print(f"max B1 occupancy over all positive tests: {worst_b1} of 2048 "
          f"({100.0 * worst_b1 / 2048:.0f}%); max B2: {worst_b2} of 512")
    if not a.keep and fails == 0:
        shutil.rmtree(wdir, ignore_errors=True)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
