#!/usr/bin/env python3
"""岔2 replay 仿真向量生成 + dispatcher 周期模型预判（N.3-(a) 第一刀）。

输入：
  - case 文件（gold）：data_list 序 IQFile 指令流 → 每 lane 期望 commit 序列
    （payload 取槽字节 [S_i..] 低 W_i 位，与 RTL iq_wri_data_all 位段对齐）
  - _mm_down_stage{N}_runs_local.txt（gen_desc_table_local.py 产物）：
    host pwrite 物理流（§43.1 已与板上描述符表逐字节核对一致）

模型（逐行镜像 smi_axi_dispatcher.v）：
  - 384-bit 装配窗 {cur,prev,prev_prev}，仅 IQ 区新鲜拍推进（:265-283）
  - is_fresh = gif_addr != last_gif_addr，idle 拍 tracker←32'hFFFF_FFFF（:280-281）
  - hit = [eff_lo,eff_hi] ∩ [S_i,E_i]，eff = boff16 + wstrb_lo/hi（:352-353,:362+）
  - commit: hit && boff16 == floor(E_i/16)*16（:475+）
  - 数据: concat[ (S_i-BOFF_i+32)*8 +: W_i ]（:535+）

三种拍间形态：
  M0 = run 边界有 idle 间隙（板上写实：每 run=一次 pwrite=独立 SGDMA 命令）
  M1 = 零间隙背靠背（压力：同格地址相邻拍会被 freshness 滤波吞并）
  M2 = M0 + 间隙后首拍 c1 陈旧地址被采（wrapper idle 期间 gif_addr 保持不清
       FFFF 的偏执变体：幻影采样污染窗口/幻影 commit）

输出（TB 用）：
  _stage{N}_beats.hex   每行: addr(8h) wstrb(4h) wdata(32h) gap_after(1d)
  _stage{N}_golden.hex  每行: lane(2h) payload(48h, 192b 零扩展已掩 W_i)
  replay_defs.vh        W_ARR/OFF_ARR/TOTAL_W localparam（TB 与 DUT 对齐用）
"""
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, '/home/weizhi.zhou/u280_build_20261017')
from u280 import _discover_stage_dirs, _parse_data_list, IQFile

CASE = '/ic/project/IPSet/users/wenyang.zhang/prefill_matmul_nt_w4f16_down'
HERE = Path(__file__).resolve().parent

# ---- 槽位表（与 smi_axi_dispatcher.v 头注/局部参数逐行一致）----
SEW = {  # lane: (S, E, W)
    0: (0, 7, 59), 1: (8, 13, 48), 2: (14, 20, 49), 3: (21, 26, 48),
    4: (27, 33, 50), 5: (34, 39, 48), 6: (40, 46, 49), 7: (47, 53, 49),
    8: (54, 60, 51), 9: (61, 67, 51), 10: (68, 74, 53), 11: (75, 81, 51),
    12: (82, 88, 52), 13: (89, 95, 52), 14: (96, 117, 176),
    15: (118, 123, 48), 16: (124, 131, 58), 17: (132, 139, 58),
    18: (140, 147, 58), 19: (148, 155, 58), 20: (156, 165, 74),
    21: (166, 175, 74), 22: (176, 185, 74), 23: (186, 195, 74),
    24: (196, 208, 100), 25: (209, 227, 152), 26: (228, 241, 106),
    27: (242, 261, 154), 92: (646, 655, 80), 93: (656, 661, 46),
}
for r in range(64):
    SEW[28 + r] = (262 + 6 * r, 267 + 6 * r, 48)

OFF = {}
_off = 0
for i in list(range(28)):
    OFF[i] = _off
    _off += SEW[i][2]
OFF[92] = _off + 64 * 48
OFF[93] = OFF[92] + SEW[92][2]
for r in range(64):
    OFF[28 + r] = _off + r * 48
TOTAL_W = OFF[93] + SEW[93][2]


