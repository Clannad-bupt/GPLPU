#!/bin/bash
# tb_stb_dice: wrfix 配置骰子修复的旧版复现 + 新版验证 (2026-10-31)
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/stb_unit_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS compile OLD (rtl_orig = wrfix 修复前) ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMC/stb \
    $SRC/SMC/stb/stb_top.v \
    rtl_orig/stb_ur_axi_conv.v \
    -F $SRC/DW_axi_gm/DW_axi_gm.f \
    tb_stb_dice.sv \
    -o simv_dice_old -Mdir=csrc_dice_old -l compile_dice_old.log

echo "=== VCS compile NEW (work 树 = 修复后) ==="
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
    ./$simv "$@" -l sim_${tag}_${name}.log
    echo "--- ${tag} $* ---"
    grep -E "==== TEST|==== TIMEOUT|=== 统计" sim_${tag}_${name}.log || true
}

for V in old new; do
    run_one simv_dice_$V $V +WSTALL=0
    run_one simv_dice_$V $V +WSTALL=1
    run_one simv_dice_$V $V +WSTALL=2
    run_one simv_dice_$V $V +WSTALL=3
    run_one simv_dice_$V $V +WSTALL=2 +AWSTALL=1
    run_one simv_dice_$V $V +WSTALL=2 +CFGRST=1
done
# 新版附加: IQ 侧盈余回归（不变式须保持）+ 非对齐抽查
run_one simv_dice_new new +WSTALL=0 +SURPLUS=1
run_one simv_dice_new new +WSTALL=2 +UR_OFF=4
run_one simv_dice_old old +WSTALL=0 +SURPLUS=1

echo "ALL_DONE"
