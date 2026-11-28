#!/usr/bin/env python3
"""T5 随机碎裂 fuzz 向量生成（v15 仿真门，2026-11-09）。

判据（v10 §四）：干净 7-run stage 的每一拍按随机字节边界撕成 1-3 段
（段为连续 lane 组、段内保序、地址升序——与板上撕裂对同形态），
run 尾部按概率插 1-3 个 wstrb=0 filler 拍，片段间随机插 idle。
修复版 dispatcher 对全部种子必须逐字节复现 T1 金样（8 commits）。

用法：python3.12 gen_fuzz.py <nseeds> <outdir>
"""
import random
import sys
from pathlib import Path

from gen_tear_vectors import make_runs, run_to_beats

HERE = Path(__file__).resolve().parent


def fragment_beat(addr, wstrb, wdata, rng):
    """把一拍撕成 1-3 个连续 lane 段；地址=段首 lane，wdata 段外清零。"""
    lanes = [i for i in range(16) if (wstrb >> i) & 1]
    if len(lanes) < 2 or rng.random() < 0.40:      # 40% 保持完整
        return [[addr, wstrb, wdata]]
    nfrags = min(rng.choice([2, 2, 2, 3]), len(lanes))
    cuts = sorted(rng.sample(range(1, len(lanes)), nfrags - 1))
    groups, prev = [], 0
    for c in cuts + [len(lanes)]:
        groups.append(lanes[prev:c])
        prev = c
    frags = []
    for g in groups:
        mask = sum(1 << i for i in g)
        keep = sum(0xFF << (8 * i) for i in g)
        frags.append([addr - (addr & 0xF) + g[0], mask, wdata & keep])
    return frags


def gen_seed(seed, rng):
    """返回 beats 行列表 (addr, wstrb, wdata, gap)。"""
    runs = make_runs()
    lines = []
    for off, payload in runs:
        beats = run_to_beats(off, payload)
        frag_stream = []
        for addr, wstrb, wdata in beats:
            for f in fragment_beat(addr, wstrb, wdata, rng):
                # 片段间 20% 概率插 idle（板上撕裂对间确有气泡）
                if frag_stream and rng.random() < 0.20:
                    frag_stream[-1][3] = 1
                frag_stream.append([f[0], f[1], f[2], 0])
        # run 尾部 filler：跨 burst run（末块 0x1100）60% 概率 1-3 个
        last_block = frag_stream[-1][0] & ~0xF
        if last_block == 0x1100 and rng.random() < 0.60:
            for i in range(1, rng.choice([1, 2, 3]) + 1):
                frag_stream.append([last_block + 0x10 * i, 0, 0, 0])
        frag_stream[-1][3] = 1                       # run 末 idle
        lines.extend(frag_stream)
    return lines


def main():
    nseeds = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    outdir = Path(sys.argv[2]) if len(sys.argv) > 2 else HERE / '_fz'
    outdir.mkdir(exist_ok=True)
    nfrag_total = 0
    for seed in range(nseeds):
        rng = random.Random(0x5EED_0000 + seed)
        lines = gen_seed(seed, rng)
        nfrag_total += len(lines)
        with open(outdir / f'seed_{seed:04d}_beats.hex', 'w') as fp:
            for addr, wstrb, wdata, gap in lines:
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')
    print(f'fuzz: {nseeds} seeds, total beats={nfrag_total}, '
          f'avg={nfrag_total / nseeds:.1f} beats/seed (clean=15)')


if __name__ == '__main__':
    main()
