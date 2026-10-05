"""Pinned Python reference for the v3 RTL format, built up step by step
(fpga/docs/modem-system-design.md section 7). Step 1 protected header,
1b interleaver2 "block", 2 DMRS (dmrs_interval 0/16/32/64, per frame),
3 payload crc16 + rs_m8 (RS(255,223)) in fabric -- the v1 chain:
    bytes -> crc16 -> rs_m8 -> block interleaver -> conv_v27 -> pad -> IL2
4-bit soft decision with the "thresh_wq" table metric (demapper_soft.v).
No C2 yet.
Each later step enables one more feature here, never several at once.

Every v3 harness (RX and TX) imports spectracuda from a worktree pinned
here, never from the working tree, so results reproduce from the branch.
The old-format flows keep using golden_ref.py (ad0a396).

    fpga/refs/spectracuda_ref_v3  ->  REF_COMMIT
    create with: git worktree add --detach fpga/refs/spectracuda_ref_v3 <REF_COMMIT>
"""
import os, subprocess, sys

REF_COMMIT = "acb8434"
HERE = os.path.dirname(os.path.abspath(__file__))
REF_DIR = os.path.join(os.path.dirname(HERE), "refs", "spectracuda_ref_v3")


def use() -> str:
    if not os.path.isdir(REF_DIR):
        raise SystemExit(f"missing {REF_DIR}\n  run: git worktree add --detach "
                         f"fpga/refs/spectracuda_ref_v3 {REF_COMMIT}")
    head = subprocess.check_output(["git", "-C", REF_DIR, "rev-parse", "HEAD"], text=True).strip()
    if not head.startswith(REF_COMMIT):
        raise SystemExit(f"{REF_DIR} is at {head[:7]}, expected {REF_COMMIT}")
    dirty = subprocess.check_output(["git", "-C", REF_DIR, "status", "--porcelain", "spectracuda"], text=True)
    if dirty.strip():
        raise SystemExit(f"{REF_DIR} has local changes to spectracuda/ -- not a pinned reference")
    if REF_DIR not in sys.path:
        sys.path.insert(0, REF_DIR)
    return head


def ofdm(modem: str, dmrs_interval: int = 0, **extra):
    """The exact profile the v3 RTL implements at the current step."""
    from spectracuda.pipeline import Ofdm
    kw = dict(fft_size=256, cp_len=32, n_data=216, n_pilot=8,
              sync="schmidl_cox", cfo="schmidl_cox", channel_estimator="ls", equalizer="mmse",
              modem=modem, crc="crc16", fec="rs_m8", fec1="conv_v27", interleaver="block",
              interleaver_kwargs={"unit_bits": 8},
              interleaver2="block",         # step 1b (Python default)
              # 4-bit soft decision, the table metric the RTL implements
              soft_decision=True, soft_llr_bits=4, soft_llr_metric="thresh_wq",
              dmrs_interval=dmrs_interval)
    kw.update(extra)
    return Ofdm(**kw)


DMRS_CODE = {0: 0, 16: 1, 32: 2, 64: 3}
MOD_CODE = {"qpsk": 1, "qam16": 2, "qam64": 3}


def coded_bytes(payload_bits: int) -> int:
    """RS-coded byte count E for a payload (crc16 appended, then RS(255,223)
    in full 223-byte blocks plus one shortened block). The outer interleaver
    works on these E bytes; conv_v27 then emits (8E + 6) * 2 bits."""
    m = payload_bits // 8 + 2
    full, r = divmod(m, 223)
    return full * 255 + (r + 32 if r else 0)