def lowest_set(x):
    # wstrb=0 镜像 RTL 优先级编码器落空值 4'd15（eff 反转 → 永不命中）
    return (x & -x).bit_length() - 1 if x else 15


def highest_set(x):
    # wstrb=0 镜像 RTL 落空值 4'd0
    return x.bit_length() - 1 if x else 0


# ---- 金样：case 文件 → 每 lane 期望 commit payload 序列（掩到 W_i 位）----
def golden(stage_idx):
    stages = _discover_stage_dirs(Path(CASE).resolve())
    entries = _parse_data_list(stages[stage_idx], 0)
    gold = defaultdict(list)          # lane -> [int payload (W_i bits)]
    for _mem, path in entries:
        f = IQFile.load(path)
        S, E, W = SEW[f.iq_id]
        assert (S, E) == (f.byte_start, f.byte_end), \
            f'{path}: 槽表 {S},{E} != 文件头 {f.byte_start},{f.byte_end}'
        for ins in f.instructions:
            img = {}
            for b in ins.beats:
                data = bytes.fromhex(b.data_hex)[::-1]
                lo, hi = lowest_set(b.mask), highest_set(b.mask)
                for j in range(lo, hi + 1):
                    img[b.addr + j] = data[j]
            nbytes = (W + 7) // 8
            # img 键 = BAR 窗偏移（0x1000 基址），S 为子队平面相对偏移
            payload = bytes(img.get(0x1000 + S + k, 0)
                            for k in range(nbytes))
            val = int.from_bytes(payload, 'little')
            if W % 8:
                val &= (1 << W) - 1
            gold[f.iq_id].append(val)
    return gold


# ---- runs 文件 → 物理 beat 流 ----
def load_beats(stage_idx):
    runs = []
    for line in (HERE / f'_mm_down_stage{stage_idx}_runs_local.txt'
                 ).read_text().splitlines():
        off_s, len_s, payload_s = line.split()
        off, ln = int(off_s, 16), int(len_s, 16)
        payload = bytes.fromhex(payload_s)
        assert len(payload) == ln
        beats = []
        c = off & ~0xF
        while c <= (off + ln - 1) & ~0xF:
            lo = max(off - c, 0)
            hi = min(off + ln - 1 - c, 15)
            wstrb = ((1 << (hi - lo + 1)) - 1) << lo
            wdata = bytearray(16)
            for j in range(lo, hi + 1):
                wdata[j] = payload[c + j - off]
            beats.append((c, wstrb, int.from_bytes(wdata, 'little')))
            c += 16
        runs.append(beats)
    return runs


