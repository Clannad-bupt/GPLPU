#!/usr/bin/env python3
"""T0 自检：自洽合成撕裂流向量生成（v15 仿真门，2026-11-08）。

单一真源 = 7-run 合成 stage（镜像 B2 stage9 几何：0x10e4x3/0x10e4x1/0x10f2x3），
同时产出 clean(T1)/run1 式中拍撕裂(T2)/run2 式尾拍撕裂(T3) 三份 beats +
按地址归并重建的金样 + 基线周期模型(simulate)预测。禁止手抄字节。

撕裂注入（字节级，与 B3 板上捕获同形态）：
  T2: run#3 的 0x10f0/ffff 拍 → [0x10f0/000f(lanes0-3)] + [0x10f4/fff0(lanes4-15)]
  T3: run#4 的 0x1100/003f 拍 → [0x1100/000f(lanes0-3)] + [0x1104/0030(lanes4-5)]
"""
from pathlib import Path
from collections import defaultdict

from gen_replay_vectors import SEW, simulate, compare

HERE = Path(__file__).resolve().parent

# ---- 合成 stage（7 runs，payload 确定性生成，vld 字节强制奇数 ----
def lcg_stream(seed):
    x = seed & 0xFFFF
    while True:
        x = (x * 2053 + 13499) & 0xFFFF
        yield (x >> 8) & 0xFF

def make_runs(seed_base=0x1000):
    spec = [(0x10e4, 14)] * 3 + [(0x10e4, 34)] + [(0x10f2, 20)] * 3
    runs = []
    for rid, (off, ln) in enumerate(spec):
        g = lcg_stream(seed_base + rid * 77)
        payload = bytes(next(g) for _ in range(ln))
        payload = bytes([payload[0] | 0x01]) + payload[1:]      # lane26/27 词 byte0 奇
        if ln == 34:
            payload = payload[:14] + bytes([payload[14] | 0x01]) + payload[15:]
        runs.append((off, payload))
    return runs

def run_to_beats(off, payload):
    beats = []
    c = off & ~0xF
    while c <= (off + len(payload) - 1) & ~0xF:
        lo = max(off - c, 0)
        hi = min(off + len(payload) - 1 - c, 15)
        wstrb = ((1 << (hi - lo + 1)) - 1) << lo
        wdata = bytearray(16)
        for j in range(lo, hi + 1):
            wdata[j] = payload[c + j - off]
        beats.append([c, wstrb, int.from_bytes(wdata, 'little')])
        c += 16
    return beats

def tear_beat(beats, addr, wstrb, style):
    """把首个 (addr,wstrb) 匹配拍替换成撕裂对，返回新 beats 列表。"""
    out = []
    done = False
    for a, s, d in beats:
        if not done and a == addr and s == wstrb:
            done = True
            if style == 'mid':        # run1 式：0x10f0/ffff @ run#3
                out.append([a, 0x000F, d & 0xFFFFFFFF])
                out.append([a + 4, 0xFFF0, d & ~0xFFFFFFFF])
            else:                     # run2 式：0x1100/003f @ run#4
                out.append([a, 0x000F, d & 0xFFFFFFFF])
                out.append([a + 4, 0x0030, d & (0xFFFF << 32)])
        else:
            out.append([a, s, d])
    assert done, f'tear target {addr:#x}/{wstrb:#x} not found'
    return out

# ---- 金样：每 run 的 lane 词 = payload 切片（按地址归并语义 = 修复判据）----
# 注意：词宽按 SEW[lane].W 截断（dispatcher iq_wri_data_all 切片就是 W 比特）
def golden_from_runs(runs):
    gold = defaultdict(list)
    for off, payload in runs:
        if len(payload) == 14:                       # lane26-only run
            gold[26].append(int.from_bytes(payload[0:14], 'little')
                            & ((1 << SEW[26][2]) - 1))
        elif len(payload) == 34:                     # 跨界 run
            gold[26].append(int.from_bytes(payload[0:14], 'little')
                            & ((1 << SEW[26][2]) - 1))
            gold[27].append(int.from_bytes(payload[14:34], 'little')
                            & ((1 << SEW[27][2]) - 1))
        else:                                        # lane27-only run
            gold[27].append(int.from_bytes(payload[0:20], 'little')
                            & ((1 << SEW[27][2]) - 1))
    return gold

def emit(name, runs_beats):
    with open(HERE / name, 'w') as fp:
        for beats in runs_beats:
            for bi, (addr, wstrb, wdata) in enumerate(beats):
                gap = 1 if bi == len(beats) - 1 else 0
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')

