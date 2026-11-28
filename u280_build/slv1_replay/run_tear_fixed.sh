#!/bin/bash
# T1-T3 修复版验证（v16 轮，2026-11-09）：v16 dispatcher 回灌同一组合成流
# 预期：T1 PASS（零行为差）；T2 PASS（中拍撕归并后词全对）；
#       T3 PASS（尾拍撕 torn-A 被门拦、torn-B 归并补全后恰好 1 commit）
# v16 = v15 + 零拍不推窗（板金样 loop_23 片段间零拍会逐出 v15 三格窗）
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

# --- md5 鲜度闸（2026-11-09 重取，TB 已更新 4638aaaf）---
cat > _tf_md5.expect <<'EOF'
e69657e6e721a6601b0cbaa4e6b8df80  smi_axi_dispatcher_v16.v
bf0af2f1c2fc3f4be94bef8256be5a5e  _t1_clean_beats.hex
06aee82ca9f72f12dcc327afcd8028d4  _t2_midtear_beats.hex
48f66800145ce0ea2c1e09c23c7a5a3b  _t3_tailtear_beats.hex
e8a8a2a61af8e3e0f4d947f761460ae0  _t_golden.hex
4638aaaf73ae3a61e4fc553fdf4064ce  tb_smi_dispatcher_replay.sv
26392ce6dd3fb994c06fb95065d7c039  replay_defs.vh
EOF
for i in 1 2 3 4 5 6; do
    if md5sum -c _tf_md5.expect > /dev/null 2>&1; then echo "MD5_FRESH_OK (try $i)"; break; fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

echo "=== VCS compile (v16) ==="
# 并行 job 必须隔离编译目录与输出名（6419-6422 共享 csrc 互踩全灭教训）
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMI +incdir+. \
    smi_axi_dispatcher_v16.v \
    tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_tear_v16 -o simv_tear_v16 -l compile_tear_v16.log

for t in 1 2 3; do
    case $t in
        1) B=_t1_clean_beats.hex ;;
        2) B=_t2_midtear_beats.hex ;;
        3) B=_t3_tailtear_beats.hex ;;
    esac
    echo "=== sim T$t v16 ($B) ==="
    ./simv_tear_v16 +BEATS=$B +GOLD=_t_golden.hex -l sim_t${t}_v16.log
    /bin/grep -E "REPLAY (PASS|FAIL)|ERR|lanes committed" sim_t${t}_v16.log || true
done

echo ALL_DONE
