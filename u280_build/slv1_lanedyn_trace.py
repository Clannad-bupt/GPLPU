#!/usr/bin/env python3
# slv1_lanedyn_trace.py — dbg_smi_lane_dyn k-slot transition table extractor
# 2026-11-07, for bug#22 C1 capture analysis (host side, zero board cost)
#
# 用法:  python3 slv1_lanedyn_trace.py start_capture.csv [k ...]
#   无 k 参数时输出全部 53 槽的转移摘要；有 k 时逐拍列转移。
# lane_dyn 位段: 53 lane x 3b, 槽 k 在 [k*3 +: 3] = {inst_vld[2], rdi_done[1], f1_hold[0]}
# k→lane 权威映射 (smi_top.v:384-438):
#   k0-9=q0-9, k10=q13, k11=q14(SHIFTUP), k12=q15(SHIFTDN), k13=q16,
#   k14=q17, k15=q18, k16=q19, k17=q20, k18=q23, k19-50=q28-63, k51=q66, k52=q93
#
# CSV 假设: Vivado ILA export, 一行=一样拍, 含名为 *lane_dyn* 的列(40位hex)。
# 若列名不同, 用环境变量 LANEDYN_COL=<子串> 指定。

import csv, os, sys

LANE = {}
for k in range(0, 10):  LANE[k] = f"q{k}"
LANE[10] = "q13"; LANE[11] = "q14(SHIFTUP)"; LANE[12] = "q15(SHIFTDN)"; LANE[13] = "q16"
for k, q in zip(range(14, 19), [17, 18, 19, 20, 23]): LANE[k] = f"q{q}"
for k in range(19, 51): LANE[k] = f"q{k - 19 + 28}"
LANE[51] = "q66"; LANE[52] = "q93"

def find_col(header):
    pat = os.environ.get("LANEDYN_COL", "lane_dyn").lower()
    hits = [i for i, h in enumerate(header) if pat in h.lower()]
    if not hits:
        sys.exit(f"ERROR: no column matching '{pat}' in header: {header}")
    return hits[0]

def bits3(word, k):
    return (word >> (k * 3)) & 0x7

def main():
    path = sys.argv[1]
    ks = [int(x) for x in sys.argv[2:]] or list(range(53))
    with open(path, newline="") as f:
        rows = list(csv.reader(f))
    # 找表头行(含列名的第一行)
    hi = next(i for i, r in enumerate(rows) if any("lane" in c.lower() for c in r))
    header, data = rows[hi], rows[hi + 1:]
    ci = find_col(header)
    vals = []
    for r in data:
        if ci >= len(r):
            continue
        s = r[ci].strip().lower().replace("0x", "")
        if not s or not all(c in "0123456789abcdef" for c in s):
            continue
        vals.append(int(s, 16))
    if not vals:
        sys.exit("ERROR: no hex samples parsed")
    for k in ks:
        tr, prev = [], None
        for s, w in enumerate(vals):
            v = bits3(w, k)
            if v != prev:
                tr.append((s, v))
                prev = v
        # 摘要统计
        nv = sum(1 for _, v in tr if v & 0x4)      # 含 inst_vld 的段数(进入次数)
        nd = sum(1 for _, v in tr if v & 0x2)      # 含 rdi_done
        print(f"== k{k:2d} {LANE.get(k,'?'):14s} transitions={len(tr)} v-entries={nv} d-entries={nd}")
        if len(sys.argv) > 2:  # 指定 k 时列全表
            for s, v in tr:
                print(f"   s={s:5d}  v={(v>>2)&1} d={(v>>1)&1} h={v&1}  (3'b{v:03b})")
        else:
            head = ", ".join(f"s{s}={v:03b}" for s, v in tr[:6])
            tail = ", ".join(f"s{s}={v:03b}" for s, v in tr[-3:]) if len(tr) > 6 else ""
            print(f"   first: {head}" + (f"  ...  last: {tail}" if tail else ""))

if __name__ == "__main__":
    main()
