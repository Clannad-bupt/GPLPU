#!/usr/bin/env python3
"""T0 权威门：板金样 csv 几何重放向量（2026-11-09，bug#22 终门）。

单一真源 = 同一 7-run stage 几何 [(0x10e4,14)×3, (0x10e4,34), (0x10f2,20)×3]
+ 板捕 loop_3/loop_23.csv 逐拍解码出的**地址/wstrb 几何**。payload 用合成 LCG
（csv ILA 探针只录 wdata[31:0]，高 96 位不可知；两签名由几何驱动，与 payload
具体值无关——板上 wdata32 捕获值在报告里备查，不回灌）。

板忠实规则（全部来自 csv 逐拍证据，无一条推测）：
  R1 每 run 首拍按非对齐起点呈现（0x10e4/fff0、0x10f2/fffc），后续拍对齐
     —— 32b 升宽器透传原始 32b 地址；boff16=(addr&0xFF0) 截断后语义不变
  R2 每个 boff16==0x100 的拍之后补 3 个行对齐零拍 0x1110/0x1120/0x1130
     （wstrb=0,wdata=0；升宽器行收尾冲刷）
  R3 loop_3  = run#3 中拍撕裂 0x10f0/ffff → [0x10f0/000f]+[0x10f4/fff0]，
               两片段背靠背（片段间无零拍）
  R4 loop_23 = run#3 尾拍撕裂 0x1100/003f → [0x1100/000f]+[0x1104/0030]，
               R2 机械施加 → 两片段**各自**独立补零（片段间隔 3 零拍）
拍数对账（= 板 sid_beat 计数，机械一致）：
  loop3_full  = 6(run#0-2) + 7(run#3 撕裂) + 5×3(run#4-6) = 28
  loop23_full = 6 + 10(run#3 撕裂+双份零) + 5×3           = 31  (+3 = 片段A 的零三连)
raw 流 = full 流的板捕 sid 窗切片：loop3_raw=[6:18]=12 拍（sid6-17），
         loop23_raw=[6:26]=20 拍（sid6-25）—— 恰好覆盖完整 run，复位态≡板窗态
         （每 run 重写其词所需的全部块，窗初态无关）。

产出：
  _csv_{loop3_full,loop23_full,loop3_raw,loop23_raw}_beats.hex
  _csv_{loop3_raw,loop23_raw}_golden.hex   （full 流金样 = _t_golden.hex 复用）
  _csv_md5.expect                          （enode 鲜度闸）
  报告 = 三模型（cur M0 / v15 / v16）× 4 流的逐判决预测，VCS 结果须逐行命中
"""
from collections import defaultdict
from pathlib import Path
import hashlib

from gen_replay_vectors import SEW, lowest_set, highest_set, compare
from gen_tear_vectors import make_runs, golden_from_runs, tear_beat

HERE = Path(__file__).resolve().parent

# ---- 板捕记录（备查不回灌）：csv dbg_smi_gif_wr 的 wdata[31:0] 列 ----
CAPTURED_W32 = {
    ('loop3', 0x10f0, 0x000f): 0x06010200,   # run#3 torn-A（byte2=0x01=vld）
    ('loop3', 0x10f4, 0xfff0): 0x00000000,   # run#3 torn-B（低32为0，高位未录）
    ('loop3', 0x1100, 0x003f): 0x00000040,   # run#3 尾拍
    ('loop3', 0x10f2, 0xfffc): 0x1e010000,   # run#4 首拍
    ('loop23', 0x1100, 0x000f): 0x00000040,  # run#3 torn-A
}


# ---- 板忠实造流 ----
def run_to_beats_board(off, payload):
    """R1：首拍地址=run 起点（非对齐），其余拍对齐；wstrb/wdata 按块几何。"""
    beats = []
    c = off & ~0xF
    first = True
    while c <= (off + len(payload) - 1) & ~0xF:
        lo = max(off - c, 0)
        hi = min(off + len(payload) - 1 - c, 15)
        wstrb = ((1 << (hi - lo + 1)) - 1) << lo
        wdata = bytearray(16)
        for j in range(lo, hi + 1):
            wdata[j] = payload[c + j - off]
        beats.append([off if first else c, wstrb,
                      int.from_bytes(wdata, 'little')])
        first = False
        c += 16
    return beats