def main():
    runs = make_runs()
    gold = golden_from_runs(runs)
    clean = [run_to_beats(off, p) for off, p in runs]

    t2 = [list(b) for b in clean]
    t2[3] = tear_beat(t2[3], 0x10F0, 0xFFFF, 'mid')
    t3 = [list(b) for b in clean]
    t3[4] = tear_beat(t3[4], 0x1100, 0x003F, 'tail')

    emit('_t1_clean_beats.hex', clean)
    emit('_t2_midtear_beats.hex', t2)
    emit('_t3_tailtear_beats.hex', t3)
    with open(HERE / '_t_golden.hex', 'w') as fp:
        for ln in sorted(gold):
            for val in gold[ln]:
                fp.write(f'{ln:02x} {val:048x}\n')

    nb = lambda rs: sum(len(r) for r in rs)
    print(f'clean beats={nb(clean)} t2 beats={nb(t2)} t3 beats={nb(t3)} '
          f'gold commits={sum(len(v) for v in gold.values())}')
    print('== 基线周期模型预测（VCS 须逐行一致）==')
    for tag, rs in (('T1_clean', clean), ('T2_midtear', t2), ('T3_tailtear', t3)):
        print(f'-- {tag} --')
        ok = compare(simulate(rs, 'M0'), gold, tag)
        print(f'   model: {"PASS" if ok else "FAIL(as expected)"}')

    # ================= T4 回归向量 =================
    # 金样锚 = simulate(M0)（现版语义模型；已与现版 RTL 在 T1-T3 逐字互证）。
    # v15 对这些流 PASS <=> v15 ≡ 现版（等价性判据）。
    def emit_golden(name, commits):
        with open(HERE / name, 'w') as fp:
            for ln in sorted(commits):
                for (_s, _a, d) in commits[ln]:
                    fp.write(f'{ln:02x} {d:048x}\n')

    # T4a BAD-C 双写：run(0x10e4,14) + 独立全块重写拍 0x10f0/ffff
    g = lcg_stream(0xBEEF)
    rewrite = bytes(next(g) for _ in range(16))
    rw_wdata = int.from_bytes(rewrite, 'little')
    badc_runs = [clean[0], [[0x10F0, 0xFFFF, rw_wdata]]]
    emit('_t4_badc_beats.hex', badc_runs)
    badc_commits = simulate(badc_runs, 'M0')
    emit_golden('_t4_badc_golden.hex', badc_commits)   # 旧锚=现版滑窗语义
    # 新锚 = v15 地址忠实语义：word2 = 按地址归并镜像（0x10e0 块有效字节保留）
    pA = runs[0][1]
    w26_mask = (1 << SEW[26][2]) - 1
    v15_anchor = {26: [(0, 0, int.from_bytes(pA[0:14], 'little') & w26_mask),
                       (0, 0, int.from_bytes(pA[0:12] + rewrite[0:2], 'little')
                        & w26_mask)]}
    emit_golden('_t4_badc_golden_v15.hex', v15_anchor)
    print(f'T4a_badc: beats={nb(badc_runs)} '
          f'commits={sum(len(v) for v in badc_commits.values())}（双锚：旧=滑窗/新=地址忠实）')

    # T4b filler 穿插：板忠实形态 = 仅跨 64B burst 的 run（末块 0x1100）
    # 在 +0x10/+0x20/+0x30 带 3 个 wstrb=0 filler；单 burst 收尾的 run 无 filler
    def with_fillers(beats, n=3):
        last_block = beats[-1][0] & ~0xF
        if last_block != 0x1100:
            return list(beats)          # 单 burst 收尾：板上无 filler
        return list(beats) + [[last_block + 0x10 * (i + 1), 0, 0]
                              for i in range(n)]
    fill_runs = [with_fillers(b) for b in clean]
    emit('_t4_filler_beats.hex', fill_runs)
    fill_commits = simulate(fill_runs, 'M0')
    emit_golden('_t4_filler_golden.hex', fill_commits)
    okf = compare(fill_commits, gold, 'T4b_filler_vs_T1golden')
    print(f'T4b_filler: beats={nb(fill_runs)} commits 应与 T1 完全一致: '
          f'{"OK" if okf else "MISMATCH!"}')

    # T4c 跨 stage 重写：runs[0:3] + CLR 操作码 + 新 payload 整 stage
    runs_b = make_runs(seed_base=0x6000)
    clean_b = [run_to_beats(off, p) for off, p in runs_b]
    with open(HERE / '_t4_stageclr_beats.hex', 'w') as fp:
        for beats in clean[:3]:
            for bi, (addr, wstrb, wdata) in enumerate(beats):
                gap = 1 if bi == len(beats) - 1 else 0
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')
        fp.write(f'{0xFFFFFFFF:08x} {0xFFFF:04x} {0:032x} 1\n')   # CLR 操作码
        for beats in clean_b:
            for bi, (addr, wstrb, wdata) in enumerate(beats):
                gap = 1 if bi == len(beats) - 1 else 0
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')
    sc_commits = simulate(clean[:3] + clean_b, 'M0')
    emit_golden('_t4_stageclr_golden.hex', sc_commits)
    print(f'T4c_stageclr: commits={sum(len(v) for v in sc_commits.values())}'
          f'（3 + 8，跨 stage 零残留锚）')

if __name__ == '__main__':
    main()
