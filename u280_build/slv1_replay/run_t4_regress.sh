#!/bin/bash
# T4 回归（v16 轮，2026-11-09）：v16 ≡ 现版 逐项同判决
#   A. v16 岔2 stage0/1/2 → 预期 PASS（4/16/1142 commits，同现版）
#   B. v16 NO_GAP stage2 → 预期与 cur NO_GAP 同 FAIL 签名（同轮现跑 cur 锚，免引历史数）
#   C. T4a BAD-C 双写 / T4b filler 穿插 / T4c 跨 stage 清：v16 与现版都 PASS 各自锚金样
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

# --- md5 鲜度闸（2026-11-09 重取，TB 4638aaaf）---
cat > _t4_md5.expect <<'EOF'
9b6571a19edfdd493e9cc455d0d093f8  DISPATCHER_CUR
e69657e6e721a6601b0cbaa4e6b8df80  smi_axi_dispatcher_v16.v
4638aaaf73ae3a61e4fc553fdf4064ce  tb_smi_dispatcher_replay.sv
26392ce6dd3fb994c06fb95065d7c039  replay_defs.vh
4f3b1fc27e170e66973a34f3378ad15f  _stage0_beats.hex
d88d56a283572cf0e9855c3cb53a6872  _stage0_golden.hex
efedfc859f0783348232f7091e428e9b  _stage1_beats.hex
212021b393be4ee00d4b81e589dea2f6  _stage1_golden.hex
e930f5ef771f4ef48eac66b6727de7f5  _stage2_beats.hex
aa3011a71bb29da952e92b7f0bf26bc7  _stage2_golden.hex
22a2aaa6e086d821cde6f7c1a184c75e  _t4_badc_beats.hex
2d27697459e1175f043842cf17da03b1  _t4_badc_golden.hex
fd222ce2eafb13777be7b2774dc99c5b  _t4_filler_beats.hex
e8a8a2a61af8e3e0f4d947f761460ae0  _t4_filler_golden.hex
90bb8c440f7c620b2fb6a2aec4c45d43  _t4_stageclr_beats.hex
1bae2e02f8cbd8990bbbbcf03cfe902e  _t4_stageclr_golden.hex
EOF
cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
for i in 1 2 3 4 5 6; do
    if md5sum -c _t4_md5.expect > /dev/null 2>&1; then echo "MD5_FRESH_OK (try $i)"; break; fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20; cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

echo "=== VCS compile v16 + current (gapped) ==="
# 并行 job 必须隔离编译目录与输出名（6419-6422 共享 csrc 互踩全灭教训）
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    smi_axi_dispatcher_v16.v tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4_v16 -o simv_t4_v16 -l compile_t4_v16.log
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    DISPATCHER_CUR tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4_cur -o simv_t4_cur -l compile_t4_cur.log

echo "=== VCS compile v16 + current NO_GAP ==="
vcs -full64 -sverilog -timescale=1ns/1ps +define+NO_GAP +incdir+$SRC/SMI +incdir+. \
    smi_axi_dispatcher_v16.v tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4_v16_ng -o simv_t4_v16_nogap -l compile_t4_v16_nogap.log
vcs -full64 -sverilog -timescale=1ns/1ps +define+NO_GAP +incdir+$SRC/SMI +incdir+. \
    DISPATCHER_CUR tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4_cur_ng -o simv_t4_cur_nogap -l compile_t4_cur_nogap.log

run() { # simv tag beats gold
    ./$1 +BEATS=$3 +GOLD=$4 -l sim_t4_$2.log
    /bin/grep -E "REPLAY (PASS|FAIL)|lanes committed" sim_t4_$2.log | sed "s/^/[$2] /"
}

echo "=== A. v16 stage0/1/2 ==="
run simv_t4_v16 v16_stage0 _stage0_beats.hex _stage0_golden.hex
run simv_t4_v16 v16_stage1 _stage1_beats.hex _stage1_golden.hex
run simv_t4_v16 v16_stage2 _stage2_beats.hex _stage2_golden.hex

echo "=== B. NO_GAP stage2：v16 vs cur 同轮锚（预期同 FAIL 签名）==="
run simv_t4_v16_nogap v16_stage2_nogap _stage2_beats.hex _stage2_golden.hex
run simv_t4_cur_nogap cur_stage2_nogap _stage2_beats.hex _stage2_golden.hex

echo "=== C. T4a/b/c v16 vs current ==="
run simv_t4_v16 v16_badc     _t4_badc_beats.hex     _t4_badc_golden.hex
run simv_t4_cur cur_badc     _t4_badc_beats.hex     _t4_badc_golden.hex
run simv_t4_v16 v16_filler   _t4_filler_beats.hex   _t4_filler_golden.hex
run simv_t4_cur cur_filler   _t4_filler_beats.hex   _t4_filler_golden.hex
run simv_t4_v16 v16_stageclr _t4_stageclr_beats.hex _t4_stageclr_golden.hex
run simv_t4_cur cur_stageclr _t4_stageclr_beats.hex _t4_stageclr_golden.hex

echo ALL_DONE