# ---- dispatcher 周期模型 ----
def simulate(runs, mode='M0'):
    """返回 commits: lane -> [(beat_seq, addr, data_W)]；模式 M0/M1/M2。"""
    last = 0xFFFFFFFF
    prev = prevprev = 0
    commits = defaultdict(list)
    seq = 0

    def sample(addr, wstrb, wdata):
        nonlocal prev, prevprev
        boff = (addr - 0x1000) & 0xFF0
        lo, hi = lowest_set(wstrb), highest_set(wstrb)
        eff_lo, eff_hi = boff + lo, boff + hi
        concat = (wdata << 256) | (prev << 128) | prevprev
        for i, (S, E, W) in SEW.items():
            boff_i = (E // 16) * 16
            if eff_lo <= E and eff_hi >= S and boff == boff_i:
                bs = (S - boff_i + 32) * 8
                commits[i].append((seq, addr,
                                   (concat >> bs) & ((1 << W) - 1)))
        prevprev, prev = prev, wdata

    for ri, run in enumerate(runs):
        if ri > 0 and mode in ('M0', 'M2'):
            last = 0xFFFFFFFF          # idle 间隙复位 tracker
            if mode == 'M2':
                # 偏执变体：间隙后 c1 = 陈旧地址(上 run 末拍) + 新拍数据/wstrb
                pa, _ps, _pd = runs[ri - 1][-1]
                na, ns, nd = run[0]
                if pa != last and pa >= 0x1000:
                    seq += 1
                    sample(pa, ns, nd)   # 幻影采样！
                    last = pa
        for addr, wstrb, wdata in run:
            seq += 1
            if addr == last:           # freshness 吞并
                continue
            last = addr
            if addr >= 0x1000:
                sample(addr, wstrb, wdata)
    return commits


def compare(commits, gold, tag):
    lanes = sorted(set(commits) | set(gold))
    bad = 0
    for ln in lanes:
        got = commits.get(ln, [])
        exp = gold.get(ln, [])
        if len(got) != len(exp):
            print(f'  [{tag}] lane {ln:2d}: 笔数 {len(got)} != 期望 {len(exp)}')
            bad += 1
            continue
        for k, ((_seq, _a, d), g) in enumerate(zip(got, exp)):
            if d != g:
                print(f'  [{tag}] lane {ln:2d} commit#{k}: 数据不符 '
                      f'got={d:x} exp={g:x}')
                bad += 1
                break
    n = sum(len(v) for v in gold.values())
    print(f'  [{tag}] {"PASS" if bad == 0 else "FAIL"}: '
          f'{len(lanes)} lanes, {n} 期望 commits, {bad} 处不符')
    return bad == 0


def boundary_scan(runs):
    """相邻 run 的 末格 vs 首格 同格冲突（M1 吞并点）+ 同址相邻拍扫描。"""
    coll = 0
    for k in range(1, len(runs)):
        la = runs[k - 1][-1][0]
        fa = runs[k][0][0]
        if la == fa:
            print(f'  ⚠️ run#{k - 1}→#{k}: 末格==首格 {la:#06x} '
                  f'(M1 下第二拍被 freshness 吞并)')
            coll += 1
    return coll


def emit_tb_files(stage_idx, runs, gold):
    with open(HERE / f'_stage{stage_idx}_beats.hex', 'w') as fp:
        for ri, run in enumerate(runs):
            for bi, (addr, wstrb, wdata) in enumerate(run):
                gap = 1 if bi == len(run) - 1 else 0
                fp.write(f'{addr:08x} {wstrb:04x} {wdata:032x} {gap}\n')
    with open(HERE / f'_stage{stage_idx}_golden.hex', 'w') as fp:
        for ln in sorted(gold):
            for val in gold[ln]:
                fp.write(f'{ln:02x} {val:048x}\n')


def main():
    # replay_defs.vh（TB 与 DUT 的 W/OFF 对齐，免手抄）
    with open(HERE / 'replay_defs.vh', 'w') as fp:
        fp.write('// AUTO-GENERATED by gen_replay_vectors.py — 勿手改\n')
        fp.write(f'localparam int REPLAY_TOTAL_W = {TOTAL_W};\n')
        fp.write('localparam int REPLAY_W[0:93] = \'{')
        fp.write(', '.join(str(SEW[i][2]) for i in range(94)))
        fp.write('};\nlocalparam int REPLAY_OFF[0:93] = \'{')
        fp.write(', '.join(str(OFF[i]) for i in range(94)))
        fp.write('};\n')
    print(f'replay_defs.vh: TOTAL_W={TOTAL_W}')

    all_ok = True
    for idx in (0, 1, 2):
        print(f'== stage_{idx} ==')
        runs = load_beats(idx)
        gold = golden(idx)
        nbeats = sum(len(r) for r in runs)
        print(f'  runs={len(runs)} beats={nbeats} '
              f'gold_lanes={len(gold)} gold_commits='
              f'{sum(len(v) for v in gold.values())}')
        coll = boundary_scan(runs)
        print(f'  边界同格冲突: {coll}')
        for mode in ('M0', 'M1', 'M2'):
            ok = compare(simulate(runs, mode), gold, mode)
            all_ok &= ok
        emit_tb_files(idx, runs, gold)
    print('== 总判 ==', 'ALL PASS' if all_ok else 'SEE ABOVE')


if __name__ == '__main__':
    main()
