#!/usr/bin/env python3
"""_slv1_sentinel_probe.py — 哨兵法 decode_rsqrt 验证.

动机: flash_check 向 HBM 0x2000 (=rsqrt out 窗) 预写 os.urandom,
若引擎 STB 不落数, probe 读回的"错值"其实是测试自己写的随机字节
(wrfix 矩阵 #4-6 与 dicefix 矩阵 #1-4 全部中招)。本探针在发射前显式
写已知哨兵花样, 跑完逐 lane 比对:

  out == 哨兵       -> BAD-A  store 零落点 (写通路未达 HBM)
  out == 0.710449   -> GOOD   位精确
  其他              -> BAD-B  store 落数但值错 (错值可信, 可分析来源)

连跑 2 次 (probe 内部自带 reset_smi) 判配置内确定性。
除哨兵外不做任何 HBM 预写; 烧后寄存器审计一并打印。

用法: sudo python3 /home/zwz/_slv1_sentinel_probe.py
"""
import sys

import numpy as np

sys.path.insert(0, "/home/zwz/llama2_demo")
sys.path.insert(0, "/home/zwz/llama2_demo/test")

import u280 as u_mod  # noqa: E402
import board_runners as br  # noqa: E402
import operators as op  # noqa: E402

CASE_DIR = "/home/zwz/llama2_demo/IQ/decode_rsqrt"
SENT_B = b"\x5a\xa5" * 128          # 256B 哨兵 (f16 位花样, 非法值域外不重要)
WANT = None                        # 由 rng 现场算


def dump_regs(u, tag):
    def r32(o):
        return int.from_bytes(
            __import__("os").pread(u._c2h_fd, 4, u_mod.SLV1_BASE + o), "little")
    print(f"[regs:{tag}] CFG={r32(0x000):#x} INT={r32(0x004):#x} "
          f"DONE={r32(0x024):#x} VER={r32(0x080):#x}", flush=True)


def once(u, tag):
    u.reset_smi()
    u.h2c(SENT_B, br._RS_OUT_BASE, len(SENT_B))
    rb0 = u.c2h(br._RS_OUT_BASE, br._RS_WIN)
    assert rb0 == SENT_B, f"哨兵写入读回不一致: {rb0[:16].hex()}"
    rng = np.random.default_rng(20261027)
    x1 = rng.uniform(0.5, 2.0, (1, 1, 1)).astype(np.float16)
    want = float(op.rsqrt(x1)[0, 0, 0])
    r = br.RsqrtRunner(u, CASE_DIR, 1)
    got = float(r.run(x1, np.zeros(128, dtype=np.uint8))[0, 0, 0])
    raw = np.frombuffer(u.c2h(br._RS_OUT_BASE, br._RS_WIN), dtype="<f2")
    sent = np.frombuffer(SENT_B, dtype="<f2")
    n_land = int((raw != sent).sum())
    if got == want:
        verdict = "GOOD 位精确"
    elif n_land == 0:
        verdict = "BAD-A store 零落点(哨兵原样)"
    else:
        verdict = f"BAD-B 落数但错({n_land}/128 lane 变)"
    print(f"[{tag}] x={float(x1[0, 0, 0]):.6g} got={got:.6g} "
          f"want={want:.6g} -> {verdict}", flush=True)
    print(f"[{tag}] out[0:8]={[f'{v:.6g}' for v in raw[:8].tolist()]}",
          flush=True)
    return verdict


def main():
    u = u_mod.U280(backend="xdma", timeout_s=10.0)
    u.init_device()
    assert u._slv1, "非 slv1 bit"
    dump_regs(u, "烧后发射前")
    v1 = once(u, "run1")
    v2 = once(u, "run2")
    print(f"== 判定: [{v1}] [{v2}]", flush=True)


if __name__ == "__main__":
    main()
