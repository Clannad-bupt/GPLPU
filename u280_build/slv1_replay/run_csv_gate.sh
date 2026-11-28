#!/bin/bash
# T0 权威门（2026-11-09）：板金样 csv 几何 × {cur|v15|v16}
# 用法：bash run_csv_gate.sh <cur|v15|v16>
# 预测（gen_csv_replay.py 逐行锁定，_csv_predictions.txt）：
#   loop3_full : cur FAIL lane27#0 bytes0-1=0（rotate 同构）| v15 PASS | v16 PASS
#   loop23_full: cur FAIL lane27 5!=4（mm_down +1 同构）    | v15 FAIL 3!=4（丢词）
#                | v16 PASS
#   loop3_raw  : cur FAIL lane27#0 bytes0-1=0               | v15 PASS | v16 PASS
#   loop23_raw : cur FAIL lane27 4!=3（+1）                 | v15 FAIL 2!=3（丢词）
#                | v16 PASS
set -e
RTL=${1:?usage: run_csv_gate.sh cur|v15|v16}
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

# --- md5 鲜度闸（_csv_md5.expect 由 gen_csv_replay.py 机械生成）---
cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
for i in 1 2 3 4 5 6; do
    if md5sum -c _csv_md5.expect > /dev/null 2>&1; then echo "MD5_FRESH_OK (try $i)"; break; fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20; cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

case $RTL in
    cur) SRCV=DISPATCHER_CUR ;;
    v15) SRCV=smi_axi_dispatcher_v15.v ;;
    v16) SRCV=smi_axi_dispatcher_v16.v ;;
    *) echo "bad RTL $RTL"; exit 1 ;;
esac

echo "=== VCS compile ($RTL) ==="
# 并行 job 必须隔离编译目录与输出名（6419-6422 共享 csrc 互踩全灭教训）
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    $SRCV tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_gate_$RTL -o simv_gate_$RTL -l compile_gate_$RTL.log

for s in loop3_full loop23_full loop3_raw loop23_raw; do
    case $s in
        loop3_full|loop23_full) G=_t_golden.hex ;;
        loop3_raw)  G=_csv_loop3_raw_golden.hex ;;
        loop23_raw) G=_csv_loop23_raw_golden.hex ;;
    esac
    echo "=== sim $RTL $s ==="
    ./simv_gate_$RTL +BEATS=_csv_${s}_beats.hex +GOLD=$G -l sim_gate_${RTL}_${s}.log
    /bin/grep -E "REPLAY (PASS|FAIL)|ERR|lanes committed" sim_gate_${RTL}_${s}.log || true
done

echo ALL_DONE
