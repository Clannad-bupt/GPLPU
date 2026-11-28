#!/bin/bash
# T0 自检基线：合成撕裂流回灌现版 dispatcher（v15 仿真门第一棒，2026-11-09）
# 预测（python 周期模型已逐行锁定）：
#   T1 clean    → REPLAY PASS（8 commits 零不符）
#   T2 中拍撕   → REPLAY FAIL，恰好 1 处 ERR：lane27#0 bytes0-1=0（rotate 同构）
#   T3 尾拍撕   → REPLAY FAIL，恰好 1 处 ERR：lane27 笔数 5!=4（+1 commit 同构）
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

# --- md5 鲜度闸（enode NFS 陈旧坑：2026-11-08 新写文件必须校验）---
cat > _t_md5.expect <<'EOF'
bf0af2f1c2fc3f4be94bef8256be5a5e  _t1_clean_beats.hex
06aee82ca9f72f12dcc327afcd8028d4  _t2_midtear_beats.hex
48f66800145ce0ea2c1e09c23c7a5a3b  _t3_tailtear_beats.hex
e8a8a2a61af8e3e0f4d947f761460ae0  _t_golden.hex
d55740091a749cb3e648570d7a2e4ce1  tb_smi_dispatcher_replay.sv
26392ce6dd3fb994c06fb95065d7c039  replay_defs.vh
EOF
for i in 1 2 3 4 5 6; do
    if md5sum -c _t_md5.expect > /dev/null 2>&1; then echo "MD5_FRESH_OK (try $i)"; break; fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

echo "=== VCS compile ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMI +incdir+. \
    $SRC/SMI/smi_axi_dispatcher.v \
    tb_smi_dispatcher_replay.sv \
    -o simv_tear -l compile_tear.log

for t in 1 2 3; do
    case $t in
        1) B=_t1_clean_beats.hex ;;
        2) B=_t2_midtear_beats.hex ;;
        3) B=_t3_tailtear_beats.hex ;;
    esac
    echo "=== sim T$t ($B) ==="
    ./simv_tear +BEATS=$B +GOLD=_t_golden.hex -l sim_t${t}.log
    /bin/grep -E "REPLAY (PASS|FAIL)|ERR|lanes committed" sim_t${t}.log || true
done

echo ALL_DONE
