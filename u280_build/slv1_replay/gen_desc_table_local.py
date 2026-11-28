#!/usr/bin/env python3
"""本地复演 slv1 下载 run 流（岔2 replay 仿真输入自产，免中继）。

方法学 = host §43.1 同式：store_case 解析链（_discover_stage_dirs /
_parse_data_list / IQFile.load）→ 交付 beat 序 → slv1 段累积
（addr+lo, data[lo:hi+1]，非连续 WSTRB 报错）→ _slv1_flush_iq 同式
前向相邻合并 + <=64B 分块 → run 表。

校验锚（host §43.2 公布值，mm_down=case prefill_matmul_nt_w4f16_down）：
  stage_2: runs=1110 bytes=8864
  len_hist={6:493,7:224,8:227,10:69,12:25,13:4,16:2,18:1,22:65}
  push max=81 @0x108c ; beat top3=162@0x108c/132@0x100e/130@0x1060
  AXI 总拍=1517
  stage_0=68B(2+2) / stage_1=272B(8+8)（case 文件真值；§39.1 的
  34B/136B 叙述与 mem_cnt 读数不吻合，stage 完成 ⇒ 指令必然全 commit，
  以文件真值为准）
"""
import sys
import hashlib
import json
from collections import Counter
from pathlib import Path

sys.path.insert(0, '/home/weizhi.zhou/u280_build_20261017')
from u280 import _discover_stage_dirs, _parse_data_list, IQFile, SLV1_BASE

CASE = '/ic/project/IPSet/users/wenyang.zhang/prefill_matmul_nt_w4f16_down'
OUT = Path(__file__).resolve().parent


def stage_runs(case_dir: str, stage_idx: int, subq: int = 0):
    """复演单个 stage 的 (off, bytes) run 流 + beat 级明细。"""
    stages = _discover_stage_dirs(Path(case_dir).resolve())
    entries = _parse_data_list(stages[stage_idx], subq)
    img = []                       # (start, payload) 按交付序
    n_beats = 0
    for _mem_name, path in entries:
        f = IQFile.load(path)
        for ins in f.instructions:
            for b in ins.beats:
                data = bytes.fromhex(b.data_hex)[::-1]   # LE
                mask = b.mask
                lo = (mask & -mask).bit_length() - 1
                hi = mask.bit_length() - 1
                assert mask == (((1 << (hi - lo + 1)) - 1) << lo), \
                    f'非连续 WSTRB {mask:#06x}'
                img.append((b.addr + lo, data[lo:hi + 1]))
                n_beats += 1
    runs = []                      # 前向相邻合并
    for start, payload in img:
        if runs and start == runs[-1][0] + len(runs[-1][1]):
            runs[-1][1].extend(payload)
        else:
            runs.append((start, bytearray(payload)))
    table = []                     # <=64B 分块
    for off0, seg in runs:
        pushed = 0
        while pushed < len(seg):
            chunk = bytes(seg[pushed:pushed + 64])
            table.append((off0 + pushed, chunk))
            pushed += len(chunk)
    return table, n_beats


def stats(table, n_beats):
    len_hist = Counter(len(c) for _, c in table)
    total = sum(len(c) for _, c in table)
    push_cnt = Counter(off for off, _ in table)          # per-dst push
    beat_cnt = Counter()                                 # per-dst 地址相位 beat
    axi_total = 0
    for off, chunk in table:
        cells = range(off & ~0xF, (off + len(chunk) - 1) | 0xF, 16)
        n = len(list(cells))
        beat_cnt[off] += n
        axi_total += n
    top_beat = beat_cnt.most_common(4)
    return dict(runs=len(table), bytes=total, iq_beats=n_beats,
                len_hist=dict(sorted(len_hist.items())),
                push_max=max(push_cnt.values()),
                push_max_at=[hex(k) for k, v in push_cnt.items()
                             if v == max(push_cnt.values())],
                beat_top=[(hex(k), v) for k, v in top_beat],
                axi_beats=axi_total)


def main():
    out = {}
    for idx in (0, 1, 2):
        table, n_beats = stage_runs(CASE, idx)
        s = stats(table, n_beats)
        out[f'stage_{idx}'] = s
        print(f'stage_{idx}: {json.dumps(s, ensure_ascii=False)}')
        if idx == 2:
            with open(OUT / '_mm_down_stage2_desc_table_local.txt', 'w') as fp:
                fp.write('seq dst_axi off len align16 md5\n')
                for i, (off, chunk) in enumerate(table):
                    fp.write(f'{i} {SLV1_BASE + off:#010x} {off:#06x} '
                             f'{len(chunk)} {off % 16} '
                             f'{hashlib.md5(chunk).hexdigest()[:8]}\n')
        # replay 仿真用几何+内容流：每行 off(hex) len(hex) payload(hex)
        # stage_0/1 = 对照组（健康 stage），stage_2 = 挂死 stage
        with open(OUT / f'_mm_down_stage{idx}_runs_local.txt', 'w') as fp:
            for off, chunk in table:
                fp.write(f'{off:04x} {len(chunk):02x} {chunk.hex()}\n')
    # 自校验
    s2 = out['stage_2']
    expect_hist = {6: 493, 7: 224, 8: 227, 10: 69, 12: 25, 13: 4,
                   16: 2, 18: 1, 22: 65}
    ok = (s2['runs'] == 1110 and s2['bytes'] == 8864
          and {int(k): v for k, v in s2['len_hist'].items()} == expect_hist
          and s2['push_max'] == 81 and s2['axi_beats'] == 1517
          and out['stage_0']['bytes'] == 68
          and out['stage_1']['bytes'] == 272)
    print('SELF_CHECK:', 'PASS' if ok else 'FAIL',
          f"(runs={s2['runs']}/1110 bytes={s2['bytes']}/8864 "
          f"push_max={s2['push_max']}/81 axi={s2['axi_beats']}/1517 "
          f"s0={out['stage_0']['bytes']}/68 s1={out['stage_1']['bytes']}/272 "
          f"hist={'OK' if {int(k): v for k, v in s2['len_hist'].items()} == expect_hist else 'MISMATCH'})")


if __name__ == '__main__':
    main()
