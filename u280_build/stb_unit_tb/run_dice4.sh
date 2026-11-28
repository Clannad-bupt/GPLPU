#!/bin/bash
# tb_stb_dice 第四轮: BAD-A 零落点定案场景 (2026-10-31)
#   SINGLE  = brst=0 单 beat（decode_rsqrt 板上真实形态，此前从未测过）
#   DECERR  = 写被路由进洞吞掉（H2 模拟）→ 预期复现 BAD-A 签名 + 观测 d_err
#   AWHANG  = awready 恒 0（H1 对照）→ 预期挂死 TIMEOUT（若然则板上 DONE 正常排除 AW 挂）
#   BHANG   = B 永不回 → 观测 GM 是否被 B 积压拖死
set -e
source /etc/profile.d/modules.sh 2>/dev/null || true
module load vcs/W-2024.09-SP1

cd /home/weizhi.zhou/u280_build_20261017/stb_unit_tb
SRC=/home/weizhi.zhou/u280_build_20261017/aiacc_u280_work/src

echo "=== VCS recompile (TB 第四轮: SINGLE/DECERR/AWHANG/BHANG) ==="
vcs -full64 -sverilog -timescale=1ns/1ps \
    +incdir+$SRC/SMC/stb \
    $SRC/SMC/stb/stb_top.v \
    $SRC/SMC/stb/stb_ur_axi_conv.v \
    -F $SRC/DW_axi_gm/DW_axi_gm.f \
    tb_stb_dice.sv \
    -o simv_dice_new -Mdir=csrc_dice_new -l compile_dice4.log

run_one() {
    local tag=$1; shift
    local name=$(echo "$*" | sed 's/+//g; s/ /_/g; s/=//g')
    ./simv_dice_new "$@" -l sim4_${tag}_${name}.log
    echo "--- ${tag} $* ---"
    grep -E "==== TEST|==== TIMEOUT|=== 统计" sim4_${tag}_${name}.log || true
}

# 1. 单 beat 基本功能（理想通路 + 各级背压）—— 必须全 PASS
run_one single0 +SINGLE=1
run_one single_w2 +SINGLE=1 +WSTALL=2
run_one single_w2a1 +SINGLE=1 +WSTALL=2 +AWSTALL=1
run_one single_a1 +SINGLE=1 +AWSTALL=1
run_one single_cfgrst +SINGLE=1 +CFGRST=1
# 2. 单 beat + 混合背压 + 旧 bug 触发场景回归
run_one single_alow +SINGLE=1 +ALOW=12 +WSTALL=2
# 3. BAD-A 模拟：写被吞 + DECERR（H2）—— 预期 DONE 照发 + 零落点 + err_resp 观测
run_one decerr +DECERR=1
run_one decerr_single +DECERR=1 +SINGLE=1
# 4. H1 对照：AW 挂死 —— 预期 TIMEOUT（done 卡死）
run_one awhang +AWHANG=1
# 5. B 永不回 —— 观测 GM 是否被 B 积压拖死
run_one bhang +BHANG=1
# 6. 回归：多 beat 基准
run_one regr_w2a1 +WSTALL=2 +AWSTALL=1

echo "ALL_DONE"
