#!/bin/bash
# T4 二轮（v16 轮，2026-11-09）：badc 双锚 + stageclr
#   v16_badc  vs 新锚（地址忠实）→ 预期 PASS
#   cur_badc  vs 旧锚（滑窗）    → 预期 PASS（现版语义锁定）
#   cur_badc  vs 新锚            → 预期 FAIL（语义差展示，仅记录不门控）
#   v16/cur   stageclr           → 预期双双 PASS
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/slv1_replay
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

cat > _t4b_md5.expect <<'EOF'
9b6571a19edfdd493e9cc455d0d093f8  DISPATCHER_CUR
e69657e6e721a6601b0cbaa4e6b8df80  smi_axi_dispatcher_v16.v
4638aaaf73ae3a61e4fc553fdf4064ce  tb_smi_dispatcher_replay.sv
26392ce6dd3fb994c06fb95065d7c039  replay_defs.vh
22a2aaa6e086d821cde6f7c1a184c75e  _t4_badc_beats.hex
2d27697459e1175f043842cf17da03b1  _t4_badc_golden.hex
c71b8e61b66ffa321aea3300244eccd0  _t4_badc_golden_v15.hex
90bb8c440f7c620b2fb6a2aec4c45d43  _t4_stageclr_beats.hex
1bae2e02f8cbd8990bbbbcf03cfe902e  _t4_stageclr_golden.hex
EOF
cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
for i in 1 2 3 4 5 6; do
    if md5sum -c _t4b_md5.expect > /dev/null 2>&1; then echo "MD5_FRESH_OK (try $i)"; break; fi
    echo "MD5 stale, sleep 20 (try $i)"; sleep 20; cp $SRC/SMI/smi_axi_dispatcher.v ./DISPATCHER_CUR
    [ "$i" = 6 ] && { echo "MD5_FRESH_FAIL"; exit 1; }
done

echo "=== VCS compile ==="
# 并行 job 必须隔离编译目录与输出名（6419-6422 共享 csrc 互踩全灭教训）
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    smi_axi_dispatcher_v16.v tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4b_v16 -o simv_t4b_v16 -l compile_t4b_v16.log
vcs -full64 -sverilog -timescale=1ns/1ps +incdir+$SRC/SMI +incdir+. \
    DISPATCHER_CUR tb_smi_dispatcher_replay.sv \
    -Mdir=csrc_t4b_cur -o simv_t4b_cur -l compile_t4b_cur.log

run() { ./$1 +BEATS=$3 +GOLD=$4 -l sim_t4b_$2.log; \
        /bin/grep -E "REPLAY (PASS|FAIL)|lanes committed|ERR" sim_t4b_$2.log | sed "s/^/[$2] /"; }

run simv_t4b_v16 v16_badc_new     _t4_badc_beats.hex _t4_badc_golden_v15.hex
run simv_t4b_cur cur_badc_old     _t4_badc_beats.hex _t4_badc_golden.hex
run simv_t4b_cur cur_badc_new     _t4_badc_beats.hex _t4_badc_golden_v15.hex
run simv_t4b_v16 v16_stageclr     _t4_stageclr_beats.hex _t4_stageclr_golden.hex
run simv_t4b_cur cur_stageclr     _t4_stageclr_beats.hex _t4_stageclr_golden.hex

echo ALL_DONE
