#!/usr/bin/env python3
"""B1 链挂死重放向量（2026-11-11）：把板捕 chain csv 的 28 拍几何原样重放给
v16 dispatcher，对照 T1 金样，坐实"送达流本身已腐蚀 → v16 按设计提交 →
lane26 invalid → 挂死"，证伪 host"消费侧新病灶"结论。

单一真源 = v16b4ch_p1.csv（md5 e4c22ead…）机械解析（bit62=1 过滤），禁止手抄。
payload 纪律同 gen_csv_replay：已知-good 拍用 make_runs() 合成 payload（与金样
一致）；幻影/零片段拍的 wdata 用 csv 实采低 32（高位不可知置 0）。
几何断言：重建流的 (addr,wstrb) 序列必须 == csv 28 拍序列，否则拒出。
"""
from pathlib import Path
import hashlib
import sys

from gen_tear_vectors import make_runs, golden_from_runs
from gen_csv_replay import run_to_beats_board, zero_pad, simulate_merged
from gen_replay_vectors import compare

HERE = Path(__file__).resolve().parent
CSV = HERE.parent / 'v16b4ch_p1.csv'


# ---- 1. 机械解析 csv：bit62=1 的有效拍 ----
def parse_csv():
    beats = []          # (sample, addr, wstrb, wdata32)
    with open(CSV) as fp:
        header = fp.readline()
        fp.readline()   # Radix 行
        col = header.split(',').index(
            'u_aiacc_top_f/u_smi_top/dbg_smi_gif_wr[62:0]')
        for line in fp:
            f = line.split(',')
            v = int(f[col], 16)
            if (v >> 62) & 1:
                beats.append((int(f[0]),
                              (v >> 48) & 0x3FFF,
                              (v >> 32) & 0xFFFF,
                              v & 0xFFFFFFFF))
    return beats


def main():
    cb = parse_csv()
    data = [b for b in cb if b[2] != 0]
    print(f'== csv 机械解析：{len(cb)} 有效拍（{len(data)} 数据拍 + '
          f'{len(cb) - len(data)} 零拍）==')
    assert len(cb) == 28, f'期望 28 拍（=板 sid_beat），实得 {len(cb)}'
    for s, a, w, d in cb:
        print(f'  @{s:<5} 0x{a:04x}/{w:04x} wdata32=0x{d:08x}'
              f'{"  <== 数据拍" if w else ""}')

    # ---- 2. 用生成器 payload + 三处观察异常重建流（几何须逐拍命中 csv）----
    runs = make_runs()
    board = [run_to_beats_board(off, p) for off, p in runs]

    # 幻影对：desc4（run4 的 20B）以 desc3 地址 0x10e4 错投——wdata 低 32 用
    # csv 实采（bytes0-3）；bytes4-7 板上不可知置 0（不进入 lane26/27 词）。
    ph_a = [0x10e4, 0xfff0, 0]                       # 实采低32=0（bytes4-15 不可知）
    ph_b = [0x10f0, 0x00ff, 0x0040000e]              # 实采 0x0040000e
    phantom = [ph_a, ph_b]

    # run5 撕裂：0x1100/003f → [0x1100/0003 留真 bytes0-1] + [0x1102/003c 数据全零]
    r5 = board[5]
    assert r5[1][0] == 0x1100 and r5[1][1] == 0x003f
    frag1 = [0x1100, 0x0003, r5[1][2] & 0xFFFF]      # bytes0-1 = 生成器真值
    frag2 = [0x1102, 0x003c, 0]                      # csv 实采数据全零
    run5 = [r5[0]] + zero_pad([frag1]) + zero_pad([frag2])
    # run6（board[6]）整体消失。

    stream = [board[0], board[1], board[2],
              zero_pad(board[3]), phantom,
              zero_pad(board[4]), run5]

    # ---- 3. 几何断言：重建流 (addr,wstrb) 序列 == csv 28 拍 ----
    flat = [b for r in stream for b in r]
    assert len(flat) == 28, f'重建流 {len(flat)} != 28'
    mism = [(i, b, cb[i]) for i, b in enumerate(flat)
            if (b[0], b[1]) != (cb[i][1], cb[i][2])]
    if mism:
        for i, b, c in mism:
            print(f'  几何不符 @{i}: 重建 0x{b[0]:04x}/{b[1]:04x} '
                  f'vs csv 0x{c[1]:04x}/{c[2]:04x}')
        sys.exit('几何断言失败 —— 拒出')
    print('== 几何断言 PASS：重建流 28 拍 (addr,wstrb) 与 csv 逐拍一致 ==')

    # ---- 4. 8 写簇字节对账（供裁定文档）----
    print('== 写簇对账（计划 7 写 136B）==')
    tot = 0
    for g in stream:
        n = sum(bin(w).count('1') for _, w, _ in g)
        tot += n
        print(f'  簇首 0x{g[0][0]:04x}: {len(g)} 拍, 有效字节 {n}')
    print(f'  送达总字节 = {tot}（计划 136）')
    assert tot == 136

    # ---- 5. 模型预测（VCS 须命中）----
    gold = golden_from_runs(runs)
    print('== v16 模型预测（simulate_merged zero_skip=True）==')
    commits = simulate_merged(stream, True)
    for ln in sorted(commits):
        print(f'  lane{ln}: {len(commits[ln])} commits'
              f'（金样 {len(gold.get(ln, []))}）')
        for seq, addr, val in commits[ln]:
            print(f'    seq{seq:02d} @0x{addr:04x} = {val:048x}')
    ok = compare(commits, gold, 'b1_chain')
    if ok:
        print('== 预测: PASS（意外！需复查）==')
    else:
        print('== 预测: FAIL —— 预期：lane26 多 2 笔 invalid（0x000e 系 bit0=0）'
              ' + lane27 缺 1 笔且 #2 尾 4 字节清零 ==')

    # ---- 6. 产出 beats hex + md5 ----
    out = HERE / '_b1_chain_beats.hex'
    with open(out, 'w') as fp:
        for g in stream:
            for bi, (a, w, d) in enumerate(g):
                gap = 1 if bi == len(g) - 1 else 0
                fp.write(f'{a:08x} {w:04x} {d:032x} {gap}\n')
    print(f'_b1_chain_beats.hex md5 = {hashlib.md5(out.read_bytes()).hexdigest()}')


if __name__ == '__main__':
    main()