def zero_pad(run):
    """R2：每个 boff16==0x100 的拍后补 0x1110/0x1120/0x1130 三个零拍。"""
    out = []
    for a, s, d in run:
        out.append([a, s, d])
        if ((a - 0x1000) & 0xFF0) == 0x100:
            base = a & ~0xF
            out += [[base + 0x10, 0, 0], [base + 0x20, 0, 0],
                    [base + 0x30, 0, 0]]
    return out


def build_streams():
    runs = make_runs()
    board = [run_to_beats_board(off, p) for off, p in runs]

    loop3 = [list(r) for r in board]
    loop3[3] = tear_beat(loop3[3], 0x10F0, 0xFFFF, 'mid')    # R3
    loop3 = [zero_pad(r) for r in loop3]                     # R2

    loop23 = [list(r) for r in board]
    loop23[3] = tear_beat(loop23[3], 0x1100, 0x003F, 'tail')  # R4
    loop23 = [zero_pad(r) for r in loop23]                   # R2（每片段各补）

    flat3 = [b for r in loop3 for b in r]
    flat23 = [b for r in loop23 for b in r]
    assert len(flat3) == 28, f'loop3_full {len(flat3)} != 28 (板 sid_beat)'
    assert len(flat23) == 31, f'loop23_full {len(flat23)} != 31 (板 sid_beat)'

    # raw = 板捕 sid 窗切片（按 run 边界切，保持 runs 结构供 M0 间隙）
    loop3_raw = [loop3[3], loop3[4]]                 # sid 6-17 = 7+5 = 12 拍
    loop23_raw = [loop23[3], loop23[4], loop23[5]]   # sid 6-25 = 10+5+5 = 20 拍
    assert sum(len(r) for r in loop3_raw) == 12
    assert sum(len(r) for r in loop23_raw) == 20
    return loop3, loop23, loop3_raw, loop23_raw


