#!/bin/bash
# T5 随机碎裂 fuzz（v16 轮，2026-11-09）：v16 dispatcher × N 种子
# （任意字节边界 1-3 段 + filler + 片段 idle）
# 用法：bash run_t5_fuzz.sh <seed_lo> <seed_hi>   （含端点）
# 判据：全部种子 REPLAY PASS（队列镜像逐字节 = T1 金样 8 commits）
set -e
LO=${1:?seed_lo}; HI=${2:?seed_hi}
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

# --- md5 鲜度闸：关键文件 + _fz 全量清单 ---
cat > _t5_md5.expect <<'EOF'
e69657e6e721a6601b0cbaa4e6b8df80  smi_axi_dispatcher_v16.v
4638aaaf73ae3a61e4fc553fdf4064ce  tb_smi_dispatcher_replay.sv
26392ce6dd3fb994c06fb95065d7c039  replay_defs.vh
e8a8a2a61af8e3e0f4d947f761460ae0  _t_golden.hex
db567dfa201bca0315ee8c1abf1ee44d  _fz_manifest.md5
EOF
fresh=0
for i in 1 2 3 4 5 6; do
    if md5sum -c _t5_md5.expect > /dev/null 2>&1 && \
       (cd _fz && md5sum -c ../_fz_manifest.md5 > /dev/null 2>&1); then
        echo "MD5_FRESH_OK (try $i)"; fresh=1; break
    fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20
done
[ "$fresh" = 1 ] || { echo "MD5_FRESH_FAIL"; exit 1; }

echo "=== VCS compile v16 (fuzz) ==="
# 并行 job 必须隔离编译目录与输出名（6419-6422 共享 csrc 互踩全灭教训）
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    smi_axi_dispatcher_v16.v tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t5_$LO -o simv_t5_fz_$LO -l compile_t5_fz_${LO}.log

pass=0; fail=0; failed=""
for s in $(seq $LO $HI); do
    f=$(printf "_fz/seed_%04d_beats.hex" $s)
    ./simv_t5_fz_$LO +BEATS=$f +GOLD=_t_golden.hex -l sim_fz_$s.log > /dev/null 2>&1
    if /bin/grep -q "REPLAY PASS" sim_fz_$s.log; then
        pass=$((pass+1))
    else
        fail=$((fail+1)); failed="$failed $s"
        /bin/grep -E "REPLAY FAIL|ERR" sim_fz_$s.log | head -5
    fi
    rm -f sim_fz_$s.log
done
echo "T5_RANGE_DONE lo=$LO hi=$HI pass=$pass fail=$fail failed=[${failed# }]"
echo ALL_DONE
