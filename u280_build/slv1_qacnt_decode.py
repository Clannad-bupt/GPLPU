#!/usr/bin/env python3
# slv1_qacnt_decode.py — qacnt 全窗 24 字 x 94 lane 解码 + 计划期望对账
# 用法: python3 slv1_qacnt_decode.py PLAN_FILE DUMP_FILE
#   PLAN_FILE: _mm_down_stage2_runs_local.txt 格式 (addr_hex len_hex data_hex/行)
#   DUMP_FILE: 含 "0x0xx=0xYYYYYYYY" 行（可从挂死签名/log 直接粘贴）;
#              缺省从 stdin 读
# 输出: 每 lane 期望/观测/差 + 总量；exit 0=全额对账, 1=有赤字
# 位段权威: smi_ctrl_regs.v qacnt_word — 窗 0x058-0x07C(lanes0-39)+0x084-0x0B8(lanes40-93),
#           0x080=版本字跳过; 字内 4 lane x 7b 槽[b*7+:7]; PARAM_SMI_IQ_CNT=94
import re, sys

RANGES = {
 0:('INTADD',[0,7]),1:('INT8toFP16',[8,13]),2:('FP16MUL',[14,20]),3:('FP16MUL-S0',[21,26]),
 4:('FP16MUL-S4',[27,33]),5:('FP32ADD5',[34,39]),6:('FP32ADD8',[40,46]),7:('FPMUL',[47,53]),
 8:('FPADD',[54,60]),9:('FPtoFP',[61,67]),10:('INTtoINT',[68,74]),11:('FPtoINT',[75,81]),
 12:('INTtoFP',[82,88]),13:('LOGIC',[89,95]),14:('SHIFTUP',[96,117]),15:('SHIFTDN',[118,123]),
 16:('UR-RD0',[124,131]),17:('UR-RD1',[132,139]),18:('UR-RD2',[140,147]),19:('UR-RD3',[148,155]),
 20:('UR-WR0',[156,165]),21:('UR-WR1',[166,175]),22:('UR-WR2',[176,185]),23:('UR-WR3',[186,195]),
 24:('STB',[196,208]),25:('STB-AXI',[209,227]),26:('LDB',[228,241]),27:('LDB-AXI',[242,261]),
 92:('DS',[646,655]),93:('SMI_DS_T',[656,661])}
for i in range(64):
    RANGES[28+i] = (f'RtoVR{i}' if i < 46 else f'VIN/RSV{i}', [262+6*i, 267+6*i])

def lane_hits(lo, hi):
    return [k for k, (n, (s, e)) in RANGES.items() if lo <= e and hi >= s]

def main():
    plan, dump = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else None)
    exp, exp_pre, exp_tail, multi, unmapped = {}, {}, {}, 0, 0
    for i, line in enumerate(open(plan)):
        p = line.split()
        if len(p) < 2: continue
        a, l = int(p[0], 16), int(p[1], 16)
        lo, hi = (a & 0x3FFF) - 0x1000, (a & 0x3FFF) - 0x1000 + l - 1
        ks = lane_hits(lo, hi)
        if not ks: unmapped += 1; continue
        if len(ks) > 1: multi += 1
        for k in ks:
            exp[k] = exp.get(k, 0) + 1
            (exp_tail if i >= 878 else exp_pre)[k] = (exp_tail if i >= 878 else exp_pre).get(k, 0) + 1
    text = open(dump).read() if dump else sys.stdin.read()
    words = {int(m.group(1), 16): int(m.group(2), 16)
             for m in re.finditer(r'0x0([0-9a-fA-F]{2})=0x([0-9a-fA-F]{8})', text)}
    def cnt(k):
        wk = k // 4
        addr = 0x058 + 4*wk if wk <= 9 else 0x084 + 4*(wk - 10)
        return (words.get(addr, 0) >> ((k % 4) * 7)) & 0x7F
    print(f'runs={sum(1 for _ in open(plan))} commits_exp={sum(exp.values())} '
          f'(跨界双计 {multi}, 无映射 {unmapped})  dump_words={len(words)}')
    bad = 0
    for k in sorted(set(exp) | {k2 for k2 in range(94) if cnt(k2)}):
        e, o = exp.get(k, 0), cnt(k)
        if e != o:
            bad += 1
            print(f'  lane {k:2d} {RANGES[k][0]:<12} exp={e:4d} obs={o:4d} delta={o-e:+d} '
                  f'(pre={exp_pre.get(k,0)} tail={exp_tail.get(k,0)})  <<<<')
    print(f'TOTAL exp={sum(exp.values())} obs={sum(cnt(k) for k in range(94))} '
          f'{"ALL MATCH" if not bad else f"MISMATCH lanes={bad}"}')
    sys.exit(1 if bad else 0)

if __name__ == '__main__':
    main()