# ---- v15/v16 周期模型：地址归并窗 + 完整性门控（zero_skip=True 即 v16）----
def simulate_merged(runs, zero_skip):
    last = 0xFFFFFFFF
    cur_d = cur_m = 0
    cur_t = 0xFFF
    prev_d = prev_m = pprev_d = pprev_m = 0
    commits = defaultdict(list)
    seq = 0

    REQ = {}
    for i, (S, E, _W) in SEW.items():
        boff_i = (E // 16) * 16
        lo_i = max(S, boff_i) - boff_i
        REQ[i] = ((1 << (E - boff_i - lo_i + 1)) - 1) << lo_i

    def merge128(old, wdata, wstrb):
        out = old
        for j in range(16):
            if (wstrb >> j) & 1:
                out = (out & ~(0xFF << (8 * j))) | (wdata & (0xFF << (8 * j)))
        return out

    def sample(addr, wstrb, wdata):
        nonlocal cur_d, cur_m, cur_t, prev_d, prev_m, pprev_d, pprev_m
        boff = (addr - 0x1000) & 0xFF0
        lo, hi = lowest_set(wstrb), highest_set(wstrb)
        eff_lo, eff_hi = boff + lo, boff + hi
        same = (boff == cur_t)
        win_d = merge128(cur_d if same else 0, wdata, wstrb)
        win_m = (cur_m | wstrb) if same else wstrb
        wprev = prev_d if same else cur_d
        wpprev = pprev_d if same else prev_d
        concat = (win_d << 256) | (wprev << 128) | wpprev
        for i, (S, E, W) in SEW.items():
            boff_i = (E // 16) * 16
            if (eff_lo <= E and eff_hi >= S and boff == boff_i
                    and (win_m & REQ[i]) == REQ[i]):
                bs = (S - boff_i + 32) * 8
                commits[i].append((seq, addr, (concat >> bs) & ((1 << W) - 1)))
        if wstrb or not zero_skip:               # v16：零拍不推窗不归并
            if same:
                cur_d = win_d
                cur_m |= wstrb
            else:
                pprev_d, pprev_m = prev_d, prev_m
                prev_d, prev_m = cur_d, cur_m
                cur_d, cur_m = win_d, wstrb
                cur_t = boff

    for ri, run in enumerate(runs):
        if ri > 0:
            last = 0xFFFFFFFF                    # M0：run 间 idle 复位 freshness
        for addr, wstrb, wdata in run:
            seq += 1
            if addr == last:
                continue
            last = addr
            if addr >= 0x1000:
                sample(addr, wstrb, wdata)
    return commits


# ---- 现版（滑窗）模型：gen_replay_vectors.simulate 即逐行镜像现版 RTL ----
def simulate_cur(runs):
    from gen_replay_vectors import simulate
    return simulate(runs, 'M0')


# ---- 产出 ----
def emit_beats(name, runs):
    with open(HERE / name, 'w') as fp:
        for beats in runs:
            for bi, (addr, wstrb, wdata) in enumerate(beats):
                gap = 1 if bi == len(beats) - 1 else 0
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')


def main():
    loop3, loop23, loop3_raw, loop23_raw = build_streams()
    runs = make_runs()
    gold = golden_from_runs(runs)                     # full 流金样（= _t_golden）

    emit_beats('_csv_loop3_full_beats.hex', loop3)
    emit_beats('_csv_loop23_full_beats.hex', loop23)
    emit_beats('_csv_loop3_raw_beats.hex', loop3_raw)
    emit_beats('_csv_loop23_raw_beats.hex', loop23_raw)

    # raw 金样 = 窗内 run 的金样切片（机械切片，非模型产物；int 表同 golden_from_runs）
    g3r = {26: [gold[26][3]], 27: [gold[27][0], gold[27][1]]}
    g23r = {26: [gold[26][3]], 27: [gold[27][0], gold[27][1], gold[27][2]]}
    for name, gd in (('_csv_loop3_raw_golden.hex', g3r),
                     ('_csv_loop23_raw_golden.hex', g23r)):
        with open(HERE / name, 'w') as fp:
            for ln in sorted(gd):
                for val in gd[ln]:
                    fp.write(f'{ln:02x} {val:048x}\n')

    streams = [('loop3_full', loop3, gold), ('loop23_full', loop23, gold),
               ('loop3_raw', loop3_raw, g3r), ('loop23_raw', loop23_raw, g23r)]

    # ---- 自证：v16 模型 ≡ 金样（四流全 PASS 才许出门）；v15/cur = 预测 ----
    print('== T0 权威门预测（VCS 须逐行命中）==')
    all_ok = True
    for name, st, gd in streams:
        print(f'-- {name} ({sum(len(r) for r in st)} beats) --')
        ok16 = compare(simulate_merged(st, True), gd, 'v16')
        all_ok &= ok16
        compare(simulate_merged(st, False), gd, 'v15(pred)')
        compare(simulate_cur(st), gd, 'cur(pred)')
    print(f'== v16 模型四流总判: {"ALL PASS" if all_ok else "FAIL —— 禁止出门"} ==')

    # ---- 板捕 wdata32 备查 ----
    print('== 板捕 wdata[31:0] 备查（csv 实采，payload 为合成不回灌）==')
    for (tag, addr, wstrb), v in sorted(CAPTURED_W32.items()):
        print(f'  {tag} {addr:#06x}/{wstrb:04x}: wdata32=0x{v:08x}')

    # ---- 鲜度闸清单（机械算 md5，禁手抄）----
    def md5(p):
        return hashlib.md5((HERE / p).read_bytes()).hexdigest()
    entries = [
        '_csv_loop3_full_beats.hex', '_csv_loop23_full_beats.hex',
        '_csv_loop3_raw_beats.hex', '_csv_loop23_raw_beats.hex',
        '_csv_loop3_raw_golden.hex', '_csv_loop23_raw_golden.hex',
        '_t_golden.hex', 'tb_smi_dispatcher_replay.sv', 'replay_defs.vh',
        'smi_axi_dispatcher_v15.v', 'smi_axi_dispatcher_v16.v',
    ]
    with open(HERE / '_csv_md5.expect', 'w') as fp:
        fp.write(f'{md5("../aiacc_u280_work/src/SMI/smi_axi_dispatcher.v")}'
                 f'  DISPATCHER_CUR\n')
        for e in entries:
            fp.write(f'{md5(e)}  {e}\n')
    print('_csv_md5.expect written:', len(entries) + 1, 'entries')


if __name__ == '__main__':
    main()
