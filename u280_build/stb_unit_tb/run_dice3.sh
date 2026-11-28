#!/bin/bash
# tb_stb_dice 第三轮: ALOW(reqb 路径) 确定性注入 —— 板上 BMC 排队等效 (2026-10-31)
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/stb_unit_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS recompile (TB 改: ALOW 注入) ==="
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
    ./$simv "$@" -l sim3_${tag}_${name}.log
    echo "--- ${tag} $* ---"
    grep -E "==== TEST|==== TIMEOUT|=== 统计" sim3_${tag}_${name}.log || true
}

# 核心: ALOW = AW 握手后压 awready → 下一 burst 首拍 reqb 满 → saccept=0
# 命中 RECV_BUFFER（板上 8 SMC 共享 BMC 仲裁排队的精确等效）
run_one simv_dice_old old +ALOW=6
run_one simv_dice_new new +ALOW=6
run_one simv_dice_old old +ALOW=12
run_one simv_dice_new new +ALOW=12
run_one simv_dice_old old +ALOW=20
run_one simv_dice_new new +ALOW=20
# 组合: ALOW + W 背压 + 轮间 cfg_rst 兜底
run_one simv_dice_old old +ALOW=12 +WSTALL=2
run_one simv_dice_new new +ALOW=12 +WSTALL=2
run_one simv_dice_old old +ALOW=12 +CFGRST=1
run_one simv_dice_new new +ALOW=12 +CFGRST=1
# 回归
run_one simv_dice_new new +WSTALL=0
run_one simv_dice_new new +WSTALL=2 +AWSTALL=1

echo "ALL_DONE"
