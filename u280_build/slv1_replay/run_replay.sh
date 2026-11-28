#!/bin/bash
# 岔2 几何 replay：dispatcher RTL vs case 金样（stage 0/1/2 + M1 压力变体）
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS compile ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMI +incdir+. \
    $SRC/SMI/smi_axi_dispatcher.v \
    tb_smi_dispatcher_replay.sv \
    -o simv_replay -l compile.log

for st in 0 1 2; do
    echo "=== sim stage $st (M0 板上形态) ==="
    ./simv_replay +BEATS=_stage${st}_beats.hex +GOLD=_stage${st}_golden.hex \
        -l sim_stage${st}.log
    /bin/grep -E "REPLAY (PASS|FAIL)|lanes committed" sim_stage${st}.log
done

echo "=== sim stage 2 M1 压力（无间隙，预期暴露同格吞并）==="
vcs -full64 -sverilog -timescale=1ns/1ps +define+NO_GAP \
    +incdir+$SRC/SMI +incdir+. \
    $SRC/SMI/smi_axi_dispatcher.v \
    tb_smi_dispatcher_replay.sv \
    -o simv_replay_nogap -l compile_nogap.log
./simv_replay_nogap +BEATS=_stage2_beats.hex +GOLD=_stage2_golden.hex \
    -l sim_stage2_nogap.log
/bin/grep -E "REPLAY (PASS|FAIL)|lanes committed" sim_stage2_nogap.log || true

echo "ALL_DONE"
