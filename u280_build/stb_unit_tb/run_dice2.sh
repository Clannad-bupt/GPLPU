#!/bin/bash
# tb_stb_dice 第二轮: WLOW 确定性注入复现 + AWSTALL TB 修复验证 (2026-10-31)
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/stb_unit_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS recompile (TB 改: W-等-AW 保护 + WLOW 注入) ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMC/stb \
    $SRC/SMC/stb/stb_top.v \
    rtl_orig/stb_ur_axi_conv.v \
    -F $SRC/DW_axi_gm/DW_axi_gm.f \
    tb_stb_dice.sv \
    -o simv_dice_old -Mdir=csrc_dice_old -l compile_dice_old.log

vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMC/stb \
    $SRC/SMC/stb/stb_top.v \
    $SRC/SMC/stb/stb_ur_axi_conv.v \
    -F $SRC/DW_axi_gm/DW_axi_gm.f \
    tb_stb_dice.sv \
    -o simv_dice_new -Mdir=csrc_dice_new -l compile_dice_new.log

run_one() {
    local simv=$1 tag=$2; shift 2
    local name=$(echo "$*" | sed 's/+//g; s/ /_/g; s/=//g')
    ./$simv "$@" -l sim2_${tag}_${name}.log
    echo "--- ${tag} $* ---"
    grep -E "==== TEST|==== TIMEOUT|=== 统计" sim2_${tag}_${name}.log || true
}

# 核心: WLOW 跨 burst 背压确定性命中 RECV_BUFFER 首拍 saccept=0
run_one simv_dice_old old +WLOW=8
run_one simv_dice_new new +WLOW=8
run_one simv_dice_old old +WLOW=4
run_one simv_dice_new new +WLOW=4
run_one simv_dice_old old +WLOW=16
run_one simv_dice_new new +WLOW=16
# TB 修复验证: AWSTALL 假失配应消失
run_one simv_dice_old old +WSTALL=2 +AWSTALL=1
run_one simv_dice_new new +WSTALL=2 +AWSTALL=1
# 组合压力 + 兜底
run_one simv_dice_new new +WLOW=8 +WSTALL=2
run_one simv_dice_new new +WLOW=8 +CFGRST=1
run_one simv_dice_old old +WLOW=8 +CFGRST=1

echo "ALL_DONE"
